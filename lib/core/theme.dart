import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Apple system colors (iOS light appearance).
class AppColors {
  static const primary = Color(0xFF007AFF); // systemBlue
  static const success = Color(0xFF34C759); // systemGreen
  static const warning = Color(0xFFFF9500); // systemOrange
  static const danger = Color(0xFFFF3B30); // systemRed
  static const indigo = Color(0xFF5856D6);
  static const teal = Color(0xFF30B0C7);
  static const background = Color(0xFFF2F2F7); // systemGroupedBackground
  static const fill = Color(0x1F767680); // tertiarySystemFill, for search fields and chips
  static const border = Color(0xFFD1D1D6); // opaque separator
  static const label = Color(0xFF000000);
  static const textMuted = Color(0xFF8A8A8E); // secondaryLabel
  static const neutral = Color(0xFF8E8E93); // systemGray
}

class AppRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
}

/// On a real iPhone the system font (SF Pro) is used. SF Pro may not be shipped on web / Android,
/// so there Inter stands in for SF Text and Inter Tight for SF Display (20pt and up).
bool get _useSystemFont => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

String? get appFontFamily => _useSystemFont ? null : GoogleFonts.inter().fontFamily;

String? get _displayFontFamily => _useSystemFont ? null : GoogleFonts.interTight().fontFamily;

/// Tracking that makes text sit as tight as SF: Apple's own values on iOS, tighter on Inter (a wider face).
double iosTracking(double size) {
  if (_useSystemFont) return size >= 20 ? 0.35 : (size >= 15 ? -0.4 : -0.08);
  if (size < 12) return 0;
  return -0.022 * size;
}

TextStyle _ios(double size, FontWeight weight, Color color, {double? height}) => TextStyle(
      fontFamily: size >= 20 ? _displayFontFamily : appFontFamily,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: iosTracking(size),
      height: height,
      color: color,
    );

/// iOS text styles (Human Interface Guidelines sizes).
class AppText {
  // One step below Apple's default sizes (34/22/17/15/13) so screens look less crowded.
  static TextStyle largeTitle({Color color = AppColors.label}) => _ios(28, FontWeight.w700, color, height: 1.2);

  static TextStyle title({Color color = AppColors.label}) => _ios(20, FontWeight.w700, color);

  static TextStyle headline({Color color = AppColors.label}) => _ios(15, FontWeight.w600, color);

  static TextStyle body({Color color = AppColors.label}) => _ios(15, FontWeight.w400, color);

  static TextStyle subhead({Color color = AppColors.textMuted}) => _ios(14, FontWeight.w400, color);

  static TextStyle footnote({Color color = AppColors.textMuted, FontWeight weight = FontWeight.w400}) =>
      _ios(12, weight, color);
}

/// Material's type scale re-tuned to iOS: body text 15–17pt, negative tracking, no extra-heavy weights.
TextTheme _iosTextTheme(TextTheme base) {
  TextStyle? fix(TextStyle? s, double size, FontWeight weight) =>
      s?.merge(_ios(size, weight, AppColors.label)).copyWith(height: 1.3);
  return base.copyWith(
    displayLarge: fix(base.displayLarge, 34, FontWeight.w700),
    displayMedium: fix(base.displayMedium, 30, FontWeight.w700),
    displaySmall: fix(base.displaySmall, 26, FontWeight.w700),
    headlineLarge: fix(base.headlineLarge, 26, FontWeight.w700),
    headlineMedium: fix(base.headlineMedium, 20, FontWeight.w700),
    headlineSmall: fix(base.headlineSmall, 18, FontWeight.w600),
    titleLarge: fix(base.titleLarge, 18, FontWeight.w600),
    titleMedium: fix(base.titleMedium, 15, FontWeight.w600),
    titleSmall: fix(base.titleSmall, 14, FontWeight.w600),
    bodyLarge: fix(base.bodyLarge, 15, FontWeight.w400),
    bodyMedium: fix(base.bodyMedium, 14, FontWeight.w400),
    bodySmall: fix(base.bodySmall, 12, FontWeight.w400),
    labelLarge: fix(base.labelLarge, 14, FontWeight.w600),
    labelMedium: fix(base.labelMedium, 12, FontWeight.w500),
    labelSmall: fix(base.labelSmall, 11, FontWeight.w500),
  );
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    primary: AppColors.primary,
    error: AppColors.danger,
    surface: Colors.white,
    onSurface: AppColors.label,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    // iOS behaviour everywhere: bouncing scroll, swipe-back page transitions, centered titles, ‹ back chevron.
    platform: TargetPlatform.iOS,
    splashFactory: NoSplash.splashFactory,
    highlightColor: const Color(0x14000000),
  );
  final radius = BorderRadius.circular(AppRadius.md);
  final textTheme = _iosTextTheme(base.textTheme);

  return base.copyWith(
    textTheme: textTheme,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      foregroundColor: AppColors.primary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: AppText.headline(),
      iconTheme: const IconThemeData(color: AppColors.primary),
      actionsIconTheme: const IconThemeData(color: AppColors.primary),
    ),
    // Flutter draws the Android ← on web even with platform iOS; force the iOS ‹ chevron everywhere.
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(CupertinoIcons.back, size: 28),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: AppColors.neutral,
      titleTextStyle: AppText.body(),
      subtitleTextStyle: AppText.footnote(),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.border, space: 1, thickness: 0.5),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: AppText.body(color: const Color(0xFFC4C4C6)),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.primary)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.danger)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: AppText.headline(),
      ),
    ),
    // iOS "tinted" button: light blue fill, no outline.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: AppColors.primary.withValues(alpha: 0.12),
        foregroundColor: AppColors.primary,
        minimumSize: const Size.fromHeight(50),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: AppText.headline(),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.primary, textStyle: AppText.body()),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: AppColors.fill,
      shape: const StadiumBorder(),
      side: BorderSide.none,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xF21C1C1E),
      contentTextStyle: AppText.footnote(color: Colors.white, weight: FontWeight.w500).copyWith(fontSize: 15),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.neutral),
    // iOS tab bar: translucent white, no pill indicator, blue selected icon.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xF2F9F9F9),
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      overlayColor: WidgetStateProperty.all(Colors.transparent),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            size: 26,
            color: states.contains(WidgetState.selected) ? AppColors.primary : AppColors.neutral,
          )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
            fontFamily: appFontFamily,
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: states.contains(WidgetState.selected) ? AppColors.primary : AppColors.neutral,
          )),
    ),
  );
}
