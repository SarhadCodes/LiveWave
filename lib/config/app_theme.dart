import 'package:flutter/material.dart';

import 'app_typography.dart';

class AppTheme {
  // Ultra-premium dark gray and white color palette
  static const Color primaryColor = Color(0xFFFFFFFF); // Pure white
  static const Color secondaryColor = Color(0xFFE5E5E5); // Light gray
  static const Color backgroundColor = Color(0xFF0D0D0D); // Almost black
  static const Color surfaceColor = Color(0xFF1A1A1A); // Dark gray surface
  static const Color cardColor = Color(0xFF242424); // Card background
  
  // Text colors
  static const Color textPrimary = Color(0xFFFFFFFF); // White
  static const Color textSecondary = Color(0xFFB8B8B8); // Medium gray
  static const Color textTertiary = Color(0xFF6B6B6B); // Dark gray
  
  // Accent colors - subtle and premium
  static const Color accentRed = Color(0xFFE63946); // Muted red for live
  static const Color accentGreen = Color(0xFF2A9D8F); // Muted teal
  static const Color accentGold = Color(0xFFD4AF37); // Gold accent
  static const Color accentCyan = Color(0xFF06AED5); // Muted cyan
  
  // Focus colors for TV - subtle white glow
  static const Color focusColor = Color(0xFFFFFFFF);
  static const Color focusGlow = Color(0x33FFFFFF); // Subtle white glow
  
  // Category colors - muted and sophisticated
  static const Map<String, Color> categoryColors = {
    'News': Color(0xFFE63946), // Muted red
    'Sports': Color(0xFF2A9D8F), // Muted teal
    'Entertainment': Color(0xFFD4AF37), // Gold
    'Movies': Color(0xFF9D4EDD), // Muted purple
    'Music': Color(0xFFE76F51), // Muted coral
    'Kids': Color(0xFF06AED5), // Muted cyan
    'Documentary': Color(0xFF588157), // Muted green
    'General': Color(0xFFB8B8B8), // Medium gray
  };

  // Get category color with fallback
  static Color getCategoryColor(String category) {
    return categoryColors[category] ?? categoryColors['General']!;
  }

  // Dark theme configuration
  static ThemeData get darkTheme => darkThemeFor('en');

  static ThemeData darkThemeFor(String language, {bool premium = true}) {
    return premium ? _premiumTheme(language) : _classicTheme(language);
  }

  /// The interface that shipped before the premium pass. Settings can restore it.
  static ThemeData _classicTheme(String language) {
    final text = AppTypography.textTheme(
      language,
      primary: textPrimary,
      secondary: textSecondary,
      tertiary: textTertiary,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: AppTypography.fontFamily(language),
      colorScheme: const ColorScheme.dark(
        primary: primaryColor,
        secondary: secondaryColor,
        surface: surfaceColor,
        error: accentRed,
      ),
      scaffoldBackgroundColor: backgroundColor,
      appBarTheme: AppBarTheme(
        backgroundColor: backgroundColor,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: text.headlineSmall?.copyWith(fontSize: 22, color: textPrimary),
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      textTheme: text,
      focusColor: focusColor,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primaryColor,
        selectionColor: primaryColor.withValues(alpha: 0.3),
        selectionHandleColor: primaryColor,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: backgroundColor,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.2),
        ),
      ),
      iconTheme: const IconThemeData(
        color: textPrimary,
      ),
    );
  }

  static ThemeData _premiumTheme(String language) {
    const background = Color(0xFF070708);
    const surface = Color(0xFF121214);
    const card = Color(0xFF1A1A1D);
    final text = AppTypography.textTheme(
      language,
      primary: textPrimary,
      secondary: const Color(0xFFA7A7AD),
      tertiary: const Color(0xFF6E6E74),
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(18));
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: AppTypography.fontFamily(language),
      splashFactory: InkSparkle.splashFactory,
      colorScheme: const ColorScheme.dark(
        primary: primaryColor,
        secondary: secondaryColor,
        surface: surface,
        error: accentRed,
      ),
      scaffoldBackgroundColor: background,
      canvasColor: background,
      dividerColor: Colors.white.withValues(alpha: 0.08),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.headlineSmall?.copyWith(
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: language == 'ku' ? 0 : 0.2,
          color: textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        elevation: 0,
        shape: shape,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: card,
        contentTextStyle: text.bodyMedium?.copyWith(color: textPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF141416),
        hintStyle: text.bodyMedium,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Colors.white, width: 1.2),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: card,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: text.labelLarge?.copyWith(color: textPrimary),
      ),
      dividerTheme: DividerThemeData(
        color: Colors.white.withValues(alpha: 0.08),
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: primaryColor),
      textTheme: text,
      focusColor: focusColor,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primaryColor,
        selectionColor: primaryColor.withValues(alpha: 0.28),
        selectionHandleColor: primaryColor,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: background,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: TextStyle(
            fontWeight: FontWeight.w700,
            letterSpacing: language == 'ku' ? 0 : 0.4,
          ),
        ),
      ),
      iconTheme: const IconThemeData(color: textPrimary),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
    );
  }

  // Spacing constants
  static const double spacingXS = 4.0;
  static const double spacingS = 8.0;
  static const double spacingM = 16.0;
  static const double spacingL = 24.0;
  static const double spacingXL = 32.0;
  static const double spacingXXL = 48.0;

  // Border radius - more sharp/modern
  static const double radiusS = 8.0;
  static const double radiusM = 10.0;
  static const double radiusL = 14.0;
  static const double radiusXL = 20.0;
  
  // TV-specific dimensions - Compact and sleek
  static const double tvCardWidth = 320.0;
  static const double tvCardHeight = 210.0;
  static const double tvFocusScale = 1.10;
  static const double tvFocusBorderWidth = 3.5;

  // Mobile-specific dimensions
  static const double mobileCardAspectRatio = 16 / 9;
  static const double mobileGridSpacing = 12.0;
}
