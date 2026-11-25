import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Builds the dark graphite Material 3 theme from [AppTokens].
///
/// This file is intentionally not imported by the running app during Slice 0A.
/// It goes live in Slice 1, once screens consume the tokens directly.
ThemeData buildGraphiteTheme() {
  const tokens = AppTokens.graphite;
  final clear = tokens.bg.withValues(alpha: 0);

  const buttonMinimumSize = Size(48, 48);
  const buttonPadding = EdgeInsets.symmetric(
    horizontal: AppTokens.spacing20,
    vertical: AppTokens.spacing12,
  );
  const buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppTokens.radiusButton)),
  );
  const cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppTokens.radiusCard)),
  );
  const inputShape = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(AppTokens.radiusInput)),
  );

  final colorScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: tokens.accent,
    onPrimary: tokens.onAccent,
    primaryContainer: tokens.accentSoft,
    onPrimaryContainer: tokens.text,
    secondary: tokens.textMuted,
    onSecondary: tokens.bg,
    secondaryContainer: tokens.accentSoft,
    onSecondaryContainer: tokens.text,
    tertiary: tokens.ok,
    onTertiary: tokens.bg,
    tertiaryContainer: tokens.okSoft,
    onTertiaryContainer: tokens.ok,
    error: tokens.danger,
    onError: tokens.bg,
    errorContainer: tokens.dangerSoft,
    onErrorContainer: tokens.danger,
    surface: tokens.bg,
    onSurface: tokens.text,
    surfaceContainerLowest: tokens.bg,
    surfaceContainerLow: tokens.surface,
    surfaceContainer: tokens.surface,
    surfaceContainerHigh: tokens.surfaceAlt,
    surfaceContainerHighest: tokens.surfaceAlt,
    outline: tokens.borderStrong,
    outlineVariant: tokens.border,
    shadow: clear,
    scrim: tokens.bg,
    inverseSurface: tokens.text,
    onInverseSurface: tokens.bg,
    inversePrimary: tokens.accentSoft,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: tokens.bg,
    canvasColor: tokens.bg,
    dividerColor: tokens.border,
    extensions: const <ThemeExtension<dynamic>>[tokens],
    textTheme: TextTheme(
      headlineLarge: AppTokens.headline.copyWith(color: tokens.text),
      headlineMedium: AppTokens.title.copyWith(color: tokens.text),
      titleLarge: AppTokens.title.copyWith(color: tokens.text),
      titleMedium: AppTokens.bodyLarge.copyWith(
        color: tokens.text,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: AppTokens.bodyLarge.copyWith(color: tokens.text),
      bodyMedium: AppTokens.body.copyWith(color: tokens.text),
      bodySmall: AppTokens.bodySmall.copyWith(color: tokens.textMuted),
      labelLarge: AppTokens.body.copyWith(
        color: tokens.text,
        fontWeight: FontWeight.w500,
      ),
      labelMedium: AppTokens.bodySmall.copyWith(color: tokens.text),
      labelSmall: AppTokens.caption.copyWith(color: tokens.textMuted),
    ),
    iconTheme: IconThemeData(color: tokens.text),
    dividerTheme: DividerThemeData(
      color: tokens.border,
      thickness: 1,
      space: 1,
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: tokens.bg,
      foregroundColor: tokens.text,
      surfaceTintColor: clear,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: AppTokens.title.copyWith(color: tokens.text),
      iconTheme: IconThemeData(color: tokens.text),
    ),
    cardTheme: CardThemeData(
      color: tokens.surface,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: cardShape.copyWith(
        side: BorderSide(color: tokens.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surface,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      barrierColor: tokens.bg.withValues(alpha: 0.62),
      insetPadding: const EdgeInsets.all(AppTokens.spacing24),
      shape: RoundedRectangleBorder(
        borderRadius:
            const BorderRadius.all(Radius.circular(AppTokens.radiusSheet)),
        side: BorderSide(color: tokens.border),
      ),
      iconColor: tokens.text,
      titleTextStyle: AppTokens.title.copyWith(color: tokens.text),
      contentTextStyle: AppTokens.body.copyWith(color: tokens.textMuted),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: tokens.surface,
      hintStyle: AppTokens.body.copyWith(color: tokens.textMuted),
      labelStyle: AppTokens.bodySmall.copyWith(color: tokens.textMuted),
      errorStyle: AppTokens.bodySmall.copyWith(color: tokens.danger),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spacing16,
        vertical: AppTokens.spacing12,
      ),
      border: inputShape.copyWith(
        borderSide: BorderSide(color: tokens.borderStrong),
      ),
      enabledBorder: inputShape.copyWith(
        borderSide: BorderSide(color: tokens.borderStrong),
      ),
      focusedBorder: inputShape.copyWith(
        borderSide: BorderSide(color: tokens.accent, width: 1.5),
      ),
      errorBorder: inputShape.copyWith(
        borderSide: BorderSide(color: tokens.danger),
      ),
      focusedErrorBorder: inputShape.copyWith(
        borderSide: BorderSide(color: tokens.danger, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize:
            const WidgetStatePropertyAll<Size>(buttonMinimumSize),
        padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
          buttonPadding,
        ),
        shape: const WidgetStatePropertyAll<OutlinedBorder>(buttonShape),
        elevation: const WidgetStatePropertyAll<double>(0),
        textStyle: WidgetStatePropertyAll<TextStyle>(
          AppTokens.bodyLarge.copyWith(fontWeight: FontWeight.w600),
        ),
        backgroundColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.disabled)
              ? tokens.accentSoft
              : tokens.accent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.disabled)
              ? tokens.textMuted
              : tokens.onAccent,
        ),
        overlayColor: WidgetStatePropertyAll<Color>(
          tokens.onAccent.withValues(alpha: 0.08),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize:
            const WidgetStatePropertyAll<Size>(buttonMinimumSize),
        padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
          buttonPadding,
        ),
        shape: const WidgetStatePropertyAll<OutlinedBorder>(buttonShape),
        elevation: const WidgetStatePropertyAll<double>(0),
        textStyle: WidgetStatePropertyAll<TextStyle>(
          AppTokens.bodyLarge.copyWith(fontWeight: FontWeight.w500),
        ),
        backgroundColor: WidgetStatePropertyAll<Color>(clear),
        foregroundColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.disabled)
              ? tokens.textMuted
              : tokens.text,
        ),
        side: WidgetStateProperty.resolveWith<BorderSide>(
          (Set<WidgetState> states) => BorderSide(
            color: states.contains(WidgetState.disabled)
                ? tokens.textMuted
                : tokens.borderStrong,
          ),
        ),
        overlayColor: WidgetStatePropertyAll<Color>(
          tokens.accentSoft,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize:
            const WidgetStatePropertyAll<Size>(buttonMinimumSize),
        padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
          buttonPadding,
        ),
        shape: const WidgetStatePropertyAll<OutlinedBorder>(buttonShape),
        elevation: const WidgetStatePropertyAll<double>(0),
        textStyle: WidgetStatePropertyAll<TextStyle>(
          AppTokens.bodyLarge.copyWith(fontWeight: FontWeight.w500),
        ),
        backgroundColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) =>
              states.contains(WidgetState.pressed) ? tokens.accentSoft : clear,
        ),
        foregroundColor: WidgetStatePropertyAll<Color>(tokens.text),
        overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tokens.surfaceAlt,
      contentTextStyle: AppTokens.body.copyWith(color: tokens.text),
      actionTextColor: tokens.accent,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      insetPadding: const EdgeInsets.all(AppTokens.spacing16),
      shape: RoundedRectangleBorder(
        borderRadius:
            const BorderRadius.all(Radius.circular(AppTokens.radiusCard)),
        side: BorderSide(color: tokens.border),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: tokens.accent,
      linearTrackColor: tokens.surfaceAlt,
      circularTrackColor: tokens.surfaceAlt,
    ),
  );
}
