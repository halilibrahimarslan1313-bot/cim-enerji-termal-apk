import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ges_project.dart';
import '../models/scan_record.dart';
import '../theme/app_theme.dart';

/// Kırmızı işaretli (veya taranmış) panele dokunulduğunda açılan
/// anlık termal inceleme penceresi.
class ThermalDetailDialog extends StatelessWidget {
  final PanelScanRecord record;
  final bool useCumulative;

  const ThermalDetailDialog({
    super.key,
    required this.record,
    required this.useCumulative,
  });

  @override
  Widget build(BuildContext context) {
    final isFault = record.status == PanelStatus.faulty;
    final loc = record.formatLocation(useCumulative: useCumulative);
    final timeStr = DateFormat('dd.MM.yyyy HH:mm:ss').format(record.scannedAt);
    final hasImage = record.thermalImagePath != null &&
        record.thermalImagePath!.isNotEmpty &&
        File(record.thermalImagePath!).existsSync();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: isFault
                          ? AppColors.panelFaultFill
                          : AppColors.panelOkFill,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isFault
                          ? Icons.local_fire_department_rounded
                          : Icons.check_circle_rounded,
                      color: isFault ? AppColors.panelFault : AppColors.panelOk,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          loc,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          record.status.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: isFault
                                ? AppColors.panelFault
                                : (record.status == PanelStatus.ok
                                    ? AppColors.panelOk
                                    : AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _infoChip(
                    icon: Icons.thermostat_rounded,
                    label: 'Sıcaklık',
                    value: record.temperatureC != null
                        ? '${record.temperatureC!.toStringAsFixed(1)} °C'
                        : 'Ölçüm yok',
                    highlight: isFault,
                  ),
                  if (record.ambientTempC != null)
                    _infoChip(
                      icon: Icons.wb_sunny_outlined,
                      label: 'Ortam',
                      value: '${record.ambientTempC!.toStringAsFixed(1)} °C',
                    ),
                  if (record.deltaTempC != null)
                    _infoChip(
                      icon: Icons.trending_up_rounded,
                      label: 'ΔT Fark',
                      value: '+${record.deltaTempC!.toStringAsFixed(1)} °C',
                      highlight: record.deltaTempC! >= 15,
                    ),
                  _infoChip(
                    icon: Icons.vertical_align_center_rounded,
                    label: 'Arıza Bölgesi',
                    value: record.hotspotZone.label,
                  ),
                  _infoChip(
                    icon: Icons.swap_horiz_rounded,
                    label: 'Robot Yönü',
                    value: record.direction.shortLabel,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Veri kaynağı rozeti
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: record.fromEsp32
                      ? const Color(0xFFE6F4F1)
                      : const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: record.fromEsp32
                        ? AppColors.primaryTeal
                        : AppColors.warning,
                  ),
                ),
                child: Text(
                  record.fromEsp32
                      ? (record.syncedFromSd
                          ? 'Kaynak: ESP32 Donanımı (SD Karttan Eşitlendi) • PDF raporuna dahil edilir.'
                          : 'Kaynak: ESP32 Donanımı • PDF raporuna dahil edilir.')
                      : 'Kaynak: Önizleme / Test Simülasyonu • PDF raporuna DAHİL EDİLMEZ.',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: record.fromEsp32
                        ? AppColors.primaryTealDark
                        : const Color(0xFF9A3412),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (hasImage) ...[
                const Text(
                  'Termal Isı Haritası (Üst / Orta / Alt yönü korunmuştur)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 210,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            maxScale: 4.0,
                            child: Image.file(
                              File(record.thermalImagePath!),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        const Positioned(
                          top: 6,
                          left: 8,
                          child: _ZoneTag('ÜST'),
                        ),
                        const Positioned(
                          top: 96,
                          left: 8,
                          child: _ZoneTag('ORTA'),
                        ),
                        const Positioned(
                          bottom: 6,
                          left: 8,
                          child: _ZoneTag('ALT'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Kaydedilen dosya: ${record.thermalImagePath!.split('/').last}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppColors.textSecondary,
                  ),
                ),
              ] else if (isFault)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Bu panel için henüz termal .png görüntüsü kaydedilmemiş.',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                'Kayıt Zamanı: $timeStr',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoChip({
    required IconData icon,
    required String label,
    required String value,
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: highlight ? AppColors.panelFaultFill : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: highlight ? AppColors.panelFault : AppColors.primaryTeal,
          ),
          const SizedBox(width: 5),
          Text(
            '$label: ',
            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: highlight ? AppColors.panelFault : AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoneTag extends StatelessWidget {
  final String text;
  const _ZoneTag(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
