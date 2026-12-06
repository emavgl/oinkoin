import 'package:flutter/material.dart';
import 'package:piggybank/settings/style.dart';

/// A customization row that tunes one numeric value with a slider.
///
/// Used for the floating bottom bar's shape: the value is shown next to the
/// title and the slider sits under it, full width, so it is easy to grab.
class SliderCustomizationItem extends StatelessWidget {
  const SliderCustomizationItem({
    super.key,
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.enabled = true,
  });

  /// Name of the value being tuned.
  final String title;

  /// The current value, already formatted for display.
  final String valueLabel;

  final double value;
  final double min;
  final double max;

  /// Number of discrete stops, or null for a continuous slider.
  final int? divisions;

  /// Called with the new value while the user drags.
  final ValueChanged<double> onChanged;

  /// When false the row is greyed out and the slider cannot be moved.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: titleTextStyle.copyWith(
                    color: enabled
                        ? null
                        : theme.colorScheme.onSurface.withValues(alpha: 0.38),
                  ),
                ),
              ),
              Text(
                valueLabel,
                style: subtitleTextStyle.copyWith(
                  color: enabled
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.38),
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: valueLabel,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }
}
