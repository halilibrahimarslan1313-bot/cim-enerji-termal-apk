import 'dart:convert';

/// Masa ve sıra eşleştirme sonucu.
/// Örn: 1 masa = 2 sıralı ise:
///   globalRow 1 -> 1. Masa, 1. Sıra
///   globalRow 2 -> 1. Masa, 2. Sıra
///   globalRow 3 -> 2. Masa, 1. Sıra
class TableRowMapping {
  final int tableNumber;
  final int rowInTable;
  final int globalRow;

  const TableRowMapping({
    required this.tableNumber,
    required this.rowInTable,
    required this.globalRow,
  });

  String get shortLabel => '$tableNumber. Masa, $rowInTable. Sıra';

  String formatWithPanel(int panelNumber) =>
      '$tableNumber. Masa, $rowInTable. Sıra, $panelNumber. Panel';
}

/// Global sıra indeksini (1 tabanlı) "1 masa kaç sıralı?" kuralına göre
/// Masa No ve Masa İçi Sıra No değerlerine dönüştürür.
TableRowMapping resolveTableAndRow(int globalRow, int rowsPerTable) {
  final safeRowsPerTable = rowsPerTable < 1 ? 1 : (rowsPerTable > 4 ? 4 : rowsPerTable);
  final safeGlobalRow = globalRow < 1 ? 1 : globalRow;
  final zeroBased = safeGlobalRow - 1;
  return TableRowMapping(
    tableNumber: (zeroBased ~/ safeRowsPerTable) + 1,
    rowInTable: (zeroBased % safeRowsPerTable) + 1,
    globalRow: safeGlobalRow,
  );
}

enum ScanDirection {
  leftToRight,
  rightToLeft,
}

extension ScanDirectionX on ScanDirection {
  String get code => this == ScanDirection.leftToRight ? 'ltr' : 'rtl';

  String get label =>
      this == ScanDirection.leftToRight ? 'Soldan Sağa →' : '← Sağdan Sola';

  String get shortLabel => this == ScanDirection.leftToRight ? 'L → R' : 'R → L';

  static ScanDirection fromCode(String? code) {
    if (code == 'rtl' || code == 'rightToLeft') {
      return ScanDirection.rightToLeft;
    }
    return ScanDirection.leftToRight;
  }
}

enum NumberingMode {
  /// Her sıra kendi içinde 1, 2, 3, ... olarak sayılır
  perRow,

  /// Sıra bittiğinde sonraki sıra kaldığı sayıdan devam eder (ör. 21, 22, ...)
  cumulative,
}

extension NumberingModeX on NumberingMode {
  String get code => this == NumberingMode.cumulative ? 'cumulative' : 'perRow';

  String get label => this == NumberingMode.cumulative
      ? 'Kümülatif (1…20, 21…45)'
      : 'Sıra İçi (1…20, 1…25)';

  static NumberingMode fromCode(String? code) {
    if (code == 'cumulative') return NumberingMode.cumulative;
    return NumberingMode.perRow;
  }
}

class GesRow {
  final int globalRow;
  final int panelCount;
  final String? label;

  /// DXF'ten okunan masa numarası ve konumu (panel eni / boyu biriminde).
  final int? table;
  final double? x;
  final double? top;
  final double? bottom;

  const GesRow({
    required this.globalRow,
    required this.panelCount,
    this.label,
    this.table,
    this.x,
    this.top,
    this.bottom,
  });

  bool get hasPosition =>
      table != null && x != null && top != null && bottom != null;

  Map<String, dynamic> toJson() => {
        'globalRow': globalRow,
        'panelCount': panelCount,
        if (label != null) 'label': label,
        if (table != null) 'table': table,
        if (x != null) 'x': x,
        if (top != null) 'top': top,
        if (bottom != null) 'bottom': bottom,
      };

  factory GesRow.fromJson(Map<String, dynamic> json, int fallbackIndex) {
    final rowNum = _parseInt(json['globalRow'] ?? json['row'] ?? json['sira']) ??
        fallbackIndex;
    final count = _parseInt(
          json['panelCount'] ?? json['panels'] ?? json['panelSayisi'] ?? json['count'],
        ) ??
        20;
    return GesRow(
      globalRow: rowNum,
      panelCount: count < 1 ? 1 : count,
      label: json['label']?.toString(),
      table: _parseInt(json['table']),
      x: (json['x'] as num?)?.toDouble(),
      top: (json['top'] as num?)?.toDouble(),
      bottom: (json['bottom'] as num?)?.toDouble(),
    );
  }
}

class GesProject {
  final String id;
  final String projectName;
  final String siteCode;
  final int rowsPerTable;
  final NumberingMode numberingMode;
  final List<GesRow> rows;
  final String? description;
  final DateTime loadedAt;

  const GesProject({
    required this.id,
    required this.projectName,
    required this.siteCode,
    required this.rowsPerTable,
    required this.numberingMode,
    required this.rows,
    this.description,
    required this.loadedAt,
  });

  int get totalPanels => rows.fold<int>(0, (sum, r) => sum + r.panelCount);

  int get totalTables =>
      rows.isEmpty ? 0 : ((rows.length - 1) ~/ (rowsPerTable < 1 ? 1 : rowsPerTable)) + 1;

  GesRow? rowByNumber(int globalRow) {
    for (final row in rows) {
      if (row.globalRow == globalRow) return row;
    }
    return null;
  }

  /// Verilen sıra ve sıra içi panel indeksini (1..panelCount) küresel panel numarasına çevirir.
  int cumulativePanelNumber(int globalRow, int panelIndexInRow) {
    var offset = 0;
    for (final r in rows) {
      if (r.globalRow == globalRow) break;
      offset += r.panelCount;
    }
    return offset + panelIndexInRow;
  }

  /// Seçili numaralandırma moduna göre görüntülenecek panel numarasını döner.
  int displayPanelNumber(int globalRow, int panelIndexInRow, NumberingMode mode) {
    if (mode == NumberingMode.cumulative) {
      return cumulativePanelNumber(globalRow, panelIndexInRow);
    }
    return panelIndexInRow;
  }

  /// Verilen sıranın başlangıç ve bitiş indeksleri (direction'a göre).
  /// `visualColumn`: 0 = sol uç, panelCount - 1 = sağ uç
  int visualColumnToLogicalPanel(
    int globalRow,
    int visualColumn,
    ScanDirection direction,
  ) {
    final row = rowByNumber(globalRow);
    if (row == null) return visualColumn + 1;
    if (direction == ScanDirection.rightToLeft) {
      return row.panelCount - visualColumn;
    }
    return visualColumn + 1;
  }

  int logicalPanelToVisualColumn(
    int globalRow,
    int logicalPanel,
    ScanDirection direction,
  ) {
    final row = rowByNumber(globalRow);
    if (row == null) return logicalPanel - 1;
    if (direction == ScanDirection.rightToLeft) {
      return row.panelCount - logicalPanel;
    }
    return logicalPanel - 1;
  }

  GesProject copyWith({
    String? id,
    String? projectName,
    String? siteCode,
    int? rowsPerTable,
    NumberingMode? numberingMode,
    List<GesRow>? rows,
    String? description,
    DateTime? loadedAt,
  }) {
    return GesProject(
      id: id ?? this.id,
      projectName: projectName ?? this.projectName,
      siteCode: siteCode ?? this.siteCode,
      rowsPerTable: rowsPerTable ?? this.rowsPerTable,
      numberingMode: numberingMode ?? this.numberingMode,
      rows: rows ?? this.rows,
      description: description ?? this.description,
      loadedAt: loadedAt ?? this.loadedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'projectName': projectName,
        'siteCode': siteCode,
        'rowsPerTable': rowsPerTable,
        'numberingMode': numberingMode.code,
        if (description != null) 'description': description,
        'loadedAt': loadedAt.toIso8601String(),
        'rows': rows.map((r) => r.toJson()).toList(),
      };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory GesProject.fromJson(Map<String, dynamic> json) {
    final rawRows = json['rows'] as List<dynamic>? ?? const [];
    final rows = <GesRow>[];
    for (var i = 0; i < rawRows.length; i++) {
      final item = rawRows[i];
      if (item is Map<String, dynamic>) {
        rows.add(GesRow.fromJson(item, i + 1));
      } else if (item is Map) {
        rows.add(GesRow.fromJson(Map<String, dynamic>.from(item), i + 1));
      } else if (item is num) {
        rows.add(GesRow(globalRow: i + 1, panelCount: item.toInt()));
      }
    }
    rows.sort((a, b) => a.globalRow.compareTo(b.globalRow));

    final rpt = _parseInt(json['rowsPerTable'] ?? json['masaSirasi']) ?? 2;
    return GesProject(
      id: json['id']?.toString() ??
          'proj_${DateTime.now().millisecondsSinceEpoch}',
      projectName:
          json['projectName']?.toString() ?? json['name']?.toString() ?? 'GES Sahası',
      siteCode: json['siteCode']?.toString() ?? 'CIM-GES',
      rowsPerTable: rpt.clamp(1, 4),
      numberingMode: NumberingModeX.fromCode(json['numberingMode']?.toString()),
      rows: rows,
      description: json['description']?.toString(),
      loadedAt: json['loadedAt'] != null
          ? (DateTime.tryParse(json['loadedAt'].toString()) ?? DateTime.now())
          : DateTime.now(),
    );
  }

  /// Henüz saha / AutoCAD dosyası yüklenmeden önceki boş başlangıç durumu.
  factory GesProject.empty({int rowsPerTable = 2}) => GesProject(
        id: 'empty_project',
        projectName: 'Saha Dosyası Yüklenmedi',
        siteCode: '---',
        rowsPerTable: rowsPerTable.clamp(1, 4),
        numberingMode: NumberingMode.perRow,
        description: null,
        loadedAt: DateTime.now(),
        rows: const [],
      );

  /// Teknik şartname Şekil 2 & 3'teki gibi varsayılan başlangıç projesi.
  factory GesProject.defaultEmptySample() => GesProject(
        id: 'default_cim_ges_01',
        projectName: 'Örnek GES Sahası (4 Masa × 2 Sıra)',
        siteCode: 'CIM-GES-01',
        rowsPerTable: 2,
        numberingMode: NumberingMode.perRow,
        description:
            'Başlangıç şablonu. Gerçek saha için "Dosya Yükle" ile .json/.csv dosyanızı seçin.',
        loadedAt: DateTime.now(),
        rows: const [
          GesRow(globalRow: 1, panelCount: 20, label: '1. Masa Üst Sıra'),
          GesRow(globalRow: 2, panelCount: 20, label: '1. Masa Alt Sıra'),
          GesRow(globalRow: 3, panelCount: 25, label: '2. Masa Üst Sıra'),
          GesRow(globalRow: 4, panelCount: 25, label: '2. Masa Alt Sıra'),
          GesRow(globalRow: 5, panelCount: 20, label: '3. Masa Üst Sıra'),
          GesRow(globalRow: 6, panelCount: 20, label: '3. Masa Alt Sıra'),
          GesRow(globalRow: 7, panelCount: 20, label: '4. Masa Üst Sıra'),
          GesRow(globalRow: 8, panelCount: 20, label: '4. Masa Alt Sıra'),
        ],
      );
}

int? _parseInt(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim());
}
