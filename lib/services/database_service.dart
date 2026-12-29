import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/ges_project.dart';
import '../models/scan_record.dart';

/// Yerel SQLite veritabanı servisi.
/// Her panel sonucu anlık olarak diske yazılır; telefonun şarjı bitse veya
/// uygulama arka planda kapansa bile tarama kaldığı yerden birebir geri yüklenir.
class DatabaseService {
  static const String _dbName = 'cim_enerji_termal.db';
  static const int _dbVersion = 1;

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, _dbName);
    _db = await openDatabase(
      fullPath,
      version: _dbVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sessions (
            session_id TEXT PRIMARY KEY,
            project_id TEXT NOT NULL,
            project_json TEXT NOT NULL,
            rows_per_table INTEGER NOT NULL,
            numbering_mode TEXT NOT NULL,
            active_row INTEGER,
            active_panel_in_row INTEGER,
            active_direction TEXT NOT NULL,
            is_completed INTEGER NOT NULL DEFAULT 0,
            started_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE panel_scans (
            session_id TEXT NOT NULL,
            global_row INTEGER NOT NULL,
            panel_index_in_row INTEGER NOT NULL,
            cumulative_number INTEGER NOT NULL,
            table_number INTEGER NOT NULL,
            row_in_table INTEGER NOT NULL,
            status TEXT NOT NULL,
            temperature_c REAL,
            ambient_temp_c REAL,
            hotspot_zone TEXT NOT NULL,
            thermal_image_path TEXT,
            direction TEXT NOT NULL,
            from_esp32 INTEGER NOT NULL DEFAULT 0,
            synced_from_sd INTEGER NOT NULL DEFAULT 0,
            scanned_at TEXT NOT NULL,
            PRIMARY KEY (session_id, global_row, panel_index_in_row)
          )
        ''');

        await db.execute('''
          CREATE INDEX idx_panel_scans_session_status
          ON panel_scans (session_id, status)
        ''');

        await db.execute('''
          CREATE TABLE app_prefs (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  Future<void> savePref(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_prefs',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getPref(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_prefs',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> upsertSession(ScanSessionInfo session) async {
    final db = await database;
    await db.insert(
      'sessions',
      session.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<ScanSessionInfo?> getLatestIncompleteSession() async {
    final db = await database;
    final rows = await db.query(
      'sessions',
      where: 'is_completed = 0',
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ScanSessionInfo.fromMap(rows.first);
  }

  Future<int> countScansInSession(String sessionId) async {
    final db = await database;
    final res = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM panel_scans WHERE session_id = ? AND status != ?',
      [sessionId, PanelStatus.unscanned.code],
    );
    if (res.isEmpty) return 0;
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<void> markSessionCompleted(String sessionId) async {
    final db = await database;
    await db.update(
      'sessions',
      {
        'is_completed': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> upsertPanelScan(PanelScanRecord record) async {
    final db = await database;
    await db.insert(
      'panel_scans',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await db.update(
      'sessions',
      {
        'active_row': record.globalRow,
        'active_panel_in_row': record.panelIndexInRow,
        'active_direction': record.direction.code,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'session_id = ?',
      whereArgs: [record.sessionId],
    );
  }

  Future<void> upsertPanelScansBatch(List<PanelScanRecord> records) async {
    if (records.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final rec in records) {
      batch.insert(
        'panel_scans',
        rec.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
    final last = records.last;
    await db.update(
      'sessions',
      {
        'active_row': last.globalRow,
        'active_panel_in_row': last.panelIndexInRow,
        'active_direction': last.direction.code,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'session_id = ?',
      whereArgs: [last.sessionId],
    );
  }

  Future<List<PanelScanRecord>> getAllScans(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'panel_scans',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'global_row ASC, panel_index_in_row ASC',
    );
    return rows.map(PanelScanRecord.fromMap).toList();
  }

  /// RAM şişmesini önlemek için PDF raporunda sadece arızalı ve ESP32'den gelen
  /// kayıtları sayfa sayfa (limit/offset) okur.
  Future<List<PanelScanRecord>> getFaultyEsp32ScansPaged(
    String sessionId, {
    required int limit,
    required int offset,
  }) async {
    final db = await database;
    final rows = await db.query(
      'panel_scans',
      where: 'session_id = ? AND status = ? AND from_esp32 = 1',
      whereArgs: [sessionId, PanelStatus.faulty.code],
      orderBy: 'table_number ASC, row_in_table ASC, panel_index_in_row ASC',
      limit: limit,
      offset: offset,
    );
    return rows.map(PanelScanRecord.fromMap).toList();
  }

  Future<int> countFaultyEsp32Scans(String sessionId) async {
    final db = await database;
    final res = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM panel_scans WHERE session_id = ? AND status = ? AND from_esp32 = 1',
      [sessionId, PanelStatus.faulty.code],
    );
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<int> countTotalEsp32Scanned(String sessionId) async {
    final db = await database;
    final res = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM panel_scans WHERE session_id = ? AND from_esp32 = 1 AND status IN (?, ?)',
      [sessionId, PanelStatus.ok.code, PanelStatus.faulty.code],
    );
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<List<PanelScanRecord>> getMissingScans(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'panel_scans',
      where: 'session_id = ? AND status = ?',
      whereArgs: [sessionId, PanelStatus.missing.code],
      orderBy: 'global_row ASC, panel_index_in_row ASC',
    );
    return rows.map(PanelScanRecord.fromMap).toList();
  }

  /// Günlük verileri sıfırlama (yedek alındıktan sonra çağrılır).
  Future<void> clearSessionScans(String sessionId) async {
    final db = await database;
    await db.delete(
      'panel_scans',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    await db.update(
      'sessions',
      {
        'is_completed': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> updateSessionConfig({
    required String sessionId,
    required String projectJson,
    required int rowsPerTable,
    required NumberingMode numberingMode,
  }) async {
    final db = await database;
    await db.update(
      'sessions',
      {
        'project_json': projectJson,
        'rows_per_table': rowsPerTable,
        'numbering_mode': numberingMode.code,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
