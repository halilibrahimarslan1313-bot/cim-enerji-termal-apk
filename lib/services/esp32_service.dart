import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/esp32_status.dart';
import '../models/ges_project.dart';
import '../models/scan_record.dart';

class Esp32IncomingPanelEvent {
  final int? globalRow;
  final int panelIndexInRow;
  final PanelStatus status;
  final double? temperatureC;
  final double? ambientTempC;
  final HotspotZone hotspotZone;
  final List<List<double>>? thermalMatrix;
  final String? thermalImageUrl;
  final bool syncedFromSd;
  final DateTime timestamp;

  const Esp32IncomingPanelEvent({
    this.globalRow,
    required this.panelIndexInRow,
    required this.status,
    this.temperatureC,
    this.ambientTempC,
    this.hotspotZone = HotspotZone.unknown,
    this.thermalMatrix,
    this.thermalImageUrl,
    this.syncedFromSd = false,
    required this.timestamp,
  });

  factory Esp32IncomingPanelEvent.fromJson(
    Map<String, dynamic> json, {
    bool syncedFromSd = false,
  }) {
    final rawMatrix = json['thermalMatrix'] ?? json['matrix'];
    List<List<double>>? matrix;
    if (rawMatrix is List && rawMatrix.isNotEmpty) {
      matrix = rawMatrix
          .whereType<List>()
          .map(
            (row) => row
                .map((e) => (e is num) ? e.toDouble() : (double.tryParse('$e') ?? 0))
                .toList(),
          )
          .toList();
    }

    final statusStr = json['status']?.toString() ??
        (json['fault'] == true || json['hotspot'] == true ? 'faulty' : 'ok');

    return Esp32IncomingPanelEvent(
      globalRow: (json['row'] ?? json['globalRow']) is num
          ? ((json['row'] ?? json['globalRow']) as num).toInt()
          : int.tryParse('${json['row'] ?? json['globalRow'] ?? ''}'),
      panelIndexInRow: ((json['panel'] ?? json['panelIndex'] ?? 1) as num).toInt(),
      status: PanelStatusX.fromCode(statusStr),
      temperatureC: _toDouble(json['temperatureC'] ?? json['temp'] ?? json['maxTemp']),
      ambientTempC: _toDouble(json['ambientTempC'] ?? json['ambient']),
      hotspotZone: HotspotZoneX.fromCode(
        (json['hotspotZone'] ?? json['zone'])?.toString(),
      ),
      thermalMatrix: matrix,
      thermalImageUrl: json['thermalUrl']?.toString(),
      syncedFromSd: syncedFromSd || json['fromSd'] == true,
      timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class Esp32PollResponse {
  final Esp32Status status;
  final List<Esp32IncomingPanelEvent> events;

  const Esp32PollResponse({
    required this.status,
    required this.events,
  });
}

/// ESP32 (ESP32_Ustoz_AP / 192.168.4.1) yerel HTTP istemcisi.
/// Protokol ayrıntıları: `docs/ESP32_PROTOKOL.md`.
class Esp32Service {
  final http.Client _client = http.Client();
  static const Duration _timeout = Duration(milliseconds: 2500);

  /// 5 saniye güvenlik kuralı için canlılık sinyali (watchdog heartbeat).
  Future<bool> sendHeartbeat(String baseUrl) async {
    try {
      final resp = await _client
          .get(Uri.parse('$baseUrl/ping'))
          .timeout(_timeout);
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<Esp32PollResponse> fetchStatus(
    String baseUrl, {
    required String ipAddress,
    required String ssid,
  }) async {
    final resp = await _client
        .get(Uri.parse('$baseUrl/status'))
        .timeout(_timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('ESP32 HTTP ${resp.statusCode}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;

    final status = Esp32Status(
      connected: true,
      ipAddress: ipAddress,
      ssid: ssid,
      runState: RobotRunStateX.fromString(data['state']?.toString()),
      sensor1CountCm: _toDouble(data['sensor1_cm'] ?? data['sensor1Cm']),
      sensor2SafetyCm: _toDouble(data['sensor2_cm'] ?? data['sensor2Cm']),
      batteryPercent: _toDouble(data['battery'] ?? data['batteryPercent']),
      sdPendingCount: (data['sdPending'] ?? data['sd_pending']) is num
          ? ((data['sdPending'] ?? data['sd_pending']) as num).toInt()
          : null,
      currentPanelFromEsp: (data['currentPanel'] ?? data['panel']) is num
          ? ((data['currentPanel'] ?? data['panel']) as num).toInt()
          : null,
      lastHeartbeat: DateTime.now(),
    );

    final events = <Esp32IncomingPanelEvent>[];
    final rawEvents = data['events'] ?? data['panels'];
    if (rawEvents is List) {
      for (final item in rawEvents) {
        if (item is Map<String, dynamic>) {
          events.add(Esp32IncomingPanelEvent.fromJson(item));
        } else if (item is Map) {
          events.add(
            Esp32IncomingPanelEvent.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    } else if (data['lastPanel'] is Map) {
      events.add(
        Esp32IncomingPanelEvent.fromJson(
          Map<String, dynamic>.from(data['lastPanel'] as Map),
        ),
      );
    }

    return Esp32PollResponse(status: status, events: events);
  }

  Future<bool> startScan(
    String baseUrl, {
    required int globalRow,
    required int startPanel,
    required int totalPanelsInRow,
    required ScanDirection direction,
  }) async {
    final resp = await _client
        .post(
          Uri.parse('$baseUrl/start'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'row': globalRow,
            'startPanel': startPanel,
            'totalPanels': totalPanelsInRow,
            'direction': direction.code,
          }),
        )
        .timeout(_timeout);
    return resp.statusCode >= 200 && resp.statusCode < 300;
  }

  Future<bool> stopScan(String baseUrl) async {
    final resp = await _client
        .post(Uri.parse('$baseUrl/stop'))
        .timeout(_timeout);
    return resp.statusCode >= 200 && resp.statusCode < 300;
  }

  /// Wi-Fi kopması sonrası ESP32 SD kartında biriken eksik panel verilerini ister.
  Future<List<Esp32IncomingPanelEvent>> syncMissingPanels(
    String baseUrl, {
    required List<Map<String, int>> missingTargets,
  }) async {
    final resp = await _client
        .post(
          Uri.parse('$baseUrl/sync'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'missing': missingTargets}),
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('SD eşitleme başarısız (HTTP ${resp.statusCode})');
    }
    final decoded = jsonDecode(resp.body);
    final rawList = decoded is Map
        ? (decoded['records'] ?? decoded['panels'] ?? const [])
        : (decoded is List ? decoded : const []);

    final out = <Esp32IncomingPanelEvent>[];
    for (final item in rawList as List) {
      if (item is Map<String, dynamic>) {
        out.add(Esp32IncomingPanelEvent.fromJson(item, syncedFromSd: true));
      } else if (item is Map) {
        out.add(
          Esp32IncomingPanelEvent.fromJson(
            Map<String, dynamic>.from(item),
            syncedFromSd: true,
          ),
        );
      }
    }
    return out;
  }

  Future<Uint8List?> downloadThermalPng(String baseUrl, String pathOrUrl) async {
    try {
      final uri = pathOrUrl.startsWith('http')
          ? Uri.parse(pathOrUrl)
          : Uri.parse('$baseUrl${pathOrUrl.startsWith('/') ? '' : '/'}$pathOrUrl');
      final resp = await _client.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return resp.bodyBytes;
      }
    } catch (_) {}
    return null;
  }

  void dispose() {
    _client.close();
  }
}

double? _toDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}
