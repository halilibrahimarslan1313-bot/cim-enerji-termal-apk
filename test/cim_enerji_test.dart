import 'package:cim_enerji_termal/models/esp32_status.dart';
import 'package:cim_enerji_termal/models/ges_project.dart';
import 'package:cim_enerji_termal/models/scan_record.dart';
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
}
