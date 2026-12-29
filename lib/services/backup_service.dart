import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/ges_project.dart';
import '../models/scan_record.dart';

class BackupResult {
  final String zipPath;
  final String jsonPath;
  final int recordCount;
  final int imageCount;

  const BackupResult({
    required this.zipPath,
    required this.jsonPath,
    required this.recordCount,
    required this.imageCount,
  });
}

/// Günlük verileri sıfırlamadan önce arka planda otomatik `.json` ve `.zip`
/// yedeği (tüm termal PNG görüntüleri dahil) oluşturan servis.
class BackupService {
  Future<Directory> getBackupDirectory() async {
    final docDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docDir.path, 'cim_enerji_yedekler'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<BackupResult> createDailyBackup({
    required GesProject project,
    required String sessionId,
    required List<PanelScanRecord> records,
  }) async {
    final dir = await getBackupDirectory();
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final baseName = 'cim_enerji_yedek_$stamp';

    final jsonPayload = const JsonEncoder.withIndent('  ').convert({
      'backupCreatedAt': DateTime.now().toIso8601String(),
      'sessionId': sessionId,
      'project': project.toJson(),
      'totalRecords': records.length,
      'records': records.map((r) => r.toJson()).toList(),
    });

    final jsonPath = p.join(dir.path, '$baseName.json');
    final jsonFile = File(jsonPath);
    await jsonFile.writeAsString(jsonPayload, flush: true);

    final archive = Archive();
    final jsonBytes = utf8.encode(jsonPayload);
    archive.addFile(ArchiveFile('$baseName.json', jsonBytes.length, jsonBytes));

    var imageCount = 0;
    final seenPaths = <String>{};
    for (final rec in records) {
      final imgPath = rec.thermalImagePath;
      if (imgPath == null || imgPath.isEmpty || seenPaths.contains(imgPath)) {
        continue;
      }
      final imgFile = File(imgPath);
      if (await imgFile.exists()) {
        seenPaths.add(imgPath);
        final bytes = await imgFile.readAsBytes();
        final entryName = 'termal_gorseller/${p.basename(imgPath)}';
        archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
        imageCount++;
      }
    }

    final zipBytes = ZipEncoder().encode(archive);
    final zipPath = p.join(dir.path, '$baseName.zip');
    await File(zipPath).writeAsBytes(zipBytes, flush: true);

    return BackupResult(
      zipPath: zipPath,
      jsonPath: jsonPath,
      recordCount: records.length,
      imageCount: imageCount,
    );
  }

  Future<List<File>> listBackups() async {
    final dir = await getBackupDirectory();
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.zip')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }
}
