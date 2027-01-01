import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../models/ges_project.dart';

/// İkili CAD dosyaları (.dwg, .ncz, .dgn vb.) için dönüşüm rehberi hatası.
class CadConversionRequiredException implements Exception {
  final String title;
  final String message;

  const CadConversionRequiredException({
    required this.title,
    required this.message,
  });

  @override
  String toString() => message;
}

/// Çizim dosyasından çıkarılan tek bir dikdörtgen / panel adayı.
class CadShapeCandidate {
  final double cx;
  final double cy;
  final double width;
  final double height;
  final double angleDeg;
  final String layer;
  final String sourceKind;

  const CadShapeCandidate({
    required this.cx,
    required this.cy,
    required this.width,
    required this.height,
    required this.angleDeg,
    required this.layer,
    required this.sourceKind,
  });

  double get area => width * height;

  double get longSide => math.max(width, height);

  double get shortSide => math.min(width, height);
}

class CadLayerSummary {
  final String name;
  final int candidateCount;
  final bool recommended;

  const CadLayerSummary({
    required this.name,
    required this.candidateCount,
    required this.recommended,
  });
}

/// Kullanıcıya katman seçimi ve masa/sıra onayı sunmak için ayrıştırma önizlemesi.
class CadParsePreview {
  final String fileName;
  final String formatLabel;
  final bool yAxisPointsDown;
  final List<CadShapeCandidate> allCandidates;
  final List<CadLayerSummary> layers;
  final Set<String> defaultSelectedLayers;

  const CadParsePreview({
    required this.fileName,
    required this.formatLabel,
    required this.yAxisPointsDown,
    required this.allCandidates,
    required this.layers,
    required this.defaultSelectedLayers,
  });

  /// Seçili katmanlardan ve masa/sıra ayarından gerçek [GesProject] üretir.
  GesProject buildProject({
    required Set<String> selectedLayers,
    required int rowsPerTable,
    bool splitSideBySideTables = true,
    bool filterOutlierSizes = true,
  }) {
    final chosen = allCandidates
        .where((c) => selectedLayers.contains(c.layer))
        .toList();
    if (chosen.isEmpty) {
      throw const FormatException('Seçili katmanlarda panel bulunamadı.');
    }

    final filtered = filterOutlierSizes
        ? CadParserService.filterConsistentPanels(chosen)
        : chosen;
    final effective = filtered.isEmpty ? chosen : filtered;

    final rows = CadParserService.clusterCandidatesIntoRows(
      effective,
      yAxisPointsDown: yAxisPointsDown,
      splitSideBySideTables: splitSideBySideTables,
    );

    if (rows.isEmpty) {
      throw const FormatException(
        'Çizim dosyasından geçerli panel sırası oluşturulamadı.',
      );
    }

    final cleanName = CadParserService.stripExtension(fileName);
    return GesProject(
      id: 'cad_${DateTime.now().millisecondsSinceEpoch}',
      projectName: cleanName,
      siteCode: _buildSiteCode(cleanName),
      rowsPerTable: rowsPerTable.clamp(1, 4),
      numberingMode: NumberingMode.perRow,
      description:
          '$formatLabel dosyasından aktarıldı (${effective.length} panel, ${rows.length} sıra).',
      loadedAt: DateTime.now(),
      rows: rows,
    );
  }

  static String _buildSiteCode(String name) {
    final upper = name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '-');
    final trimmed = upper.replaceAll(RegExp(r'^-+|-+$'), '');
    if (trimmed.isEmpty) return 'GES-CAD';
    return trimmed.length > 16 ? trimmed.substring(0, 16) : trimmed;
  }
}

/// AutoCAD DXF (ASCII), SVG, KML ve benzeri çizim dosyalarını
/// cihaz üzerinde saf Dart ile ayrıştıran servis.
class CadParserService {
  static const List<String> _solarKeywords = [
    'panel',
    'paneller',
    'modul',
    'modül',
    'module',
    'pv',
    'ges',
    'solar',
    'dizi',
    'string',
    'array',
    'masa',
    'table',
    'rack',
    'gunes',
    'güneş',
  ];

  /// Dosyanın CAD/vektör çizim dosyası olup olmadığını kontrol eder.
  static bool isDrawingFile(String fileName, Uint8List bytes) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.dxf') ||
        lower.endsWith('.dwg') ||
        lower.endsWith('.dwt') ||
        lower.endsWith('.dgn') ||
        lower.endsWith('.ncz') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.kml') ||
        lower.endsWith('.tc') ||
        lower.endsWith('.tcz') ||
        lower.endsWith('.tcd')) {
      return true;
    }

    if (_detectBinaryDwgVersion(bytes) != null) return true;

    final headText = _sniffHead(bytes);
    if (headText.contains('ENTITIES') && headText.contains('SECTION')) {
      return true;
    }
    if (headText.contains('<svg')) return true;
    if (headText.contains('<kml')) return true;
    return false;
  }

  /// Baytlardan uygun çizim ayrıştırmasını yapar ve [CadParsePreview] döner.
  static CadParsePreview parseBytes({
    required Uint8List bytes,
    required String fileName,
  }) {
    if (bytes.isEmpty) {
      throw const FormatException('Seçilen çizim dosyası boş.');
    }

    final lower = fileName.toLowerCase();

    // 1. İkili AutoCAD DWG / DWT kontrolü
    final dwgVersion = _detectBinaryDwgVersion(bytes);
    if (dwgVersion != null || lower.endsWith('.dwg') || lower.endsWith('.dwt')) {
      final verLabel = dwgVersion ?? 'Bilinmeyen Sürüm';
      throw CadConversionRequiredException(
        title: 'DWG Dosyası Algılandı ($verLabel)',
        message:
            'Seçtiğiniz "$fileName" ikili AutoCAD DWG formatındadır ($verLabel).\n\n'
            'Telefon üzerinde tüm panellerin %100 doğru aktarılması için dosyayı '
            'AutoCAD, TürkÇizim, ZWCAD, LibreCAD veya QCAD programında:\n'
            '• Dosya → Farklı Kaydet → "AutoCAD DXF (ASCII)" (.dxf)\n'
            'veya\n'
            '• Dışa Aktar → "SVG" (.svg)\n'
            'olarak kaydedip tekrar yükleyin.',
      );
    }

    // 2. NetCAD NCZ / MicroStation DGN / TürkÇizim özel ikili format kontrolü
    if (lower.endsWith('.ncz') ||
        lower.endsWith('.dgn') ||
        _looksBinary(bytes)) {
      if (_isBinaryDxf(bytes)) {
        throw const CadConversionRequiredException(
          title: 'İkili (Binary) DXF Dosyası',
          message:
              'Bu DXF dosyası ikili (Binary) formatta kaydedilmiş.\n\n'
              'AutoCAD / TürkÇizim / QCAD üzerinden "Farklı Kaydet → ASCII DXF" '
              'seçeneğiyle kaydedip tekrar yükleyin.',
        );
      }
      throw CadConversionRequiredException(
        title: 'Kapalı / İkili Çizim Formatı',
        message:
            'Seçtiğiniz "$fileName" kapalı/ikili çizim formatında.\n\n'
            'Uygulama açık standart çizim dosyalarını doğrudan okur:\n'
            '• AutoCAD DXF (ASCII .dxf)\n'
            '• Vektör Çizim (.svg)\n'
            '• Google Earth GES Planı (.kml)\n'
            '• Tablo / Liste (.json, .csv, .txt)\n\n'
            'Kullandığınız CAD/TürkÇizim programından DXF veya SVG olarak dışa aktarıp yükleyebilirsiniz.',
      );
    }

    // 3. Metin kodlama çözümü (UTF-8 öncelikli, Türkçe Windows-1254 geri dönüşlü)
    final text = decodeDrawingBytes(bytes);
    final trimmed = text.trimLeft();

    if (lower.endsWith('.svg') ||
        trimmed.contains('<svg') ||
        trimmed.contains('<SVG')) {
      return _parseSvg(text, fileName);
    }

    if (lower.endsWith('.kml') ||
        trimmed.contains('<kml') ||
        trimmed.contains('<KML')) {
      return _parseKml(text, fileName);
    }

    if (lower.endsWith('.dxf') ||
        (text.contains('SECTION') && text.contains('ENTITIES'))) {
      return _parseDxf(text, fileName);
    }

    throw FormatException(
      '"$fileName" tanınan bir çizim formatı değil. '
      'Desteklenen formatlar: .dxf (ASCII), .svg, .kml, .json, .csv, .txt.',
    );
  }

  /// AutoCAD DXF (ASCII) ayrıştırıcı:
  /// BLOCKS + INSERT (+ MINSERT grid), LWPOLYLINE, POLYLINE/VERTEX, SOLID, 3DFACE
  /// ve parçalanmış 4 çizgili LINE dikdörtgenlerini destekler.
  static CadParsePreview _parseDxf(String text, String fileName) {
    final pairs = _readDxfPairs(text);
    if (pairs.isEmpty) {
      throw const FormatException('DXF dosyası okunamadı (grup kodu bulunamadı).');
    }

    final blocks = <String, _DxfBlock>{};
    final entities = <_DxfRawEntity>[];

    var i = 0;
    String currentSection = '';
    while (i < pairs.length) {
      final pair = pairs[i];
      if (pair.code == 0 && pair.value.toUpperCase() == 'SECTION') {
        if (i + 1 < pairs.length && pairs[i + 1].code == 2) {
          currentSection = pairs[i + 1].value.toUpperCase();
          i += 2;
          continue;
        }
      }
      if (pair.code == 0 && pair.value.toUpperCase() == 'ENDSEC') {
        currentSection = '';
        i++;
        continue;
      }

      if (currentSection == 'BLOCKS' &&
          pair.code == 0 &&
          pair.value.toUpperCase() == 'BLOCK') {
        final parsed = _readDxfBlock(pairs, i);
        if (parsed.block.name.isNotEmpty) {
          blocks[parsed.block.name] = parsed.block;
        }
        i = parsed.nextIndex;
        continue;
      }

      if (currentSection == 'ENTITIES' && pair.code == 0) {
        final parsed = _readDxfEntity(pairs, i);
        if (parsed.entity != null) {
          entities.add(parsed.entity!);
        }
        i = parsed.nextIndex;
        continue;
      }
      i++;
    }

    // Varlıkları dünya koordinatlarına genişlet (INSERT / MINSERT blokları dahil)
    final candidates = <CadShapeCandidate>[];
    final looseLinesByLayer = <String, List<_Segment2D>>{};

    void emitEntity(
      _DxfRawEntity e,
      _Transform2D tx,
      String inheritedLayer,
      int depth,
    ) {
      if (depth > 8) return;
      final layer = (e.layer == '0' && inheritedLayer.isNotEmpty)
          ? inheritedLayer
          : e.layer;

      if (e.type == 'INSERT' && e.blockName != null) {
        final block = blocks[e.blockName!];
        final rows = e.rowCount < 1 ? 1 : e.rowCount;
        final cols = e.colCount < 1 ? 1 : e.colCount;
        for (var r = 0; r < rows; r++) {
          for (var c = 0; c < cols; c++) {
            final localOffX = c * e.colSpacing;
            final localOffY = r * e.rowSpacing;
            final rad = e.rotationDeg * math.pi / 180.0;
            final cosA = math.cos(rad);
            final sinA = math.sin(rad);
            final insX = e.insertX + (localOffX * cosA - localOffY * sinA);
            final insY = e.insertY + (localOffX * sinA + localOffY * cosA);

            if (block == null || block.entities.isEmpty) {
              // Blok içeriği yoksa INSERT noktasını varsayılan birim olarak tut
              final pt = tx.apply(insX, insY);
              candidates.add(
                CadShapeCandidate(
                  cx: pt.x,
                  cy: pt.y,
                  width: e.scaleX.abs() == 0 ? 1.0 : e.scaleX.abs(),
                  height: e.scaleY.abs() == 0 ? 1.7 : e.scaleY.abs(),
                  angleDeg: tx.angleDeg + e.rotationDeg,
                  layer: layer,
                  sourceKind: 'insert:${e.blockName}',
                ),
              );
              continue;
            }

            final childTx = tx.combine(
              tx: insX,
              ty: insY,
              sx: e.scaleX == 0 ? 1.0 : e.scaleX,
              sy: e.scaleY == 0 ? 1.0 : e.scaleY,
              rotDeg: e.rotationDeg,
              baseX: block.baseX,
              baseY: block.baseY,
            );

            // Blok tek bir panel bloğu mu? Birden fazla rect içeriyorsa alt varlıkları yay.
            final blockRects = _extractRectsFromBlock(block);
            if (blockRects.length >= 2) {
              for (final child in block.entities) {
                emitEntity(child, childTx, layer, depth + 1);
              }
            } else if (blockRects.length == 1) {
              final rShape = blockRects.first;
              final center = childTx.apply(rShape.cx, rShape.cy);
              candidates.add(
                CadShapeCandidate(
                  cx: center.x,
                  cy: center.y,
                  width: rShape.width * (e.scaleX.abs() == 0 ? 1.0 : e.scaleX.abs()) * tx.avgScale,
                  height: rShape.height * (e.scaleY.abs() == 0 ? 1.0 : e.scaleY.abs()) * tx.avgScale,
                  angleDeg: rShape.angleDeg + e.rotationDeg + tx.angleDeg,
                  layer: layer,
                  sourceKind: 'block:${e.blockName}',
                ),
              );
            } else {
              for (final child in block.entities) {
                emitEntity(child, childTx, layer, depth + 1);
              }
            }
          }
        }
        return;
      }

      if (e.type == 'LINE' && e.vertices.length >= 2) {
        final a = tx.apply(e.vertices[0].x, e.vertices[0].y);
        final b = tx.apply(e.vertices[1].x, e.vertices[1].y);
        looseLinesByLayer.putIfAbsent(layer, () => []).add(_Segment2D(a, b));
        return;
      }

      if (e.vertices.length >= 3) {
        final transformed = e.vertices.map((p) => tx.apply(p.x, p.y)).toList();
        final shape = _shapeFromPolygon(
          transformed,
          layer: layer,
          sourceKind: e.type.toLowerCase(),
        );
        if (shape != null) {
          candidates.add(shape);
        }
      }
    }

    for (final e in entities) {
      emitEntity(e, _Transform2D.identity(), e.layer, 0);
    }

    // Parçalanmış LINE'lardan kapalı 4 kenarlı dikdörtgenleri algıla
    for (final entry in looseLinesByLayer.entries) {
      final found = _findRectanglesFromSegments(entry.value, entry.key);
      candidates.addAll(found);
    }

    // Yinelenen üst üste binmiş aynı merkezli panelleri temizle
    final deduped = _deduplicateCandidates(candidates);

    if (deduped.isEmpty) {
      throw const FormatException(
        'DXF dosyasında panel/dikdörtgen veya blok (INSERT) verisi bulunamadı.\n'
        'İpucu: Panelleri AutoCAD/TürkÇizim içinde kapalı dikdörtgen (LWPOLYLINE) '
        'veya blok (INSERT) olarak kaydedip tekrar deneyin.',
      );
    }

    return _buildPreview(
      fileName: fileName,
      formatLabel: 'AutoCAD DXF',
      yAxisPointsDown: false,
      candidates: deduped,
    );
  }

  /// SVG vektör çizim ayrıştırıcı (`<rect>`, `<polygon>`, `<polyline>`, `<g transform>`).
  static CadParsePreview _parseSvg(String text, String fileName) {
    final doc = XmlDocument.parse(text);
    final candidates = <CadShapeCandidate>[];
    final looseLinesByLayer = <String, List<_Segment2D>>{};

    void walk(XmlNode node, _Transform2D tx, String currentLayer) {
      if (node is! XmlElement) return;
      final tag = node.name.local.toLowerCase();

      var nextLayer = currentLayer;
      if (tag == 'g' || tag == 'svg') {
        final label = node.getAttribute('inkscape:label') ??
            node.getAttribute('data-layer') ??
            node.getAttribute('id');
        if (label != null && label.trim().isNotEmpty && tag == 'g') {
          nextLayer = label.trim();
        }
      }

      final tfAttr = node.getAttribute('transform');
      final nextTx = tfAttr != null ? tx.applySvgTransform(tfAttr) : tx;

      if (tag == 'rect') {
        final x = _parseSvgNum(node.getAttribute('x')) ?? 0;
        final y = _parseSvgNum(node.getAttribute('y')) ?? 0;
        final w = _parseSvgNum(node.getAttribute('width')) ?? 0;
        final h = _parseSvgNum(node.getAttribute('height')) ?? 0;
        if (w > 0 && h > 0) {
          final pts = [
            nextTx.apply(x, y),
            nextTx.apply(x + w, y),
            nextTx.apply(x + w, y + h),
            nextTx.apply(x, y + h),
          ];
          final shape = _shapeFromPolygon(
            pts,
            layer: nextLayer,
            sourceKind: 'svg_rect',
          );
          if (shape != null) candidates.add(shape);
        }
      } else if (tag == 'polygon' || tag == 'polyline') {
        final pts = _parseSvgPoints(node.getAttribute('points') ?? '')
            .map((p) => nextTx.apply(p.x, p.y))
            .toList();
        if (pts.length >= 3) {
          final shape = _shapeFromPolygon(
            pts,
            layer: nextLayer,
            sourceKind: 'svg_$tag',
          );
          if (shape != null) candidates.add(shape);
        }
      } else if (tag == 'line') {
        final x1 = _parseSvgNum(node.getAttribute('x1'));
        final y1 = _parseSvgNum(node.getAttribute('y1'));
        final x2 = _parseSvgNum(node.getAttribute('x2'));
        final y2 = _parseSvgNum(node.getAttribute('y2'));
        if (x1 != null && y1 != null && x2 != null && y2 != null) {
          looseLinesByLayer
              .putIfAbsent(nextLayer, () => [])
              .add(_Segment2D(nextTx.apply(x1, y1), nextTx.apply(x2, y2)));
        }
      }

      for (final child in node.children) {
        walk(child, nextTx, nextLayer);
      }
    }

    walk(doc.rootElement, _Transform2D.identity(), 'SVG_GENEL');
    for (final entry in looseLinesByLayer.entries) {
      candidates.addAll(_findRectanglesFromSegments(entry.value, entry.key));
    }

    final deduped = _deduplicateCandidates(candidates);
    if (deduped.isEmpty) {
      throw const FormatException(
        'SVG dosyasında panel dikdörtgeni (<rect> / <polygon>) bulunamadı.',
      );
    }

    return _buildPreview(
      fileName: fileName,
      formatLabel: 'SVG Çizim',
      yAxisPointsDown: true,
      candidates: deduped,
    );
  }

  /// Google Earth / GIS KML ayrıştırıcı (`<Placemark>` / `<Polygon>`).
  static CadParsePreview _parseKml(String text, String fileName) {
    final doc = XmlDocument.parse(text);
    final rawPolygons = <({String layer, List<_Pt> latLon})>[];

    void walk(XmlNode node, String layer) {
      if (node is! XmlElement) return;
      final tag = node.name.local.toLowerCase();
      var currentLayer = layer;
      if (tag == 'folder' || tag == 'document') {
        final nameEl = node.childElements
            .where((e) => e.name.local.toLowerCase() == 'name')
            .firstOrNull;
        if (nameEl != null && nameEl.innerText.trim().isNotEmpty) {
          currentLayer = nameEl.innerText.trim();
        }
      }
      if (tag == 'placemark') {
        for (final coordsEl in node.findAllElements('coordinates')) {
          final pts = _parseKmlCoordinates(coordsEl.innerText);
          if (pts.length >= 3) {
            rawPolygons.add((layer: currentLayer, latLon: pts));
          }
        }
        return;
      }
      for (final child in node.children) {
        walk(child, currentLayer);
      }
    }

    walk(doc.rootElement, 'KML_SAHA');
    if (rawPolygons.isEmpty) {
      throw const FormatException(
        'KML dosyasında poligon (<Polygon> / <coordinates>) bulunamadı.',
      );
    }

    // Referans enlem/boylamı metreye dönüştür
    final ref = rawPolygons.first.latLon.first;
    final cosLat = math.cos(ref.y * math.pi / 180.0);
    const metersPerDegLat = 111320.0;
    final candidates = <CadShapeCandidate>[];

    for (final poly in rawPolygons) {
      final projected = poly.latLon
          .map(
            (p) => _Pt(
              (p.x - ref.x) * metersPerDegLat * cosLat,
              (p.y - ref.y) * metersPerDegLat,
            ),
          )
          .toList();
      final shape = _shapeFromPolygon(
        projected,
        layer: poly.layer,
        sourceKind: 'kml_polygon',
      );
      if (shape != null) candidates.add(shape);
    }

    if (candidates.isEmpty) {
      throw const FormatException(
        'KML dosyasındaki şekillerden geçerli panel geometrisi çıkarılamadı.',
      );
    }

    return _buildPreview(
      fileName: fileName,
      formatLabel: 'KML GES Planı',
      yAxisPointsDown: false,
      candidates: _deduplicateCandidates(candidates),
    );
  }

  static CadParsePreview _buildPreview({
    required String fileName,
    required String formatLabel,
    required bool yAxisPointsDown,
    required List<CadShapeCandidate> candidates,
  }) {
    final counts = <String, int>{};
    for (final c in candidates) {
      counts[c.layer] = (counts[c.layer] ?? 0) + 1;
    }

    final keywordLayers = <String>{};
    for (final layer in counts.keys) {
      final lower = layer.toLowerCase();
      if (_solarKeywords.any((kw) => lower.contains(kw))) {
        keywordLayers.add(layer);
      }
    }

    final sortedNames = counts.keys.toList()
      ..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));

    final defaultSelected = <String>{};
    if (keywordLayers.isNotEmpty) {
      defaultSelected.addAll(keywordLayers);
    } else if (sortedNames.isNotEmpty) {
      // Güneş/panel anahtar kelimesi yoksa en çok dikdörtgen içeren ana katmanı öner
      defaultSelected.add(sortedNames.first);
    }

    final summaries = sortedNames
        .map(
          (name) => CadLayerSummary(
            name: name,
            candidateCount: counts[name] ?? 0,
            recommended: defaultSelected.contains(name),
          ),
        )
        .toList();

    return CadParsePreview(
      fileName: fileName,
      formatLabel: formatLabel,
      yAxisPointsDown: yAxisPointsDown,
      allCandidates: candidates,
      layers: summaries,
      defaultSelectedLayers: defaultSelected,
    );
  }

  /// Dış saha sınırı / yol / küçük simge gibi aykırı dikdörtgenleri medyan boyutla eler.
  static List<CadShapeCandidate> filterConsistentPanels(
    List<CadShapeCandidate> items,
  ) {
    if (items.length < 4) return items;

    final areas = items.map((e) => e.area).where((a) => a > 0).toList()..sort();
    final ratios = items
        .map((e) => e.shortSide == 0 ? 1.0 : e.longSide / e.shortSide)
        .toList()
      ..sort();
    if (areas.isEmpty) return items;

    final medianArea = areas[areas.length ~/ 2];
    final medianRatio = ratios[ratios.length ~/ 2];

    final kept = items.where((c) {
      if (c.area <= 0 || c.shortSide <= 0) return false;
      final areaRatio = c.area / medianArea;
      final aspect = c.longSide / c.shortSide;
      // Medyan panel alanının 0.35x–2.8x aralığındakileri tut
      return areaRatio >= 0.35 &&
          areaRatio <= 2.8 &&
          (aspect - medianRatio).abs() <= math.max(1.5, medianRatio * 0.65);
    }).toList();

    return kept.isNotEmpty ? kept : items;
  }

  /// Aday panelleri baskın açıya hizalayarak yukarıdan aşağıya ve soldan sağa
  /// sıralı [GesRow] listesine kümeler.
  static List<GesRow> clusterCandidatesIntoRows(
    List<CadShapeCandidate> items, {
    required bool yAxisPointsDown,
    bool splitSideBySideTables = true,
  }) {
    if (items.isEmpty) return const [];

    // Baskın yön açısını bul (0..180° modunda yuvarlanmış)
    final angleBins = <int, int>{};
    for (final c in items) {
      var a = c.angleDeg % 180.0;
      if (a < 0) a += 180.0;
      final bin = (a / 5.0).round() * 5;
      angleBins[bin] = (angleBins[bin] ?? 0) + 1;
    }
    var dominantDeg = 0.0;
    var bestCount = -1;
    for (final e in angleBins.entries) {
      if (e.value > bestCount) {
        bestCount = e.value;
        dominantDeg = e.key.toDouble();
      }
    }

    // 90° döndürülmüş dik açıları yatay eksene hizala
    if (dominantDeg > 45 && dominantDeg < 135) {
      dominantDeg -= 90.0;
    } else if (dominantDeg >= 135) {
      dominantDeg -= 180.0;
    }
    final rad = -dominantDeg * math.pi / 180.0;
    final cosA = math.cos(rad);
    final sinA = math.sin(rad);

    final projected = items.map((c) {
      final u = c.cx * cosA - c.cy * sinA;
      final v = c.cx * sinA + c.cy * cosA;
      return (u: u, v: v, item: c);
    }).toList();

    // Medyan yükseklik ve genişliği belirle
    final widths = items.map((e) => e.width).toList()..sort();
    final heights = items.map((e) => e.height).toList()..sort();
    final medW = widths[widths.length ~/ 2];
    final medH = heights[heights.length ~/ 2];
    final rowTol = math.max(0.001, medH * 0.55);

    // Dikey (v) sırasına göre diz: üst sıra her zaman 1. Sıra!
    projected.sort(
      (a, b) => yAxisPointsDown ? a.v.compareTo(b.v) : b.v.compareTo(a.v),
    );

    final rowGroups = <List<({double u, double v, CadShapeCandidate item})>>[];
    final rowAvgV = <double>[];

    for (final pt in projected) {
      if (rowGroups.isEmpty || (pt.v - rowAvgV.last).abs() > rowTol) {
        rowGroups.add([pt]);
        rowAvgV.add(pt.v);
      } else {
        final g = rowGroups.last;
        g.add(pt);
        rowAvgV[rowAvgV.length - 1] =
            g.fold<double>(0, (s, e) => s + e.v) / g.length;
      }
    }

    final rows = <GesRow>[];
    var globalRow = 1;
    final gapSplitThreshold = math.max(0.001, medW * 2.6);

    for (final group in rowGroups) {
      group.sort((a, b) => a.u.compareTo(b.u));

      if (!splitSideBySideTables || group.length <= 1) {
        final layerLabel = group.first.item.layer;
        rows.add(
          GesRow(
            globalRow: globalRow++,
            panelCount: group.length,
            label: '$layerLabel (${group.length} panel)',
          ),
        );
        continue;
      }

      // Aynı yatay hizadaki geniş yürüyüş yolu ile ayrılmış ayrı masaları böl
      var start = 0;
      for (var k = 1; k < group.length; k++) {
        final gap = group[k].u - group[k - 1].u;
        if (gap > gapSplitThreshold) {
          final sliceCount = k - start;
          rows.add(
            GesRow(
              globalRow: globalRow++,
              panelCount: sliceCount,
              label: '${group[start].item.layer} ($sliceCount panel)',
            ),
          );
          start = k;
        }
      }
      final finalCount = group.length - start;
      rows.add(
        GesRow(
          globalRow: globalRow++,
          panelCount: finalCount,
          label: '${group[start].item.layer} ($finalCount panel)',
        ),
      );
    }

    return rows;
  }

  /// Türkçe AutoCAD / TürkÇizim dosyaları için UTF-8 ve Windows-1254 destekli metin çözücü.
  static String decodeDrawingBytes(Uint8List bytes) {
    // UTF-8 BOM
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return _decodeWindows1254(bytes);
    }
  }

  static String _decodeWindows1254(Uint8List bytes) {
    const map128to255 = <int, int>{
      0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E,
      0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021, 0x88: 0x02C6,
      0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152,
      0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D,
      0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC,
      0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153,
      0x9F: 0x0178,
      0xD0: 0x011E, // Ğ
      0xDD: 0x0130, // İ
      0xDE: 0x015E, // Ş
      0xF0: 0x011F, // ğ
      0xFD: 0x0131, // ı
      0xFE: 0x015F, // ş
    };
    final codes = List<int>.generate(bytes.length, (i) {
      final b = bytes[i];
      return map128to255[b] ?? b;
    });
    return String.fromCharCodes(codes);
  }

  static String stripExtension(String name) {
    final idx = name.lastIndexOf('.');
    return idx > 0 ? name.substring(0, idx) : name;
  }

  // ---- DXF yardımcı fonksiyonları ----

  static List<_DxfPair> _readDxfPairs(String text) {
    final lines = const LineSplitter().convert(text);
    final pairs = <_DxfPair>[];
    var i = 0;
    while (i + 1 < lines.length) {
      final code = int.tryParse(lines[i].trim());
      if (code == null) {
        i++;
        continue;
      }
      final val = lines[i + 1].trim();
      if (code != 999) {
        pairs.add(_DxfPair(code, val));
      }
      i += 2;
    }
    return pairs;
  }

  static ({_DxfBlock block, int nextIndex}) _readDxfBlock(
    List<_DxfPair> pairs,
    int startIndex,
  ) {
    var i = startIndex + 1;
    var name = '';
    var baseX = 0.0;
    var baseY = 0.0;
    final entities = <_DxfRawEntity>[];

    while (i < pairs.length) {
      final p = pairs[i];
      if (p.code == 0) break;
      if (p.code == 2 || p.code == 3) {
        if (name.isEmpty) name = p.value;
      } else if (p.code == 10) {
        baseX = double.tryParse(p.value) ?? 0;
      } else if (p.code == 20) {
        baseY = double.tryParse(p.value) ?? 0;
      }
      i++;
    }

    while (i < pairs.length) {
      final p = pairs[i];
      if (p.code == 0 && p.value.toUpperCase() == 'ENDBLK') {
        i++;
        while (i < pairs.length && pairs[i].code != 0) {
          i++;
        }
        break;
      }
      if (p.code == 0) {
        final parsed = _readDxfEntity(pairs, i);
        if (parsed.entity != null) entities.add(parsed.entity!);
        i = parsed.nextIndex;
        continue;
      }
      i++;
    }

    return (
      block: _DxfBlock(name: name, baseX: baseX, baseY: baseY, entities: entities),
      nextIndex: i,
    );
  }

  static ({_DxfRawEntity? entity, int nextIndex}) _readDxfEntity(
    List<_DxfPair> pairs,
    int startIndex,
  ) {
    final type = pairs[startIndex].value.toUpperCase();
    var i = startIndex + 1;
    var layer = '0';

    if (type == 'LWPOLYLINE') {
      final verts = <_Pt>[];
      double? pendingX;
      while (i < pairs.length && pairs[i].code != 0) {
        final p = pairs[i];
        if (p.code == 8) {
          layer = p.value.isEmpty ? '0' : p.value;
        } else if (p.code == 10) {
          pendingX = double.tryParse(p.value);
        } else if (p.code == 20 && pendingX != null) {
          verts.add(_Pt(pendingX, double.tryParse(p.value) ?? 0));
          pendingX = null;
        }
        i++;
      }
      return (
        entity: verts.length >= 3
            ? _DxfRawEntity(type: type, layer: layer, vertices: verts)
            : null,
        nextIndex: i,
      );
    }

    if (type == 'POLYLINE') {
      final verts = <_Pt>[];
      while (i < pairs.length && pairs[i].code != 0) {
        if (pairs[i].code == 8 && pairs[i].value.isNotEmpty) {
          layer = pairs[i].value;
        }
        i++;
      }
      while (i < pairs.length) {
        final p = pairs[i];
        if (p.code == 0 && p.value.toUpperCase() == 'SEQEND') {
          i++;
          while (i < pairs.length && pairs[i].code != 0) {
            i++;
          }
          break;
        }
        if (p.code == 0 && p.value.toUpperCase() == 'VERTEX') {
          i++;
          double? vx;
          double? vy;
          while (i < pairs.length && pairs[i].code != 0) {
            if (pairs[i].code == 10) vx = double.tryParse(pairs[i].value);
            if (pairs[i].code == 20) vy = double.tryParse(pairs[i].value);
            i++;
          }
          if (vx != null && vy != null) verts.add(_Pt(vx, vy));
          continue;
        }
        i++;
      }
      return (
        entity: verts.length >= 3
            ? _DxfRawEntity(type: type, layer: layer, vertices: verts)
            : null,
        nextIndex: i,
      );
    }

    if (type == 'LINE') {
      double? x1, y1, x2, y2;
      while (i < pairs.length && pairs[i].code != 0) {
        final p = pairs[i];
        switch (p.code) {
          case 8:
            if (p.value.isNotEmpty) layer = p.value;
            break;
          case 10:
            x1 = double.tryParse(p.value);
            break;
          case 20:
            y1 = double.tryParse(p.value);
            break;
          case 11:
            x2 = double.tryParse(p.value);
            break;
          case 21:
            y2 = double.tryParse(p.value);
            break;
        }
        i++;
      }
      final valid = x1 != null && y1 != null && x2 != null && y2 != null;
      return (
        entity: valid
            ? _DxfRawEntity(
                type: type,
                layer: layer,
                vertices: [_Pt(x1, y1), _Pt(x2, y2)],
              )
            : null,
        nextIndex: i,
      );
    }

    if (type == 'SOLID' || type == '3DFACE' || type == 'TRACE') {
      final xs = <int, double>{};
      final ys = <int, double>{};
      while (i < pairs.length && pairs[i].code != 0) {
        final p = pairs[i];
        if (p.code == 8 && p.value.isNotEmpty) {
          layer = p.value;
        } else if (p.code >= 10 && p.code <= 13) {
          final v = double.tryParse(p.value);
          if (v != null) xs[p.code - 10] = v;
        } else if (p.code >= 20 && p.code <= 23) {
          final v = double.tryParse(p.value);
          if (v != null) ys[p.code - 20] = v;
        }
        i++;
      }
      final verts = <_Pt>[];
      for (var k = 0; k < 4; k++) {
        if (xs.containsKey(k) && ys.containsKey(k)) {
          verts.add(_Pt(xs[k]!, ys[k]!));
        }
      }
      return (
        entity: verts.length >= 3
            ? _DxfRawEntity(type: type, layer: layer, vertices: verts)
            : null,
        nextIndex: i,
      );
    }

    if (type == 'INSERT') {
      String? blockName;
      var ix = 0.0, iy = 0.0;
      var sx = 1.0, sy = 1.0;
      var rot = 0.0;
      var cols = 1, rows = 1;
      var colSpacing = 0.0, rowSpacing = 0.0;

      while (i < pairs.length && pairs[i].code != 0) {
        final p = pairs[i];
        switch (p.code) {
          case 8:
            if (p.value.isNotEmpty) layer = p.value;
            break;
          case 2:
            blockName = p.value;
            break;
          case 10:
            ix = double.tryParse(p.value) ?? 0;
            break;
          case 20:
            iy = double.tryParse(p.value) ?? 0;
            break;
          case 41:
            sx = double.tryParse(p.value) ?? 1;
            break;
          case 42:
            sy = double.tryParse(p.value) ?? 1;
            break;
          case 50:
            rot = double.tryParse(p.value) ?? 0;
            break;
          case 70:
            cols = int.tryParse(p.value) ?? 1;
            break;
          case 71:
            rows = int.tryParse(p.value) ?? 1;
            break;
          case 44:
            colSpacing = double.tryParse(p.value) ?? 0;
            break;
          case 45:
            rowSpacing = double.tryParse(p.value) ?? 0;
            break;
        }
        i++;
      }
      return (
        entity: blockName != null && blockName.isNotEmpty
            ? _DxfRawEntity(
                type: type,
                layer: layer,
                blockName: blockName,
                insertX: ix,
                insertY: iy,
                scaleX: sx,
                scaleY: sy,
                rotationDeg: rot,
                colCount: cols,
                rowCount: rows,
                colSpacing: colSpacing,
                rowSpacing: rowSpacing,
              )
            : null,
        nextIndex: i,
      );
    }

    // Desteklenmeyen varlığı güvenle atla
    while (i < pairs.length && pairs[i].code != 0) {
      i++;
    }
    return (entity: null, nextIndex: i);
  }

  static List<CadShapeCandidate> _extractRectsFromBlock(_DxfBlock block) {
    final rects = <CadShapeCandidate>[];
    for (final e in block.entities) {
      if (e.vertices.length >= 3 && e.type != 'LINE') {
        final s = _shapeFromPolygon(
          e.vertices,
          layer: e.layer,
          sourceKind: 'block_poly',
        );
        if (s != null) rects.add(s);
      }
    }
    if (rects.isEmpty) {
      final segs = block.entities
          .where((e) => e.type == 'LINE' && e.vertices.length >= 2)
          .map((e) => _Segment2D(e.vertices[0], e.vertices[1]))
          .toList();
      if (segs.length >= 4) {
        rects.addAll(_findRectanglesFromSegments(segs, '0'));
      }
    }
    return rects;
  }

  static CadShapeCandidate? _shapeFromPolygon(
    List<_Pt> rawPoints, {
    required String layer,
    required String sourceKind,
  }) {
    if (rawPoints.length < 3) return null;
    // Son nokta ilk noktanın aynısıysa çıkar
    final pts = List<_Pt>.from(rawPoints);
    if (pts.length >= 4 && _dist(pts.first, pts.last) < 1e-4) {
      pts.removeLast();
    }
    if (pts.length < 3 || pts.length > 16) return null;

    var sumX = 0.0;
    var sumY = 0.0;
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final p in pts) {
      sumX += p.x;
      sumY += p.y;
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
    }

    // En uzun kenardan yön açısını tahmin et
    var longest = 0.0;
    var angleDeg = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      final d = _dist(a, b);
      if (d > longest) {
        longest = d;
        angleDeg = math.atan2(b.y - a.y, b.x - a.x) * 180.0 / math.pi;
      }
    }

    // Döndürülmüş çerçevede gerçek genişlik ve yüksekliği ölç
    final rad = -angleDeg * math.pi / 180.0;
    final cosA = math.cos(rad);
    final sinA = math.sin(rad);
    var rMinX = double.infinity;
    var rMaxX = double.negativeInfinity;
    var rMinY = double.infinity;
    var rMaxY = double.negativeInfinity;
    for (final p in pts) {
      final rx = p.x * cosA - p.y * sinA;
      final ry = p.x * sinA + p.y * cosA;
      if (rx < rMinX) rMinX = rx;
      if (rx > rMaxX) rMaxX = rx;
      if (ry < rMinY) rMinY = ry;
      if (ry > rMaxY) rMaxY = ry;
    }

    final w = rMaxX - rMinX;
    final h = rMaxY - rMinY;
    final bboxW = maxX - minX;
    final bboxH = maxY - minY;
    if ((w <= 1e-6 && bboxW <= 1e-6) || (h <= 1e-6 && bboxH <= 1e-6)) {
      return null;
    }

    final effW = w > 1e-6 ? w : bboxW;
    final effH = h > 1e-6 ? h : bboxH;
    // Çok ince çizgi veya devasa anlamsız oranı ele
    final aspect = math.max(effW, effH) / math.max(1e-6, math.min(effW, effH));
    if (aspect > 12.0) return null;

    return CadShapeCandidate(
      cx: sumX / pts.length,
      cy: sumY / pts.length,
      width: effW,
      height: effH,
      angleDeg: angleDeg,
      layer: layer,
      sourceKind: sourceKind,
    );
  }

  /// Patlatılmış (exploded) LINE parçalarından kapalı 4 kenarlı dikdörtgen döngülerini bulur.
  static List<CadShapeCandidate> _findRectanglesFromSegments(
    List<_Segment2D> segments,
    String layer,
  ) {
    if (segments.length < 4 || segments.length > 6000) return const [];

    final adj = <String, List<int>>{};
    String keyOf(_Pt p) => '${(p.x * 100).round()}_${(p.y * 100).round()}';

    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      if (_dist(s.a, s.b) < 1e-4) continue;
      adj.putIfAbsent(keyOf(s.a), () => []).add(i);
      adj.putIfAbsent(keyOf(s.b), () => []).add(i);
    }

    final visitedSegs = <int>{};
    final results = <CadShapeCandidate>[];

    for (var i = 0; i < segments.length; i++) {
      if (visitedSegs.contains(i)) continue;
      final s = segments[i];
      final ka = keyOf(s.a);
      final kb = keyOf(s.b);
      if ((adj[ka]?.length ?? 0) != 2 || (adj[kb]?.length ?? 0) != 2) continue;

      final cyclePts = <_Pt>[s.a];
      final cycleSegs = <int>[i];
      var curPt = s.b;
      var curSeg = i;
      var closed = false;

      for (var step = 0; step < 5; step++) {
        cyclePts.add(curPt);
        final neighbors = adj[keyOf(curPt)] ?? const [];
        if (neighbors.length != 2) break;
        final nextSeg = neighbors.first == curSeg ? neighbors.last : neighbors.first;
        if (nextSeg == i) {
          closed = cycleSegs.length == 4;
          break;
        }
        if (cycleSegs.contains(nextSeg)) break;
        final ns = segments[nextSeg];
        curPt = _dist(ns.a, curPt) < _dist(ns.b, curPt) ? ns.b : ns.a;
        curSeg = nextSeg;
        cycleSegs.add(nextSeg);
      }

      if (closed) {
        visitedSegs.addAll(cycleSegs);
        final shape = _shapeFromPolygon(
          cyclePts,
          layer: layer,
          sourceKind: 'line_loop',
        );
        if (shape != null) results.add(shape);
      }
    }

    return results;
  }

  static List<CadShapeCandidate> _deduplicateCandidates(
    List<CadShapeCandidate> items,
  ) {
    if (items.length <= 1) return items;
    final seen = <String>{};
    final out = <CadShapeCandidate>[];
    for (final c in items) {
      final k =
          '${c.layer}|${(c.cx * 50).round()}|${(c.cy * 50).round()}|${(c.width * 20).round()}|${(c.height * 20).round()}';
      if (seen.add(k)) out.add(c);
    }
    return out;
  }

  // ---- İkili format algılama yardımcıları ----

  static String? _detectBinaryDwgVersion(Uint8List bytes) {
    if (bytes.length < 6) return null;
    final magic = String.fromCharCodes(bytes.sublist(0, 6));
    const versions = <String, String>{
      'AC1012': 'AutoCAD R13',
      'AC1014': 'AutoCAD R14',
      'AC1015': 'AutoCAD 2000',
      'AC1018': 'AutoCAD 2004',
      'AC1021': 'AutoCAD 2007',
      'AC1024': 'AutoCAD 2010',
      'AC1027': 'AutoCAD 2013',
      'AC1032': 'AutoCAD 2018+',
    };
    return versions[magic];
  }

  static bool _isBinaryDxf(Uint8List bytes) {
    if (bytes.length < 18) return false;
    final head = String.fromCharCodes(bytes.sublist(0, 18));
    return head.startsWith('AutoCAD Binary DXF');
  }

  static bool _looksBinary(Uint8List bytes) {
    final checkLen = math.min(bytes.length, 512);
    var zeroCount = 0;
    for (var i = 0; i < checkLen; i++) {
      if (bytes[i] == 0) zeroCount++;
    }
    return zeroCount > 2;
  }

  static String _sniffHead(Uint8List bytes) {
    final len = math.min(bytes.length, 4096);
    return utf8.decode(bytes.sublist(0, len), allowMalformed: true);
  }

  static double? _parseSvgNum(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?').firstMatch(raw);
    return m == null ? null : double.tryParse(m.group(0)!);
  }

  static List<_Pt> _parseSvgPoints(String raw) {
    final matches = RegExp(r'[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?')
        .allMatches(raw)
        .map((m) => double.tryParse(m.group(0)!))
        .whereType<double>()
        .toList();
    final pts = <_Pt>[];
    for (var i = 0; i + 1 < matches.length; i += 2) {
      pts.add(_Pt(matches[i], matches[i + 1]));
    }
    return pts;
  }

  static List<_Pt> _parseKmlCoordinates(String raw) {
    final pts = <_Pt>[];
    for (final token in raw.trim().split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final parts = token.split(',');
      if (parts.length >= 2) {
        final lon = double.tryParse(parts[0]);
        final lat = double.tryParse(parts[1]);
        if (lon != null && lat != null) pts.add(_Pt(lon, lat));
      }
    }
    return pts;
  }

  static double _dist(_Pt a, _Pt b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }
}

class _Pt {
  final double x;
  final double y;
  const _Pt(this.x, this.y);
}

class _Segment2D {
  final _Pt a;
  final _Pt b;
  const _Segment2D(this.a, this.b);
}

class _DxfPair {
  final int code;
  final String value;
  const _DxfPair(this.code, this.value);
}

class _DxfBlock {
  final String name;
  final double baseX;
  final double baseY;
  final List<_DxfRawEntity> entities;

  const _DxfBlock({
    required this.name,
    required this.baseX,
    required this.baseY,
    required this.entities,
  });
}

class _DxfRawEntity {
  final String type;
  final String layer;
  final List<_Pt> vertices;
  final String? blockName;
  final double insertX;
  final double insertY;
  final double scaleX;
  final double scaleY;
  final double rotationDeg;
  final int colCount;
  final int rowCount;
  final double colSpacing;
  final double rowSpacing;

  const _DxfRawEntity({
    required this.type,
    required this.layer,
    this.vertices = const [],
    this.blockName,
    this.insertX = 0,
    this.insertY = 0,
    this.scaleX = 1,
    this.scaleY = 1,
    this.rotationDeg = 0,
    this.colCount = 1,
    this.rowCount = 1,
    this.colSpacing = 0,
    this.rowSpacing = 0,
  });
}

/// 2D afin dönüşüm matrisi (INSERT blokları ve SVG `<g transform>` için).
class _Transform2D {
  final double a, b, c, d, e, f;
  final double angleDeg;

  const _Transform2D(this.a, this.b, this.c, this.d, this.e, this.f, this.angleDeg);

  factory _Transform2D.identity() => const _Transform2D(1, 0, 0, 1, 0, 0, 0);

  double get avgScale => (math.sqrt(a * a + b * b) + math.sqrt(c * c + d * d)) / 2.0;

  _Pt apply(double x, double y) => _Pt(a * x + c * y + e, b * x + d * y + f);

  _Transform2D multiply(_Transform2D m) => _Transform2D(
        a * m.a + c * m.b,
        b * m.a + d * m.b,
        a * m.c + c * m.d,
        b * m.c + d * m.d,
        a * m.e + c * m.f + e,
        b * m.e + d * m.f + f,
        angleDeg + m.angleDeg,
      );

  _Transform2D combine({
    required double tx,
    required double ty,
    required double sx,
    required double sy,
    required double rotDeg,
    required double baseX,
    required double baseY,
  }) {
    final rad = rotDeg * math.pi / 180.0;
    final cosA = math.cos(rad);
    final sinA = math.sin(rad);
    final local = _Transform2D(
      cosA * sx,
      sinA * sx,
      -sinA * sy,
      cosA * sy,
      tx - (cosA * sx * baseX - sinA * sy * baseY),
      ty - (sinA * sx * baseX + cosA * sy * baseY),
      rotDeg,
    );
    return multiply(local);
  }

  _Transform2D applySvgTransform(String raw) {
    var result = this;
    final matches = RegExp(r'(translate|scale|rotate|matrix)\(([^)]*)\)').allMatches(raw);
    for (final m in matches) {
      final op = m.group(1)!;
      final nums = RegExp(r'[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?')
          .allMatches(m.group(2)!)
          .map((x) => double.tryParse(x.group(0)!) ?? 0)
          .toList();
      if (op == 'translate' && nums.isNotEmpty) {
        final tx = nums[0];
        final ty = nums.length > 1 ? nums[1] : 0.0;
        result = result.multiply(_Transform2D(1, 0, 0, 1, tx, ty, 0));
      } else if (op == 'scale' && nums.isNotEmpty) {
        final sx = nums[0];
        final sy = nums.length > 1 ? nums[1] : sx;
        result = result.multiply(_Transform2D(sx, 0, 0, sy, 0, 0, 0));
      } else if (op == 'rotate' && nums.isNotEmpty) {
        final deg = nums[0];
        final rad = deg * math.pi / 180.0;
        final cosA = math.cos(rad);
        final sinA = math.sin(rad);
        if (nums.length >= 3) {
          result = result.multiply(_Transform2D(1, 0, 0, 1, nums[1], nums[2], 0));
          result = result.multiply(_Transform2D(cosA, sinA, -sinA, cosA, 0, 0, deg));
          result = result.multiply(_Transform2D(1, 0, 0, 1, -nums[1], -nums[2], 0));
        } else {
          result = result.multiply(_Transform2D(cosA, sinA, -sinA, cosA, 0, 0, deg));
        }
      } else if (op == 'matrix' && nums.length >= 6) {
        result = result.multiply(
          _Transform2D(nums[0], nums[1], nums[2], nums[3], nums[4], nums[5], 0),
        );
      }
    }
    return result;
  }
}
