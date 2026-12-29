/// Lazer mesafe sensörleri (Teknik Şartname Bölüm 5)
/// - 1. Sensör (Sayım Sensörü): 1 cm – 2 cm arası -> 1 panel sayar
/// - 2. Sensör (Ön Güvenlik Sensörü): 2,5 cm ve üzeri -> Düşme tehlikesi, acil durdur
class LaserSensorRules {
  static const double countMinCm = 1.0;
  static const double countMaxCm = 2.0;
  static const double safetyDropThresholdCm = 2.5;
  static const int watchdogTimeoutSeconds = 5;

  static bool isCountGapDetected(double? distanceCm) {
    if (distanceCm == null) return false;
    return distanceCm >= countMinCm && distanceCm <= countMaxCm;
  }

  static bool isDropHazardDetected(double? distanceCm) {
    if (distanceCm == null) return false;
    return distanceCm >= safetyDropThresholdCm;
  }

  static String evaluateCountSensor(double? distanceCm) {
    if (distanceCm == null) return 'Veri bekleniyor';
    if (isCountGapDetected(distanceCm)) {
      return 'Panel boşluğu algılandı (+1 panel)';
    }
    if (distanceCm < countMinCm) return 'Panel yüzeyi üzerinde';
    return 'Geniş boşluk (${distanceCm.toStringAsFixed(1)} cm)';
  }

  static String evaluateSafetySensor(double? distanceCm) {
    if (distanceCm == null) return 'Veri bekleniyor';
    if (isDropHazardDetected(distanceCm)) {
      return 'TEHLİKE: Sıra sonu boşluğu! Robot durduruldu';
    }
    return 'Güvenli (${distanceCm.toStringAsFixed(1)} cm)';
  }
}

enum RobotRunState {
  idle,
  scanning,
  pausedSafety,
  completedRow,
  connectionLost,
}

extension RobotRunStateX on RobotRunState {
  String get label {
    switch (this) {
      case RobotRunState.idle:
        return 'Beklemede';
      case RobotRunState.scanning:
        return 'Tarama Yapılıyor';
      case RobotRunState.pausedSafety:
        return 'Güvenlik Durdurması';
      case RobotRunState.completedRow:
        return 'Sıra Tamamlandı';
      case RobotRunState.connectionLost:
        return 'Bağlantı Koptu (5 sn Kuralı)';
    }
  }

  static RobotRunState fromString(String? value) {
    switch (value?.toLowerCase()) {
      case 'scanning':
      case 'running':
      case 'active':
        return RobotRunState.scanning;
      case 'paused':
      case 'safety_stop':
      case 'emergency_stop':
      case 'paused_safety':
        return RobotRunState.pausedSafety;
      case 'row_done':
      case 'completed':
      case 'completed_row':
        return RobotRunState.completedRow;
      case 'connection_lost':
      case 'watchdog_stop':
        return RobotRunState.connectionLost;
      default:
        return RobotRunState.idle;
    }
  }
}

class Esp32Status {
  final bool connected;
  final String ipAddress;
  final String ssid;
  final RobotRunState runState;
  final double? sensor1CountCm;
  final double? sensor2SafetyCm;
  final double? batteryPercent;
  final int? sdPendingCount;
  final int? currentPanelFromEsp;
  final DateTime? lastHeartbeat;
  final String? lastError;

  const Esp32Status({
    this.connected = false,
    this.ipAddress = '192.168.4.1',
    this.ssid = 'ESP32_Ustoz_AP',
    this.runState = RobotRunState.idle,
    this.sensor1CountCm,
    this.sensor2SafetyCm,
    this.batteryPercent,
    this.sdPendingCount,
    this.currentPanelFromEsp,
    this.lastHeartbeat,
    this.lastError,
  });

  bool get isSafetyTriggered =>
      LaserSensorRules.isDropHazardDetected(sensor2SafetyCm) ||
      runState == RobotRunState.pausedSafety;

  int get secondsSinceHeartbeat {
    if (lastHeartbeat == null) return 999;
    return DateTime.now().difference(lastHeartbeat!).inSeconds;
  }

  Esp32Status copyWith({
    bool? connected,
    String? ipAddress,
    String? ssid,
    RobotRunState? runState,
    double? sensor1CountCm,
    double? sensor2SafetyCm,
    double? batteryPercent,
    int? sdPendingCount,
    int? currentPanelFromEsp,
    DateTime? lastHeartbeat,
    String? lastError,
    bool clearError = false,
  }) {
    return Esp32Status(
      connected: connected ?? this.connected,
      ipAddress: ipAddress ?? this.ipAddress,
      ssid: ssid ?? this.ssid,
      runState: runState ?? this.runState,
      sensor1CountCm: sensor1CountCm ?? this.sensor1CountCm,
      sensor2SafetyCm: sensor2SafetyCm ?? this.sensor2SafetyCm,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      sdPendingCount: sdPendingCount ?? this.sdPendingCount,
      currentPanelFromEsp: currentPanelFromEsp ?? this.currentPanelFromEsp,
      lastHeartbeat: lastHeartbeat ?? this.lastHeartbeat,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class WifiNetworkInfo {
  final String ssid;
  final String bssid;
  final int rssi;
  final int frequency;
  final String capabilities;

  const WifiNetworkInfo({
    required this.ssid,
    required this.bssid,
    required this.rssi,
    required this.frequency,
    required this.capabilities,
  });

  factory WifiNetworkInfo.fromMap(Map<dynamic, dynamic> map) {
    return WifiNetworkInfo(
      ssid: map['ssid']?.toString() ?? '',
      bssid: map['bssid']?.toString() ?? '',
      rssi: (map['rssi'] as num?)?.toInt() ?? -90,
      frequency: (map['frequency'] as num?)?.toInt() ?? 2412,
      capabilities: map['capabilities']?.toString() ?? '',
    );
  }

  int get signalBars {
    if (rssi >= -55) return 4;
    if (rssi >= -67) return 3;
    if (rssi >= -78) return 2;
    return 1;
  }

  bool get isSecured =>
      capabilities.contains('WPA') ||
      capabilities.contains('WEP') ||
      capabilities.contains('PSK');
}
