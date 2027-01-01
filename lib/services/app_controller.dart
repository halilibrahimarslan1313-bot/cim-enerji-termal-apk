import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/esp32_status.dart';
import '../models/ges_project.dart';
import '../models/scan_record.dart';
import 'backup_service.dart';
import 'cad_parser_service.dart';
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

/// Dosya yükleme sonucunu temsil eder (doğrudan yüklendi, CAD katman seçimi
/// gerekiyor, ikili DWG/NCZ dönüşüm uyarısı veya iptal/hata).
class FilePickResult {
  final bool cancelled;
  final GesProject? loadedProject;
  final CadParsePreview? cadPreview;
  final CadConversionRequiredException? conversionRequired;
  final String? errorMessage;

  const FilePickResult({
    this.cancelled = false,
    this.loadedProject,
    this.cadPreview,
    this.conversionRequired,
    this.errorMessage,
  });
}

class AppController extends ChangeNotifier {
  final DatabaseService db = DatabaseService();
  final WifiBridgeService wifiBridge = WifiBridgeService();
  final Esp32Service esp32 = Esp32Service();
  final ThermalImageService thermalService = ThermalImageService();
  final BackupService backupService = BackupService();
  final PdfReportService pdfService = PdfReportService();

  AppTab currentTab = AppTab.mapReport;
  GesProject project = GesProject.empty();
  bool hasLoadedProject = false;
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

    // Dosya yüklenmeden ekranda hiçbir panel görünmez.
    project = GesProject.empty();
    hasLoadedProject = false;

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
    hasLoadedProject = targetProject.rows.isNotEmpty;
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
      hasLoadedProject = project.rows.isNotEmpty;
    } catch (_) {
      project = GesProject.empty();
      hasLoadedProject = false;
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

  /// Dosya Yükle (AutoCAD DXF, SVG, KML, JSON, CSV, TXT ve DWG/NCZ kontrolü)
  Future<FilePickResult> pickProjectFile() async {
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'GES Sahası / AutoCAD Çizim Dosyası Seçin',
        // Android .dxf / .dwg / .ncz uzantılarını gizlemesin diye `any` kullanılır.
        type: FileType.any,
      );
      if (picked.isEmpty) {
        return const FilePickResult(cancelled: true);
      }

      final file = picked.first;
      final bytes = await file.xFile.readAsBytes();
      final extension = file.name.contains('.')
          ? file.name.split('.').last.toLowerCase()
          : '';

      if (extension == 'dxf') {
        final decoded = CadParserService.decodeDrawingBytes(bytes);
        // Önce konumlu (masa + yol boşluklu) yerel DxfParserService denenir.
        try {
          final parsed = DxfParserService.parse(
            content: decoded,
            fileName: file.name,
          );
          await loadCustomProject(parsed);
          return FilePickResult(loadedProject: parsed);
        } catch (_) {
          // Döndürülmüş, MINSERT/blok veya çok katmanlı DXF için CadParserService devreye girer.
          final preview = CadParserService.parseBytes(
            bytes: bytes,
            fileName: file.name,
          );
          return FilePickResult(cadPreview: preview);
        }
      }

      if (CadParserService.isDrawingFile(file.name, bytes)) {
        final preview = CadParserService.parseBytes(
          bytes: bytes,
          fileName: file.name,
        );
        return FilePickResult(cadPreview: preview);
      }

      final content = CadParserService.decodeDrawingBytes(bytes);
      final parsed = ProjectParserService.parseFromContent(
        content: content,
        fileName: file.name,
        fallbackRowsPerTable: project.rowsPerTable,
      );

      await loadCustomProject(parsed);
      return FilePickResult(loadedProject: parsed);
    } on CadConversionRequiredException catch (e) {
      statusBanner = e.title;
      notifyListeners();
      return FilePickResult(conversionRequired: e);
    } catch (e) {
      final msg = 'Dosya yükleme hatası: $e';
      statusBanner = msg;
      notifyListeners();
      return FilePickResult(errorMessage: msg);
    }
  }

  /// Eski çağrılar için doğrudan yükleme sarmalayıcısı.
  Future<String?> pickAndLoadProjectFile() async {
    final result = await pickProjectFile();
    if (result.cancelled) return null;
    if (result.cadPreview != null) {
      try {
        final proj = result.cadPreview!.buildProject(
          selectedLayers: result.cadPreview!.defaultSelectedLayers,
          rowsPerTable: project.rowsPerTable,
        );
        await loadCustomProject(proj);
        return statusBanner;
      } catch (e) {
        statusBanner = 'Çizim aktarma hatası: $e';
        notifyListeners();
        return statusBanner;
      }
    }
    return statusBanner;
  }

  Future<void> loadCustomProject(GesProject newProject) async {
    if (sessionId.isNotEmpty) {
      await db.markSessionCompleted(sessionId);
    }
    await _startFreshSession(newProject);
    currentTab = AppTab.mapReport;
    statusBanner =
        '${newProject.projectName} yüklendi (${newProject.rows.length} sıra, ${newProject.totalPanels} panel).';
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
    if (!hasLoadedProject || project.rows.isEmpty) {
      statusBanner =
          'Önce "Dosya Yükle" ile bir GES sahası veya AutoCAD (.dxf/.svg) dosyası yükleyin.';
      notifyListeners();
      return;
    }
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

class _Seg {
  final double x1, y1, x2, y2;
  _Seg(double ax, double ay, double bx, double by)
      : x1 = ax < bx ? ax : bx,
        y1 = ay < by ? ay : by,
        x2 = ax < bx ? bx : ax,
        y2 = ay < by ? by : ay;
  bool get horizontal => (y2 - y1).abs() < _tol && x2 - x1 > _tol;
  bool get vertical => (x2 - x1).abs() < _tol && y2 - y1 > _tol;
}

class _Box {
  final double x1, y1, x2, y2;
  _Box(this.x1, this.y1, this.x2, this.y2);
}

const _tol = 0.005;

/// Metin (ASCII) DXF saha çizimlerini okur.
/// Masalar "MASA" adlı, paneller "PANEL" adlı katmanlarda; LINE veya
/// LWPOLYLINE ile çizilmiş ve yatay/dikey (döndürülmemiş) olmalıdır.
class DxfParserService {
  static GesProject parse({
    required String content,
    required String fileName,
  }) {
    final frames = <_Seg>[];
    final panels = <_Seg>[];
    _readSegments(content, frames, panels);

    final tables = _rectangles(frames);
    if (tables.isEmpty || panels.isEmpty) {
      // Katman adları farklıysa paneller şekillerinden bulunur.
      return _build(_DxfShapes.tableRows(content), fileName);
    }

    // Alttan üste, soldan sağa (M1, M2, ... sırası).
    tables.sort((a, b) => (a.y1 - b.y1).abs() > 0.5
        ? a.y1.compareTo(b.y1)
        : a.x1.compareTo(b.x1));

    panels.sort((a, b) => a.x1.compareTo(b.x1));

    return _build(
      [
        for (final t in tables) _table(t, _panelRows(t, _inside(t, panels))),
      ],
      fileName,
    );
  }

  /// Masa konumunu panel eni ve boyu birimine çevirir.
  static _DxfTable _table(_Box t, List<int> counts) {
    if (counts.isEmpty) return _DxfTable(counts, 0, 0, 0);
    final width = (t.x2 - t.x1) / counts.reduce(math.max);
    final height = (t.y2 - t.y1) / counts.length;
    return _DxfTable(counts, t.x1 / width, t.y2 / height, t.y1 / height);
  }

  static GesProject _build(List<_DxfTable> tables, String fileName) {
    final rows = <GesRow>[];
    var rowsPerTable = 1;
    for (var t = 0; t < tables.length; t++) {
      final counts = tables[t].counts;
      if (counts.length > rowsPerTable) rowsPerTable = counts.length;
      for (var r = 0; r < counts.length; r++) {
        rows.add(GesRow(
          globalRow: rows.length + 1,
          panelCount: counts[r],
          label: '${t + 1}. Masa ${r + 1}. Sıra',
          table: t + 1,
          x: tables[t].x,
          top: tables[t].top,
          bottom: tables[t].bottom,
        ));
      }
    }
    if (rows.isEmpty) {
      throw const FormatException('DXF masalarının içinde panel bulunamadı.');
    }

    final dot = fileName.lastIndexOf('.');
    return GesProject(
      id: 'proj_${DateTime.now().millisecondsSinceEpoch}',
      projectName: dot > 0 ? fileName.substring(0, dot) : fileName,
      siteCode: 'GES',
      rowsPerTable: rowsPerTable.clamp(1, 4),
      numberingMode: NumberingMode.perRow,
      rows: rows,
      loadedAt: DateTime.now(),
    );
  }

  static void _readSegments(String content, List<_Seg> frames, List<_Seg> panels) {
    final lines = content.split('\n');
    var type = '';
    var layer = '';
    var closed = false;
    var inEntities = false;
    final v = <int, double>{};
    final points = <List<double>>[];

    void flush() {
      final upper = layer.toUpperCase();
      final target = upper.contains('PANEL')
          ? panels
          : (upper.contains('MASA') ? frames : null);
      if (inEntities && target != null) {
        if (type == 'LINE') {
          target.add(_Seg(v[10] ?? 0, v[20] ?? 0, v[11] ?? 0, v[21] ?? 0));
        } else if (type == 'LWPOLYLINE') {
          for (var i = 0; i < points.length; i++) {
            if (i == points.length - 1 && !closed) break;
            final a = points[i];
            final b = points[(i + 1) % points.length];
            target.add(_Seg(a[0], a[1], b[0], b[1]));
          }
        }
      }
      v.clear();
      points.clear();
      layer = '';
      closed = false;
    }

    for (var i = 0; i + 1 < lines.length; i += 2) {
      final code = int.tryParse(lines[i].trim());
      final value = lines[i + 1].trim();
      if (code == 0) {
        flush();
        type = value;
        if (value == 'ENDSEC') inEntities = false;
      } else if (code == 2 && type == 'SECTION') {
        inEntities = value == 'ENTITIES';
      } else if (code == 8) {
        layer = value;
      } else if (code == 70 && type == 'LWPOLYLINE') {
        closed = ((int.tryParse(value) ?? 0) & 1) == 1;
      } else if (code == 10 && type == 'LWPOLYLINE') {
        points.add([double.tryParse(value) ?? 0, 0]);
      } else if (code == 20 && type == 'LWPOLYLINE' && points.isNotEmpty) {
        points.last[1] = double.tryParse(value) ?? 0;
      } else if (code == 10 || code == 20 || code == 11 || code == 21) {
        v[code!] = double.tryParse(value) ?? 0;
      }
    }
    flush();
  }

  /// Aynı genişlikteki yatay çizgileri alt/üst kenar olarak eşleştirir.
  static List<_Box> _rectangles(List<_Seg> segs) {
    final groups = <String, List<_Seg>>{};
    for (final s in segs.where((s) => s.horizontal)) {
      groups
          .putIfAbsent(
              '${s.x1.toStringAsFixed(2)}_${s.x2.toStringAsFixed(2)}', () => [])
          .add(s);
    }
    final boxes = <_Box>[];
    for (final g in groups.values) {
      g.sort((a, b) => a.y1.compareTo(b.y1));
      for (var i = 0; i + 1 < g.length; i += 2) {
        boxes.add(_Box(g[i].x1, g[i].y1, g[i].x2, g[i + 1].y1));
      }
    }
    return boxes;
  }

  static List<_Seg> _inside(_Box b, List<_Seg> sorted) {
    var lo = 0, hi = sorted.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid].x1 < b.x1 - _tol) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final result = <_Seg>[];
    for (var i = lo; i < sorted.length && sorted[i].x1 <= b.x2 + _tol; i++) {
      final s = sorted[i];
      if (s.x2 <= b.x2 + _tol && s.y1 >= b.y1 - _tol && s.y2 <= b.y2 + _tol) {
        result.add(s);
      }
    }
    return result;
  }

  /// Bir masadaki her panel sırasının panel sayısı (üstten alta).
  static List<int> _panelRows(_Box t, List<_Seg> segs) {
    if (segs.isEmpty) return [];
    final width = t.x2 - t.x1;
    final height = t.y2 - t.y1;

    // Izgara çizimi: çizgiler masayı boydan boya böler.
    final isGrid = segs.every((s) =>
        (s.horizontal && (s.x2 - s.x1 - width).abs() < 0.05) ||
        (s.vertical && (s.y2 - s.y1 - height).abs() < 0.05));
    if (isGrid) {
      int inner(Iterable<double> values, double min, double max) => values
          .where((v) => v > min + 0.05 && v < max - 0.05)
          .map((v) => v.toStringAsFixed(2))
          .toSet()
          .length;
      final cols =
          inner(segs.where((s) => s.vertical).map((s) => s.x1), t.x1, t.x2) + 1;
      final rowCount =
          inner(segs.where((s) => s.horizontal).map((s) => s.y1), t.y1, t.y2) + 1;
      return List.filled(rowCount, cols);
    }

    // Ayrı dikdörtgen olarak çizilmiş paneller.
    final counts = <String, int>{};
    final tops = <String, double>{};
    for (final box in _rectangles(segs)) {
      final key = box.y1.toStringAsFixed(2);
      counts[key] = (counts[key] ?? 0) + 1;
      tops[key] = box.y1;
    }
    final keys = counts.keys.toList()
      ..sort((a, b) => tops[b]!.compareTo(tops[a]!));
    return [for (final k in keys) counts[k]!];
  }
}

/// Bir masanın sıra panel sayıları ve sahadaki konumu.
class _DxfTable {
  final List<int> counts;
  final double x, top, bottom;
  _DxfTable(this.counts, this.x, this.top, this.bottom);
}

/// Bir çizim nesnesi: tipi ve grup kodları (sırasıyla).
class _Ent {
  final String type;
  final List<MapEntry<int, String>> codes = [];
  _Ent(this.type);

  String text(int code) {
    for (final c in codes) {
      if (c.key == code) return c.value;
    }
    return '';
  }

  double num_(int code, [double fallback = 0]) =>
      double.tryParse(text(code)) ?? fallback;

  List<double> all(int code) => [
        for (final c in codes)
          if (c.key == code) double.tryParse(c.value) ?? 0,
      ];
}

/// Dörtgen şekil: merkez, iki kenar uzunluğu ve ilk kenarın açısı.
class _Quad {
  final double cx, cy, a, b, angle;
  _Quad(this.cx, this.cy, this.a, this.b, this.angle);
}

/// Katman adına bakmadan panel dörtgenlerini bulup masa ve sıralara ayırır.
class _DxfShapes {
  static const _maxShapes = 300000;

  static List<_DxfTable> tableRows(String content) {
    final entities = <_Ent>[];
    final blocks = <String, List<_Ent>>{};
    _read(content, entities, blocks);

    final quads = <_Quad>[];
    _collect(entities, blocks, (p) => p, quads, 0);

    // En çok tekrar eden, panel oranlarına uyan ölçü panel kabul edilir.
    final groups = <String, List<_Quad>>{};
    for (final q in quads) {
      final long = math.max(q.a, q.b), short = math.min(q.a, q.b);
      if (short <= 0) continue;
      final ratio = long / short;
      if (ratio < 1.2 || ratio > 3.2) continue;
      final key = '${(math.log(long) * 40).round()}_'
          '${(math.log(short) * 40).round()}';
      groups.putIfAbsent(key, () => []).add(q);
    }
    // Yuvarlama farkı olan yakın ölçüler birlikte sayılır.
    List<_Quad> near(String key) {
      final parts = key.split('_').map(int.parse).toList();
      return [
        for (var i = -1; i <= 1; i++)
          for (var j = -1; j <= 1; j++)
            ...?groups['${parts[0] + i}_${parts[1] + j}'],
      ];
    }

    var panels = <_Quad>[];
    for (final key in groups.keys) {
      final found = near(key);
      if (found.length > panels.length) panels = found;
    }
    if (panels.length < 4) {
      throw const FormatException(
        'DXF dosyasında panel olarak tanınan dörtgenler bulunamadı.',
      );
    }

    // Saha döndürülmüş çizildiyse düzleştirilir.
    final first = panels.first;
    final turn = first.angle % (math.pi / 2);
    final cos = math.cos(-turn), sin = math.sin(-turn);
    final quarter = ((first.angle - turn) / (math.pi / 2)).round().isOdd;
    final dx = quarter ? first.b : first.a;
    final dy = quarter ? first.a : first.b;

    final seen = <String>{};
    final points = <math.Point<double>>[];
    for (final q in panels) {
      final x = q.cx * cos - q.cy * sin;
      final y = q.cx * sin + q.cy * cos;
      if (seen.add('${(x / dx * 4).round()}_${(y / dy * 4).round()}')) {
        points.add(math.Point(x, y));
      }
    }

    // Yatay sıralar, sonra boşluklardan masa parçaları.
    points.sort((a, b) => a.y.compareTo(b.y));
    final parts = <List<math.Point<double>>>[];
    var i = 0;
    while (i < points.length) {
      var j = i + 1;
      while (j < points.length && points[j].y - points[j - 1].y < dy * 0.5) {
        j++;
      }
      final line = points.sublist(i, j)..sort((a, b) => a.x.compareTo(b.x));
      var from = 0;
      for (var k = 1; k <= line.length; k++) {
        if (k == line.length || line[k].x - line[k - 1].x > dx * 1.5) {
          parts.add(line.sublist(from, k));
          from = k;
        }
      }
      i = j;
    }

    // Üst üste duran aynı hizadaki parçalar tek masadır.
    final tables = <List<List<math.Point<double>>>>[];
    final open = <String, List<List<math.Point<double>>>>{};
    for (final part in parts) {
      final key = '${(part.first.x / dx).round()}_${(part.last.x / dx).round()}';
      final table = open[key];
      if (table != null && part.first.y - table.last.first.y < dy * 1.35) {
        table.add(part);
      } else {
        open[key] = [part];
        tables.add(open[key]!);
      }
    }
    return [
      for (final t in tables)
        _DxfTable(
          [for (final part in t.reversed) part.length],
          t.first.first.x / dx - 0.5,
          t.last.first.y / dy + 0.5,
          t.first.first.y / dy - 0.5,
        ),
    ];
  }

  static void _read(
    String content,
    List<_Ent> entities,
    Map<String, List<_Ent>> blocks,
  ) {
    final lines = content.split('\n');
    var section = '';
    _Ent? current;
    _Ent? polyline;
    List<_Ent>? block;

    void flush() {
      final e = current;
      current = null;
      if (e == null) return;
      if (e.type == 'SECTION') {
        section = e.text(2);
        return;
      }
      if (e.type == 'BLOCK') {
        block = blocks.putIfAbsent(e.text(2), () => []);
        return;
      }
      // Eski tip POLYLINE köşeleri VERTEX olarak gelir.
      if (e.type == 'VERTEX') {
        polyline?.codes
            .addAll(e.codes.where((c) => c.key == 10 || c.key == 20));
        return;
      }
      final target = section == 'ENTITIES'
          ? entities
          : (section == 'BLOCKS' ? block : null);
      if (e.type == 'POLYLINE') {
        polyline = _Ent('LWPOLYLINE')
          ..codes.addAll(e.codes.where((c) => c.key == 70));
        target?.add(polyline!);
        return;
      }
      target?.add(e);
    }

    for (var i = 0; i + 1 < lines.length; i += 2) {
      final code = int.tryParse(lines[i].trim());
      final value = lines[i + 1].trim();
      if (code == 0) {
        flush();
        current = _Ent(value);
      } else if (code != null) {
        current?.codes.add(MapEntry(code, value));
      }
    }
    flush();
  }

  static void _collect(
    List<_Ent> entities,
    Map<String, List<_Ent>> blocks,
    math.Point<double> Function(math.Point<double>) place,
    List<_Quad> out,
    int depth,
  ) {
    final lines = <_Seg>[];

    void add(List<math.Point<double>> p) {
      if (out.length >= _maxShapes) return;
      final q = [for (final v in p) place(v)];
      final a = q[0].distanceTo(q[1]), b = q[1].distanceTo(q[2]);
      final d1 = q[0].distanceTo(q[2]), d2 = q[1].distanceTo(q[3]);
      // Köşegenleri eşit olmayan dörtgen dikdörtgen değildir.
      if (a <= 0 || b <= 0 || (d1 - d2).abs() > d1 * 0.02) return;
      out.add(_Quad(
        (q[0].x + q[2].x) / 2,
        (q[0].y + q[2].y) / 2,
        a,
        b,
        math.atan2(q[1].y - q[0].y, q[1].x - q[0].x),
      ));
    }

    for (final e in entities) {
      if (e.type == 'LINE') {
        lines.add(_Seg(e.num_(10), e.num_(20), e.num_(11), e.num_(21)));
      } else if (e.type == 'LWPOLYLINE') {
        final x = e.all(10), y = e.all(20);
        final p = [
          for (var i = 0; i < x.length && i < y.length; i++)
            math.Point(x[i], y[i]),
        ];
        if (p.length == 5 && p.first.distanceTo(p.last) < _tol) {
          p.removeLast();
          add(p);
        } else if (p.length == 4 && e.num_(70).toInt() & 1 == 1) {
          add(p);
        }
      } else if (e.type == 'SOLID' || e.type == '3DFACE') {
        // SOLID köşe sırası 1-2-4-3 şeklindedir.
        final order = e.type == 'SOLID' ? [0, 1, 3, 2] : [0, 1, 2, 3];
        add([
          for (final k in order) math.Point(e.num_(10 + k), e.num_(20 + k)),
        ]);
      } else if (e.type == 'INSERT' && depth < 6) {
        _insert(e, blocks, place, out, depth);
      }
    }
    final used = <_Seg>{};
    for (final r in [..._grid(lines, used), ..._DxfRects.find(
      [for (final l in lines) if (!used.contains(l)) l],
    )]) {
      add([
        math.Point(r.x1, r.y1),
        math.Point(r.x2, r.y1),
        math.Point(r.x2, r.y2),
        math.Point(r.x1, r.y2),
      ]);
    }
  }

  /// Masayı boydan boya bölen çizgilerden (ızgara) panel hücreleri çıkarır.
  static List<_Box> _grid(List<_Seg> lines, Set<_Seg> used) {
    String key(double a, double b) =>
        '${a.toStringAsFixed(2)}_${b.toStringAsFixed(2)}';
    final verticals = <String, List<_Seg>>{};
    final horizontals = <int, List<_Seg>>{};
    for (final l in lines) {
      if (l.vertical) {
        verticals.putIfAbsent(key(l.y1, l.y2), () => []).add(l);
      } else if (l.horizontal) {
        horizontals.putIfAbsent((l.x1 * 2).floor(), () => []).add(l);
      }
    }
    final cells = <_Box>[];
    for (final group in verticals.values) {
      group.sort((a, b) => a.x1.compareTo(b.x1));
      final y1 = group.first.y1, y2 = group.first.y2;
      var start = 0;
      while (start < group.length) {
        // Aynı boyda boydan boya yatay çizgisi olan en geniş aralık.
        final left = group[start].x1;
        final bucket = (left * 2).floor();
        final near = [
          for (var k = bucket - 1; k <= bucket + 1; k++) ...?horizontals[k],
        ].where((h) => (h.x1 - left).abs() < 0.02).toList();
        var end = -1;
        for (final h in near.where((h) => (h.y1 - y1).abs() < 0.02)) {
          final i = group.lastIndexWhere((v) => (v.x1 - h.x2).abs() < 0.02);
          if (i > end) end = i;
        }
        if (end - start < 2) {
          start++;
          continue;
        }
        final right = group[end].x1;
        final across = near
            .where((h) =>
                (h.x2 - right).abs() < 0.02 &&
                h.y1 > y1 - 0.02 &&
                h.y1 < y2 + 0.02)
            .toList();
        final xs = _unique([for (var i = start; i <= end; i++) group[i].x1]);
        final ys = _unique([for (final h in across) h.y1]);
        if (xs.length > 2 && ys.length > 1 && (ys.last - y2).abs() < 0.02) {
          used.addAll(group.sublist(start, end + 1));
          used.addAll(across);
          for (var i = 0; i + 1 < xs.length; i++) {
            for (var j = 0; j + 1 < ys.length; j++) {
              cells.add(_Box(xs[i], ys[j], xs[i + 1], ys[j + 1]));
            }
          }
        }
        start = end + 1;
      }
    }
    return cells;
  }

  static List<double> _unique(List<double> values) {
    values.sort();
    final result = <double>[];
    for (final v in values) {
      if (result.isEmpty || v - result.last > 0.02) result.add(v);
    }
    return result;
  }

  static void _insert(
    _Ent e,
    Map<String, List<_Ent>> blocks,
    math.Point<double> Function(math.Point<double>) place,
    List<_Quad> out,
    int depth,
  ) {
    final block = blocks[e.text(2)];
    if (block == null) return;
    final sx = e.num_(41, 1), sy = e.num_(42, 1);
    final angle = e.num_(50) * math.pi / 180;
    final cos = math.cos(angle), sin = math.sin(angle);
    final columns = math.max(1, e.num_(70, 1).toInt());
    final rows = math.max(1, e.num_(71, 1).toInt());

    for (var c = 0; c < columns; c++) {
      for (var r = 0; r < rows; r++) {
        if (out.length >= _maxShapes) return;
        math.Point<double> local(math.Point<double> p) {
          final x = p.x * sx + c * e.num_(44);
          final y = p.y * sy + r * e.num_(45);
          return place(math.Point(
            e.num_(10) + x * cos - y * sin,
            e.num_(20) + x * sin + y * cos,
          ));
        }

        final before = out.length;
        _collect(block, blocks, local, out, depth + 1);
        if (out.length != before) continue;

        // Dörtgen içermeyen blok: dış sınırı tek panel sayılır.
        final xs = <double>[], ys = <double>[];
        for (final b in block) {
          if (b.type == 'LINE' || b.type == 'LWPOLYLINE') {
            xs.addAll(b.all(10));
            ys.addAll(b.all(20));
            xs.addAll(b.all(11));
            ys.addAll(b.all(21));
          }
        }
        if (xs.isEmpty || ys.isEmpty) continue;
        final x1 = xs.reduce(math.min), x2 = xs.reduce(math.max);
        final y1 = ys.reduce(math.min), y2 = ys.reduce(math.max);
        final q = [
          local(math.Point(x1, y1)),
          local(math.Point(x2, y1)),
          local(math.Point(x2, y2)),
          local(math.Point(x1, y2)),
        ];
        final a = q[0].distanceTo(q[1]), b = q[1].distanceTo(q[2]);
        if (a <= 0 || b <= 0) continue;
        out.add(_Quad(
          (q[0].x + q[2].x) / 2,
          (q[0].y + q[2].y) / 2,
          a,
          b,
          math.atan2(q[1].y - q[0].y, q[1].x - q[0].x),
        ));
      }
    }
  }
}

/// Yatay çizgi çiftlerinden dikdörtgen bulur.
class _DxfRects {
  static List<_Box> find(List<_Seg> lines) =>
      DxfParserService._rectangles(lines);
}
