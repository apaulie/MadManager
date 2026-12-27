import 'package:flutter/material.dart';

/// High-contrast "warehouse" theme: navy chrome, safety-yellow primary actions,
/// white cards on grey, big bold type, large tap targets. Readable at arm's length,
/// in bad light, with gloves on.
class MM {
  static const navy = Color(0xFF0B2E6B);
  static const navyDark = Color(0xFF13284F);
  static const safety = Color(0xFFFFC400); // hazard yellow: the "do something" color
  static const ink = Color(0xFF111418);

  // Movement kinds, also used for icons in history.
  static const add = Color(0xFF1B873F);
  static const remove = Color(0xFFC62828);
  static const move = Color(0xFF1565C0);
  static const count = Color(0xFFB26A00);

  static Color kind(String movementKind) => switch (movementKind) {
    'receive' => add,
    'remove' => remove,
    'move' => move,
    'adjust' => count,
    _ => navy,
  };
}

ThemeData buildTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;

  final scheme =
      ColorScheme.fromSeed(
        seedColor: MM.navy,
        brightness: brightness,
        contrastLevel: 1.0,
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      ).copyWith(
        primary: isDark ? const Color(0xFF9CC2FF) : MM.navy,
        onPrimary: isDark ? MM.ink : Colors.white,
        secondary: MM.safety,
        onSecondary: MM.ink,
        error: isDark ? const Color(0xFFFF8A80) : MM.remove,
        surface: isDark ? const Color(0xFF1A1F29) : Colors.white,
        onSurface: isDark ? Colors.white : MM.ink,
        onSurfaceVariant: isDark ? const Color(0xFFC9D1DE) : const Color(0xFF3D4552),
        outline: isDark ? const Color(0xFF8C96A8) : const Color(0xFF5A6270),
        outlineVariant: isDark ? const Color(0xFF39414F) : const Color(0xFFCDD3DD),
      );

  final base = ThemeData(colorScheme: scheme, useMaterial3: true);

  final textTheme = base.textTheme
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
      .copyWith(
        titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
        titleSmall: base.textTheme.titleSmall?.copyWith(fontSize: 15, fontWeight: FontWeight.w800),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 17, fontWeight: FontWeight.w500),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
        labelLarge: base.textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w800),
      );

  final cardRadius = BorderRadius.circular(14);

  return base.copyWith(
    textTheme: textTheme,
    scaffoldBackgroundColor: isDark ? const Color(0xFF0E1117) : const Color(0xFFE6EAF0),
    appBarTheme: AppBarTheme(
      backgroundColor: isDark ? MM.navyDark : MM.navy,
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: const TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      ),
      iconTheme: const IconThemeData(size: 28, color: Colors.white),
      actionsIconTheme: const IconThemeData(size: 28, color: Colors.white),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 74,
      backgroundColor: scheme.surface,
      elevation: 8,
      shadowColor: Colors.black,
      indicatorColor: MM.safety,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 28,
          color: states.contains(WidgetState.selected) ? MM.ink : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 14,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w900 : FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: MM.safety,
      foregroundColor: MM.ink,
      elevation: 6,
      highlightElevation: 10,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      extendedTextStyle: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.3,
      ),
      extendedIconLabelSpacing: 10,
      extendedSizeConstraints: const BoxConstraints(minHeight: 60, minWidth: 60),
      iconSize: 28,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: MM.safety,
        foregroundColor: MM.ink,
        disabledBackgroundColor: scheme.outlineVariant,
        minimumSize: const Size(64, 54),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        foregroundColor: scheme.primary,
        side: BorderSide(color: scheme.primary, width: 2),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48), iconSize: 26),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: isDark ? 0 : 1.5,
      shadowColor: Colors.black54,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: BorderSide(color: scheme.outlineVariant, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    listTileTheme: ListTileThemeData(
      minTileHeight: 68,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: scheme.onSurface),
      subtitleTextStyle: TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        color: scheme.onSurfaceVariant,
        height: 1.3,
      ),
      iconColor: scheme.primary,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isDark ? const Color(0xFF232A36) : Colors.white,
      labelStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      floatingLabelStyle: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: scheme.primary,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outline, width: 1.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 2.5),
      ),
    ),
    searchBarTheme: SearchBarThemeData(
      elevation: const WidgetStatePropertyAll(2),
      backgroundColor: WidgetStatePropertyAll(scheme.surface),
      constraints: const BoxConstraints(minHeight: 58),
      side: WidgetStatePropertyAll(BorderSide(color: scheme.outline, width: 1.5)),
      textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      hintStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: scheme.onSurfaceVariant),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 50)),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme.primary : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outline, width: 1.5)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      elevation: 10,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      textStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.onSurface),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.onSurface),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: scheme.onSurface),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: MM.ink,
      contentTextStyle: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
  );
}
