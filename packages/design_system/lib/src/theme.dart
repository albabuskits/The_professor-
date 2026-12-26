import 'package:flutter/material.dart';

/// Brand colour tokens shared by the client and Super Admin apps.
class AppColors {
  const AppColors._();

  // Brand palette: deep royal navy with a refined gold accent.
  static const Color navy = Color(0xFF0E1B3A);
  static const Color navyLight = Color(0xFF1B2E5C);
  static const Color indigo = Color(0xFF3346D3);
  static const Color gold = Color(0xFFC79A3C);
  static const Color goldSoft = Color(0xFFE7C778);

  static const Color success = Color(0xFF16875B);
  static const Color warning = Color(0xFFC77C12);
  static const Color danger = Color(0xFFC0392B);
  static const Color info = Color(0xFF2474B5);

  // Soft tinted surfaces used for badges, banners and icon tiles.
  static const Color successSoft = Color(0xFFE3F4EC);
  static const Color warningSoft = Color(0xFFFDEFDF);
  static const Color dangerSoft = Color(0xFFFDECEA);
  static const Color infoSoft = Color(0xFFE7F1FA);
  static const Color goldSoftTint = Color(0xFFFBF3E2);

  // Light surfaces
  static const Color lightBackground = Color(0xFFF4F6FB);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceAlt = Color(0xFFEDF1F9);
  static const Color lightBorder = Color(0xFFDDE3EF);
  static const Color lightText = Color(0xFF15203B);
  static const Color lightMuted = Color(0xFF5C6A85);

  // Dark surfaces
  static const Color darkBackground = Color(0xFF0A1122);
  static const Color darkSurface = Color(0xFF121C33);
  static const Color darkSurfaceAlt = Color(0xFF1A2745);
  static const Color darkBorder = Color(0xFF263657);
  static const Color darkText = Color(0xFFE9EEF9);
  static const Color darkMuted = Color(0xFF9BA9C4);
}

/// Spacing, radius and elevation tokens.
class AppSpacing {
  const AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double radiusLg = 18;
  static const double radiusXl = 24;

  static const double sidebarWidth = 256;
  static const double railWidth = 84;
  static const double contentMaxWidth = 1440;

  static const EdgeInsets pagePadding = EdgeInsets.all(20);
  static const EdgeInsets cardPadding = EdgeInsets.all(18);
}

class AppShadows {
  const AppShadows._();

  static const List<BoxShadow> soft = [
    BoxShadow(color: Color(0x140E1B3A), blurRadius: 18, offset: Offset(0, 6)),
  ];
  static const List<BoxShadow> dark = [
    BoxShadow(color: Color(0x40000000), blurRadius: 22, offset: Offset(0, 8)),
  ];
}

/// Material 3 light and dark themes for The Professor.
class AppTheme {
  const AppTheme._();

  static const String fontFamily = 'IBMPlexSansArabic';

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ColorScheme _scheme(Brightness brightness) {
    if (brightness == Brightness.light) {
      return ColorScheme.fromSeed(
        seedColor: AppColors.indigo,
        brightness: Brightness.light,
      ).copyWith(
        primary: AppColors.indigo,
        onPrimary: Colors.white,
        secondary: AppColors.gold,
        onSecondary: AppColors.navy,
        tertiary: AppColors.info,
        error: AppColors.danger,
        surface: AppColors.lightSurface,
        onSurface: AppColors.lightText,
        onSurfaceVariant: AppColors.lightMuted,
        surfaceContainerHighest: AppColors.lightSurfaceAlt,
        outline: AppColors.lightBorder,
        outlineVariant: AppColors.lightBorder,
      );
    }
    return ColorScheme.fromSeed(
      seedColor: AppColors.indigo,
      brightness: Brightness.dark,
    ).copyWith(
      primary: const Color(0xFF8292FF),
      onPrimary: AppColors.navy,
      secondary: AppColors.goldSoft,
      onSecondary: AppColors.navy,
      tertiary: const Color(0xFF6FB7EC),
      error: const Color(0xFFFF7A6B),
      surface: AppColors.darkSurface,
      onSurface: AppColors.darkText,
      onSurfaceVariant: AppColors.darkMuted,
      surfaceContainerHighest: AppColors.darkSurfaceAlt,
      outline: AppColors.darkBorder,
      outlineVariant: AppColors.darkBorder,
    );
  }

  static ThemeData _build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final scheme = _scheme(brightness);
    final background = isLight ? AppColors.lightBackground : AppColors.darkBackground;
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final muted = isLight ? AppColors.lightMuted : AppColors.darkMuted;

    final baseText = ThemeData(brightness: brightness, fontFamily: fontFamily).textTheme;
    final textTheme = baseText
        .copyWith(
          headlineLarge: baseText.headlineLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
          headlineMedium: baseText.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
          headlineSmall: baseText.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          titleLarge: baseText.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          titleMedium: baseText.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          labelLarge: baseText.labelLarge?.copyWith(fontWeight: FontWeight.w600),
          bodySmall: baseText.bodySmall?.copyWith(color: muted),
        )
        .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: background,
      textTheme: textTheme,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight ? Colors.white : AppColors.darkSurfaceAlt,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        hintStyle: TextStyle(color: muted),
        labelStyle: TextStyle(color: muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          borderSide: BorderSide(color: scheme.error, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 46),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusMd)),
          textStyle: const TextStyle(fontFamily: fontFamily, fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(48, 46),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusMd)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusMd)),
          textStyle: const TextStyle(fontFamily: fontFamily, fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusSm)),
          textStyle: const TextStyle(fontFamily: fontFamily, fontWeight: FontWeight.w600),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusSm)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: isLight ? AppColors.lightSurfaceAlt : AppColors.darkSurfaceAlt,
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        labelStyle: TextStyle(fontFamily: fontFamily, fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: isLight ? Colors.white : AppColors.darkSurface,
        indicatorColor: scheme.primary.withAlpha(34),
        selectedIconTheme: IconThemeData(color: scheme.primary),
        unselectedIconTheme: IconThemeData(color: muted),
        selectedLabelTextStyle: TextStyle(color: scheme.primary, fontSize: 12, fontWeight: FontWeight.w600),
        unselectedLabelTextStyle: TextStyle(color: muted, fontSize: 12),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isLight ? Colors.white : AppColors.darkSurface,
        indicatorColor: scheme.primary.withAlpha(34),
        elevation: 0,
        height: 66,
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusMd)),
        backgroundColor: isLight ? AppColors.navy : AppColors.darkSurfaceAlt,
        contentTextStyle: const TextStyle(fontFamily: fontFamily, color: Colors.white),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isLight ? Colors.white : AppColors.darkSurface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppSpacing.radiusXl)),
        ),
      ),
      dialogTheme: DialogTheme(
        backgroundColor: isLight ? Colors.white : AppColors.darkSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusLg)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusLg)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.navy,
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        ),
        textStyle: const TextStyle(fontFamily: fontFamily, color: Colors.white, fontSize: 12),
      ),
    );
  }
}
