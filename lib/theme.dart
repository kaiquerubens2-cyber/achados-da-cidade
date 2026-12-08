import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Identidade visual do Achados da Cidade, baseada no ícone do app
/// (lupa dourada sobre o mapa de Atalaia).
class AppColors {
  static const Color navy = Color(0xFF0A2A5E);
  static const Color navyDeep = Color(0xFF06204A);
  static const Color emerald = Color(0xFF12A150);
  static const Color emeraldBright = Color(0xFF22C55E);
  static const Color found = Color(0xFF16A34A);
  static const Color gold = Color(0xFFFFC107);
  static const Color goldBright = Color(0xFFFACC15);
  static const Color coral = Color(0xFFF97316);
  static const Color bgLight = Color(0xFFF6F9FF);
  static const Color bgDark = Color(0xFF0B1220);
  static const Color ink = Color(0xFF0B1B33);
  static const Color greyReturned = Color(0xFF6B7280);

  /// Gradiente da marca (diagonal), usado na tela de boas-vindas e no FAB.
  static const LinearGradient brandGradient = LinearGradient(
    colors: [navy, emerald],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Gradiente vertical do cabeçalho da Home (começa em azul-marinho
  /// para emendar sem costura com a AppBar).
  static const LinearGradient headerGradient = LinearGradient(
    colors: [navy, emerald],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );
}

final ColorScheme _lightScheme = ColorScheme.fromSeed(
  seedColor: AppColors.navy,
  brightness: Brightness.light,
).copyWith(
  primary: AppColors.navy,
  onPrimary: Colors.white,
  secondary: AppColors.emerald,
  onSecondary: Colors.white,
  tertiary: AppColors.gold,
  onTertiary: const Color(0xFF3A2E00),
  error: const Color(0xFFDC2626),
  onError: Colors.white,
  surface: AppColors.bgLight,
  onSurface: AppColors.ink,
  surfaceContainerLowest: Colors.white,
  surfaceContainerLow: Colors.white,
  surfaceContainer: const Color(0xFFEDF2FC),
  surfaceContainerHigh: const Color(0xFFE6EEFB),
  surfaceContainerHighest: const Color(0xFFDCE7FA),
);

final ColorScheme _darkScheme = ColorScheme.fromSeed(
  seedColor: AppColors.navy,
  brightness: Brightness.dark,
).copyWith(
  primary: const Color(0xFF8FB6FF),
  onPrimary: AppColors.navyDeep,
  secondary: const Color(0xFF34D399),
  onSecondary: const Color(0xFF052E1B),
  tertiary: AppColors.goldBright,
  onTertiary: const Color(0xFF3A2E00),
  error: const Color(0xFFF87171),
  onError: const Color(0xFF450A0A),
  surface: AppColors.bgDark,
  onSurface: const Color(0xFFE6EEF9),
  surfaceContainerLowest: const Color(0xFF0E1830),
  surfaceContainerLow: const Color(0xFF0F1A2E),
  surfaceContainer: const Color(0xFF12203A),
  surfaceContainerHigh: const Color(0xFF16263F),
  surfaceContainerHighest: const Color(0xFF1C2E4D),
);

TextTheme _textTheme(Color onSurface, Color onSurfaceVariant) {
  TextStyle style(
    double size,
    FontWeight weight, {
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return GoogleFonts.plusJakartaSans(
      fontSize: size,
      fontWeight: weight,
      color: color ?? onSurface,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  return TextTheme(
    displaySmall: style(32, FontWeight.w800, letterSpacing: -0.5),
    headlineMedium: style(26, FontWeight.w800, letterSpacing: -0.4),
    headlineSmall: style(23, FontWeight.w800, letterSpacing: -0.3),
    titleLarge: style(20, FontWeight.w800),
    titleMedium: style(16, FontWeight.w700),
    titleSmall: style(14, FontWeight.w700),
    bodyLarge: style(16, FontWeight.w400, height: 1.5),
    bodyMedium: style(14, FontWeight.w400, height: 1.5),
    bodySmall:
        style(12, FontWeight.w400, color: onSurfaceVariant, height: 1.4),
    labelLarge: style(15, FontWeight.w700),
    labelMedium: style(12, FontWeight.w600),
    labelSmall: style(11, FontWeight.w600, color: onSurfaceVariant),
  );
}

ThemeData _buildTheme(ColorScheme scheme) {
  final textTheme = _textTheme(scheme.onSurface, scheme.onSurfaceVariant);
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: IconThemeData(color: scheme.onSurface),
      actionsIconTheme: IconThemeData(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 1,
      shadowColor: AppColors.navy.withValues(alpha: 0.12),
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: buttonShape,
        textStyle: textTheme.labelLarge,
        elevation: 0,
        shadowColor: Colors.transparent,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: buttonShape,
        textStyle: textTheme.labelLarge,
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: buttonShape,
        side: BorderSide(color: scheme.outline, width: 1.4),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        textStyle: textTheme.labelLarge,
        shape: buttonShape,
      ),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: scheme.outlineVariant),
      backgroundColor: scheme.surfaceContainerHighest,
      selectedColor: scheme.primary,
      secondarySelectedColor: scheme.primary,
      labelStyle: textTheme.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      showCheckmark: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      labelStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
      ),
      prefixIconColor: scheme.onSurfaceVariant,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: AppColors.navy.withValues(alpha: 0.10),
      elevation: 3,
      height: 68,
      indicatorColor: AppColors.gold,
      indicatorShape: const StadiumBorder(),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          color: scheme.onSurface,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected ? AppColors.navy : scheme.onSurfaceVariant,
          size: 24,
        );
      }),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
      ),
      extendedTextStyle: textTheme.labelLarge,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor:
          scheme.brightness == Brightness.dark ? const Color(0xFF1C2E4D) : AppColors.navy,
      contentTextStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      elevation: 4,
    ),
    dialogTheme: DialogThemeData(
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      titleTextStyle: textTheme.titleLarge,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      titleTextStyle: textTheme.titleMedium,
      subtitleTextStyle: textTheme.bodySmall,
      iconColor: scheme.onSurfaceVariant,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
  );
}

final ThemeData lightTheme = _buildTheme(_lightScheme);
final ThemeData darkTheme = _buildTheme(_darkScheme);
