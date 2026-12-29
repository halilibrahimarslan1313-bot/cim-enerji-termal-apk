import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/ges_project.dart';
import '../models/scan_record.dart';
import 'database_service.dart';

class PdfReportResult {
  final String filePath;
  final int totalScannedEsp32;
  final int totalFaultyEsp32;
  final int excludedSimulatedCount;
  final int pageCount;

  const PdfReportResult({
    required this.filePath,
    required this.totalScannedEsp32,
    required this.totalFaultyEsp32,
    required this.excludedSimulatedCount,
    required this.pageCount,
  });
}

/// Gün Sonu A4 PDF Rapor Oluşturucu.
///
/// - Türkçe karakter desteği için paketlenmiş `DejaVuSans.ttf` ve
///   `DejaVuSans-Bold.ttf` fontlarını kullanır.
/// - RAM şişmesini önlemek için arızalı panellerin önceden diske kaydedilmiş
///   küçük `.png` görsellerini SQLite üzerinden sayfa sayfa (batch/stream)
///   okuyup PDF'e gömer.
/// - Veri Doğruluğu Kuralı (Teknik Şartname Bölüm 7.1):
///   PDF raporuna YALNIZCA ESP32 donanımından gelen (`fromEsp32 == true`)
///   kayıtlar işlenir. Donanımdan gelmeyen bilgiler rapora dahil edilmez.
class PdfReportService {
  static const int _faultsPerGalleryPage = 6; // 2 sütun × 3 satır A4 ısı haritası

  Future<PdfReportResult> generateDailyReport({
    required DatabaseService db,
    required String sessionId,
    required GesProject project,
    required String reportTitle,
    required String reportDateDisplay,
    required NumberingMode numberingMode,
    int excludedSimulatedCount = 0,
    void Function(String progressText)? onProgress,
  }) async {
    onProgress?.call('Türkçe fontlar yükleniyor...');
    final regularFontData = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    final boldFontData =
        await rootBundle.load('assets/fonts/DejaVuSans-Bold.ttf');
    final regularFont = pw.Font.ttf(regularFontData);
    final boldFont = pw.Font.ttf(boldFontData);

    final totalScanned = await db.countTotalEsp32Scanned(sessionId);
    final totalFaulty = await db.countFaultyEsp32Scans(sessionId);

    // Sadece ESP32'den gelen arıza konumlarını özet listesi için sırayla çek
    final summaryFaults = <PanelScanRecord>[];
    var fetchOffset = 0;
    const summaryBatch = 200;
    while (fetchOffset < totalFaulty) {
      final chunk = await db.getFaultyEsp32ScansPaged(
        sessionId,
        limit: summaryBatch,
        offset: fetchOffset,
      );
      if (chunk.isEmpty) break;
      summaryFaults.addAll(chunk);
      fetchOffset += chunk.length;
    }

    final doc = pw.Document(
      title: reportTitle,
      author: 'Cim Enerji',
      creator: 'Cim Enerji Termal Analiz Mobil Uygulaması',
      theme: pw.ThemeData.withFont(
        base: regularFont,
        bold: boldFont,
      ),
    );

    final teal = PdfColor.fromHex('#0D5C54');
    final tealLight = PdfColor.fromHex('#E6F4F1');
    final red = PdfColor.fromHex('#C92A2A');
    final redBg = PdfColor.fromHex('#FDE8E8');
    final slate = PdfColor.fromHex('#475569');
    final borderCol = PdfColor.fromHex('#CBD5E1');
    final useCum = numberingMode == NumberingMode.cumulative;

    var generatedPages = 0;

    // 1. Bölüm: Özet Sayfası (MultiPage: arıza listesi uzunsa otomatik taşar)
    onProgress?.call('Özet sayfası hazırlanıyor...');
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (ctx) => _buildHeader(
          teal: teal,
          boldFont: boldFont,
          regularFont: regularFont,
          title: reportTitle,
          dateStr: reportDateDisplay,
          siteCode: project.siteCode,
        ),
        footer: (ctx) => _buildFooter(ctx, slate, regularFont),
        build: (ctx) {
          generatedPages++;
          return [
            pw.SizedBox(height: 14),
            pw.Text(
              'Genel Özet Verileri',
              style: pw.TextStyle(
                font: boldFont,
                fontSize: 13,
                color: teal,
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: tealLight,
                borderRadius: pw.BorderRadius.circular(8),
                border: pw.Border.all(color: teal, width: 1),
              ),
              child: pw.Row(
                children: [
                  pw.Expanded(
                    child: _summaryMetricBox(
                      label: 'Panellerdeki Toplam Hasar',
                      value: '$totalFaulty Adet tespit edildi.',
                      valueColor: totalFaulty > 0 ? red : teal,
                      boldFont: boldFont,
                      regularFont: regularFont,
                    ),
                  ),
                  pw.SizedBox(width: 12),
                  pw.Expanded(
                    child: _summaryMetricBox(
                      label: 'Toplam Taranan Panel Sayısı',
                      value: '$totalScanned Adet.',
                      valueColor: teal,
                      boldFont: boldFont,
                      regularFont: regularFont,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: borderCol),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Text(
                'Saha: ${project.projectName}  |  Yapı: 1 Masa = ${project.rowsPerTable} Sıra  |  '
                'Numaralandırma: ${numberingMode.label}',
                style: pw.TextStyle(font: regularFont, fontSize: 9, color: slate),
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'Tespit Edilen Arızalı Panellerin Konumu',
              style: pw.TextStyle(
                font: boldFont,
                fontSize: 13,
                color: teal,
              ),
            ),
            pw.SizedBox(height: 8),
            if (summaryFaults.isEmpty)
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(14),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromHex('#F8FAFC'),
                  border: pw.Border.all(color: borderCol),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Text(
                  totalScanned == 0
                      ? 'ESP32 donanımından alınmış herhangi bir tarama verisi bulunmamaktadır.'
                      : 'ESP32 verilerine göre herhangi bir hotspot/arıza tespit edilmemiştir.',
                  style: pw.TextStyle(font: regularFont, fontSize: 10, color: slate),
                ),
              )
            else
              ...List.generate(summaryFaults.length, (i) {
                final rec = summaryFaults[i];
                final loc = rec.formatLocation(useCumulative: useCum);
                final tempStr = rec.temperatureC != null
                    ? ' • ${rec.temperatureC!.toStringAsFixed(1)} °C'
                    : '';
                final zoneStr = rec.hotspotZone != HotspotZone.unknown
                    ? ' • ${rec.hotspotZone.label}'
                    : '';
                final sdBadge = rec.syncedFromSd ? ' [SD Sync]' : '';
                return pw.Container(
                  margin: const pw.EdgeInsets.only(bottom: 5),
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: pw.BoxDecoration(
                    color: i.isEven ? redBg : PdfColors.white,
                    border: pw.Border.all(color: borderCol, width: 0.5),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Expanded(
                        child: pw.Text(
                          '${i + 1}. Bozuk: $loc$sdBadge',
                          style: pw.TextStyle(
                            font: boldFont,
                            fontSize: 9.5,
                            color: PdfColors.black,
                          ),
                        ),
                      ),
                      pw.Text(
                        '$zoneStr$tempStr',
                        style: pw.TextStyle(
                          font: regularFont,
                          fontSize: 9,
                          color: red,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            pw.SizedBox(height: 14),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#FFF7ED'),
                border: pw.Border(
                  left: pw.BorderSide(
                    color: PdfColor.fromHex('#C2410C'),
                    width: 3,
                  ),
                ),
              ),
              child: pw.Text(
                'Veri Doğruluğu Notu: Bu PDF raporuna yalnızca ESP32 donanımı '
                'üzerinden gelen gerçek veriler işlenmiştir; donanımdan gelmeyen '
                'veya test amaçlı kayıtlar rapora dahil edilmemiştir.',
                style: pw.TextStyle(
                  font: regularFont,
                  fontSize: 8.5,
                  color: PdfColor.fromHex('#7C2D12'),
                ),
              ),
            ),
          ];
        },
      ),
    );

    // 2. Bölüm: Ek PDF Sayfaları (Isı Haritaları) — RAM dostu sayfa sayfa akış!
    var offset = 0;
    var globalFaultIndex = 0;
    while (offset < totalFaulty) {
      final pageItems = await db.getFaultyEsp32ScansPaged(
        sessionId,
        limit: _faultsPerGalleryPage,
        offset: offset,
      );
      if (pageItems.isEmpty) break;

      onProgress?.call(
        'Termal görseller ekleniyor (${offset + 1}–${offset + pageItems.length} / $totalFaulty)...',
      );

      // Bu sayfadaki hazır küçük .png dosyalarını diskten oku
      final imageCards = <_PdfThermalCardData>[];
      for (final rec in pageItems) {
        globalFaultIndex++;
        pw.MemoryImage? memImg;
        final imgPath = rec.thermalImagePath;
        if (imgPath != null && imgPath.isNotEmpty) {
          final f = File(imgPath);
          if (await f.exists()) {
            final bytes = await f.readAsBytes();
            if (bytes.isNotEmpty) {
              memImg = pw.MemoryImage(bytes);
            }
          }
        }
        imageCards.add(
          _PdfThermalCardData(
            orderNo: globalFaultIndex,
            record: rec,
            image: memImg,
          ),
        );
      }

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (ctx) {
            generatedPages++;
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _buildHeader(
                  teal: teal,
                  boldFont: boldFont,
                  regularFont: regularFont,
                  title: '$reportTitle — Isı Haritaları (Ek)',
                  dateStr: reportDateDisplay,
                  siteCode: project.siteCode,
                ),
                pw.SizedBox(height: 12),
                pw.Expanded(
                  child: pw.Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: imageCards.map((item) {
                      final rec = item.record;
                      final loc = rec.formatLocation(useCumulative: useCum);
                      final tempText = rec.temperatureC != null
                          ? '${rec.temperatureC!.toStringAsFixed(1)} °C'
                          : 'N/A';
                      return pw.Container(
                        width: 266,
                        height: 215,
                        padding: const pw.EdgeInsets.all(8),
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(color: borderCol, width: 1),
                          borderRadius: pw.BorderRadius.circular(6),
                        ),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Row(
                              mainAxisAlignment:
                                  pw.MainAxisAlignment.spaceBetween,
                              children: [
                                pw.Text(
                                  '${item.orderNo}. Arıza',
                                  style: pw.TextStyle(
                                    font: boldFont,
                                    fontSize: 9.5,
                                    color: red,
                                  ),
                                ),
                                pw.Text(
                                  tempText,
                                  style: pw.TextStyle(
                                    font: boldFont,
                                    fontSize: 9.5,
                                    color: red,
                                  ),
                                ),
                              ],
                            ),
                            pw.SizedBox(height: 2),
                            pw.Text(
                              loc,
                              style: pw.TextStyle(
                                font: boldFont,
                                fontSize: 8.5,
                                color: PdfColors.black,
                              ),
                            ),
                            pw.Text(
                              'Bölge: ${rec.hotspotZone.label}  •  Yön: ${rec.direction.shortLabel}',
                              style: pw.TextStyle(
                                font: regularFont,
                                fontSize: 7.5,
                                color: slate,
                              ),
                            ),
                            pw.SizedBox(height: 6),
                            pw.Expanded(
                              child: pw.Container(
                                width: double.infinity,
                                decoration: pw.BoxDecoration(
                                  color: PdfColor.fromHex('#0F172A'),
                                  borderRadius: pw.BorderRadius.circular(4),
                                ),
                                child: item.image != null
                                    ? pw.Image(
                                        item.image!,
                                        fit: pw.BoxFit.contain,
                                      )
                                    : pw.Center(
                                        child: pw.Text(
                                          'Termal görsel kaydı bulunamadı',
                                          style: pw.TextStyle(
                                            font: regularFont,
                                            fontSize: 8,
                                            color: PdfColors.white,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
                pw.SizedBox(height: 6),
                _buildFooter(ctx, slate, regularFont),
              ],
            );
          },
        ),
      );

      offset += pageItems.length;
      // Sayfa tamamlandığında byte referanslarını hemen bırak
      imageCards.clear();
    }

    onProgress?.call('PDF dosyası kaydediliyor...');
    final bytes = await doc.save();
    final docDir = await getApplicationDocumentsDirectory();
    final reportsDir = Directory(p.join(docDir.path, 'cim_enerji_raporlar'));
    if (!await reportsDir.exists()) {
      await reportsDir.create(recursive: true);
    }
    final safeTitle = reportTitle
        .toLowerCase()
        .replaceAll('ı', 'i')
        .replaceAll('İ', 'i')
        .replaceAll('ğ', 'g')
        .replaceAll('ü', 'u')
        .replaceAll('ş', 's')
        .replaceAll('ö', 'o')
        .replaceAll('ç', 'c')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final fileName =
        '${safeTitle}_${DateTime.now().millisecondsSinceEpoch}.pdf';
    final file = File(p.join(reportsDir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);

    return PdfReportResult(
      filePath: file.path,
      totalScannedEsp32: totalScanned,
      totalFaultyEsp32: totalFaulty,
      excludedSimulatedCount: excludedSimulatedCount,
      pageCount: generatedPages,
    );
  }

  pw.Widget _buildHeader({
    required PdfColor teal,
    required pw.Font boldFont,
    required pw.Font regularFont,
    required String title,
    required String dateStr,
    required String siteCode,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 8),
      decoration: pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: teal, width: 2),
        ),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'CİM ENERJİ • TERMAL ANALİZ RAPORU',
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: 9,
                  color: teal,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                title,
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: 16,
                  color: PdfColors.black,
                ),
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                'Tarih: $dateStr',
                style: pw.TextStyle(font: boldFont, fontSize: 10),
              ),
              pw.Text(
                'Saha Kodu: $siteCode',
                style: pw.TextStyle(
                  font: regularFont,
                  fontSize: 8.5,
                  color: PdfColor.fromHex('#475569'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  pw.Widget _summaryMetricBox({
    required String label,
    required String value,
    required PdfColor valueColor,
    required pw.Font boldFont,
    required pw.Font regularFont,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            font: regularFont,
            fontSize: 9,
            color: PdfColor.fromHex('#475569'),
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          value,
          style: pw.TextStyle(
            font: boldFont,
            fontSize: 12.5,
            color: valueColor,
          ),
        ),
      ],
    );
  }

  pw.Widget _buildFooter(
    pw.Context ctx,
    PdfColor slate,
    pw.Font regularFont,
  ) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          top: pw.BorderSide(color: PdfColors.grey300, width: 0.6),
        ),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Cim Enerji – Güneş Paneli Termal Analiz Robotu',
            style: pw.TextStyle(font: regularFont, fontSize: 8, color: slate),
          ),
          pw.Text(
            'Sayfa ${ctx.pageNumber} / ${ctx.pagesCount}',
            style: pw.TextStyle(font: regularFont, fontSize: 8, color: slate),
          ),
        ],
      ),
    );
  }
}

class _PdfThermalCardData {
  final int orderNo;
  final PanelScanRecord record;
  final pw.MemoryImage? image;

  const _PdfThermalCardData({
    required this.orderNo,
    required this.record,
    required this.image,
  });
}
