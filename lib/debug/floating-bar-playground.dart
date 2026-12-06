import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';

/// Opens the live variant panel. [onChanged] fires on every tweak so the bar
/// behind the panel updates immediately.
///
/// The panel keeps a transparent barrier so the bar stays visible while it is
/// open.
Future<void> showFloatingBarPlayground(
  BuildContext context, {
  required FloatingBarTuning tuning,
  required ValueChanged<FloatingBarTuning> onChanged,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (context) =>
        _FloatingBarPlayground(initial: tuning, onChanged: onChanged),
  );
}

class _FloatingBarPlayground extends StatefulWidget {
  const _FloatingBarPlayground({
    required this.initial,
    required this.onChanged,
  });

  final FloatingBarTuning initial;
  final ValueChanged<FloatingBarTuning> onChanged;

  @override
  State<_FloatingBarPlayground> createState() => _FloatingBarPlaygroundState();
}

class _FloatingBarPlaygroundState extends State<_FloatingBarPlayground> {
  late FloatingBarTuning _tuning = widget.initial;
  bool _copied = false;

  void _update(FloatingBarTuning tuning) {
    setState(() {
      _tuning = tuning;
      _copied = false;
    });
    widget.onChanged(tuning);
  }

  String get _dartCode =>
      'FloatingBarTuning(\n'
      "  id: '${_tuning.id}',\n"
      "  label: '${_tuning.label}',\n"
      '  blur: ${_tuning.blur},\n'
      '  saturation: ${_tuning.saturation},\n'
      '  fillOpacity: ${_tuning.fillOpacity},\n'
      '  radius: ${_tuning.radius},\n'
      '  offset: ${_tuning.offset},\n'
      '  borderAlpha: ${_tuning.borderAlpha},\n'
      '  shadowAlpha: ${_tuning.shadowAlpha},\n'
      '  tintLift: ${_tuning.tintLift},\n'
      '  pillAlpha: ${_tuning.pillAlpha},\n'
      '  edgeHighlightAlpha: ${_tuning.edgeHighlightAlpha},\n'
      '  docked: ${_tuning.docked},\n'
      ');';

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      backgroundColor: theme.colorScheme.surfaceContainerHigh,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Floating bar',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Text(
                    _tuning.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              Text(
                'Debug only. Long-press any tab to reopen.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final preset in FloatingBarTuning.presets)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(preset.label),
                          selected: preset.id == _tuning.id,
                          onSelected: (_) => _update(preset),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _slider(
                label: 'Blur',
                value: _tuning.blur,
                min: 0,
                max: 40,
                onChanged: (value) => _update(_tuning.copyWith(blur: value)),
              ),
              _slider(
                label: 'Fill opacity',
                value: _tuning.fillOpacity,
                min: 0.35,
                max: 1,
                onChanged: (value) =>
                    _update(_tuning.copyWith(fillOpacity: value)),
              ),
              _slider(
                label: 'Saturation',
                value: _tuning.saturation,
                min: 1,
                max: 2,
                onChanged: (value) =>
                    _update(_tuning.copyWith(saturation: value)),
              ),
              _slider(
                label: 'Corner radius',
                value: _tuning.radius,
                min: 4,
                max: 48,
                onChanged: (value) => _update(_tuning.copyWith(radius: value)),
              ),
              _slider(
                label: 'Edge margin',
                value: _tuning.offset,
                min: 0,
                max: 24,
                enabled: !_tuning.docked,
                onChanged: (value) => _update(_tuning.copyWith(offset: value)),
              ),
              _slider(
                label: 'Selection pill',
                value: _tuning.pillAlpha,
                min: 0,
                max: 0.2,
                onChanged: (value) =>
                    _update(_tuning.copyWith(pillAlpha: value)),
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  TextButton(
                    onPressed: () => _update(FloatingBarTuning.presets.first),
                    child: const Text('Reset'),
                  ),
                  const Spacer(),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      setState(() => _copied = true);
                      Clipboard.setData(ClipboardData(text: _dartCode));
                    },
                    icon: Icon(_copied ? Icons.check : Icons.copy, size: 18),
                    label: Text(_copied ? 'Copied' : 'Copy values'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
    bool enabled = true,
  }) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: enabled
                      ? null
                      : theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.5,
                        ),
                ),
              ),
            ),
            Text(
              value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
