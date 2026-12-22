import 'package:flutter/material.dart';

/// ThrottlePath palette — black, white and gray only, in both themes (dark and
/// light). Colour is kept for data: route speed, speed zones and trip stints.
/// Red means only stop, discard, delete and braking.
///
/// [accent], [danger], [positive] and [onAccent] differ per theme: on dark an
/// accent fill is white with black ink on it, on light it is near-black with white
/// ink on it.
///
/// The accent is already the theme's full-contrast extreme (white on black, black
/// on white), so its "ink" variant is that same colour and clears AA on the canvas
/// directly. Widgets read the active set via [AppColors.of].
///
/// ## The two colour rules
///
/// 1. **Never put [accent] (or [danger]/[positive]) in a `TextStyle.color`.**
///    The bare tokens are *fills*. Text, icons and hairlines use the matching
///    `…Ink` variant, which is set per theme to clear WCAG AA. Fill and ink are
///    kept as separate tokens so a filled control's contrast is governed by
///    [onAccent], not by the ink.
/// 2. **Red means irreversible, and nothing else.** Stop, discard, delete and
///    braking. Peak and max values use the neutral [peak] token instead — ten red
///    rows in a list train the eye to ignore red exactly where it must not be
///    ignored.
///
/// Every text/background pair below is asserted at ≥ 4.5:1 by
/// `test/contrast_test.dart`, so this cannot silently regress.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.border,
    required this.textBright,
    required this.textDim,
    required this.textTertiary,
    required this.accent,
    required this.accentInk,
    required this.danger,
    required this.dangerInk,
    required this.positive,
    required this.positiveInk,
    required this.peak,
    required this.onAccent,
  });

  final Brightness brightness;

  /// App background.
  final Color canvas;

  /// Raised surfaces: cards, sheets, dialogs.
  final Color surface;

  /// A second step above [surface] — sheets stacked over cards, menus, tooltips.
  final Color surfaceRaised;

  /// Hairline borders / dividers.
  final Color border;

  /// Primary text.
  final Color textBright;

  /// Secondary text: labels, captions, units.
  final Color textDim;

  /// Tertiary text: 12sp labels and axis ticks only. Sits at the AA floor —
  /// never use it below 12sp, and never for anything a rider must read in motion.
  final Color textTertiary;

  /// Brand accent used as a *fill* (buttons, markers, badges). White on dark,
  /// near-black on light.
  final Color accent;

  /// Legible accent for text/icons/lines on [canvas]/[surface].
  final Color accentInk;

  /// Red — used as a *fill* (STOP, discard, delete, braking).
  final Color danger;

  /// Legible red for destructive text/lines.
  final Color dangerInk;

  /// Improvement, "better than last time". A *fill*. Achromatic, so it matches
  /// [accent] on each theme.
  final Color positive;

  /// Legible positive text/lines.
  final Color positiveInk;

  /// Peak / max values. Deliberately neutral: red is reserved for irreversible
  /// actions, so a max-speed readout must not borrow its alarm.
  final Color peak;

  /// Text/icon colour placed on top of [accent]/[danger]/[positive] fills: black on
  /// the white dark fills, white on the near-black light fills.
  final Color onAccent;

  bool get isDark => brightness == Brightness.dark;

  static const dark = AppPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF000000), // app background: pure black
    surface: Color(0xFF111111), // cards / sheets
    surfaceRaised: Color(0xFF1C1C1C),
    border: Color(0xFF2E2E2E), // hairline; clears the 1.15:1 floor on every surface
    textBright: Color(0xFFFFFFFF),
    textDim: Color(0xFFA3A3A3),
    textTertiary: Color(0xFF8C8C8C), // AA floor on surfaceRaised
    accent: Color(0xFFFFFFFF), // white fill
    accentInk: Color(0xFFFFFFFF), // white reads directly as text on black
    danger: Color(0xFFFF4D4D),
    dangerInk: Color(0xFFFF6B6B), // brighter red so text clears AA on surfaceRaised
    positive: Color(0xFFFFFFFF),
    positiveInk: Color(0xFFFFFFFF),
    peak: Color(0xFFFFFFFF), // neutral, not red
    onAccent: Color(0xFF000000), // black ink on white fills
  );

  static const light = AppPalette(
    brightness: Brightness.light,
    canvas: Color(0xFFFFFFFF), // app background: pure white
    surface: Color(0xFFF5F5F5),
    surfaceRaised: Color(0xFFFFFFFF), // white is the ceiling; [border] elevates
    // A light hairline that stays visible on white and on surface.
    border: Color(0xFFDADADA),
    textBright: Color(0xFF0A0A0A),
    textDim: Color(0xFF595959),
    textTertiary: Color(0xFF6B6B6B), // AA floor on surface
    accent: Color(0xFF0A0A0A), // near-black fill
    accentInk: Color(0xFF0A0A0A), // near-black reads directly as text on white
    danger: Color(0xFFD92D20),
    dangerInk: Color(0xFFC4281C), // deeper red so text clears AA on surface
    positive: Color(0xFF0A0A0A),
    positiveInk: Color(0xFF0A0A0A),
    peak: Color(0xFF0A0A0A), // neutral, not red
    onAccent: Color(0xFFFFFFFF), // white ink on near-black fills
  );

  @override
  AppPalette copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? surface,
    Color? surfaceRaised,
    Color? border,
    Color? textBright,
    Color? textDim,
    Color? textTertiary,
    Color? accent,
    Color? accentInk,
    Color? danger,
    Color? dangerInk,
    Color? positive,
    Color? positiveInk,
    Color? peak,
    Color? onAccent,
  }) {
    return AppPalette(
      brightness: brightness ?? this.brightness,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      border: border ?? this.border,
      textBright: textBright ?? this.textBright,
      textDim: textDim ?? this.textDim,
      textTertiary: textTertiary ?? this.textTertiary,
      accent: accent ?? this.accent,
      accentInk: accentInk ?? this.accentInk,
      danger: danger ?? this.danger,
      dangerInk: dangerInk ?? this.dangerInk,
      positive: positive ?? this.positive,
      positiveInk: positiveInk ?? this.positiveInk,
      peak: peak ?? this.peak,
      onAccent: onAccent ?? this.onAccent,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      border: Color.lerp(border, other.border, t)!,
      textBright: Color.lerp(textBright, other.textBright, t)!,
      textDim: Color.lerp(textDim, other.textDim, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerInk: Color.lerp(dangerInk, other.dangerInk, t)!,
      positive: Color.lerp(positive, other.positive, t)!,
      positiveInk: Color.lerp(positiveInk, other.positiveInk, t)!,
      peak: Color.lerp(peak, other.peak, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
    );
  }
}

/// Palette accessor for widgets: `final cx = AppColors.of(context);`.
///
/// Falls back to the dark palette if the extension is somehow absent (e.g. a
/// widget built outside the app theme).
class AppColors {
  AppColors._();

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? AppPalette.dark;
}

/// Tabular (monospaced) digits. Without this every live readout re-flows as its
/// digits change — a speed jittering between "8" and "1" widths is measurably
/// harder to read on a moving handlebar. Apply to *any* number that updates.
const List<FontFeature> kTabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

/// Smallest type the app is allowed to render. The audit found 8–9sp unit
/// labels; below 12sp nothing survives sunlight at arm's length.
///
/// The minimal-look spec asked for 11.5sp metadata and 10sp section labels.
/// Both are refused: this floor was raised deliberately after an audit found
/// small type on this exact screen size, and `test/contrast_test.dart` holds it.
/// The minimal look comes from the hierarchy and the hairline rows, not from the
/// bottom two steps being 2sp smaller — so the scale's bottom clamps here.
const double kMinFontSize = 12;

/// Horizontal gutter shared by every list row, section label and header (G6).
/// One number, so a row and the label above it can't drift apart by 4dp.
const double kRowGutter = 18;

/// Vertical padding inside a hairline list row (G6). Rows grow past this when
/// their content needs it — it is padding, never a fixed height.
const double kRowPadding = 13;

ThemeData buildLightTheme() => _themeFrom(AppPalette.light);
ThemeData buildDarkTheme() => _themeFrom(AppPalette.dark);

/// The app's type scale, as an *overlay* on Material's defaults.
///
/// Only the roles the design actually specifies are pinned here; the rest of the
/// `TextTheme` is left to Material, because widgets like `ListTile` and
/// `TextButton` dereference roles (`bodyLarge`, `labelLarge`) with a bang and
/// would crash on a wholesale replacement.
///
/// Inter is bundled as an asset (see pubspec) so it renders offline from first
/// launch; it already carries a `tnum` table, so [kTabularFigures] works
/// without pulling in a second font family. The minimal-look spec was drawn in
/// Barlow; Inter stays, because the only thing Barlow bought was the condensed
/// numeral, and Inter already has the weights and the `tnum` the scale needs.
///
/// Flutter's `letterSpacing` is logical pixels, not ems — the spec's `-0.035em`
/// tracking is converted per role (74 × -0.035 ≈ -2.6) rather than carried as a
/// ratio, so each value below is already the pixel figure.
TextTheme _applyTypeScale(TextTheme base, AppPalette p) {
  return base.copyWith(
    // Live speed. The one number read in motion.
    displayLarge: TextStyle(
      fontFamily: 'Inter',
      fontSize: 74,
      height: 1.0,
      fontWeight: FontWeight.w700,
      letterSpacing: -2.6,
      fontFeatures: kTabularFigures,
      color: p.textBright,
    ),
    // Hero stat — the distance on a summary or detail screen.
    displayMedium: TextStyle(
      fontFamily: 'Inter',
      fontSize: 46,
      height: 1.0,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.4,
      fontFeatures: kTabularFigures,
      color: p.textBright,
    ),
    // Screen titles: "Rides", "Settings".
    titleLarge: TextStyle(
      fontFamily: 'Inter',
      fontSize: 21,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      color: p.textBright,
    ),
    // Stat values and a list row's distance.
    headlineSmall: TextStyle(
      fontFamily: 'Inter',
      fontSize: 18,
      height: 1.1,
      fontWeight: FontWeight.w600,
      fontFeatures: kTabularFigures,
      color: p.textBright,
    ),
    // Ride / trip titles, and a settings row's label.
    titleMedium: TextStyle(
      fontFamily: 'Inter',
      fontSize: 15,
      height: 1.25,
      fontWeight: FontWeight.w600,
      color: p.textBright,
    ),
    // Row labels and prose. Stays `textBright`: this is also the default style
    // for a bare `Text()` inside a Material, so dimming it here would quietly
    // grey out every unstyled string in the app.
    bodyMedium: TextStyle(
      fontFamily: 'Inter',
      fontSize: 14,
      height: 1.35,
      fontWeight: FontWeight.w500,
      color: p.textBright,
    ),
    // Metadata: the one style every "when · how long · how fast" line uses (G3).
    // Never bold — the whole point is that it stops competing with the name and
    // the distance. Clamped up to the 12sp floor from the spec's 11.5.
    bodySmall: TextStyle(
      fontFamily: 'Inter',
      fontSize: kMinFontSize,
      height: 1.3,
      fontWeight: FontWeight.w400,
      fontFeatures: kTabularFigures,
      color: p.textTertiary,
    ),
    // All-caps section labels. Clamped up to the floor from the spec's 10sp;
    // all-caps at 10sp is the hardest thing on the screen to read in daylight.
    labelSmall: TextStyle(
      fontFamily: 'Inter',
      fontSize: kMinFontSize,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.7,
      color: p.textTertiary,
    ),
  );
}

/// App-wide theme built from a palette.
ThemeData _themeFrom(AppPalette p) {
  final base = ThemeData(useMaterial3: true, brightness: p.brightness);

  // Built field-by-field rather than from a stock ColorScheme.dark()/light():
  // the leftover Material defaults (notably `primary`'s lavender) were tinting
  // app bars and dialogs straight through the palette.
  final scheme = ColorScheme(
    brightness: p.brightness,
    primary: p.accentInk,
    onPrimary: p.onAccent,
    primaryContainer: p.accent,
    onPrimaryContainer: p.onAccent,
    secondary: p.accentInk,
    onSecondary: p.onAccent,
    surface: p.surface,
    onSurface: p.textBright,
    surfaceContainerHighest: p.surfaceRaised,
    onSurfaceVariant: p.textDim,
    surfaceTint: Colors.transparent,
    outline: p.border,
    outlineVariant: p.border,
    error: p.danger,
    onError: p.onAccent,
    errorContainer: p.danger,
    onErrorContainer: p.onAccent,
    shadow: const Color(0xFF000000),
    scrim: const Color(0xFF000000),
    inverseSurface: p.textBright,
    onInverseSurface: p.canvas,
    inversePrimary: p.accent,
  );

  // Inter + palette colours go on to *all* of Material's roles first, then the
  // design's six roles are layered on top. Doing it in this order keeps roles
  // the design never mentions (labelLarge on buttons, bodyLarge on list tiles)
  // populated instead of null.
  final text = _applyTypeScale(
    base.textTheme.apply(
      fontFamily: 'Inter',
      bodyColor: p.textBright,
      displayColor: p.textBright,
    ),
    p,
  );

  return base.copyWith(
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.canvas,
    colorScheme: scheme,
    extensions: [p],
    textTheme: text,
    // Material 3 tints every elevated surface with `surfaceTint` (which
    // defaulted to the scheme's lavender primary) — that, plus the absence of an
    // AppBarTheme, is what turned the light app bar lavender. Tint is killed
    // globally here; elevation is expressed with `border` instead.
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.textBright,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: p.textBright),
      actionsIconTheme: IconThemeData(color: p.textBright),
      titleTextStyle: text.titleMedium!.copyWith(fontSize: 18),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: text.titleMedium!.copyWith(fontSize: 18),
      contentTextStyle: text.bodyMedium!.copyWith(fontSize: 14),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      textStyle: text.bodyMedium!.copyWith(fontSize: 14, color: p.textBright),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.surfaceRaised,
      contentTextStyle: text.bodyMedium!.copyWith(fontSize: 14),
    ),
    // Colour and weight only — leaving `space` to Material so a future bare
    // `Divider()` keeps its normal vertical padding.
    dividerTheme: DividerThemeData(color: p.border, thickness: 1),
    iconTheme: IconThemeData(color: p.textBright),
    listTileTheme: ListTileThemeData(
      textColor: p.textBright,
      iconColor: p.textDim,
    ),
  );
}
