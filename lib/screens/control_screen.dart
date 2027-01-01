import 'package:material_ui/material_ui.dart';

import '../models/esp32_status.dart';
import '../models/ges_project.dart';
import '../services/app_controller.dart';
import '../theme/app_theme.dart';

/// Kontrol Sekmesi:
/// - "1 masa kaç sıralı?" (1–4) ve numaralandırma modu ayarları
/// - Robot başlat/durdur ve seçili başlangıç/yön özeti
/// - 2 Lazer Mesafe Sensörü canlı değerleri ve güvenlik kuralları
/// - 5 saniye bağlantı kopma güvenlik kuralı göstergesi
/// - Yalnızca arayüz önizleme amaçlı simülasyon butonu (PDF raporuna girmez)
class ControlScreen extends StatelessWidget {
  final AppController controller;

  const ControlScreen({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final st = c.espStatus;
    final proj = c.project;
    final activeMapping = c.activeRow != null
        ? resolveTableAndRow(c.activeRow!, proj.rowsPerTable)
        : null;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // 1. Aktif Görev & Robot Kontrolü
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.smart_toy_rounded,
                        color: AppColors.primaryTeal),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Robot Kontrol ve Konum Takibi',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _statusBadge(st),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  activeMapping != null && c.activePanelInRow != null
                      ? 'Seçili Başlangıç: ${activeMapping.formatWithPanel(proj.displayPanelNumber(c.activeRow!, c.activePanelInRow!, proj.numberingMode))}'
                      : 'Harita üzerinden bir panele 2 sn basılı tutup başlangıç noktası seçin.',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Hareket Yönü: ${c.activeDirection.label}  •  '
                  'ESP32 Sıra Bağımsız Takip Aktif',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => c.startRobotScan(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.panelOk,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Taramayı Başlat'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => c.stopRobotScan(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.danger,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('Acil Durdur'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 2. Masa ve Sıra Yapısı Tanımlama (Teknik Şartname Bölüm 4)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.table_rows_rounded,
                        color: AppColors.primaryTeal),
                    SizedBox(width: 8),
                    Text(
                      'Masa ve Sıra Yapısı Tanımlama',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  '1 masa kaç sıralı?',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [1, 2, 3, 4].map((count) {
                    final selected = proj.rowsPerTable == count;
                    return ChoiceChip(
                      label: Text('$count Sıralı'),
                      selected: selected,
                      selectedColor:
                          AppColors.primaryTeal.withValues(alpha: 0.2),
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? AppColors.primaryTeal
                            : AppColors.textPrimary,
                      ),
                      onSelected: (_) => c.setRowsPerTable(count),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Text(
                  'Örnek Kural: ${proj.rowsPerTable} sıralı masalarda ${proj.rowsPerTable + 1}. sıra '
                  'doğrudan "2. Masa, 1. Sıra" olarak kaydedilir.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const Divider(height: 22),
                const Text(
                  'Panel Numaralandırma Modu',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: NumberingMode.values.map((mode) {
                    final selected = proj.numberingMode == mode;
                    return ChoiceChip(
                      label: Text(mode.label),
                      selected: selected,
                      selectedColor: AppColors.syncBlue.withValues(alpha: 0.18),
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        color: selected
                            ? AppColors.syncBlue
                            : AppColors.textPrimary,
                      ),
                      onSelected: (_) => c.setNumberingMode(mode),
                    );
                  }).toList(),
                ),
                const Divider(height: 22),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Sağdan-sola dönüşte termal görüntüyü yatay düzelt',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Üst / Orta / Alt dikey yönü robot dönüşlerinden etkilenmeden korunur.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: c.settings.flipThermalWhenRtl,
                  onChanged: (val) => c.updateSettings(
                    c.settings.copyWith(flipThermalWhenRtl: val),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 3. Lazer Mesafe Sensörleri ve Güvenlik Kuralları (Bölüm 5)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.sensors_rounded, color: AppColors.primaryTeal),
                    SizedBox(width: 8),
                    Text(
                      'Lazer Mesafe Sensörleri ve Güvenlik',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _sensorRow(
                  title: '1. Sensör (Sayım Sensörü)',
                  rule: '1 cm – 2 cm arası boşluk = +1 panel sayılır',
                  valueCm: st.sensor1CountCm,
                  evaluation:
                      LaserSensorRules.evaluateCountSensor(st.sensor1CountCm),
                  alert: false,
                ),
                const SizedBox(height: 8),
                _sensorRow(
                  title: '2. Sensör (Ön Güvenlik Sensörü)',
                  rule: '2,5 cm ve üzeri = Düşme tehlikesi, robot derhal durur',
                  valueCm: st.sensor2SafetyCm,
                  evaluation:
                      LaserSensorRules.evaluateSafetySensor(st.sensor2SafetyCm),
                  alert:
                      LaserSensorRules.isDropHazardDetected(st.sensor2SafetyCm),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.timer_outlined,
                          size: 18, color: AppColors.primaryTeal),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '5 Saniye Kuralı: Telefon kapanır veya bağlantı 5 saniyeden uzun kesilirse '
                          'robot güvenlik amacıyla otomatik durur; tüm veriler SQLite veritabanına anlık yazılır.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 4. Sadece Arayüz Test / Önizleme Modu (PDF'e GİRMEZ)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.science_outlined, color: AppColors.warning),
                    SizedBox(width: 8),
                    Text(
                      'Arayüz Önizleme / Test Modu',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'ESP32 donanımı bağlı değilken harita renklerini, termal detay '
                  'penceresini ve 2 saniye basılı tutma jestini denemek için örnek '
                  'veri yükler. Bu kayıtlar PDF raporuna kesinlikle DAHİL EDİLMEZ.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: c.hasLoadedProject
                      ? () async {
                          await c.addPreviewSimulationDemo();
                          c.setTab(AppTab.mapReport);
                        }
                      : null,
                  icon: const Icon(Icons.preview_rounded),
                  label: Text(
                    c.hasLoadedProject
                        ? 'Örnek Önizleme Verisi Yükle (PDF Hariç)'
                        : 'Önce Saha / AutoCAD Dosyası Yükleyin',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusBadge(Esp32Status st) {
    final bg = st.isSafetyTriggered
        ? AppColors.panelFaultFill
        : (st.connected ? AppColors.panelOkFill : const Color(0xFFE2E8F0));
    final fg = st.isSafetyTriggered
        ? AppColors.panelFault
        : (st.connected ? AppColors.panelOk : AppColors.textSecondary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        st.runState.label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }

  Widget _sensorRow({
    required String title,
    required String rule,
    required double? valueCm,
    required String evaluation,
    required bool alert,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: alert ? AppColors.panelFaultFill : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: alert ? AppColors.panelFault : AppColors.border,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: alert ? AppColors.panelFault : AppColors.textPrimary,
                  ),
                ),
                Text(
                  rule,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  evaluation,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: alert ? AppColors.panelFault : AppColors.primaryTeal,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: alert ? AppColors.panelFault : AppColors.border,
              ),
            ),
            child: Text(
              valueCm != null ? '${valueCm.toStringAsFixed(1)} cm' : '-- cm',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: alert ? AppColors.panelFault : AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
