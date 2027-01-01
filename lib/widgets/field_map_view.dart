import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ges_project.dart';
import '../models/scan_record.dart';
import '../services/app_controller.dart';
import '../theme/app_theme.dart';
import 'thermal_detail_dialog.dart';

/// Yakınlaştırılabilir / Kaydırılabilir GES Saha Haritası.
///
/// - Teknik Şartname Şekil 1, 2 ve 3'e uygun renk kodları ve masa/sıra gruplaması.
/// - **2 Saniye Basılı Tutma (Jest Kontrolü)**: Başlanacak panele 2 saniye basılı
///   tutulur ve parmak sola/sağa sürüklenerek robotun hareket yönü ayrı bir yön
///   butonuna gerek kalmadan belirlenir.
/// - Bir sıranın başlığına dokunulduğunda o sırada kaç panel olduğu gösterilir.
class FieldMapView extends StatefulWidget {
  final AppController controller;
  final VoidCallback? onUploadPressed;

  const FieldMapView({
    super.key,
    required this.controller,
    this.onUploadPressed,
  });

  @override
  State<FieldMapView> createState() => _FieldMapViewState();
}

class _FieldMapViewState extends State<FieldMapView> {
  final TransformationController _transformController =
      TransformationController();

  // 2 saniye basılı tutma jest durumu
  Timer? _holdTimer;
  Timer? _progressTimer;
  double _holdProgress = 0.0;
  int? _gestureRow;
  int? _gesturePanel;
  bool _gestureArmed = false;
  Offset? _gestureStartGlobal;
  ScanDirection? _gesturePreviewDirection;

  /// Yalnızca üstteki bilgi kutusunu yeniler; harita yeniden çizilmez.
  final ValueNotifier<int> _overlayTick = ValueNotifier<int>(0);

  // Her çizimde bir kez hazırlanan hızlı erişim tabloları.
  Map<int, int> _rowScanned = const {};
  Map<int, int> _rowOffset = const {};

  // Saha yerleşimi, proje değişmedikçe yeniden hesaplanmaz.
  List<GesRow>? _bandRows;
  List<SiteBand> _bands = const [];

  @override
  void dispose() {
    _cancelGestureTimers();
    _transformController.dispose();
    _overlayTick.dispose();
    super.dispose();
  }

  void _cancelGestureTimers() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  void _onPanelPointerDown(
    PointerDownEvent event,
    int globalRow,
    int panelInRow,
  ) {
    _cancelGestureTimers();
    final startedAt = DateTime.now();
    _gestureRow = globalRow;
    _gesturePanel = panelInRow;
    _gestureStartGlobal = event.position;
    _gestureArmed = false;
    _gesturePreviewDirection = null;
    _holdProgress = 0.0;
    _overlayTick.value++;

    _progressTimer = Timer.periodic(const Duration(milliseconds: 50), (t) {
      final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
      final pct = (elapsedMs / 2000.0).clamp(0.0, 1.0);
      if (!mounted) {
        t.cancel();
        return;
      }
      _holdProgress = pct;
      _overlayTick.value++;
      if (pct >= 1.0) t.cancel();
    });

    _holdTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _gestureArmed = true;
        _holdProgress = 1.0;
      });
      _overlayTick.value++;
    });
  }

  void _onPanelPointerMove(PointerMoveEvent event) {
    if (_gestureStartGlobal == null) return;
    final delta = event.position - _gestureStartGlobal!;

    // 2 saniye dolmadan çok kaydırılırsa harita kaydırma/zoom amaçlı iptal et
    if (!_gestureArmed && delta.distance > 18) {
      _resetGesture();
      return;
    }

    if (_gestureArmed && delta.dx.abs() > 14) {
      final dir =
          delta.dx < 0 ? ScanDirection.rightToLeft : ScanDirection.leftToRight;
      if (dir != _gesturePreviewDirection) {
        HapticFeedback.selectionClick();
        _gesturePreviewDirection = dir;
        _overlayTick.value++;
      }
    }
  }

  void _onPanelPointerUpOrCancel(
    int globalRow,
    int panelInRow,
  ) {
    final wasArmed = _gestureArmed &&
        _gestureRow == globalRow &&
        _gesturePanel == panelInRow;
    final chosenDir = _gesturePreviewDirection;
    _resetGesture();

    if (wasArmed) {
      final dir = chosenDir ?? widget.controller.activeDirection;
      widget.controller.setStartPointAndDirection(
        globalRow: globalRow,
        panelIndexInRow: panelInRow,
        direction: dir,
      );
    }
  }

  void _resetGesture() {
    _cancelGestureTimers();
    if (!mounted) return;
    if (_gestureRow == null && !_gestureArmed) return;
    final wasArmed = _gestureArmed;
    _gestureRow = null;
    _gesturePanel = null;
    _gestureArmed = false;
    _gestureStartGlobal = null;
    _gesturePreviewDirection = null;
    _holdProgress = 0.0;
    _overlayTick.value++;
    // Panel vurgusu yalnızca 2 sn dolduysa çizildiği için o zaman yenilenir.
    if (wasArmed) setState(() {});
  }

  void _onPanelTap(int globalRow, int panelInRow) {
    final key = PanelScanRecord.makeKey(globalRow, panelInRow);
    final rec = widget.controller.records[key];
    if (rec != null && rec.status != PanelStatus.unscanned) {
      showDialog(
        context: context,
        builder: (_) => ThermalDetailDialog(
          record: rec,
          useCumulative:
              widget.controller.project.numberingMode == NumberingMode.cumulative,
        ),
      );
      return;
    }

    final mapping = resolveTableAndRow(
      globalRow,
      widget.controller.project.rowsPerTable,
    );
    final displayNum = widget.controller.project.displayPanelNumber(
      globalRow,
      panelInRow,
      widget.controller.project.numberingMode,
    );
    final row = widget.controller.project.rowByNumber(globalRow);
    widget.controller.showMessage(
      '${mapping.formatWithPanel(displayNum)} • Sıra toplamı: ${row?.panelCount ?? 0} panel. '
      'Başlangıç ve yön seçmek için panele 2 sn basılı tutup sürükleyin.',
    );
  }

  void _onRowHeaderTap(GesRow row) {
    final mapping =
        resolveTableAndRow(row.globalRow, widget.controller.project.rowsPerTable);
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.view_week_rounded,
                      color: AppColors.primaryTeal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${mapping.shortLabel} (Global Sıra #${row.globalRow})',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Bu sırada toplam ${row.panelCount} adet panel bulunmaktadır.\n'
                'ESP32 sıra sonu bildirmese bile uygulama bu sayıya göre konum takibini otomatik yürütür.',
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      widget.controller.setStartPointAndDirection(
                        globalRow: row.globalRow,
                        panelIndexInRow: 1,
                        direction: ScanDirection.leftToRight,
                      );
                    },
                    icon: const Icon(Icons.arrow_forward_rounded),
                    label: const Text('1. Panelden Başla (L→R)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      widget.controller.setStartPointAndDirection(
                        globalRow: row.globalRow,
                        panelIndexInRow: row.panelCount,
                        direction: ScanDirection.rightToLeft,
                      );
                    },
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: Text('${row.panelCount}. Panelden Başla (R→L)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.syncBlue,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final proj = c.project;

    if (!c.hasLoadedProject || proj.rows.isEmpty) {
      return _buildEmptyState(c);
    }

    final tables = _groupRowsByTable(proj.rows, proj.rowsPerTable);

    final scanned = <int, int>{};
    for (final r in c.records.values) {
      if (r.status == PanelStatus.ok || r.status == PanelStatus.faulty) {
        scanned[r.globalRow] = (scanned[r.globalRow] ?? 0) + 1;
      }
    }
    _rowScanned = scanned;
    final offsets = <int, int>{};
    var total = 0;
    for (final r in proj.rows) {
      offsets[r.globalRow] = total;
      total += r.panelCount;
    }
    _rowOffset = offsets;

    return Column(
      children: [
        // Harita üst bilgi ve renk göstergesi
        _buildMapHeader(proj, c),
        // Yakınlaştırılabilir / kaydırılabilir harita çerçevesi
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border, width: 1.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Stack(
                children: [
                  InteractiveViewer(
                    transformationController: _transformController,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.all(120),
                    minScale: 0.02,
                    maxScale: 3.5,
                    panEnabled: !_gestureArmed,
                    scaleEnabled: !_gestureArmed,
                    child: RepaintBoundary(
                      child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (proj.rows.isNotEmpty &&
                              proj.rows.every((r) => r.hasPosition))
                            ..._buildSite(c)
                          else
                            for (final tableEntry in tables.entries)
                              _buildTableCard(
                                tableNumber: tableEntry.key,
                                rows: tableEntry.value,
                                controller: c,
                              ),
                        ],
                      ),
                    ),
                    ),
                  ),
                  // 2 saniye basılı tutma görsel geri bildirimi
                  Positioned(
                    top: 10,
                    left: 10,
                    right: 10,
                    child: ValueListenableBuilder<int>(
                      valueListenable: _overlayTick,
                      builder: (context, tick, child) =>
                          _gestureRow != null && _gesturePanel != null
                              ? _buildGestureOverlay()
                              : const SizedBox.shrink(),
                    ),
                  ),
                  // Sağ alt zoom sıfırlama butonu
                  Positioned(
                    bottom: 10,
                    right: 10,
                    child: FloatingActionButton.small(
                      heroTag: 'resetZoomBtn',
                      tooltip: 'Görünümü Sıfırla',
                      backgroundColor: Colors.white,
                      foregroundColor: AppColors.primaryTeal,
                      onPressed: _resetZoom,
                      child: const Icon(Icons.center_focus_strong_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Harita altındaki aktif hata / yön bilgisi (Şekil 1 kırmızı açıklama satırı)
        _buildBottomHighlightBar(c),
      ],
    );
  }

  /// Masaları sahadaki yerleşimine göre, yolları boş bırakarak çizer.
  List<Widget> _buildSite(AppController c) {
    if (!identical(_bandRows, c.project.rows)) {
      _bandRows = c.project.rows;
      _bands = buildSiteBands(c.project.rows);
    }
    final bands = _bands;
    final sideLimit = roadLimit([
      for (final b in bands) ...b.gaps.skip(1),
    ]);
    final aboveLimit = roadLimit(bands.map((b) => b.gapAbove));

    var width = 0.0;
    for (final b in bands) {
      var w = 0.0;
      for (var i = 0; i < b.tables.length; i++) {
        final count = b.tables[i].map((r) => r.panelCount).reduce(
              (a, x) => a > x ? a : x,
            );
        w += b.gaps[i] * 38 + count * 38 + 142;
      }
      if (w > width) width = w;
    }

    return [
      for (final band in bands) ...[
        if (band.gapAbove > aboveLimit)
          _road(width, (band.gapAbove * 46).clamp(30.0, 600.0))
        else if (band.gapAbove > 0)
          SizedBox(height: (band.gapAbove * 12).clamp(0.0, 60.0)),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < band.tables.length; i++) ...[
              if (i > 0 && band.gaps[i] > sideLimit)
                _road(
                  (band.gaps[i] * 38).clamp(40.0, 900.0),
                  36.0 + band.tables[i].length * 54,
                )
              else
                SizedBox(width: (band.gaps[i] * 38).clamp(0.0, 1500.0)),
              if (i > 0) const SizedBox(width: 8),
              _buildTableCard(
                tableNumber: resolveTableAndRow(
                  band.tables[i].first.globalRow,
                  c.project.rowsPerTable,
                ).tableNumber,
                rows: band.tables[i],
                controller: c,
              ),
            ],
          ],
        ),
      ],
    ];
  }

  Widget _road(double width, double height) {
    return Container(
      width: width,
      height: height,
      margin: const EdgeInsets.only(bottom: 8),
      color: const Color(0xFFD6CBB8),
      alignment: Alignment.center,
      child: const Text(
        'YOL',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Color(0xFF5C4D33),
        ),
      ),
    );
  }

  Widget _buildMapHeader(GesProject proj, AppController c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${proj.projectName}  (${proj.totalPanels} Panel • ${proj.totalTables} Masa)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '1 masa = ${proj.rowsPerTable} sıra • Taranan: ${c.totalScannedCount} • '
                  'Hatalı: ${c.faultyCount} • Eksik: ${c.missingCount}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              _legendDot(AppColors.panelOk, 'Sağlam'),
              _legendDot(AppColors.panelFault, 'Hatalı'),
              _legendDot(AppColors.panelMissing, 'Eksik'),
              _legendDot(AppColors.panelUnscanned, 'Bekliyor'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
        ),
      ],
    );
  }

  Widget _buildTableCard({
    required int tableNumber,
    required List<GesRow> rows,
    required AppController controller,
  }) {
    final proj = controller.project;
    return RepaintBoundary(
      child: Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppColors.primaryTeal.withValues(alpha: 0.35),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '$tableNumber. MASA  (${rows.length} Sıra)',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryTeal,
              ),
            ),
          ),
          for (final row in rows) _buildRowStrip(row, proj, controller),
        ],
      ),
      ),
    );
  }

  Widget _buildRowStrip(
    GesRow row,
    GesProject proj,
    AppController controller,
  ) {
    final mapping = resolveTableAndRow(row.globalRow, proj.rowsPerTable);
    final isRobotRow = controller.activeRow == row.globalRow;
    final useCum = proj.numberingMode == NumberingMode.cumulative;

    final rowScanned = _rowScanned[row.globalRow] ?? 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Sıra etiketi (tıklanınca panel sayısı ve hızlı başlangıç açılır)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _onRowHeaderTap(row),
            child: Container(
              width: 112,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: isRobotRow
                    ? AppColors.primaryTeal.withValues(alpha: 0.12)
                    : Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isRobotRow ? AppColors.primaryTeal : AppColors.border,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${mapping.rowInTable}. Sıra',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '$rowScanned/${row.panelCount} panel',
                    style: const TextStyle(
                      fontSize: 9.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Paneller
          Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(row.panelCount, (i) {
              final panelIndex = i + 1;
              final key = PanelScanRecord.makeKey(row.globalRow, panelIndex);
              final rec = controller.records[key];
              final status = rec?.status ?? PanelStatus.unscanned;
              final isRobotHere =
                  isRobotRow && controller.activePanelInRow == panelIndex;
              final isHoldingThis =
                  _gestureRow == row.globalRow && _gesturePanel == panelIndex;
              final displayNum = useCum
                  ? (_rowOffset[row.globalRow] ?? 0) + panelIndex
                  : panelIndex;

              return Listener(
                onPointerDown: (e) =>
                    _onPanelPointerDown(e, row.globalRow, panelIndex),
                onPointerMove: _onPanelPointerMove,
                onPointerUp: (_) =>
                    _onPanelPointerUpOrCancel(row.globalRow, panelIndex),
                onPointerCancel: (_) =>
                    _onPanelPointerUpOrCancel(row.globalRow, panelIndex),
                child: GestureDetector(
                  onTap: () => _onPanelTap(row.globalRow, panelIndex),
                  child: _panelTile(
                    displayNumber: displayNum,
                    status: status,
                    isRobotHere: isRobotHere,
                    isHolding: isHoldingThis,
                    direction: controller.activeDirection,
                  ),
                ),
              );
            }),
          ),
          // Şekil 1'deki yeşil yön oku + ROBOT rozeti
          if (isRobotRow) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.panelOk, width: 1.5),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (controller.activeDirection == ScanDirection.rightToLeft)
                    const Icon(
                      Icons.arrow_back_rounded,
                      color: Color(0xFF4ADE80),
                      size: 16,
                    ),
                  const SizedBox(width: 3),
                  const Text(
                    'ROBOT',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(width: 3),
                  if (controller.activeDirection == ScanDirection.leftToRight)
                    const Icon(
                      Icons.arrow_forward_rounded,
                      color: Color(0xFF4ADE80),
                      size: 16,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _panelTile({
    required int displayNumber,
    required PanelStatus status,
    required bool isRobotHere,
    required bool isHolding,
    required ScanDirection direction,
  }) {
    Color borderColor;
    Color fillColor;
    Color textColor;

    switch (status) {
      case PanelStatus.ok:
        borderColor = AppColors.panelOk;
        fillColor = AppColors.panelOkFill;
        textColor = AppColors.panelOk;
        break;
      case PanelStatus.faulty:
        borderColor = AppColors.panelFault;
        fillColor = AppColors.panelFaultFill;
        textColor = AppColors.panelFault;
        break;
      case PanelStatus.missing:
        borderColor = AppColors.panelMissing;
        fillColor = AppColors.panelMissingFill;
        textColor = const Color(0xFF475569);
        break;
      case PanelStatus.unscanned:
        borderColor = AppColors.panelUnscanned;
        fillColor = AppColors.panelUnscannedFill;
        textColor = const Color(0xFF64748B);
        break;
    }

    return Container(
      width: status == PanelStatus.faulty ? 56 : 36,
      height: 44,
      margin: const EdgeInsets.only(right: 2),
      decoration: BoxDecoration(
        color: isHolding ? AppColors.panelSelected.withValues(alpha: 0.2) : fillColor,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: isHolding
              ? AppColors.panelSelected
              : (isRobotHere ? const Color(0xFF0F172A) : borderColor),
          width: (status == PanelStatus.faulty || isRobotHere || isHolding) ? 2.2 : 1.1,
        ),
      ),
      child: Center(
        child: status == PanelStatus.faulty
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'Hatalı',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.panelFault,
                    ),
                  ),
                  Text(
                    '($displayNumber)',
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: AppColors.panelFault,
                    ),
                  ),
                ],
              )
            : Text(
                status == PanelStatus.missing ? '$displayNumber?' : '$displayNumber',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isRobotHere ? FontWeight.w700 : FontWeight.w400,
                  color: textColor,
                ),
              ),
      ),
    );
  }

  Widget _buildGestureOverlay() {
    final pct = (_holdProgress * 100).round();
    final dirText = _gesturePreviewDirection?.label ??
        'Parmağınızı sola veya sağa kaydırın';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xE80F172A),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              value: _holdProgress,
              strokeWidth: 3,
              backgroundColor: Colors.white24,
              color: _gestureArmed
                  ? const Color(0xFF4ADE80)
                  : AppColors.uploadYellow,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _gestureArmed
                  ? 'Yön Seçimi Aktif! $dirText'
                  : 'Başlangıç seçimi için basılı tutun... %$pct',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomHighlightBar(AppController c) {
    final fault = c.highlightedFault;
    if (fault != null) {
      final useCum = c.project.numberingMode == NumberingMode.cumulative;
      final loc = fault.formatLocation(useCumulative: useCum);
      return InkWell(
        onTap: () => showDialog(
          context: context,
          builder: (_) => ThermalDetailDialog(
            record: fault,
            useCumulative: useCum,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.arrow_upward_rounded,
                size: 14,
                color: AppColors.panelFault,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '$loc Hatalı (Tıklanınca ısı değeri ve termal fotoğraf açılır)',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.panelFault,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Text(
        'İpucu: Başlamak için panele 2 sn basılı tutup hareket yönüne sürükleyin. '
        'Sıra adına dokunarak panel sayısını görebilirsiniz.',
        style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        textAlign: TextAlign.center,
      ),
    );
  }

  Map<int, List<GesRow>> _groupRowsByTable(
    List<GesRow> rows,
    int rowsPerTable,
  ) {
    final map = <int, List<GesRow>>{};
    for (final row in rows) {
      final t = resolveTableAndRow(row.globalRow, rowsPerTable).tableNumber;
      map.putIfAbsent(t, () => []).add(row);
    }
    return map;
  }

  Widget _buildEmptyState(AppController c) {
    final uploadAction =
        widget.onUploadPressed ?? () => c.pickAndLoadProjectFile();
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border, width: 1.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primaryTeal.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.architecture_rounded,
                    size: 40,
                    color: AppColors.primaryTeal,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Henüz Saha Dosyası Yüklenmedi',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Dosya yüklenmeden ekranda panel gösterilmez. '
                  'AutoCAD, TürkÇizim veya GES saha dosyanızı yüklediğinizde '
                  'yalnızca o dosyadaki paneller ve sıralar haritada görünür.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    _formatBadge('AutoCAD .DXF'),
                    _formatBadge('.SVG'),
                    _formatBadge('.KML'),
                    _formatBadge('.JSON'),
                    _formatBadge('.CSV'),
                    _formatBadge('.TXT'),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: uploadAction,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.uploadYellow,
                      foregroundColor: const Color(0xFF1E293B),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    icon: const Icon(Icons.upload_file_rounded, size: 20),
                    label: const Text(
                      'Saha / AutoCAD Dosyası Yükle',
                      style: TextStyle(fontSize: 13.5),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Text(
                    'İpucu: Dosyanız ikili AutoCAD (.dwg) veya NetCAD (.ncz) ise '
                    'AutoCAD / TürkÇizim / QCAD üzerinden "Farklı Kaydet → '
                    'AutoCAD DXF (ASCII)" (.dxf) veya ".svg" olarak dışa aktarıp yükleyin.',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _formatBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.primaryTeal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: AppColors.primaryTeal.withValues(alpha: 0.25),
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: AppColors.primaryTeal,
        ),
      ),
    );
  }
}

/// Sahada yan yana duran masalar ve aralarındaki boşluklar.
class SiteBand {
  final List<List<GesRow>> tables = [];

  /// Her masanın solundaki boşluk (panel eni biriminde).
  final List<double> gaps = [];

  /// Üstteki bantla arasındaki boşluk (panel boyu biriminde).
  double gapAbove = 0;
  double top = 0;
  double bottom = 0;
}

/// Masaları DXF'teki yerlerine göre yukarıdan aşağıya bantlara ayırır.
List<SiteBand> buildSiteBands(List<GesRow> rows) {
  final byTable = <int, List<GesRow>>{};
  for (final row in rows) {
    byTable.putIfAbsent(row.table!, () => []).add(row);
  }
  final tables = byTable.values.toList()
    ..sort((a, b) => b.first.top!.compareTo(a.first.top!));

  final bands = <SiteBand>[];
  for (final t in tables) {
    final middle = (t.first.top! + t.first.bottom!) / 2;
    if (bands.isEmpty || middle < bands.last.bottom) {
      final band = SiteBand()
        ..top = t.first.top!
        ..bottom = t.first.bottom!;
      if (bands.isNotEmpty) {
        band.gapAbove = math.max(0, bands.last.bottom - band.top);
      }
      bands.add(band);
    }
    bands.last.tables.add(t);
    bands.last.bottom = math.min(bands.last.bottom, t.first.bottom!);
  }

  final left = rows.map((r) => r.x!).reduce(math.min);
  for (final band in bands) {
    band.tables.sort((a, b) => a.first.x!.compareTo(b.first.x!));
    var end = left;
    for (final t in band.tables) {
      band.gaps.add(math.max(0, t.first.x! - end));
      end = t.first.x! + t.map((r) => r.panelCount).reduce(math.max);
    }
  }
  return bands;
}

/// Sık görülen boşluktan belirgin geniş olanlar yol sayılır.
double roadLimit(Iterable<double> gaps) {
  final sorted = gaps.where((g) => g > 0.05).toList()..sort();
  if (sorted.isEmpty) return double.infinity;
  return sorted[sorted.length ~/ 2] * 1.5;
}
