import 'dart:convert';
import 'dart:typed_data';

import 'package:cim_enerji_termal/models/esp32_status.dart';
import 'package:cim_enerji_termal/models/ges_project.dart';
import 'package:cim_enerji_termal/models/scan_record.dart';
import 'package:cim_enerji_termal/services/cad_parser_service.dart';
import 'package:cim_enerji_termal/services/project_parser_service.dart';
import 'package:cim_enerji_termal/services/thermal_image_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Masa ve sıra eşleştirme (Bölüm 4)', () {
    test('2 sıralı masada 3. sıra -> 2. Masa, 1. Sıra olur', () {
      final r1 = resolveTableAndRow(1, 2);
      final r2 = resolveTableAndRow(2, 2);
      final r3 = resolveTableAndRow(3, 2);
      final r4 = resolveTableAndRow(4, 2);

      expect(r1.formatWithPanel(4), '1. Masa, 1. Sıra, 4. Panel');
      expect(r2.formatWithPanel(7), '1. Masa, 2. Sıra, 7. Panel');
      expect(r3.formatWithPanel(1), '2. Masa, 1. Sıra, 1. Panel');
      expect(r4.formatWithPanel(12), '2. Masa, 2. Sıra, 12. Panel');
    });

    test('4 sıralı masada 5. sıra -> 2. Masa, 1. Sıra olur', () {
      final r4 = resolveTableAndRow(4, 4);
      final r5 = resolveTableAndRow(5, 4);
      expect(r4.shortLabel, '1. Masa, 4. Sıra');
      expect(r5.shortLabel, '2. Masa, 1. Sıra');
    });
  });

  group('Sıra içi ve kümülatif panel numaralandırma', () {
    test('1. sıra 20 panel ise 2. sıranın 1. paneli kümülatifte 21 olur', () {
      final proj = GesProject.defaultEmptySample();
      expect(proj.displayPanelNumber(1, 20, NumberingMode.perRow), 20);
      expect(proj.displayPanelNumber(2, 1, NumberingMode.perRow), 1);
      expect(proj.displayPanelNumber(2, 1, NumberingMode.cumulative), 21);
      expect(proj.displayPanelNumber(3, 5, NumberingMode.cumulative), 45);
    });
  });

  group('Lazer mesafe sensör kuralları (Bölüm 5)', () {
    test('1. Sensör 1-2 cm arası panel boşluğu sayar', () {
      expect(LaserSensorRules.isCountGapDetected(0.8), isFalse);
      expect(LaserSensorRules.isCountGapDetected(1.0), isTrue);
      expect(LaserSensorRules.isCountGapDetected(1.5), isTrue);
      expect(LaserSensorRules.isCountGapDetected(2.0), isTrue);
      expect(LaserSensorRules.isCountGapDetected(2.3), isFalse);
    });

    test('2. Sensör >= 2.5 cm düşme tehlikesi algılar', () {
      expect(LaserSensorRules.isDropHazardDetected(2.4), isFalse);
      expect(LaserSensorRules.isDropHazardDetected(2.5), isTrue);
      expect(LaserSensorRules.isDropHazardDetected(5.0), isTrue);
    });
  });

  group('Termal görsel yön koruması (Bölüm 7)', () {
    test('Sağdan-sola yatay çevirmede Üst/Orta/Alt dikey sırası korunur', () {
      final matrix = [
        [80.0, 30.0, 30.0], // Üst
        [30.0, 35.0, 30.0], // Orta
        [30.0, 30.0, 30.0], // Alt
      ];
      final normalized = ThermalImageService.normalizeMatrixOrientation(
        matrix,
        direction: ScanDirection.rightToLeft,
        flipHorizontalWhenRtl: true,
      );
      expect(normalized[0], [30.0, 30.0, 80.0]);
      final stats = ThermalImageService.analyzeHotspot(normalized);
      expect(stats.zone, HotspotZone.upper);
      expect(stats.maxTempC, 80.0);
    });
  });

  group('Proje dosyası ayrıştırıcı (.json / .csv)', () {
    test('CSV formatı doğru ayrıştırılır', () {
      const csv = '''
# Örnek GES CSV
1,20,1. Masa Üst
2,25,1. Masa Alt
3,20,2. Masa Üst
''';
      final proj = ProjectParserService.parseFromContent(
        content: csv,
        fileName: 'saha.csv',
        fallbackRowsPerTable: 2,
      );
      expect(proj.rows.length, 3);
      expect(proj.totalPanels, 65);
      expect(proj.totalTables, 2);
    });

    test('JSON formatı doğru ayrıştırılır', () {
      const jsonStr = '''
{
  "projectName": "Test GES",
  "rowsPerTable": 3,
  "rows": [
    {"globalRow": 1, "panelCount": 10},
    {"globalRow": 2, "panelCount": 12},
    {"globalRow": 3, "panelCount": 10}
  ]
}
''';
      final proj = ProjectParserService.parseFromContent(
        content: jsonStr,
        fileName: 'test.json',
      );
      expect(proj.projectName, 'Test GES');
      expect(proj.rowsPerTable, 3);
      expect(proj.totalPanels, 32);
      expect(proj.totalTables, 1);
    });
  });

  group('Boş başlangıç ve AutoCAD / çizim ayrıştırıcı', () {
    test('GesProject.empty() dosya yüklenmeden sıfır panel içerir', () {
      final empty = GesProject.empty();
      expect(empty.rows, isEmpty);
      expect(empty.totalPanels, 0);
      expect(empty.totalTables, 0);
    });

    test('AutoCAD DXF LWPOLYLINE katmanlarını ve satırları doğru ayırır', () {
      final dxf = _buildSampleDxf();
      final preview = CadParserService.parseBytes(
        bytes: Uint8List.fromList(utf8.encode(dxf)),
        fileName: 'saha_plani.dxf',
      );
      expect(preview.formatLabel, 'AutoCAD DXF');
      expect(preview.defaultSelectedLayers, contains('GES_PANEL'));
      final project = preview.buildProject(
        selectedLayers: preview.defaultSelectedLayers,
        rowsPerTable: 2,
      );
      expect(project.rows.length, 2);
      expect(project.rows[0].panelCount, 3);
      expect(project.rows[1].panelCount, 2);
      expect(project.totalPanels, 5);
      expect(project.totalTables, 1);
    });

    test('AutoCAD DXF BLOCK + INSERT (MINSERT grid) genişletilir', () {
      final dxf = '''
0
SECTION
2
BLOCKS
0
BLOCK
2
MODUL
10
0.0
20
0.0
0
LWPOLYLINE
8
0
90
4
70
1
10
0.0
20
0.0
10
1.0
20
0.0
10
1.0
20
2.0
10
0.0
20
2.0
0
ENDBLK
0
ENDSEC
0
SECTION
2
ENTITIES
0
INSERT
8
PANEL_BLOK
2
MODUL
10
0.0
20
0.0
41
1.0
42
1.0
50
0.0
70
4
71
2
44
1.2
45
2.5
0
ENDSEC
0
EOF
''';
      final preview = CadParserService.parseBytes(
        bytes: Uint8List.fromList(utf8.encode(dxf)),
        fileName: 'minsert.dxf',
      );
      final project = preview.buildProject(
        selectedLayers: preview.defaultSelectedLayers,
        rowsPerTable: 2,
      );
      expect(project.rows.length, 2);
      expect(project.totalPanels, 8);
    });

    test('SVG çizim <rect> elemanları sıralara ayrılır', () {
      const svg = '''
<svg xmlns="http://www.w3.org/2000/svg" width="500" height="300">
  <g id="PANEL">
    <rect x="10" y="10" width="20" height="40"/>
    <rect x="35" y="10" width="20" height="40"/>
    <rect x="60" y="10" width="20" height="40"/>
    <rect x="10" y="70" width="20" height="40"/>
    <rect x="35" y="70" width="20" height="40"/>
  </g>
</svg>
''';
      final preview = CadParserService.parseBytes(
        bytes: Uint8List.fromList(utf8.encode(svg)),
        fileName: 'turkcizim.svg',
      );
      expect(preview.formatLabel, 'SVG Çizim');
      final project = preview.buildProject(
        selectedLayers: preview.defaultSelectedLayers,
        rowsPerTable: 2,
      );
      expect(project.rows.length, 2);
      expect(project.rows[0].panelCount, 3);
      expect(project.rows[1].panelCount, 2);
    });

    test('İkili DWG dosyası sürümü algılanıp dönüşüm rehberi fırlatılır', () {
      final dwgBytes = Uint8List.fromList(utf8.encode('AC1032\x00\x00\x00\x00'));
      expect(
        () => CadParserService.parseBytes(
          bytes: dwgBytes,
          fileName: 'ges.dwg',
        ),
        throwsA(isA<CadConversionRequiredException>()),
      );
    });
  });
}

String _buildSampleDxf() {
  String rect(String layer, double x, double y, double w, double h) => '''
0
LWPOLYLINE
8
$layer
90
4
70
1
10
$x
20
$y
10
${x + w}
20
$y
10
${x + w}
20
${y + h}
10
$x
20
${y + h}
''';

  final buf = StringBuffer()
    ..writeln('0\nSECTION\n2\nENTITIES')
    // Üst sıra: 3 panel (y=10)
    ..write(rect('GES_PANEL', 0, 10, 1.0, 2.0))
    ..write(rect('GES_PANEL', 1.1, 10, 1.0, 2.0))
    ..write(rect('GES_PANEL', 2.2, 10, 1.0, 2.0))
    // Alt sıra: 2 panel (y=6)
    ..write(rect('GES_PANEL', 0, 6, 1.0, 2.0))
    ..write(rect('GES_PANEL', 1.1, 6, 1.0, 2.0))
    // Çevre sınırı (farklı katmanda, otomatik seçilmemeli)
    ..write(rect('ARAZI_SINIRI', -10, -10, 50, 50))
    ..writeln('0\nENDSEC\n0\nEOF');
  return buf.toString();
}
