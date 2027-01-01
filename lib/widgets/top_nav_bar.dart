import 'package:material_ui/material_ui.dart';

import '../services/app_controller.dart';
import '../theme/app_theme.dart';

/// Teknik Şartname Şekil 1'deki üst gezinme ve aksiyon çubuğu:
/// CİM ENERJİ | Harita / Rapor | Kontrol | Bağlantı | Eksikleri Eşitle (Sync) | Dosya Yükle
class TopNavBar extends StatelessWidget {
  final AppController controller;
  final VoidCallback? onUploadPressed;

  const TopNavBar({
    super.key,
    required this.controller,
    this.onUploadPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.primaryTeal,
        boxShadow: [
          BoxShadow(
            color: Color(0x28000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Padding(
                  padding: EdgeInsets.only(right: 12, left: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.solar_power_rounded,
                        color: AppColors.uploadYellow,
                        size: 20,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'CİM ENERJİ',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
                _navPill(
                  label: 'Harita / Rapor',
                  icon: Icons.grid_view_rounded,
                  active: controller.currentTab == AppTab.mapReport,
                  onTap: () => controller.setTab(AppTab.mapReport),
                ),
                const SizedBox(width: 6),
                _navPill(
                  label: 'Kontrol',
                  icon: Icons.tune_rounded,
                  active: controller.currentTab == AppTab.control,
                  onTap: () => controller.setTab(AppTab.control),
                ),
                const SizedBox(width: 6),
                _navPill(
                  label: 'Bağlantı',
                  icon: controller.espStatus.connected
                      ? Icons.wifi_rounded
                      : Icons.wifi_off_rounded,
                  active: controller.currentTab == AppTab.connection,
                  indicatorColor: controller.espStatus.connected
                      ? const Color(0xFF4ADE80)
                      : null,
                  onTap: () => controller.setTab(AppTab.connection),
                ),
                const SizedBox(width: 10),
                _actionButton(
                  label: controller.isSyncing
                      ? 'Eşitleniyor...'
                      : 'Eksikleri Eşitle (Sync)',
                  icon: controller.isSyncing
                      ? Icons.hourglass_top_rounded
                      : Icons.sync_rounded,
                  bgColor: AppColors.syncBlue,
                  fgColor: Colors.white,
                  badgeCount: controller.missingCount,
                  onTap: controller.isSyncing
                      ? null
                      : () => controller.syncMissingPanelsFromEsp32(),
                ),
                const SizedBox(width: 8),
                _actionButton(
                  label: 'Dosya Yükle',
                  icon: Icons.upload_file_rounded,
                  bgColor: AppColors.uploadYellow,
                  fgColor: const Color(0xFF1E293B),
                  onTap: onUploadPressed ?? () => controller.pickAndLoadProjectFile(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navPill({
    required String label,
    required IconData icon,
    required bool active,
    Color? indicatorColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? Colors.white : AppColors.navPillInactive,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: indicatorColor ??
                    (active ? AppColors.primaryTeal : Colors.white),
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: active ? AppColors.primaryTeal : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionButton({
    required String label,
    required IconData icon,
    required Color bgColor,
    required Color fgColor,
    int badgeCount = 0,
    VoidCallback? onTap,
  }) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fgColor),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: fgColor,
                ),
              ),
              if (badgeCount > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.panelFault,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
