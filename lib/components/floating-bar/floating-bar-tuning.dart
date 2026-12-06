import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';

/// Knobs of the floating bottom bar, so its look can be tried out live.
///
/// The values are the light-theme ones; dark mode lifts the fill slightly,
/// triples the shadow and mixes much less white into the tint (see
/// [floatingBarThemeData]).
///
/// Every field can be tuned further in [showFloatingBarPlayground] without
/// touching code, then copied back here as a preset.
@immutable
class FloatingBarTuning {
  const FloatingBarTuning({
    required this.id,
    required this.label,
    required this.blur,
    required this.saturation,
    required this.fillOpacity,
    required this.radius,
    required this.offset,
    required this.borderAlpha,
    required this.shadowAlpha,
    required this.tintLift,
    required this.pillAlpha,
    this.edgeHighlightAlpha,
    this.docked = false,
  });

  /// Stable identifier, used to highlight the matching preset chip.
  final String id;

  /// Name shown in the playground.
  final String label;

  /// Gaussian blur sigma of the content behind the bar. 0 paints no backdrop.
  final double blur;

  /// Saturation of the blurred backdrop. 1 leaves colours unchanged.
  final double saturation;

  /// Opacity of the tint drawn over the backdrop.
  final double fillOpacity;

  /// Corner radius of the bar. Values at or above half the bar height round
  /// into a capsule.
  final double radius;

  /// Padding between the bar and the screen edges.
  final double offset;

  /// Opacity of the hairline outline. 0 draws none.
  final double borderAlpha;

  /// Opacity of the drop shadow. 0 draws none.
  final double shadowAlpha;

  /// How much white is mixed into `surfaceContainerHigh` for the tint.
  final double tintLift;

  /// Opacity of the wash drawn behind the selected item, like Revolut's dock.
  /// 0 draws none.
  final double pillAlpha;

  /// Opacity of the glossy line along the inside of the top edge, or null for
  /// a matte surface.
  final double? edgeHighlightAlpha;

  /// Whether the bar spans the full width and sits on the bottom edge, under
  /// the system navigation area, instead of floating.
  final bool docked;

  FloatingBarTuning copyWith({
    String? id,
    String? label,
    double? blur,
    double? saturation,
    double? fillOpacity,
    double? radius,
    double? offset,
    double? borderAlpha,
    double? shadowAlpha,
    double? tintLift,
    double? pillAlpha,
    double? edgeHighlightAlpha,
    bool? docked,
  }) {
    return FloatingBarTuning(
      id: id ?? this.id,
      label: label ?? this.label,
      blur: blur ?? this.blur,
      saturation: saturation ?? this.saturation,
      fillOpacity: fillOpacity ?? this.fillOpacity,
      radius: radius ?? this.radius,
      offset: offset ?? this.offset,
      borderAlpha: borderAlpha ?? this.borderAlpha,
      shadowAlpha: shadowAlpha ?? this.shadowAlpha,
      tintLift: tintLift ?? this.tintLift,
      pillAlpha: pillAlpha ?? this.pillAlpha,
      edgeHighlightAlpha: edgeHighlightAlpha ?? this.edgeHighlightAlpha,
      docked: docked ?? this.docked,
    );
  }

  /// Matte frosted glass: a milky, low-contrast fill with a hairline outline
  /// and no glossy highlight. The current default.
  static const FloatingBarTuning oneUiMatte = FloatingBarTuning(
    id: 'oneUiMatte',
    label: 'One UI matte',
    blur: 15,
    saturation: 1.1,
    fillOpacity: 0.40,
    radius: 32,
    offset: 18,
    borderAlpha: 0.55,
    shadowAlpha: 0.1,
    tintLift: 0.28,
    pillAlpha: 0.055,
  );

  /// Heavier fill, almost solid: glass only as a hint.
  static const FloatingBarTuning matteDense = FloatingBarTuning(
    id: 'matteDense',
    label: 'Matte dense',
    blur: 10,
    saturation: 1.0,
    fillOpacity: 0.94,
    radius: 28,
    offset: 10,
    borderAlpha: 0.30,
    shadowAlpha: 0.06,
    tintLift: 0.34,
    pillAlpha: 0.05,
  );

  /// More see-through, more blur: the frost is obvious.
  static const FloatingBarTuning frosted = FloatingBarTuning(
    id: 'frosted',
    label: 'Frosted',
    blur: 32,
    saturation: 1.15,
    fillOpacity: 0.62,
    radius: 28,
    offset: 10,
    borderAlpha: 0.70,
    shadowAlpha: 0.12,
    tintLift: 0.22,
    pillAlpha: 0.06,
  );

  /// Matte glass shaped as a stadium.
  static const FloatingBarTuning capsule = FloatingBarTuning(
    id: 'capsule',
    label: 'Capsule',
    blur: 18,
    saturation: 1.1,
    fillOpacity: 0.82,
    radius: 48,
    offset: 12,
    borderAlpha: 0.55,
    shadowAlpha: 0.12,
    tintLift: 0.28,
    pillAlpha: 0.055,
  );

  /// Full width on the bottom edge with rounded top corners.
  static const FloatingBarTuning dock = FloatingBarTuning(
    id: 'dock',
    label: 'Dock',
    blur: 20,
    saturation: 1.1,
    fillOpacity: 0.90,
    radius: 24,
    offset: 0,
    borderAlpha: 0.40,
    shadowAlpha: 0.08,
    tintLift: 0.30,
    pillAlpha: 0.05,
    docked: true,
  );

  /// No glass at all, as a baseline to compare against.
  static const FloatingBarTuning solid = FloatingBarTuning(
    id: 'solid',
    label: 'Solid',
    blur: 0,
    saturation: 1,
    fillOpacity: 1,
    radius: 28,
    offset: 10,
    borderAlpha: 0.50,
    shadowAlpha: 0.08,
    tintLift: 0.18,
    pillAlpha: 0.05,
  );

  /// The iOS 26 look: capsule, juicy saturation, glossy top edge, no outline.
  static const FloatingBarTuning iosGlass = FloatingBarTuning(
    id: 'iosGlass',
    label: 'iOS glass',
    blur: 24,
    saturation: 1.6,
    fillOpacity: 0.70,
    radius: 48,
    offset: 10,
    borderAlpha: 0,
    shadowAlpha: 0.06,
    tintLift: 0.30,
    pillAlpha: 0.08,
    edgeHighlightAlpha: 0.35,
  );

  /// Every preset, in the order the playground lists them.
  static const List<FloatingBarTuning> presets = <FloatingBarTuning>[
    oneUiMatte,
    matteDense,
    frosted,
    capsule,
    dock,
    solid,
    iosGlass,
  ];
}

/// Size of the bar's icons.
const double floatingBarIconSize = 24;

/// The style of the bar's labels. One point under `labelSmall`: with five items
/// the slots are narrower than Revolut's four, and longer localizations
/// truncated at 11.
TextStyle? floatingBarLabelStyle(ThemeData theme) =>
    theme.textTheme.labelSmall?.copyWith(fontSize: 10);

/// The bar surface and item styling for [tuning] on [theme].
BottomBarThemeData floatingBarThemeData({
  required ThemeData theme,
  required FloatingBarTuning tuning,
  bool hapticsEnabled = true,
}) {
  final ColorScheme colorScheme = theme.colorScheme;
  final bool isDark = colorScheme.brightness == Brightness.dark;
  // Milky, low-contrast fill: mostly the container shade, lifted slightly
  // towards white so the glass reads as frosted rather than as a flat card.
  final Color tint = Color.alphaBlend(
    Colors.white.withValues(
      alpha: isDark ? tuning.tintLift * 0.18 : tuning.tintLift,
    ),
    colorScheme.surfaceContainerHigh,
  );
  final double shadowAlpha = isDark
      ? tuning.shadowAlpha * 3
      : tuning.shadowAlpha;
  final BottomBarSurface surface = BottomBarSurface(
    blur: tuning.blur,
    saturation: tuning.saturation,
    tint: tint,
    fillOpacity: isDark
        ? (tuning.fillOpacity + 0.06).clamp(0.0, 1.0)
        : tuning.fillOpacity,
    border: tuning.borderAlpha <= 0
        ? null
        : Border.all(
            color: colorScheme.outlineVariant.withValues(
              alpha: tuning.borderAlpha,
            ),
            width: 0.8,
          ),
    edgeHighlight: tuning.edgeHighlightAlpha == null
        ? null
        : Colors.white.withValues(alpha: tuning.edgeHighlightAlpha!),
    shadows: shadowAlpha <= 0
        ? null
        : <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: shadowAlpha),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
    fallbackColor: colorScheme.surfaceContainerHigh,
  );
  return BottomBarThemeData(
    // One surface in every state: the bar never changes fill when a list ends
    // above it, so no scroll-edge bookkeeping is needed.
    surface: surface,
    items: BottomBarItemThemeData(
      color: colorScheme.onSurfaceVariant,
      selectedColor: colorScheme.primary,
      // 10sp, one point under labelSmall: with five items the slots are
      // narrower than Revolut's four and longer localizations truncated at 11.
      labelStyle: floatingBarLabelStyle(theme),
      // The selected label firms up, as on Revolut's dock.
      selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w700),
      // A tall slot: a 24dp icon, a 3dp gap and an 11sp label come to ~68dp
      // with the labels showing and ~52dp once they are hidden, the
      // expanded/compact pair of a Revolut-sized dock.
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
      iconSize: floatingBarIconSize,
      // The label brings its own gap (see FloatingBarLabel), so a collapsed
      // item keeps the icon exactly centred.
      iconLabelGap: 0,
      inkBorderRadius: BorderRadius.circular(20),
      // No ripple and no pressed halo: `overlayColor` is what InkWell uses for
      // both, and the selection pill plus the icon motion are already the
      // feedback. (`splashFactory` can't be set here: the bar's theme carries
      // the Material library's own factory type.)
      overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      // A selection click on every tab tap.
      // `lightImpact` (a virtual key tick) rather than `selectionClick`: One UI
      // ignores `CLOCK_TICK`, which is what `selectionClick` maps to.
      haptics: hapticsEnabled
          ? BottomBarHaptics.lightImpact
          : BottomBarHaptics.none,
    ),
  );
}

/// The bar geometry for [tuning].
BottomBarLayout floatingBarLayout(FloatingBarTuning tuning) {
  if (tuning.docked) {
    return BottomBarLayout.docked(
      borderRadius: BorderRadius.vertical(top: Radius.circular(tuning.radius)),
      // The host stack replaces the Scaffold body, so it has to hand its body
      // tight, full-screen constraints as the Scaffold did before.
      fit: StackFit.expand,
      // The Scaffold already shrinks its body for the system keyboard; lifting
      // the bar again would push it out of the shrunken body.
      avoidKeyboard: false,
    );
  }
  return BottomBarLayout.adaptive(
    maxWidth: 560,
    offset: tuning.offset,
    borderRadius: BorderRadius.all(Radius.circular(tuning.radius)),
    fit: StackFit.expand,
    avoidKeyboard: false,
  );
}
