import 'package:flutter/material.dart';

/// Design tokens and the app theme. See docs/app-ui-guidelines.md.

/// Spacing scale: every padding and gap uses one of these.
abstract final class Spacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Corner radii: small chips, cards and inputs, sheets and drawers.
abstract final class Radii {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
}

/// Brand orange, also used for the 3D world's highlights.
const brandColor = Color(0xfff28c28);

/// Semantic colours the Material scheme lacks.
extension SemanticColors on ColorScheme {
  /// Connected, passed, on.
  Color get success => const Color(0xff5bd68a);
  Color get onSuccess => const Color(0xff00391c);
}

abstract final class AppTheme {
  /// Dark only: the robot's OLED face and the 3D model read best on dark.
  static ThemeData dark() {
    final colors = ColorScheme.fromSeed(
      seedColor: brandColor,
      brightness: Brightness.dark,
    );
    final base = ThemeData(colorScheme: colors, useMaterial3: true);
    final text = base.textTheme;
    // Five sizes in total; nothing smaller than 12 (labels and numbers
    // only), secondary text is 13.
    final textTheme = text.copyWith(
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: text.titleSmall?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 15),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 15),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 13,
        color: colors.onSurfaceVariant,
      ),
      labelLarge: text.labelLarge?.copyWith(fontSize: 15),
      labelMedium: text.labelMedium?.copyWith(fontSize: 13),
      labelSmall: text.labelSmall?.copyWith(fontSize: 12),
    );
    return base.copyWith(
      textTheme: textTheme,
      scaffoldBackgroundColor: colors.surface,
      appBarTheme: AppBarTheme(
        centerTitle: true,
        scrolledUnderElevation: 0,
        backgroundColor: colors.surface,
        titleTextStyle: textTheme.titleMedium?.copyWith(
          color: colors.onSurface,
        ),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
        titleTextStyle: textTheme.bodyLarge?.copyWith(color: colors.onSurface),
        subtitleTextStyle: textTheme.bodySmall,
        leadingAndTrailingTextStyle: textTheme.bodySmall,
        iconColor: colors.onSurfaceVariant,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colors.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.lg),
        ),
      ),
      dividerTheme: DividerThemeData(
        space: 1,
        thickness: 1,
        color: colors.outlineVariant.withValues(alpha: 0.5),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerHighest,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          borderSide: BorderSide.none,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.lg)),
        ),
      ),
      dialogTheme: DialogThemeData(
        titleTextStyle: textTheme.titleMedium?.copyWith(
          color: colors.onSurface,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: colors.surfaceContainer,
        labelTextStyle: WidgetStatePropertyAll(textTheme.labelSmall),
      ),
    );
  }
}
