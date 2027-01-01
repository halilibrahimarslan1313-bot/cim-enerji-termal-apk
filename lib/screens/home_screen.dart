import 'package:material_ui/material_ui.dart';

import '../models/ges_project.dart';
import '../services/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/cad_import_dialog.dart';
import '../widgets/field_map_view.dart';
import '../widgets/pdf_export_dialog.dart';
import '../widgets/top_nav_bar.dart';
import 'connection_screen.dart';
import 'control_screen.dart';

/// Cim Enerji Mobil Uygulama Ana Ekranı (Teknik Şartname Şekil 1).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final AppController _controller = AppController();
  bool _recoveryDialogShown = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onStateChanged);
    _controller.initialize();
  }

  @override
  void dispose() {
    _controller.removeListener(_onStateChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (_controller.pendingRecoverySession != null && !_recoveryDialogShown) {
      _recoveryDialogShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showRecoveryDialog();
      });
    }
    setState(() {});
  }

  void _showRecoveryDialog() {
    final count = _controller.pendingRecoveryScanCount;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.restore_rounded, color: AppColors.primaryTeal),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Yarım kalan tarama bulundu, devam edilsin mi?',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          'Önceki oturumdan yerel SQLite veritabanına kaydedilmiş $count adet '
          'panel verisi bulundu. Haritayı kaldığınız yerden birebir geri yüklemek '
          'ister misiniz?',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _controller.discardSessionRecovery();
            },
            child: const Text('Yeni Oturum Başlat'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _controller.acceptSessionRecovery();
            },
            child: const Text('Devam Et'),
          ),
        ],
      ),
    );
  }

  void _openPdfDialog() {
    showDialog(
      context: context,
      builder: (_) => PdfExportDialog(controller: _controller),
    );
  }

  /// "Günlük Verileri Sıfırla" -> Onayla / Reddet uyarı penceresi.
  /// Onayla seçildiğinde silme öncesinde arka planda otomatik yedek (.json / .zip) alınır.
  void _confirmDailyReset() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppColors.danger),
            SizedBox(width: 8),
            Text(
              'Günlük Verileri Sıfırla',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Text(
          'Bu işlem bugünkü ${_controller.records.length} tarama kaydını haritadan temizleyecektir.\n\n'
          '• "Onayla" seçilirse silme öncesinde arka planda otomatik olarak '
          '.json ve .zip yedek (tüm termal görseller dahil) alınır.\n'
          '• "Reddet" seçilirse hiçbir veri silinmez ve taramaya devam edilir.',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          OutlinedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _controller.showMessage('Sıfırlama iptal edildi, taramaya devam ediliyor.');
            },
            child: const Text('Reddet'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final backup = await _controller.backupAndResetDailyData();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    duration: const Duration(seconds: 5),
                    content: Text(
                      'Yedek kaydedildi: ${backup.zipPath.split('/').last} '
                      '(${backup.recordCount} kayıt, ${backup.imageCount} termal PNG)',
                    ),
                  ),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    backgroundColor: AppColors.danger,
                    content: Text('Yedek alınamadığı için sıfırlama durduruldu: $e'),
                  ),
                );
              }
            },
            child: const Text('Onayla'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleUploadFile() async {
    final result = await _controller.pickProjectFile();
    if (!mounted || result.cancelled) return;

    if (result.cadPreview != null) {
      final imported = await showDialog<GesProject>(
        context: context,
        builder: (_) => CadImportDialog(
          preview: result.cadPreview!,
          initialRowsPerTable: _controller.project.rowsPerTable,
        ),
      );
      if (imported != null) {
        await _controller.loadCustomProject(imported);
      }
      return;
    }

    if (result.conversionRequired != null) {
      final ex = result.conversionRequired!;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.info_outline_rounded, color: AppColors.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ex.title,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            ex.message,
            style: const TextStyle(fontSize: 13),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Anladım'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.isLoading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.primaryTeal),
              SizedBox(height: 12),
              Text(
                'Cim Enerji Termal Analiz yükleniyor...',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: Column(
        children: [
          TopNavBar(
            controller: _controller,
            onUploadPressed: _handleUploadFile,
          ),
          if (_controller.statusBanner != null) _buildStatusBanner(),
          Expanded(child: _buildBody()),
          _buildBottomActionBar(),
        ],
      ),
    );
  }

  Widget _buildStatusBanner() {
    return Container(
      width: double.infinity,
      color: const Color(0xFFE0F2FE),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded,
              size: 16, color: AppColors.syncBlue),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _controller.statusBanner!,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF0C4A6E),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          InkWell(
            onTap: _controller.clearBanner,
            child: const Icon(Icons.close_rounded,
                size: 16, color: Color(0xFF0C4A6E)),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    switch (_controller.currentTab) {
      case AppTab.mapReport:
        return FieldMapView(
          controller: _controller,
          onUploadPressed: _handleUploadFile,
        );
      case AppTab.control:
        return ControlScreen(controller: _controller);
      case AppTab.connection:
        return ConnectionScreen(controller: _controller);
    }
  }

  /// Şekil 1 alt aksiyon butonları: "Gün Sonu PDF Oluştur" & "Günlük Verileri Sıfırla"
  Widget _buildBottomActionBar() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _openPdfDialog,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryTeal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 19),
                label: const Text(
                  'Gün Sonu PDF Oluştur',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _confirmDailyReset,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.danger,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                icon: const Icon(Icons.delete_sweep_rounded, size: 19),
                label: const Text(
                  'Günlük Verileri Sıfırla',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
