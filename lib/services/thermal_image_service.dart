import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/ges_project.dart';
import '../models/scan_record.dart';

class ThermalSaveResult {
  final String filePath;
  final HotspotZone hotspotZone;
  final double maxTempC;
  final double minTempC;

  const ThermalSaveResult({
    required this.filePath,
    required this.hotspotZone,
    required this.maxTempC,
    required this.minTempC,
  });
}

/// Termal matris görselleştirme ve yerel diske anlık küçük PNG kaydetme servisi.
///
/// RAM Şişmesini Önleme (Teknik Şartname Bölüm 7):
/// Arıza tespit edildiği anda termal matris küçük boyutlu bir `.png` görseli
/// olarak diske yazılır ve bellekten hemen serbest bırakılır.
/// Ayrıca robotun soldan-sağa veya sağdan-sola dönüşleri görselin
/// üst-alt yönünü (Üst / Orta / Alt) kesinlikle bozmaz.
class ThermalImageService {
  Future<Directory> getThermalDirectory() async {
    final docDir = await getApplicationDocumentsDirectory();
    final thermalDir = Directory(p.join(docDir.path, 'cim_enerji_thermal'));
    if (!await thermalDir.exists()) {
      await thermalDir.create(recursive: true);
    }
    return thermalDir;
  }

  /// ESP32'den gelen ham PNG byte'larını diske küçük boyutta kaydeder.
  Future<String> savePngBytes({
    required Uint8List bytes,
    required String sessionId,
    required int globalRow,
    required int panelIndexInRow,
  }) async {
    final dir = await getThermalDirectory();
    final safeSession = sessionId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final fileName = 'termal_${safeSession}_r${globalRow}_p$panelIndexInRow.png';
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Termal sıcaklık matrisini (ör. 24x32 MLX90640 veya 8x8 AMG8833)
  /// yön korumalı Ironbow renk skalasıyla küçük PNG'ye çevirip diske yazar.
  Future<ThermalSaveResult> renderAndSaveMatrix({
    required List<List<double>> matrix,
    required String sessionId,
    required int globalRow,
    required int panelIndexInRow,
    required ScanDirection direction,
    bool flipHorizontalWhenRtl = true,
    int outWidth = 240,
    int outHeight = 180,
  }) async {
    final normalized = normalizeMatrixOrientation(
      matrix,
      direction: direction,
      flipHorizontalWhenRtl: flipHorizontalWhenRtl,
    );

    final stats = analyzeHotspot(normalized);
    final srcH = normalized.length;
    final srcW = srcH > 0 ? normalized.first.length : 0;
    final canvas = img.Image(width: outWidth, height: outHeight);

    if (srcH > 0 && srcW > 0) {
      final span = (stats.maxTempC - stats.minTempC).abs();
      final denom = span < 0.5 ? 1.0 : span;

      // Bilinear enterpolasyon ile yumuşak ve küçük boyutlu ısı haritası
      for (var y = 0; y < outHeight; y++) {
        final gy = srcH == 1 ? 0.0 : (y / (outHeight - 1)) * (srcH - 1);
        final y0 = gy.floor();
        final y1 = (y0 + 1).clamp(0, srcH - 1);
        final ty = gy - y0;

        for (var x = 0; x < outWidth; x++) {
          final gx = srcW == 1 ? 0.0 : (x / (outWidth - 1)) * (srcW - 1);
          final x0 = gx.floor();
          final x1 = (x0 + 1).clamp(0, srcW - 1);
          final tx = gx - x0;

          final v00 = normalized[y0][x0];
          final v10 = normalized[y0][x1];
          final v01 = normalized[y1][x0];
          final v11 = normalized[y1][x1];

          final top = v00 + (v10 - v00) * tx;
          final bot = v01 + (v11 - v01) * tx;
          final temp = top + (bot - top) * ty;
          final norm = ((temp - stats.minTempC) / denom).clamp(0.0, 1.0);
          final rgb = _ironbowColor(norm);
          canvas.setPixelRgba(x, y, rgb[0], rgb[1], rgb[2], 255);
        }
      }

      // Üst / Orta / Alt bölge çizgileri (teknisyenin sahada kolay okuması için)
      final upperLine = outHeight ~/ 3;
      final lowerLine = (outHeight * 2) ~/ 3;
      for (var x = 0; x < outWidth; x += 6) {
        for (var dx = 0; dx < 3 && x + dx < outWidth; dx++) {
          canvas.setPixelRgba(x + dx, upperLine, 255, 255, 255, 140);
          canvas.setPixelRgba(x + dx, lowerLine, 255, 255, 255, 140);
        }
      }

      // En sıcak piksele ince artı işareti
      final hx = srcW == 1
          ? outWidth ~/ 2
          : ((stats.hotCol / (srcW - 1)) * (outWidth - 1)).round();
      final hy = srcH == 1
          ? outHeight ~/ 2
          : ((stats.hotRow / (srcH - 1)) * (outHeight - 1)).round();
      for (var d = -8; d <= 8; d++) {
        final px = (hx + d).clamp(0, outWidth - 1);
        final py = (hy + d).clamp(0, outHeight - 1);
        canvas.setPixelRgba(px, hy.clamp(0, outHeight - 1), 255, 255, 255, 255);
        canvas.setPixelRgba(hx.clamp(0, outWidth - 1), py, 255, 255, 255, 255);
      }
    }

    final pngBytes = Uint8List.fromList(img.encodePng(canvas, level: 6));
    final path = await savePngBytes(
      bytes: pngBytes,
      sessionId: sessionId,
      globalRow: globalRow,
      panelIndexInRow: panelIndexInRow,
    );

    return ThermalSaveResult(
      filePath: path,
      hotspotZone: stats.zone,
      maxTempC: stats.maxTempC,
      minTempC: stats.minTempC,
    );
  }

  /// Dikey yönü (Üst / Orta / Alt) koruyarak yalnızca yatay dönüş düzeltmesi uygular.
  static List<List<double>> normalizeMatrixOrientation(
    List<List<double>> matrix, {
    required ScanDirection direction,
    bool flipHorizontalWhenRtl = true,
  }) {
    if (direction == ScanDirection.rightToLeft && flipHorizontalWhenRtl) {
      return matrix.map((row) => row.reversed.toList()).toList();
    }
    return matrix.map((row) => List<double>.from(row)).toList();
  }

  static HotspotStats analyzeHotspot(List<List<double>> matrix) {
    if (matrix.isEmpty || matrix.first.isEmpty) {
      return const HotspotStats(
        zone: HotspotZone.unknown,
        maxTempC: 0,
        minTempC: 0,
        hotRow: 0,
        hotCol: 0,
      );
    }

    var minT = double.infinity;
    var maxT = double.negativeInfinity;
    var hotR = 0;
    var hotC = 0;

    for (var r = 0; r < matrix.length; r++) {
      final row = matrix[r];
      for (var c = 0; c < row.length; c++) {
        final v = row[c];
        if (v < minT) minT = v;
        if (v > maxT) {
          maxT = v;
          hotR = r;
          hotC = c;
        }
      }
    }

    final ratio = matrix.length <= 1 ? 0.5 : hotR / (matrix.length - 1);
    final zone = ratio < 0.34
        ? HotspotZone.upper
        : (ratio <= 0.66 ? HotspotZone.middle : HotspotZone.lower);

    return HotspotStats(
      zone: zone,
      maxTempC: maxT,
      minTempC: minT,
      hotRow: hotR,
      hotCol: hotC,
    );
  }

  /// Ironbow termal renk paleti (koyu lacivert -> mor -> kırmızı -> turuncu -> sarı -> beyaz).
  static List<int> _ironbowColor(double t) {
    const stops = <List<double>>[
      [0.0, 15, 10, 58],
      [0.25, 92, 18, 120],
      [0.50, 188, 36, 62],
      [0.75, 245, 130, 16],
      [0.92, 255, 224, 66],
      [1.0, 255, 252, 232],
    ];
    for (var i = 0; i < stops.length - 1; i++) {
      final a = stops[i];
      final b = stops[i + 1];
      if (t >= a[0] && t <= b[0]) {
        final f = (t - a[0]) / (b[0] - a[0]);
        return [
          (a[1] + (b[1] - a[1]) * f).round().clamp(0, 255),
          (a[2] + (b[2] - a[2]) * f).round().clamp(0, 255),
          (a[3] + (b[3] - a[3]) * f).round().clamp(0, 255),
        ];
      }
    }
    return [255, 252, 232];
  }

  /// Test ve önizleme amaçlı sentetik termal matris (gerçek PDF raporuna girmez).
  static List<List<double>> buildPreviewMatrix({
    required double hotspotTempC,
    required double ambientTempC,
    required HotspotZone zone,
    int rows = 12,
    int cols = 16,
  }) {
    final centerR = zone == HotspotZone.upper
        ? 2.0
        : (zone == HotspotZone.lower ? rows - 3.0 : rows / 2.0);
    final centerC = cols / 2.0;

    return List.generate(rows, (r) {
      return List.generate(cols, (c) {
        final dr = r - centerR;
        final dc = c - centerC;
        final distSq = dr * dr + dc * dc;
        final heat = (hotspotTempC - ambientTempC) *
            (1.0 / (1.0 + distSq * 0.28));
        final edge = ((r + c) % 3) * 0.35;
        return ambientTempC + heat + edge;
      });
    });
  }

  Future<void> clearSessionThermalFiles(String sessionId) async {
    final dir = await getThermalDirectory();
    final safeSession = sessionId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final prefix = 'termal_${safeSession}_';
    await for (final entity in dir.list()) {
      if (entity is File && p.basename(entity.path).startsWith(prefix)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }
}

class HotspotStats {
  final HotspotZone zone;
  final double maxTempC;
  final double minTempC;
  final int hotRow;
  final int hotCol;

  const HotspotStats({
    required this.zone,
    required this.maxTempC,
    required this.minTempC,
    required this.hotRow,
    required this.hotCol,
  });
}
