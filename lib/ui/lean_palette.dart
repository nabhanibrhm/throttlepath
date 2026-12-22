import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The severity ramp for lean angle: one neutral gray, deepening with magnitude.
///
/// **Single-hue on purpose.** Lean magnitude is a *sequential* quantity, and a
/// green→red ramp is the language of *status* — it says "this value is bad". The
/// external audit proposed exactly that, borrowed from a MotoGP graphic, and it was
/// declined for two reasons. It reintroduces the value judgement this feature
/// deliberately refuses (there is no lean score, because leaning further is not
/// better riding — it is a fact about the road), and a rainbow for a magnitude is a
/// known anti-pattern: position on the axis already carries the number, so colour
/// only has to carry *how much*, which a single gray ramp does.
///
/// **Calibrated to the bike, not to the data.** The ramp spans
/// 0 → [kLeanScaleMaxDegrees], because a road bike scrapes a footpeg near 45°.
/// The audit's scale saturated at 25°, which would paint an ordinary commute in
/// alarm colours — this rider's rides peak near 18°. Under this ramp 18° sits in the
/// middle of the scale, which is what 18° actually is.
///
/// The ramp is a neutral gray scale: no hue, so the only thing a step can say is
/// how much lean there is. Both ramps are strictly monotonic in OKLab lightness with
/// ≥0.03 steps, and every step clears 3:1 against canvas and surface — except
/// #666666, which is 2.97:1 on surfaceRaised. Dark mode is stepped separately rather
/// than flipped: on a black canvas a sequential ramp runs dim→bright, on a white one
/// light→dark.

/// Top of the lean scale, in degrees — the gauge's full sweep and the point where
/// the ramp reaches its deepest step. A road bike is scraping hard parts here.
const double kLeanScaleMaxDegrees = 45.0;

/// Dim → bright neutral gray, for the black canvas.
const List<Color> _darkRamp = [
  Color(0xFF666666),
  Color(0xFF8C8C8C),
  Color(0xFFB3B3B3),
  Color(0xFFD9D9D9),
  Color(0xFFFFFFFF), // full white is the top of the scale
];

/// Light → dark neutral gray, for the white canvas. Stepped down far enough that
/// even the lightest fill clears 3:1 on white and on the light surface; the audit's
/// own light steps sat at 1.28:1, which is an invisible bar.
const List<Color> _lightRamp = [
  Color(0xFF8A8A8A),
  Color(0xFF707070),
  Color(0xFF575757),
  Color(0xFF383838),
  Color(0xFF0A0A0A), // near-black is the top of the scale
];

/// The ramp's anchor stops for the active theme, low lean first.
List<Color> leanRamp(AppPalette cx) => cx.isDark ? _darkRamp : _lightRamp;

/// The colour for a lean of [degrees] (sign ignored — magnitude is what the ramp
/// encodes), interpolated between the anchor stops.
Color leanSeverityColor(AppPalette cx, double degrees) {
  final ramp = leanRamp(cx);
  final t = (degrees.abs() / kLeanScaleMaxDegrees).clamp(0.0, 1.0);
  final scaled = t * (ramp.length - 1);
  final i = scaled.floor().clamp(0, ramp.length - 1);
  if (i >= ramp.length - 1) return ramp.last;
  return Color.lerp(ramp[i], ramp[i + 1], scaled - i)!;
}

/// The severity bands the gauge paints and the legend would name, as
/// `(fromDegrees, toDegrees, colour)` across the full scale.
///
/// Ten-degree bands rather than the histogram's five: the gauge is read at a
/// glance, and five bands over 45° is more edges than an arc that size can show.
List<({int from, int to, Color color})> leanBands(AppPalette cx) {
  const step = 10;
  return [
    for (var from = 0; from < kLeanScaleMaxDegrees; from += step)
      (
        from: from,
        to: (from + step).clamp(0, kLeanScaleMaxDegrees.round()),
        // Mid-band colour, so a band reads as the lean it represents rather than
        // as its own lower edge.
        color: leanSeverityColor(cx, from + step / 2),
      ),
  ];
}
