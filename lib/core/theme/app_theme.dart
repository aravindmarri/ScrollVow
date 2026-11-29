import 'package:material_ui/material_ui.dart';

/// The "Obsidian & Copper" palette.
///
/// Every text/background pairing used by the app meets WCAG AA (4.5:1) in both
/// appearances; the ratios are recorded next to the colours they apply to.
abstract final class SvPalette {
  /// Page background in the dark appearance.
  static const Color obsidian = Color(0xFF101114);

  /// Raised surfaces in the dark appearance.
  static const Color graphite = Color(0xFF1C1E23);
  static const Color graphiteHigh = Color(0xFF25282E);

  /// Brand accent. 6.6:1 on obsidian, 5.8:1 on graphite.
  static const Color copper = Color(0xFFC98B63);

  /// Accent for the light appearance. 5.4:1 on paper, 6.1:1 on white.
  static const Color copperDeep = Color(0xFF8F5330);

  /// Primary text in the dark appearance. 15.1:1 on obsidian.
  static const Color bone = Color(0xFFEDE5DC);

  /// Secondary text in the dark appearance. 6.5:1 on obsidian, 5.8:1 on graphite.
  static const Color ash = Color(0xFF96989F);

  /// Page background in the light appearance.
  static const Color paper = Color(0xFFF6F1EB);

  /// Secondary text in the light appearance. 5.8:1 on paper.
  static const Color slate = Color(0xFF5B5D65);

  static const Color outlineDark = Color(0xFF30333A);
  static const Color outlineLight = Color(0xFFD9D0C5);
}

/// Colours for protection states. They are separate from the brand accent on
/// purpose: copper means "ScrollVow", green means "verified as protecting".
@immutable
class SvStatusColors extends ThemeExtension<SvStatusColors> {
  const SvStatusColors({
    required this.protected,
    required this.attention,
    required this.problem,
    required this.neutral,
  });

  static const SvStatusColors dark = SvStatusColors(
    protected: Color(0xFF7DB48C),
    attention: Color(0xFFE0B062),
    problem: Color(0xFFE8857A),
    neutral: SvPalette.ash,
  );

  static const SvStatusColors light = SvStatusColors(
    protected: Color(0xFF2F6B41),
    attention: Color(0xFF8A5A00),
    problem: Color(0xFFA8382C),
    neutral: SvPalette.slate,
  );

  /// Only ever used once the native engine has verified active protection.
  final Color protected;
  final Color attention;
  final Color problem;
  final Color neutral;

  static SvStatusColors of(BuildContext context) =>
      Theme.of(context).extension<SvStatusColors>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  SvStatusColors copyWith({Color? protected, Color? attention, Color? problem, Color? neutral}) =>
      SvStatusColors(
        protected: protected ?? this.protected,
        attention: attention ?? this.attention,
        problem: problem ?? this.problem,
        neutral: neutral ?? this.neutral,
      );

  @override
  SvStatusColors lerp(ThemeExtension<SvStatusColors>? other, double t) {
    if (other is! SvStatusColors) return this;
    return SvStatusColors(
      protected: Color.lerp(protected, other.protected, t) ?? protected,
      attention: Color.lerp(attention, other.attention, t) ?? attention,
      problem: Color.lerp(problem, other.problem, t) ?? problem,
      neutral: Color.lerp(neutral, other.neutral, t) ?? neutral,
    );
  }
}

/// Spacing scale used throughout the UI.
abstract final class SvSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;

  static const double radius = 18;
  static const double radiusSmall = 12;

  /// Apple's minimum comfortable touch target.
  static const double minTouchTarget = 44;

  static const EdgeInsets page = EdgeInsets.symmetric(horizontal: md);
}

abstract final class AppTheme {
  static ThemeData dark() => _build(
    const ColorScheme.dark(
      primary: SvPalette.copper,
      onPrimary: SvPalette.obsidian,
      primaryContainer: Color(0xFF3A2A20),
      onPrimaryContainer: SvPalette.bone,
      secondary: SvPalette.ash,
      onSecondary: SvPalette.obsidian,
      secondaryContainer: SvPalette.graphiteHigh,
      onSecondaryContainer: SvPalette.bone,
      tertiary: SvPalette.copper,
      onTertiary: SvPalette.obsidian,
      error: Color(0xFFE8857A),
      onError: SvPalette.obsidian,
      surface: SvPalette.obsidian,
      onSurface: SvPalette.bone,
      onSurfaceVariant: SvPalette.ash,
      surfaceContainerLowest: Color(0xFF0B0C0E),
      surfaceContainerLow: Color(0xFF16181C),
      surfaceContainer: SvPalette.graphite,
      surfaceContainerHigh: SvPalette.graphiteHigh,
      surfaceContainerHighest: Color(0xFF2D3037),
      outline: Color(0xFF5A5D66),
      outlineVariant: SvPalette.outlineDark,
      inverseSurface: SvPalette.bone,
      onInverseSurface: SvPalette.obsidian,
      inversePrimary: SvPalette.copperDeep,
    ),
    SvStatusColors.dark,
  );

  static ThemeData light() => _build(
    const ColorScheme.light(
      primary: SvPalette.copperDeep,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFF0DFD2),
      onPrimaryContainer: Color(0xFF3A2010),
      secondary: SvPalette.slate,
      onSecondary: Colors.white,
      secondaryContainer: SvPalette.bone,
      onSecondaryContainer: SvPalette.obsidian,
      tertiary: SvPalette.copperDeep,
      onTertiary: Colors.white,
      error: Color(0xFFA8382C),
      onError: Colors.white,
      surface: SvPalette.paper,
      onSurface: SvPalette.obsidian,
      onSurfaceVariant: SvPalette.slate,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Color(0xFFFBF8F4),
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Color(0xFFEFE8E0),
      surfaceContainerHighest: SvPalette.bone,
      outline: Color(0xFF8B8378),
      outlineVariant: SvPalette.outlineLight,
      inverseSurface: SvPalette.graphite,
      onInverseSurface: SvPalette.bone,
      inversePrimary: SvPalette.copper,
    ),
    SvStatusColors.light,
  );

  static ThemeData _build(ColorScheme scheme, SvStatusColors status) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: scheme.brightness,
      scaffoldBackgroundColor: scheme.surface,
      splashFactory: NoSplash.splashFactory,
      extensions: [status],
    );

    final textTheme = base.textTheme
        .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
        .copyWith(
          displaySmall: base.textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            height: 1.1,
          ),
          headlineMedium: base.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
          titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.4),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.4),
          labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        );

    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(SvSpacing.radius));
    const buttonPadding = EdgeInsets.symmetric(horizontal: SvSpacing.lg, vertical: 14);
    const buttonMinimum = Size(64, 50);

    return base.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SvSpacing.radius),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: buttonMinimum,
          padding: buttonPadding,
          shape: shape,
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: buttonMinimum,
          padding: buttonPadding,
          shape: shape,
          side: BorderSide(color: scheme.outline),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(SvSpacing.minTouchTarget, SvSpacing.minTouchTarget),
          textStyle: textTheme.labelLarge,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SvSpacing.radiusSmall),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SvSpacing.radiusSmall),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SvSpacing.radiusSmall),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        elevation: 0,
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => textTheme.labelMedium?.copyWith(
            color: states.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: states.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: SvSpacing.md, vertical: 2),
        minVerticalPadding: 10,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: shape,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onInverseSurface),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
    );
  }
}
