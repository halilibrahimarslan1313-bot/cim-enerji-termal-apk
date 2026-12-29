import 'package:material_ui/material_ui.dart';

class AppColors {
  static const Color primaryTeal = Color(0xFF0D5C54);
  static const Color primaryTealDark = Color(0xFF08423C);
  static const Color primaryTealLight = Color(0xFF1B7B71);
  static const Color navPillActive = Color(0xFF16796E);
  static const Color navPillInactive = Color(0xFF106A61);
  static const Color syncBlue = Color(0xFF0284C7);
  static const Color uploadYellow = Color(0xFFF5B700);
  static const Color uploadYellowDark = Color(0xFFD99E00);

  static const Color panelOk = Color(0xFF16A34A);
  static const Color panelOkFill = Color(0xFFE6F8EC);
  static const Color panelFault = Color(0xFFD62828);
  static const Color panelFaultFill = Color(0xFFFDE8E8);
  static const Color panelUnscanned = Color(0xFFCBD5E1);
  static const Color panelUnscannedFill = Color(0xFFF8FAFC);
  static const Color panelMissing = Color(0xFF94A3B8);
  static const Color panelMissingFill = Color(0xFFE2E8F0);
  static const Color panelSelected = Color(0xFF0EA5E9);

  static const Color background = Color(0xFFF1F5F9);
  static const Color surface = Colors.white;
  static const Color border = Color(0xFFCBD5E1);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF475569);
  static const Color danger = Color(0xFFC92A2A);
  static const Color warning = Color(0xFFD97706);
}

class AppTheme {
  static ThemeData build() {
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: 'DejaVuSans',
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primaryTeal,
        primary: AppColors.primaryTeal,
        secondary: AppColors.syncBlue,
        error: AppColors.danger,
        surface: AppColors.surface,
      ),
      scaffoldBackgroundColor: AppColors.background,
    );

    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.primaryTeal,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          textStyle: const TextStyle(
            fontFamily: 'DejaVuSans',
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
    );
  }
}
