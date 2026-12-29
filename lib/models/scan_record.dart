import 'ges_project.dart';

enum PanelStatus {
  unscanned,
  ok,
  faulty,
  missing,
}

extension PanelStatusX on PanelStatus {
  String get code {
    switch (this) {
      case PanelStatus.unscanned:
        return 'unscanned';
      case PanelStatus.ok:
        return 'ok';
      case PanelStatus.faulty:
        return 'faulty';
      case PanelStatus.missing:
        return 'missing';
    }
  }

  String get label {
    switch (this) {
      case PanelStatus.unscanned:
        return 'Taranmamış';
      case PanelStatus.ok:
        return 'Sağlam';
      case PanelStatus.faulty:
        return 'Hatalı / Hotspot';
      case PanelStatus.missing:
        return 'Eksik (Bağlantı Koptu)';
    }
  }

  static PanelStatus fromCode(String? code) {
    switch (code) {
      case 'ok':
      case 'normal':
      case 'clean':
        return PanelStatus.ok;
      case 'faulty':
      case 'hotspot':
      case 'fault':
      case 'error':
        return PanelStatus.faulty;
      case 'missing':
      case 'gap':
        return PanelStatus.missing;
      default:
        return PanelStatus.unscanned;
    }
  }
}

/// Termal görüntüde arızanın dikey konumu.
/// Robot soldan-sağa veya sağdan-sola hareket etse de üst/orta/alt yönü korunur.
enum HotspotZone {
  upper,
  middle,
  lower,
  unknown,
}

extension HotspotZoneX on HotspotZone {
  String get code {
    switch (this) {
      case HotspotZone.upper:
        return 'upper';
      case HotspotZone.middle:
        return 'middle';
      case HotspotZone.lower:
        return 'lower';
      case HotspotZone.unknown:
        return 'unknown';
    }
  }

  String get label {
    switch (this) {
      case HotspotZone.upper:
        return 'Üst Kısım';
      case HotspotZone.middle:
        return 'Orta Kısım';
      case HotspotZone.lower:
        return 'Alt Kısım';
      case HotspotZone.unknown:
        return 'Belirtilmedi';
    }
  }

  static HotspotZone fromCode(String? code) {
    switch (code?.toLowerCase()) {
      case 'upper':
      case 'top':
      case 'ust':
      case 'üst':
        return HotspotZone.upper;
      case 'middle':
      case 'mid':
      case 'center':
      case 'orta':
        return HotspotZone.middle;
      case 'lower':
      case 'bottom':
      case 'alt':
        return HotspotZone.lower;
      default:
        return HotspotZone.unknown;
    }
  }
}

/// Tek bir panelin yerel SQLite veritabanına anlık yazılan tarama kaydı.
class PanelScanRecord {
  final String sessionId;
  final int globalRow;

  /// Sıra içi panel numarası (1..row.panelCount)
  final int panelIndexInRow;

  /// Kümülatif / küresel panel numarası (1..totalPanels)
  final int cumulativeNumber;

  final int tableNumber;
  final int rowInTable;
  final PanelStatus status;
  final double? temperatureC;
  final double? ambientTempC;
  final HotspotZone hotspotZone;
  final String? thermalImagePath;
  final ScanDirection direction;

  /// Veri Doğruluğu Kuralı: PDF raporuna yalnızca ESP32 donanımından gelen
  /// (`fromEsp32 == true`) veriler işlenir.
  final bool fromEsp32;
  final bool syncedFromSd;
  final DateTime scannedAt;

  const PanelScanRecord({
    required this.sessionId,
    required this.globalRow,
    required this.panelIndexInRow,
    required this.cumulativeNumber,
    required this.tableNumber,
    required this.rowInTable,
    required this.status,
    this.temperatureC,
    this.ambientTempC,
    this.hotspotZone = HotspotZone.unknown,
    this.thermalImagePath,
    this.direction = ScanDirection.leftToRight,
    this.fromEsp32 = false,
    this.syncedFromSd = false,
    required this.scannedAt,
  });

  String get key => '$globalRow:$panelIndexInRow';

  static String makeKey(int globalRow, int panelIndexInRow) =>
      '$globalRow:$panelIndexInRow';

  String formatLocation({bool useCumulative = false}) {
    final pNum = useCumulative ? cumulativeNumber : panelIndexInRow;
    return '$tableNumber. Masa, $rowInTable. Sıra, $pNum. Panel';
  }

  double? get deltaTempC {
    if (temperatureC == null || ambientTempC == null) return null;
    return temperatureC! - ambientTempC!;
  }

  PanelScanRecord copyWith({
    String? sessionId,
    int? globalRow,
    int? panelIndexInRow,
    int? cumulativeNumber,
    int? tableNumber,
    int? rowInTable,
    PanelStatus? status,
    double? temperatureC,
    double? ambientTempC,
    HotspotZone? hotspotZone,
    String? thermalImagePath,
    ScanDirection? direction,
    bool? fromEsp32,
    bool? syncedFromSd,
    DateTime? scannedAt,
  }) {
    return PanelScanRecord(
      sessionId: sessionId ?? this.sessionId,
      globalRow: globalRow ?? this.globalRow,
      panelIndexInRow: panelIndexInRow ?? this.panelIndexInRow,
      cumulativeNumber: cumulativeNumber ?? this.cumulativeNumber,
      tableNumber: tableNumber ?? this.tableNumber,
      rowInTable: rowInTable ?? this.rowInTable,
      status: status ?? this.status,
      temperatureC: temperatureC ?? this.temperatureC,
      ambientTempC: ambientTempC ?? this.ambientTempC,
      hotspotZone: hotspotZone ?? this.hotspotZone,
      thermalImagePath: thermalImagePath ?? this.thermalImagePath,
      direction: direction ?? this.direction,
      fromEsp32: fromEsp32 ?? this.fromEsp32,
      syncedFromSd: syncedFromSd ?? this.syncedFromSd,
      scannedAt: scannedAt ?? this.scannedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'session_id': sessionId,
        'global_row': globalRow,
        'panel_index_in_row': panelIndexInRow,
        'cumulative_number': cumulativeNumber,
        'table_number': tableNumber,
        'row_in_table': rowInTable,
        'status': status.code,
        'temperature_c': temperatureC,
        'ambient_temp_c': ambientTempC,
        'hotspot_zone': hotspotZone.code,
        'thermal_image_path': thermalImagePath,
        'direction': direction.code,
        'from_esp32': fromEsp32 ? 1 : 0,
        'synced_from_sd': syncedFromSd ? 1 : 0,
        'scanned_at': scannedAt.toIso8601String(),
      };

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        'globalRow': globalRow,
        'panelIndexInRow': panelIndexInRow,
        'cumulativeNumber': cumulativeNumber,
        'tableNumber': tableNumber,
        'rowInTable': rowInTable,
        'status': status.code,
        'temperatureC': temperatureC,
        'ambientTempC': ambientTempC,
        'hotspotZone': hotspotZone.code,
        'thermalImagePath': thermalImagePath,
        'direction': direction.code,
        'fromEsp32': fromEsp32,
        'syncedFromSd': syncedFromSd,
        'scannedAt': scannedAt.toIso8601String(),
      };

  factory PanelScanRecord.fromMap(Map<String, dynamic> map) {
    return PanelScanRecord(
      sessionId: map['session_id']?.toString() ?? '',
      globalRow: (map['global_row'] as num).toInt(),
      panelIndexInRow: (map['panel_index_in_row'] as num).toInt(),
      cumulativeNumber: (map['cumulative_number'] as num).toInt(),
      tableNumber: (map['table_number'] as num).toInt(),
      rowInTable: (map['row_in_table'] as num).toInt(),
      status: PanelStatusX.fromCode(map['status']?.toString()),
      temperatureC: (map['temperature_c'] as num?)?.toDouble(),
      ambientTempC: (map['ambient_temp_c'] as num?)?.toDouble(),
      hotspotZone: HotspotZoneX.fromCode(map['hotspot_zone']?.toString()),
      thermalImagePath: map['thermal_image_path']?.toString(),
      direction: ScanDirectionX.fromCode(map['direction']?.toString()),
      fromEsp32: (map['from_esp32'] as num?)?.toInt() == 1,
      syncedFromSd: (map['synced_from_sd'] as num?)?.toInt() == 1,
      scannedAt: DateTime.tryParse(map['scanned_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

/// Yarım kalan oturum kurtarma bilgisi.
class ScanSessionInfo {
  final String sessionId;
  final String projectId;
  final String projectJson;
  final int rowsPerTable;
  final NumberingMode numberingMode;
  final int? activeRow;
  final int? activePanelInRow;
  final ScanDirection activeDirection;
  final bool isCompleted;
  final DateTime startedAt;
  final DateTime updatedAt;

  const ScanSessionInfo({
    required this.sessionId,
    required this.projectId,
    required this.projectJson,
    required this.rowsPerTable,
    required this.numberingMode,
    this.activeRow,
    this.activePanelInRow,
    required this.activeDirection,
    required this.isCompleted,
    required this.startedAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'session_id': sessionId,
        'project_id': projectId,
        'project_json': projectJson,
        'rows_per_table': rowsPerTable,
        'numbering_mode': numberingMode.code,
        'active_row': activeRow,
        'active_panel_in_row': activePanelInRow,
        'active_direction': activeDirection.code,
        'is_completed': isCompleted ? 1 : 0,
        'started_at': startedAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory ScanSessionInfo.fromMap(Map<String, dynamic> map) {
    return ScanSessionInfo(
      sessionId: map['session_id']?.toString() ?? '',
      projectId: map['project_id']?.toString() ?? '',
      projectJson: map['project_json']?.toString() ?? '{}',
      rowsPerTable: (map['rows_per_table'] as num?)?.toInt() ?? 2,
      numberingMode: NumberingModeX.fromCode(map['numbering_mode']?.toString()),
      activeRow: (map['active_row'] as num?)?.toInt(),
      activePanelInRow: (map['active_panel_in_row'] as num?)?.toInt(),
      activeDirection: ScanDirectionX.fromCode(map['active_direction']?.toString()),
      isCompleted: (map['is_completed'] as num?)?.toInt() == 1,
      startedAt: DateTime.tryParse(map['started_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}
