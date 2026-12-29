import 'package:material_ui/material_ui.dart';

import '../services/app_controller.dart';
import '../theme/app_theme.dart';

/// Bağlantı Sekmesi:
/// - Konum, Wi-Fi ve dosya izinleri kontrolü
/// - Çevredeki Wi-Fi ağlarını tarama (`ESP32_Ustoz_AP`)
/// - İnternet bağlantısı olmasa bile yerel trafiği `192.168.4.1` adresine yönlendirme
/// - ESP32 bağlantı ayarları ve SD kart eksik veri eşitleme
class ConnectionScreen extends StatefulWidget {
  final AppController controller;

  const ConnectionScreen({super.key, required this.controller});

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  late final TextEditingController _ssidCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _ipCtrl;
  late final TextEditingController _portCtrl;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _ssidCtrl = TextEditingController(text: s.esp32Ssid);
    _passCtrl = TextEditingController(text: s.esp32Password);
    _ipCtrl = TextEditingController(text: s.esp32Ip);
    _portCtrl = TextEditingController(text: s.esp32Port.toString());
  }

  @override
  void dispose() {
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    final port = int.tryParse(_portCtrl.text.trim()) ?? 80;
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(
        esp32Ssid: _ssidCtrl.text.trim().isEmpty
            ? 'ESP32_Ustoz_AP'
            : _ssidCtrl.text.trim(),
        esp32Password: _passCtrl.text,
        esp32Ip: _ipCtrl.text.trim().isEmpty
            ? '192.168.4.1'
            : _ipCtrl.text.trim(),
        esp32Port: port,
      ),
    );
    widget.controller.showMessage('ESP32 bağlantı ayarları kaydedildi.');
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final st = c.espStatus;
    final perm = c.permissionReport;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // 1. Bağlantı Durumu Özeti
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      st.connected
                          ? Icons.wifi_tethering_rounded
                          : Icons.wifi_off_rounded,
                      color: st.connected
                          ? AppColors.panelOk
                          : AppColors.panelFault,
                      size: 26,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.connected
                                ? 'ESP32 Bağlantısı Aktif'
                                : 'ESP32 Bağlı Değil',
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Hedef: ${c.settings.esp32Ssid} (${c.settings.baseUrl})'
                            '${c.currentWifiSsid != null ? ' • Mevcut Wi-Fi: ${c.currentWifiSsid}' : ''}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (st.batteryPercent != null || st.sdPendingCount != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Wrap(
                      spacing: 10,
                      children: [
                        if (st.batteryPercent != null)
                          Chip(
                            avatar: const Icon(Icons.battery_charging_full,
                                size: 16),
                            label: Text(
                                'Robot Pil: %${st.batteryPercent!.round()}'),
                          ),
                        if (st.sdPendingCount != null)
                          Chip(
                            avatar: const Icon(Icons.sd_card_rounded, size: 16),
                            label: Text(
                                'SD Bekleyen: ${st.sdPendingCount} kayıt'),
                          ),
                      ],
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () => c.connectToEspWifi(
                        ssid: _ssidCtrl.text.trim(),
                        password: _passCtrl.text,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryTeal,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.link_rounded),
                      label: const Text('ESP32 Ağına Bağlan'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => c.bindCurrentWifi(),
                      icon: const Icon(Icons.alt_route_rounded),
                      label: const Text('Mevcut Wi-Fi Trafiğini Yönlendir'),
                    ),
                    if (c.isWifiBound)
                      TextButton.icon(
                        onPressed: () => c.unbindWifi(),
                        icon: const Icon(Icons.link_off_rounded),
                        label: const Text('Yönlendirmeyi Kapat'),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => c.pollEsp32Once(),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Bağlantıyı Test Et'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 2. İzinler (Konum, Wi-Fi, Dosya)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.verified_user_outlined,
                        color: AppColors.primaryTeal),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Cihaz İzinleri',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => c.requestPermissions(),
                      child: const Text('İzinleri İste'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _permChip('Konum', perm?.locationGranted ?? false),
                    _permChip('Yakın Wi-Fi', perm?.nearbyWifiGranted ?? false),
                    _permChip('Dosya/Depolama', perm?.storageGranted ?? false),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 3. Çevredeki Wi-Fi Ağları Taraması
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.radar_rounded,
                        color: AppColors.primaryTeal),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Çevredeki Wi-Fi Ağları',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed:
                          c.isScanningWifi ? null : () => c.scanWifiNetworks(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.syncBlue,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.wifi_find_rounded, size: 17),
                      label: Text(
                        c.isScanningWifi ? 'Taranıyor...' : 'Ağları Tara',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (c.scannedNetworks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Henüz tarama yapılmadı. "Ağları Tara" butonuna basarak ESP32_Ustoz_AP ağını bulun.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  )
                else
                  ...c.scannedNetworks.map((net) {
                    final isEsp = net.ssid == c.settings.esp32Ssid ||
                        net.ssid.toUpperCase().contains('ESP32');
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isEsp ? Icons.precision_manufacturing : Icons.wifi,
                        color:
                            isEsp ? AppColors.panelOk : AppColors.textSecondary,
                      ),
                      title: Text(
                        net.ssid,
                        style: TextStyle(
                          fontWeight:
                              isEsp ? FontWeight.w700 : FontWeight.w400,
                          color: isEsp
                              ? AppColors.primaryTeal
                              : AppColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        '${net.rssi} dBm • ${net.frequency} MHz'
                        '${net.isSecured ? ' • Şifreli' : ' • Açık'}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: TextButton(
                        onPressed: () {
                          _ssidCtrl.text = net.ssid;
                          c.connectToEspWifi(
                            ssid: net.ssid,
                            password: _passCtrl.text,
                          );
                        },
                        child: const Text('Bağlan'),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 4. ESP32 Ağ Parametreleri
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ESP32 Yerel Ağ Ayarları',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _ssidCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Wi-Fi Ağ Adı (SSID)',
                    hintText: 'ESP32_Ustoz_AP',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Wi-Fi Şifresi (varsa)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _ipCtrl,
                        decoration: const InputDecoration(
                          labelText: 'ESP32 IP Adresi',
                          hintText: '192.168.4.1',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 1,
                      child: TextField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Port',
                          hintText: '80',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton.icon(
                    onPressed: _saveSettings,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.save_rounded, size: 17),
                    label: const Text('Ayarları Kaydet'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 5. Wi-Fi Kopması ve Eksik Veri Eşitleme (SD Kart Sync)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Eksik Veri Tamamlama (SD Kart Sync)',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Haritada eksik (gri) görünen panel sayısı: ${c.missingCount}. '
                  'Bağlantı geri geldiğinde eksik panel numaraları ESP32\'den istenir '
                  've SD karttaki kayıtlarla otomatik doldurulur.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  onPressed: c.isSyncing
                      ? null
                      : () => c.syncMissingPanelsFromEsp32(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.syncBlue,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.sync_rounded),
                  label: Text(
                    c.isSyncing
                        ? 'SD Kart Eşitleniyor...'
                        : 'Eksikleri Eşitle (Sync)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _permChip(String label, bool granted) {
    return Chip(
      avatar: Icon(
        granted ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
        size: 16,
        color: granted ? AppColors.panelOk : AppColors.warning,
      ),
      label: Text(
        '$label: ${granted ? 'İzinli' : 'Gerekli'}',
        style: const TextStyle(fontSize: 11.5),
      ),
    );
  }
}
