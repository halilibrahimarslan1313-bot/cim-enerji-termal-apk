import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../services/app_controller.dart';
import '../services/pdf_report_service.dart';
import '../theme/app_theme.dart';

/// Gün Sonu A4 PDF Raporu oluşturma, önizleme ve paylaşma penceresi.
/// Başlık ("1. Gün Raporu") ve Tarih ("GG / AA / YYYY") elle girilir.
class PdfExportDialog extends StatefulWidget {
  final AppController controller;

  const PdfExportDialog({super.key, required this.controller});

  @override
  State<PdfExportDialog> createState() => _PdfExportDialogState();
}

class _PdfExportDialogState extends State<PdfExportDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _dateCtrl;

  bool _generating = false;
  String _progressText = '';
  PdfReportResult? _result;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: '1. Gün Raporu');
    _dateCtrl = TextEditingController(
      text: DateFormat('dd / MM / yyyy').format(DateTime.now()),
    );
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final title = _titleCtrl.text.trim().isEmpty
        ? '1. Gün Raporu'
        : _titleCtrl.text.trim();
    final dateStr = _dateCtrl.text.trim().isEmpty
        ? DateFormat('dd / MM / yyyy').format(DateTime.now())
        : _dateCtrl.text.trim();

    setState(() {
      _generating = true;
      _errorText = null;
      _result = null;
      _progressText = 'Hazırlanıyor...';
    });

    try {
      final c = widget.controller;
      final res = await c.pdfService.generateDailyReport(
        db: c.db,
        sessionId: c.sessionId,
        project: c.project,
        reportTitle: title,
        reportDateDisplay: dateStr,
        numberingMode: c.project.numberingMode,
        excludedSimulatedCount: c.simulatedCount,
        onProgress: (text) {
          if (mounted) {
            setState(() => _progressText = text);
          }
        },
      );
      if (mounted) {
        setState(() {
          _result = res;
          _generating = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = 'PDF oluşturulamadı: $e';
          _generating = false;
        });
      }
    }
  }

  Future<void> _sharePdf() async {
    if (_result == null) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(_result!.filePath)],
        text: '${_titleCtrl.text} (${_dateCtrl.text}) - Cim Enerji',
      ),
    );
  }

  Future<void> _printOrPreviewPdf() async {
    if (_result == null) return;
    final bytes = await File(_result!.filePath).readAsBytes();
    await Printing.layoutPdf(
      name: '${_titleCtrl.text}.pdf',
      onLayout: (_) async => bytes,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final espCount = c.esp32OnlyCount;
    final simCount = c.simulatedCount;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.picture_as_pdf_rounded, color: AppColors.primaryTeal),
          SizedBox(width: 8),
          Text(
            'Gün Sonu A4 PDF Raporu',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _titleCtrl,
                enabled: !_generating,
                decoration: const InputDecoration(
                  labelText: 'Rapor Başlığı',
                  hintText: 'Örn: 1. Gün Raporu',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dateCtrl,
                enabled: !_generating,
                decoration: const InputDecoration(
                  labelText: 'Tarih (GG / AA / YYYY)',
                  hintText: 'Örn: 29 / 12 / 2026',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFDBA74)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Veri Doğruluğu Kuralı',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF9A3412),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Rapora yalnızca ESP32 donanımından gelen $espCount kayıt işlenir.'
                      '${simCount > 0 ? ' ($simCount adet test/önizleme kaydı hariç tutulur.)' : ''}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF7C2D12),
                      ),
                    ),
                  ],
                ),
              ),
              if (_generating) ...[
                const SizedBox(height: 14),
                const LinearProgressIndicator(color: AppColors.primaryTeal),
                const SizedBox(height: 6),
                Text(
                  _progressText,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorText!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (_result != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.panelOkFill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.panelOk),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'A4 PDF Raporu Hazır!',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.panelOk,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'ESP32 Taranan: ${_result!.totalScannedEsp32} • '
                        'Arızalı: ${_result!.totalFaultyEsp32} • '
                        'Sayfa: ${_result!.pageCount}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Konum: ${_result!.filePath}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _generating ? null : () => Navigator.pop(context),
          child: const Text('Kapat'),
        ),
        if (_result != null) ...[
          OutlinedButton.icon(
            onPressed: _printOrPreviewPdf,
            icon: const Icon(Icons.preview_rounded, size: 17),
            label: const Text('Önizle / Yazdır'),
          ),
          ElevatedButton.icon(
            onPressed: _sharePdf,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.syncBlue,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.share_rounded, size: 17),
            label: const Text('Paylaş / İndir'),
          ),
        ] else
          ElevatedButton.icon(
            onPressed: _generating ? null : _generate,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryTeal,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
            label: const Text('PDF Oluştur'),
          ),
      ],
    );
  }
}
