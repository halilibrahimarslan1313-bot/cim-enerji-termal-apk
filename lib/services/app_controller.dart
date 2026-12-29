import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../models/esp32_status.dart';
import '../models/ges_project.dart';
import '../models/scan_record.dart';
import 'backup_service.dart';
import 'database_service.dart';
import 'esp32_service.dart';
import 'pdf_report_service.dart';
import 'project_parser_service.dart';
import 'thermal_image_service.dart';
import 'wifi_bridge_service.dart';

enum AppTab {
  mapReport,
  control,
  connection,
}

class AppController extends ChangeNotifier {
  final DatabaseService db = DatabaseService();
  final WifiBridgeService wifiBridge = WifiBridgeService();
  final Esp32Service esp32 = Esp32Service();
  final ThermalImageService thermalService = ThermalImageService();
  final BackupService backupService = BackupService();
  final PdfReportService pdfService = PdfReportService();

  AppTab currentTab = AppTab.mapReport;
  GesProject project = GesProject.defaultEmptySample();
  String sessionId = '';
  AppSettings settings = const AppSettings();
  Esp32Status espStatus = const Esp32Status();
  WifiPermissionReport? permissionReport;
  List<WifiNetworkInfo> scannedNetworks = const [];
  String? currentWifiSsid;
  bool isWifiBound = false;
  bool isScanningWifi = false;
  bool isSyncing = false;
  bool isLoading = true;
  String? statusBanner;

  /// Harita üzerindeki tüm panel tarama sonuçları (`"globalRow:panelIndex"` -> kayıt)
  final Map<String, PanelScanRecord> records = {};

  /// Aktif seçilen başlangıç noktası ve robot hareket yönü
  int? activeRow;
  int? activePanelInRow;
  ScanDirection activeDirection = ScanDirection.rightToLeft;

  /// Son arızalı veya seçilen panel (harita altında göstermek için)
  PanelScanRecord? highlightedFault;

  /// Uygulama açıldığında yarım kalan tarama oturumu bulunursa dialog için saklanır
  ScanSessionInfo? pendingRecoverySession;
  int pendingRecoveryScanCount = 0;

  Timer? _pollTimer;
  Timer? _heartbeatTimer;
  DateTime? _lastSuccessfulEspResponse;
  bool _disposed = false;

  // İstatistikler
  int get totalPanels => project.totalPanels;

  int get scannedOkCount =>
      records.values.where((r) => r.status == PanelStatus.ok).length;

  int get faultyCount =>
      records.values.where((r) => r.status == PanelStatus.faulty).length;

  int get missingCount =>
      records.values.where((r) => r.status == PanelStatus.missing).length;

  int get totalScannedCount => scannedOkCount + faultyCount;

  int get simulatedCount =>
      records.values.where((r) => !r.fromEsp32 && r.status != PanelStatus.unscanned).length;

  int get esp32OnlyCount =>
      records.values.where((r) => r.fromEsp32 && (r.status == PanelStatus.ok || r.status == PanelStatus.faulty)).length;

  Future<void> initialize() async {
    isLoading = true;
    notifyListeners();

    // Kaydedilmiş ayarları yükle
    final savedIp = await db.getPref('esp32_ip');
    final savedSsid = await db.getPref('esp32_ssid');
    final savedPass = await db.getPref('esp32_pass');
    final savedPort = int.tryParse(await db.getPref('esp32_port') ?? '');
    final savedFlip = await db.getPref('flip_rtl');
    settings = AppSettings(
      esp32Ip: savedIp ?? '192.168.4.1',
      esp32Ssid: savedSsid ?? 'ESP32_Ustoz_AP',
      esp32Password: savedPass ?? '',
      esp32Port: savedPort ?? 80,
      flipThermalWhenRtl: savedFlip != 'false',
    );
    espStatus = espStatus.copyWith(
      ipAddress: settings.esp32Ip,
      ssid: settings.esp32Ssid,
    );

    // Örnek saha şablonunu yükle (assets/samples/ornek_ges_saha.json)
    try {
      final raw =
          await rootBundle.loadString('assets/samples/ornek_ges_saha.json');
      project = ProjectParserService.parseFromContent(
        content: raw,
        fileName: 'ornek_ges_saha.json',
      );
    } catch (_) {
      project = GesProject.defaultEmptySample();
    }

    // Yarım kalan oturum kontrolü (Anlık Oturum Kurtarma)
    final incomplete = await db.getLatestIncompleteSession();
    if (incomplete != null) {
      final scanCount = await db.countScansInSession(incomplete.sessionId);
      if (scanCount > 0) {
        pendingRecoverySession = incomplete;
        pendingRecoveryScanCount = scanCount;
      } else {
        await db.markSessionCompleted(incomplete.sessionId);
      }
    }

    if (pendingRecoverySession == null) {
      await _startFreshSession(project);
    } else {
      sessionId = pendingRecoverySession!.sessionId;
    }

    isLoading = false;
    notifyListeners();

    // İzinleri arka planda kontrol et
    unawaited(refreshPermissions());
    _startBackgroundLoops();
  }

  Future<void> _startFreshSession(GesProject targetProject) async {
    sessionId = 'sess_${DateTime.now().millisecondsSinceEpoch}';
    project = targetProject;
    records.clear();
    highlightedFault = null;
    activeRow = targetProject.rows.isNotEmpty
        ? targetProject.rows.first.globalRow
        : null;
    activePanelInRow = activeRow != null
        ? (activeDirection == ScanDirection.rightToLeft
            ? targetProject.rows.first.panelCount
            : 1)
        : null;

    await db.upsertSession(
      ScanSessionInfo(
        sessionId: sessionId,
        projectId: targetProject.id,
        projectJson: targetProject.toJsonString(),
        rowsPerTable: targetProject.rowsPerTable,
        numberingMode: targetProject.numberingMode,
        activeRow: activeRow,
        activePanelInRow: activePanelInRow,
        activeDirection: activeDirection,
        isCompleted: false,
        startedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
  }

  /// "Yarım kalan tarama bulundu, devam edilsin mi?" -> Evet / Devam Et
  Future<void> acceptSessionRecovery() async {
    final info = pendingRecoverySession;
    if (info == null) return;
    pendingRecoverySession = null;

    try {
      final decoded = jsonDecode(info.projectJson) as Map<String, dynamic>;
      project = GesProject.fromJson(decoded).copyWith(
        rowsPerTable: info.rowsPerTable,
        numberingMode: info.numberingMode,
      );
    } catch (_) {
      // Varsayılan proje ile devam et
    }

    sessionId = info.sessionId;
    activeRow = info.activeRow;
    activePanelInRow = info.activePanelInRow;
    activeDirection = info.activeDirection;

    final savedScans = await db.getAllScans(sessionId);
    records.clear();
    for (final rec in savedScans) {
      records[rec.key] = rec;
      if (rec.status == PanelStatus.faulty) {
        highlightedFault = rec;
      }
    }
    statusBanner =
        'Yarım kalan oturum geri yüklendi (${savedScans.length} kayıt).';
    notifyListeners();
  }

  /// "Yarım kalan tarama bulundu, devam edilsin mi?" -> Hayır / Yeni Başla
  Future<void> discardSessionRecovery() async {
    final info = pendingRecoverySession;
    pendingRecoverySession = null;
    if (info != null) {
      await db.markSessionCompleted(info.sessionId);
    }
    await _startFreshSession(project);
    statusBanner = 'Yeni tarama oturumu başlatıldı.';
    notifyListeners();
  }

  void setTab(AppTab tab) {
    currentTab = tab;
    notifyListeners();
  }

  void clearBanner() {
    statusBanner = null;
    notifyListeners();
  }

  void showMessage(String msg) {
    statusBanner = msg;
    notifyListeners();
  }

  /// Dosya Yükle (.json, .csv, .txt)
  Future<String?> pickAndLoadProjectFile() async {
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'GES Sahası Proje Dosyası Seçin',
        type: FileType.custom,
        allowedExtensions: ['json', 'csv', 'txt'],
      );
      if (picked.isEmpty) return null;

      final file = picked.first;
      final content = await file.xFile.readAsString();
      final parsed = ProjectParserService.parseFromContent(
        content: content,
        fileName: file.name,
        fallbackRowsPerTable: project.rowsPerTable,
      );

      // Mevcut oturumu tamamlandı işaretle ve yeni proje ile yeni oturum aç
      if (sessionId.isNotEmpty) {
        await db.markSessionCompleted(sessionId);
      }
      await _startFreshSession(parsed);
      currentTab = AppTab.mapReport;
      statusBanner =
          '${parsed.projectName} yüklendi (${parsed.rows.length} sıra, ${parsed.totalPanels} panel).';
      notifyListeners();
      return statusBanner;
    } catch (e) {
      statusBanner = 'Dosya yükleme hatası: $e';
      notifyListeners();
      return statusBanner;
    }
  }

  Future<void> loadCustomProject(GesProject newProject) async {
    if (sessionId.isNotEmpty) {
      await db.markSessionCompleted(sessionId);
    }
    await _startFreshSession(newProject);
    statusBanner =
        '${newProject.projectName} hazır (${newProject.rows.length} sıra, ${newProject.totalPanels} panel).';
    notifyListeners();
  }

  /// "1 masa kaç sıralı?" ayarını günceller (1..4)
  Future<void> setRowsPerTable(int rowsPerTable) async {
    final safe = rowsPerTable.clamp(1, 4);
    project = project.copyWith(rowsPerTable: safe);

    // Mevcut kayıtların masa/sıra etiketlerini yeni kurala göre güncelle
    final updatedList = <PanelScanRecord>[];
    for (final entry in records.entries.toList()) {
      final mapping = resolveTableAndRow(entry.value.globalRow, safe);
      final updated = entry.value.copyWith(
        tableNumber: mapping.tableNumber,
        rowInTable: mapping.rowInTable,
      );
      records[entry.key] = updated;
      updatedList.add(updated);
    }
    if (updatedList.isNotEmpty) {
      await db.upsertPanelScansBatch(updatedList);
    }
    if (sessionId.isNotEmpty) {
      await db.updateSessionConfig(
        sessionId: sessionId,
        projectJson: project.toJsonString(),
        rowsPerTable: safe,
        numberingMode: project.numberingMode,
      );
    }
    notifyListeners();
  }

  /// Sıra İçi (1,2,3...) veya Kümülatif (21,22...) numaralandırma modu
  Future<void> setNumberingMode(NumberingMode mode) async {
    project = project.copyWith(numberingMode: mode);
    if (sessionId.isNotEmpty) {
      await db.updateSessionConfig(
        sessionId: sessionId,
        projectJson: project.toJsonString(),
        rowsPerTable: project.rowsPerTable,
        numberingMode: mode,
      );
    }
    notifyListeners();
  }

  /// 2 Saniye Basılı Tutma (Jest Kontrolü) veya manuel seçimle başlangıç ve yön belirler.
  Future<void> setStartPointAndDirection({
    required int globalRow,
    required int panelIndexInRow,
    required ScanDirection direction,
  }) async {
    activeRow = globalRow;
    activePanelInRow = panelIndexInRow;
    activeDirection = direction;

    final mapping = resolveTableAndRow(globalRow, project.rowsPerTable);
    final displayNum = project.displayPanelNumber(
      globalRow,
      panelIndexInRow,
      project.numberingMode,
    );
    statusBanner =
        'Başlangıç ayarlandı: ${mapping.formatWithPanel(displayNum)} (${direction.label})';
    notifyListeners();

    if (sessionId.isNotEmpty) {
      await db.upsertSession(
        ScanSessionInfo(
          sessionId: sessionId,
          projectId: project.id,
          projectJson: project.toJsonString(),
          rowsPerTable: project.rowsPerTable,
          numberingMode: project.numberingMode,
          activeRow: activeRow,
          activePanelInRow: activePanelInRow,
          activeDirection: activeDirection,
          isCompleted: false,
          startedAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
    }
  }

  /// İzinleri iste ve kontrol et
  Future<void> requestPermissions() async {
    permissionReport = await wifiBridge.requestRequiredPermissions();
    notifyListeners();
  }

  Future<void> refreshPermissions() async {
    permissionReport = await wifiBridge.checkPermissions();
    currentWifiSsid = await wifiBridge.getCurrentSsid();
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings updated) async {
    settings = updated;
    await db.savePref('esp32_ip', updated.esp32Ip);
    await db.savePref('esp32_ssid', updated.esp32Ssid);
    await db.savePref('esp32_pass', updated.esp32Password);
    await db.savePref('esp32_port', updated.esp32Port.toString());
    await db.savePref('flip_rtl', updated.flipThermalWhenRtl.toString());
    espStatus = espStatus.copyWith(
      ipAddress: updated.esp32Ip,
      ssid: updated.esp32Ssid,
    );
    notifyListeners();
  }

  Future<void> scanWifiNetworks() async {
    isScanningWifi = true;
    notifyListeners();
    final perm = await wifiBridge.requestRequiredPermissions();
    permissionReport = perm;
    final res = await wifiBridge.scanNetworks();
    scannedNetworks = res.networks;
    currentWifiSsid = res.currentSsid ?? currentWifiSsid;
    if (res.error != null) {
      statusBanner = res.error;
    } else if (!res.wifiEnabled) {
      statusBanner = 'Lütfen cihazın Wi-Fi özelliğini açın.';
    } else {
      statusBanner = '${res.networks.length} Wi-Fi ağı bulundu.';
    }
    isScanningWifi = false;
    notifyListeners();
  }

  Future<void> connectToEspWifi({String? ssid, String? password}) async {
    final targetSsid = ssid ?? settings.esp32Ssid;
    final targetPass = password ?? settings.esp32Password;
    final res = await wifiBridge.connectAndBindWifi(
      ssid: targetSsid,
      password: targetPass,
    );
    isWifiBound = res.bound;
    if (res.ssid != null && res.ssid!.isNotEmpty) {
      currentWifiSsid = res.ssid;
    }
    statusBanner = res.message;
    notifyListeners();
    if (res.bound) {
      await pollEsp32Once();
    }
  }

  Future<void> bindCurrentWifi() async {
    final res = await wifiBridge.bindCurrentWifi();
    isWifiBound = res.bound;
    if (res.ssid != null && res.ssid!.isNotEmpty) {
      currentWifiSsid = res.ssid;
    }
    statusBanner = res.message;
    notifyListeners();
    if (res.bound) {
      await pollEsp32Once();
    }
  }

  Future<void> unbindWifi() async {
    await wifiBridge.unbind();
    isWifiBound = false;
    statusBanner = 'Yerel Wi-Fi yönlendirmesi kapatıldı.';
    notifyListeners();
  }

  /// ESP32'den gelen tarama olayını anlık SQLite'a yazar ve küçük PNG'yi diske kaydeder.
  Future<void> ingestIncomingEvent(
    Esp32IncomingPanelEvent event, {
    bool fromEsp32 = true,
  }) async {
    final rowNum = event.globalRow ?? activeRow ?? 1;
    final row = project.rowByNumber(rowNum);
    if (row == null) return;
    final panelInRow = event.panelIndexInRow.clamp(1, row.panelCount);
    final mapping = resolveTableAndRow(rowNum, project.rowsPerTable);
    final cumNum = project.cumulativePanelNumber(rowNum, panelInRow);

    String? savedImgPath;
    var zone = event.hotspotZone;
    var maxTemp = event.temperatureC;

    if (event.status == PanelStatus.faulty) {
      if (event.thermalMatrix != null && event.thermalMatrix!.isNotEmpty) {
        final saved = await thermalService.renderAndSaveMatrix(
          matrix: event.thermalMatrix!,
          sessionId: sessionId,
          globalRow: rowNum,
          panelIndexInRow: panelInRow,
          direction: activeDirection,
          flipHorizontalWhenRtl: settings.flipThermalWhenRtl,
        );
        savedImgPath = saved.filePath;
        if (zone == HotspotZone.unknown) zone = saved.hotspotZone;
        maxTemp ??= saved.maxTempC;
      } else if (event.thermalImageUrl != null &&
          event.thermalImageUrl!.isNotEmpty &&
          fromEsp32) {
        final bytes = await esp32.downloadThermalPng(
          settings.baseUrl,
          event.thermalImageUrl!,
        );
        if (bytes != null && bytes.isNotEmpty) {
          savedImgPath = await thermalService.savePngBytes(
            bytes: bytes,
            sessionId: sessionId,
            globalRow: rowNum,
            panelIndexInRow: panelInRow,
          );
        }
      }
    }

    final record = PanelScanRecord(
      sessionId: sessionId,
      globalRow: rowNum,
      panelIndexInRow: panelInRow,
      cumulativeNumber: cumNum,
      tableNumber: mapping.tableNumber,
      rowInTable: mapping.rowInTable,
      status: event.status,
      temperatureC: maxTemp,
      ambientTempC: event.ambientTempC,
      hotspotZone: zone,
      thermalImagePath: savedImgPath,
      direction: activeDirection,
      fromEsp32: fromEsp32,
      syncedFromSd: event.syncedFromSd,
      scannedAt: event.timestamp,
    );

    records[record.key] = record;
    activeRow = rowNum;
    activePanelInRow = panelInRow;
    if (record.status == PanelStatus.faulty) {
      highlightedFault = record;
    }
    await db.upsertPanelScan(record);

    // ESP32 bağımsız sıra sonu kontrolü:
    final reachedEnd = (activeDirection == ScanDirection.leftToRight &&
            panelInRow >= row.panelCount) ||
        (activeDirection == ScanDirection.rightToLeft && panelInRow <= 1);
    if (reachedEnd && espStatus.runState == RobotRunState.scanning) {
      espStatus = espStatus.copyWith(runState: RobotRunState.completedRow);
      statusBanner =
          '${mapping.shortLabel} tamamlandı (${row.panelCount} panel). Robotu sonraki sıraya taşıyabilirsiniz.';
    }
    notifyListeners();
  }

  /// Robotu seçili sıradan başlatır
  Future<void> startRobotScan() async {
    final rowNum = activeRow ?? (project.rows.isNotEmpty ? project.rows.first.globalRow : null);
    if (rowNum == null) return;
    final row = project.rowByNumber(rowNum);
    if (row == null) return;
    final startP = activePanelInRow ??
        (activeDirection == ScanDirection.rightToLeft ? row.panelCount : 1);

    try {
      final ok = await esp32.startScan(
        settings.baseUrl,
        globalRow: rowNum,
        startPanel: startP,
        totalPanelsInRow: row.panelCount,
        direction: activeDirection,
      );
      if (ok) {
        espStatus = espStatus.copyWith(
          runState: RobotRunState.scanning,
          connected: true,
          clearError: true,
        );
        statusBanner =
            'Robot başlatıldı: ${resolveTableAndRow(rowNum, project.rowsPerTable).formatWithPanel(startP)} (${activeDirection.label})';
      } else {
        statusBanner = 'ESP32 başlatma komutunu reddetti.';
      }
    } catch (e) {
      statusBanner =
          'ESP32 bağlantı hatası (${settings.esp32Ip}). Wi-Fi bağlantısını kontrol edin.';
      espStatus = espStatus.copyWith(connected: false, lastError: '$e');
    }
    notifyListeners();
  }

  Future<void> stopRobotScan() async {
    try {
      await esp32.stopScan(settings.baseUrl);
      espStatus = espStatus.copyWith(runState: RobotRunState.idle);
      statusBanner = 'Robot durduruldu.';
    } catch (e) {
      statusBanner = 'Durdurma komutu gönderilemedi: $e';
    }
    notifyListeners();
  }

  /// "Eksikleri Eşitle (Sync)" — Wi-Fi kopmasında gri kalan aralıkları
  /// ESP32 SD kartından otomatik doldurur.
  Future<void> syncMissingPanelsFromEsp32() async {
    if (isSyncing) return;
    isSyncing = true;
    notifyListeners();

    try {
      final missingList = await db.getMissingScans(sessionId);
      final targets = missingList
          .map((r) => {'row': r.globalRow, 'panel': r.panelIndexInRow})
          .toList();

      final syncedEvents = await esp32.syncMissingPanels(
        settings.baseUrl,
        missingTargets: targets,
      );

      for (final ev in syncedEvents) {
        await ingestIncomingEvent(ev, fromEsp32: true);
      }
      statusBanner = syncedEvents.isEmpty
          ? 'ESP32 SD kartında yeni eksik kayıt bulunamadı.'
          : '${syncedEvents.length} eksik panel SD karttan eşitlendi.';
    } catch (e) {
      statusBanner =
          'SD kart eşitleme yapılamadı: ESP32 (${settings.esp32Ip}) erişilemiyor.';
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  /// Günlük Verileri Sıfırla: Önce arka planda .json + .zip otomatik yedek alır,
  /// yedekleme başarılı olunca verileri temizler.
  Future<BackupResult> backupAndResetDailyData() async {
    final allRecords = await db.getAllScans(sessionId);
    final backup = await backupService.createDailyBackup(
      project: project,
      sessionId: sessionId,
      records: allRecords,
    );

    await db.clearSessionScans(sessionId);
    await thermalService.clearSessionThermalFiles(sessionId);
    await _startFreshSession(project);
    statusBanner =
        'Otomatik yedek alındı (${backup.recordCount} kayıt, ${backup.imageCount} görsel) ve günlük veriler sıfırlandı.';
    notifyListeners();
    return backup;
  }

  /// Görsel arayüz ve jest testleri için claramente ayrılmış önizleme verisi.
  /// `fromEsp32 = false` olarak işaretlenir; gerçek PDF raporuna DAHİL EDİLMEZ!
  Future<void> addPreviewSimulationDemo() async {
    if (project.rows.isEmpty) return;
    final row1 = project.rows.first;
    final row1Fault = row1.panelCount >= 4 ? 4 : 1;
    final row1MissingStart = row1.panelCount >= 8 ? 6 : 2;

    for (var p = 1; p <= row1.panelCount; p++) {
      if (p >= row1MissingStart && p < row1MissingStart + 2 && p != row1Fault) {
        await ingestIncomingEvent(
          Esp32IncomingPanelEvent(
            globalRow: row1.globalRow,
            panelIndexInRow: p,
            status: PanelStatus.missing,
            timestamp: DateTime.now(),
          ),
          fromEsp32: false,
        );
      } else if (p == row1Fault) {
        final matrix = ThermalImageService.buildPreviewMatrix(
          hotspotTempC: 71.4,
          ambientTempC: 34.2,
          zone: HotspotZone.upper,
        );
        await ingestIncomingEvent(
          Esp32IncomingPanelEvent(
            globalRow: row1.globalRow,
            panelIndexInRow: p,
            status: PanelStatus.faulty,
            temperatureC: 71.4,
            ambientTempC: 34.2,
            hotspotZone: HotspotZone.upper,
            thermalMatrix: matrix,
            timestamp: DateTime.now(),
          ),
          fromEsp32: false,
        );
      } else {
        await ingestIncomingEvent(
          Esp32IncomingPanelEvent(
            globalRow: row1.globalRow,
            panelIndexInRow: p,
            status: PanelStatus.ok,
            temperatureC: 35.8,
            ambientTempC: 34.0,
            timestamp: DateTime.now(),
          ),
          fromEsp32: false,
        );
      }
    }

    if (project.rows.length >= 2) {
      final row2 = project.rows[1];
      final fault2 = row2.panelCount >= 7 ? 7 : 1;
      for (var p = 1; p <= (row2.panelCount < 10 ? row2.panelCount : 10); p++) {
        if (p == fault2) {
          final matrix = ThermalImageService.buildPreviewMatrix(
            hotspotTempC: 66.8,
            ambientTempC: 34.2,
            zone: HotspotZone.lower,
          );
          await ingestIncomingEvent(
            Esp32IncomingPanelEvent(
              globalRow: row2.globalRow,
              panelIndexInRow: p,
              status: PanelStatus.faulty,
              temperatureC: 66.8,
              ambientTempC: 34.2,
              hotspotZone: HotspotZone.lower,
              thermalMatrix: matrix,
              timestamp: DateTime.now(),
            ),
            fromEsp32: false,
          );
        } else {
          await ingestIncomingEvent(
            Esp32IncomingPanelEvent(
              globalRow: row2.globalRow,
              panelIndexInRow: p,
              status: PanelStatus.ok,
              temperatureC: 36.1,
              ambientTempC: 34.0,
              timestamp: DateTime.now(),
            ),
            fromEsp32: false,
          );
        }
      }
    }

    activeRow = row1.globalRow;
    activePanelInRow = row1.panelCount >= 2 ? row1.panelCount - 1 : 1;
    activeDirection = ScanDirection.rightToLeft;
    statusBanner =
        'Önizleme verisi yüklendi (Test amaçlıdır; PDF raporuna dahil edilmez).';
    notifyListeners();
  }

  Future<void> pollEsp32Once() async {
    try {
      final poll = await esp32.fetchStatus(
        settings.baseUrl,
        ipAddress: settings.esp32Ip,
        ssid: settings.esp32Ssid,
      );
      _lastSuccessfulEspResponse = DateTime.now();
      espStatus = poll.status;
      for (final ev in poll.events) {
        await ingestIncomingEvent(ev, fromEsp32: true);
      }
      notifyListeners();
    } catch (e) {
      final elapsed = _lastSuccessfulEspResponse == null
          ? 999
          : DateTime.now().difference(_lastSuccessfulEspResponse!).inSeconds;
      if (espStatus.connected &&
          elapsed >= LaserSensorRules.watchdogTimeoutSeconds) {
        espStatus = espStatus.copyWith(
          connected: false,
          runState: RobotRunState.connectionLost,
          lastError: '5 saniyedir ESP32 yanıtı yok (Güvenlik durdurması).',
        );
        notifyListeners();
      }
    }
  }

  void _startBackgroundLoops() {
    _heartbeatTimer?.cancel();
    _pollTimer?.cancel();

    // 5 saniye güvenlik kuralı için 1.5 saniyede bir heartbeat
    _heartbeatTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      if (_disposed) return;
      if (espStatus.connected || isWifiBound) {
        unawaited(esp32.sendHeartbeat(settings.baseUrl));
      }
    });

    // ESP32 durum ve olay yoklama
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_disposed) return;
      if (isWifiBound || espStatus.connected) {
        unawaited(pollEsp32Once());
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _heartbeatTimer?.cancel();
    _pollTimer?.cancel();
    esp32.dispose();
    super.dispose();
  }
}
