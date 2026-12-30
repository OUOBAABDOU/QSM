import 'package:flutter/material.dart';

import 'qsm_colors.dart';

abstract final class QsmTheme {
  static final ThemeData light = _light();

  static ThemeData _light() {
    const rounded = BorderRadius.all(Radius.circular(12));
    const tableLabel = TextStyle(fontWeight: FontWeight.w600, fontSize: 13);
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2563EB),
      primary: const Color(0xFF2563EB),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFE3EEFC),
      onPrimaryContainer: QsmColors.navy,
      secondary: QsmColors.emerald,
      onSecondary: const Color(0xFF032E24),
      secondaryContainer: QsmTone.success.background,
      onSecondaryContainer: QsmTone.success.foreground,
      error: QsmTone.danger.foreground,
      onError: Colors.white,
      errorContainer: QsmTone.danger.background,
      onErrorContainer: QsmTone.danger.foreground,
      surface: QsmColors.surface,
      onSurface: QsmColors.ink,
      onSurfaceVariant: QsmColors.muted,
      surfaceContainerLow: QsmColors.canvas,
      surfaceContainerHigh: QsmTone.neutral.background,
      outline: QsmColors.outline,
      outlineVariant: QsmColors.border,
    );
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: 'QsmRoboto',
      colorScheme: colors,
      scaffoldBackgroundColor: QsmColors.canvas,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      focusColor: const Color(0x332563EB),
      visualDensity: VisualDensity.standard,
    );
    final text = base.textTheme;
    const buttonSize = Size(48, 48);
    const buttonShape = RoundedRectangleBorder(borderRadius: rounded);
    const border = OutlineInputBorder(borderRadius: rounded);

    return base.copyWith(
      textTheme: text.copyWith(
        bodyLarge: text.bodyLarge?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        bodyMedium: text.bodyMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        titleMedium: text.titleMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w600,
        ),
        titleLarge: text.titleLarge?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w700,
        ),
        headlineMedium:
            text.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        headlineSmall:
            text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        bodySmall: text.bodySmall?.copyWith(color: QsmColors.muted),
        labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: QsmColors.surface,
        foregroundColor: QsmColors.navy,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: QsmColors.border)),
      ),
      cardTheme: const CardThemeData(
        color: QsmColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: rounded,
          side: BorderSide(color: QsmColors.border),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: QsmColors.border,
        thickness: 1,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: QsmColors.surface,
        border: border,
        enabledBorder: border.copyWith(
          borderSide: const BorderSide(color: QsmColors.outline),
        ),
        disabledBorder: border.copyWith(
          borderSide: const BorderSide(color: QsmColors.border),
        ),
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 2),
        ),
        errorBorder:
            border.copyWith(borderSide: BorderSide(color: colors.error)),
        focusedErrorBorder: border.copyWith(
          borderSide: BorderSide(color: colors.error, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: buttonSize,
          shape: buttonShape,
        ).copyWith(
          side: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.focused)
                  ? const BorderSide(color: Color(0xFF60A5FA), width: 2)
                  : null),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: buttonSize,
          shape: buttonShape,
        ).copyWith(
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return const BorderSide(color: QsmColors.border);
            }
            return states.contains(WidgetState.focused)
                ? const BorderSide(color: QsmColors.navy, width: 2)
                : const BorderSide(color: QsmColors.outline);
          }),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style:
            TextButton.styleFrom(minimumSize: buttonSize, shape: buttonShape),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: buttonSize),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: QsmColors.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: const Color(0xFFEAF1FF),
        height: 72,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? QsmColors.navy
                : QsmColors.muted,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? QsmColors.navy
                : QsmColors.muted,
          ),
        ),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: QsmColors.navy,
        indicatorColor: Color(0xFF24466C),
        selectedIconTheme: IconThemeData(color: Colors.white),
        unselectedIconTheme: IconThemeData(color: Color(0xFFD6E2F0)),
        selectedLabelTextStyle: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: TextStyle(color: Color(0xFFD6E2F0)),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: QsmColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: rounded),
      ),
      chipTheme: base.chipTheme.copyWith(
        side: const BorderSide(color: QsmColors.border),
        backgroundColor: QsmTone.neutral.background,
        labelStyle: text.labelMedium?.copyWith(color: QsmColors.ink),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: QsmColors.navy,
        contentTextStyle: TextStyle(color: Colors.white),
        actionTextColor: Color(0xFF6EE7B7),
      ),
      dataTableTheme: DataTableThemeData(
        headingRowColor: const WidgetStatePropertyAll(Color(0xFFF1F5F9)),
        headingTextStyle: tableLabel.copyWith(color: QsmColors.navy),
        dataTextStyle: text.bodyMedium,
        dataRowMinHeight: 48,
        dataRowMaxHeight: double.infinity,
        horizontalMargin: 16,
        columnSpacing: 24,
        dividerThickness: 1,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: Color(0xFF047857),
      ),
    );
  }
}
