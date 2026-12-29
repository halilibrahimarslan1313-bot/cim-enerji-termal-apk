class AppSettings {
  final String esp32Ssid;
  final String esp32Password;
  final String esp32Ip;
  final int esp32Port;
  final bool flipThermalWhenRtl;

  const AppSettings({
    this.esp32Ssid = 'ESP32_Ustoz_AP',
    this.esp32Password = '',
    this.esp32Ip = '192.168.4.1',
    this.esp32Port = 80,
    this.flipThermalWhenRtl = true,
  });

  String get baseUrl =>
      esp32Port == 80 ? 'http://$esp32Ip' : 'http://$esp32Ip:$esp32Port';

  AppSettings copyWith({
    String? esp32Ssid,
    String? esp32Password,
    String? esp32Ip,
    int? esp32Port,
    bool? flipThermalWhenRtl,
  }) {
    return AppSettings(
      esp32Ssid: esp32Ssid ?? this.esp32Ssid,
      esp32Password: esp32Password ?? this.esp32Password,
      esp32Ip: esp32Ip ?? this.esp32Ip,
      esp32Port: esp32Port ?? this.esp32Port,
      flipThermalWhenRtl: flipThermalWhenRtl ?? this.flipThermalWhenRtl,
    );
  }
}
