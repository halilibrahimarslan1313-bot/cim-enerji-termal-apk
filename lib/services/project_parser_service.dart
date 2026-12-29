import 'dart:convert';

import '../models/ges_project.dart';

/// Telefon, tablet veya bilgisayardan yüklenen GES sahası proje dosyalarını
/// (.json, .csv, .txt) ayrıştırır.
class ProjectParserService {
  static GesProject parseFromContent({
    required String content,
    required String fileName,
    int fallbackRowsPerTable = 2,
  }) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Seçilen saha dosyası boş.');
    }

    final lowerName = fileName.toLowerCase();
    if (lowerName.endsWith('.json') ||
        trimmed.startsWith('{') ||
        trimmed.startsWith('[')) {
      return _parseJson(trimmed, fileName, fallbackRowsPerTable);
    }
    return _parseCsvOrTxt(trimmed, fileName, fallbackRowsPerTable);
  }

  static GesProject _parseJson(
    String content,
    String fileName,
    int fallbackRowsPerTable,
  ) {
    final decoded = jsonDecode(content);
    if (decoded is Map<String, dynamic>) {
      if (decoded['rows'] is List) {
        return GesProject.fromJson(decoded);
      }
      // Alternatif saha JSON şeması: {"tables": [{"rows": [20, 20]}]}
      if (decoded['tables'] is List) {
        final rows = <GesRow>[];
        var globalIdx = 1;
        var detectedRpt = fallbackRowsPerTable;
        for (final tbl in decoded['tables'] as List) {
          if (tbl is Map && tbl['rows'] is List) {
            final tblRows = tbl['rows'] as List;
            detectedRpt = tblRows.length.clamp(1, 4);
            for (var r = 0; r < tblRows.length; r++) {
              final entry = tblRows[r];
              final panelCount = entry is num
                  ? entry.toInt()
                  : (entry is Map
                      ? (int.tryParse(
                              '${entry['panelCount'] ?? entry['panels'] ?? 20}') ??
                          20)
                      : 20);
              rows.add(GesRow(
                globalRow: globalIdx++,
                panelCount: panelCount.clamp(1, 500),
              ));
            }
          }
        }
        if (rows.isEmpty) {
          throw const FormatException('JSON dosyasındaki "tables" boş.');
        }
        return GesProject(
          id: 'proj_${DateTime.now().millisecondsSinceEpoch}',
          projectName: decoded['projectName']?.toString() ??
              _stripExtension(fileName),
          siteCode: decoded['siteCode']?.toString() ?? 'GES',
          rowsPerTable: (int.tryParse('${decoded['rowsPerTable'] ?? ''}') ??
                  detectedRpt)
              .clamp(1, 4),
          numberingMode:
              NumberingModeX.fromCode(decoded['numberingMode']?.toString()),
          rows: rows,
          loadedAt: DateTime.now(),
        );
      }
      throw const FormatException(
        'JSON dosyasında "rows" veya "tables" alanı bulunamadı.',
      );
    }

    if (decoded is List) {
      // Sadece sayı dizisi desteği: [20, 20, 25, 25]
      final rows = <GesRow>[];
      for (var i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is num) {
          rows.add(GesRow(globalRow: i + 1, panelCount: item.toInt().clamp(1, 500)));
        } else if (item is Map) {
          rows.add(GesRow.fromJson(Map<String, dynamic>.from(item), i + 1));
        }
      }
      if (rows.isEmpty) {
        throw const FormatException('JSON sıra listesi boş.');
      }
      return GesProject(
        id: 'proj_${DateTime.now().millisecondsSinceEpoch}',
        projectName: _stripExtension(fileName),
        siteCode: 'GES',
        rowsPerTable: fallbackRowsPerTable.clamp(1, 4),
        numberingMode: NumberingMode.perRow,
        rows: rows,
        loadedAt: DateTime.now(),
      );
    }

    throw const FormatException('Geçersiz JSON formatı.');
  }

  /// Desteklenen CSV / TXT biçimleri:
  ///   - Her satırda tek sayı: `20` (1. sıra 20 panel)
  ///   - `sira,panelSayisi` veya `sira;panelSayisi;etiket`
  static GesProject _parseCsvOrTxt(
    String content,
    String fileName,
    int fallbackRowsPerTable,
  ) {
    final lines = const LineSplitter().convert(content);
    final rows = <GesRow>[];
    var autoIndex = 1;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      final parts = line.split(RegExp(r'[,;\t]+')).map((e) => e.trim()).toList();
      if (parts.length == 1) {
        final count = int.tryParse(parts[0]);
        if (count != null && count > 0) {
          rows.add(GesRow(globalRow: autoIndex++, panelCount: count.clamp(1, 500)));
        }
      } else {
        final firstNum = int.tryParse(parts[0]);
        final secondNum = int.tryParse(parts[1]);
        if (firstNum != null && secondNum != null && secondNum > 0) {
          rows.add(
            GesRow(
              globalRow: firstNum,
              panelCount: secondNum.clamp(1, 500),
              label: parts.length > 2 && parts[2].isNotEmpty ? parts[2] : null,
            ),
          );
          autoIndex = firstNum + 1;
        }
        // Başlık satırı gibi sayısal olmayan satırlar otomatik atlanır.
      }
    }

    if (rows.isEmpty) {
      throw const FormatException(
        'Dosyada geçerli sıra/panel bilgisi bulunamadı.\n'
        'Örnek CSV:\n1,20,1. Masa Üst Sıra\n2,20,1. Masa Alt Sıra',
      );
    }

    rows.sort((a, b) => a.globalRow.compareTo(b.globalRow));
    return GesProject(
      id: 'proj_${DateTime.now().millisecondsSinceEpoch}',
      projectName: _stripExtension(fileName),
      siteCode: 'GES',
      rowsPerTable: fallbackRowsPerTable.clamp(1, 4),
      numberingMode: NumberingMode.perRow,
      rows: rows,
      loadedAt: DateTime.now(),
    );
  }

  static String _stripExtension(String name) {
    final idx = name.lastIndexOf('.');
    return idx > 0 ? name.substring(0, idx) : name;
  }

  /// Büyük saha (ör. 6325 panel) performans testi veya şablon üretimi için yardımcı.
  static GesProject createLargeDemoLayout({
    required int totalRows,
    required int panelsPerRow,
    required int rowsPerTable,
    String name = 'Özel GES Sahası',
  }) {
    final rows = List<GesRow>.generate(
      totalRows,
      (i) => GesRow(globalRow: i + 1, panelCount: panelsPerRow),
    );
    return GesProject(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      projectName: name,
      siteCode: 'CIM-GES',
      rowsPerTable: rowsPerTable.clamp(1, 4),
      numberingMode: NumberingMode.perRow,
      rows: rows,
      loadedAt: DateTime.now(),
    );
  }
}
