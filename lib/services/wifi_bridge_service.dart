import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/esp32_status.dart';

class WifiPermissionReport {
  final bool locationGranted;
  final bool nearbyWifiGranted;
  final bool storageGranted;

  const WifiPermissionReport({
    required this.locationGranted,
    required this.nearbyWifiGranted,
    required this.storageGranted,
  });

  bool get readyForWifiScan => locationGranted || nearbyWifiGranted;
}

class WifiBindResult {
  final bool bound;
  final String? ssid;
  final String message;

  const WifiBindResult({
    required this.bound,
    this.ssid,
    required this.message,
  });
}

class WifiScanResult {
  final bool wifiEnabled;
  final String? currentSsid;
  final List<WifiNetworkInfo> networks;
  final String? error;

  const WifiScanResult({
    required this.wifiEnabled,
    this.currentSsid,
    required this.networks,
    this.error,
  });
}

/// Android native Wi-Fi tarama ve internet olmasa bile yerel trafiği
/// ESP32_Ustoz_AP (192.168.4.1) ağına yönlendirme köprüsü.
class WifiBridgeService {
  static const MethodChannel _channel =
      MethodChannel('com.cimenerji.termal/wifi');

  Future<WifiPermissionReport> requestRequiredPermissions() async {
    final location = await Permission.locationWhenInUse.request();
    PermissionStatus nearby = PermissionStatus.granted;
    try {
      nearby = await Permission.nearbyWifiDevices.request();
    } catch (_) {
      // Android 12 ve altında bu izin gerekmez.
    }
    PermissionStatus storage = PermissionStatus.granted;
    try {
      storage = await Permission.storage.request();
    } catch (_) {}

    return WifiPermissionReport(
      locationGranted: location.isGranted,
      nearbyWifiGranted: nearby.isGranted,
      storageGranted: storage.isGranted || storage.isLimited,
    );
  }

  Future<WifiPermissionReport> checkPermissions() async {
    final location = await Permission.locationWhenInUse.status;
    PermissionStatus nearby = PermissionStatus.granted;
    try {
      nearby = await Permission.nearbyWifiDevices.status;
    } catch (_) {}
    PermissionStatus storage = PermissionStatus.granted;
    try {
      storage = await Permission.storage.status;
    } catch (_) {}

    return WifiPermissionReport(
      locationGranted: location.isGranted,
      nearbyWifiGranted: nearby.isGranted,
      storageGranted: storage.isGranted || storage.isLimited,
    );
  }

  Future<WifiScanResult> scanNetworks() async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>('scanWifiNetworks');
      if (res == null) {
        return const WifiScanResult(
          wifiEnabled: false,
          networks: [],
          error: 'Wi-Fi servisinden yanıt alınamadı.',
        );
      }
      final enabled = res['wifiEnabled'] == true;
      final current = res['currentSsid']?.toString();
      final rawList = res['networks'] as List<dynamic>? ?? const [];
      final networks = rawList
          .whereType<Map<dynamic, dynamic>>()
          .map(WifiNetworkInfo.fromMap)
          .toList();
      return WifiScanResult(
        wifiEnabled: enabled,
        currentSsid: (current == null || current.isEmpty) ? null : current,
        networks: networks,
      );
    } on PlatformException catch (e) {
      return WifiScanResult(
        wifiEnabled: false,
        networks: const [],
        error: e.message ?? e.code,
      );
    } on MissingPluginException {
      return const WifiScanResult(
        wifiEnabled: false,
        networks: [],
        error: 'Yerel Wi-Fi tarama bu platformda desteklenmiyor.',
      );
    }
  }

  Future<String?> getCurrentSsid() async {
    try {
      final ssid = await _channel.invokeMethod<String>('getCurrentWifiSsid');
      return (ssid == null || ssid.isEmpty) ? null : ssid;
    } catch (_) {
      return null;
    }
  }

  Future<WifiBindResult> connectAndBindWifi({
    required String ssid,
    String? password,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>(
        'bindToWifiNetwork',
        {'ssid': ssid, 'password': password ?? ''},
      );
      return WifiBindResult(
        bound: res?['bound'] == true,
        ssid: res?['ssid']?.toString(),
        message: res?['message']?.toString() ?? 'İşlem tamamlandı.',
      );
    } on PlatformException catch (e) {
      return WifiBindResult(
        bound: false,
        message: e.message ?? 'Wi-Fi bağlantısı başarısız.',
      );
    } catch (e) {
      return WifiBindResult(
        bound: false,
        message: 'Hata: $e',
      );
    }
  }

  Future<WifiBindResult> bindCurrentWifi() async {
    try {
      final res =
          await _channel.invokeMapMethod<dynamic, dynamic>('bindCurrentWifi');
      return WifiBindResult(
        bound: res?['bound'] == true,
        ssid: res?['ssid']?.toString(),
        message: res?['message']?.toString() ?? 'Tamamlandı.',
      );
    } catch (e) {
      return WifiBindResult(
        bound: false,
        message: 'Yerel Wi-Fi yönlendirmesi başarısız: $e',
      );
    }
  }

  Future<void> unbind() async {
    try {
      await _channel.invokeMethod('unbindNetwork');
    } catch (_) {}
  }
}
