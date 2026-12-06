import 'package:flutter/material.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/constants/preferences-options.dart';
import 'package:piggybank/settings/dropdown-customization-item.dart';
import 'package:piggybank/settings/preferences-utils.dart';
import 'package:piggybank/settings/slider-customization-item.dart';
import 'package:piggybank/settings/style.dart';
import 'package:piggybank/settings/switch-customization-item.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Everything about the floating bottom bar in one place: whether it is used,
/// when it shows its labels, and how it is shaped.
///
/// The bar itself stays on screen while this page is open, so the sliders act
/// on the real thing.
class FloatingBottomBarPage extends StatefulWidget {
  @override
  FloatingBottomBarPageState createState() => FloatingBottomBarPageState();
}

class FloatingBottomBarPageState extends State<FloatingBottomBarPage> {
  SharedPreferences? prefs;

  /// The settings shown here, mirrored in local state, so a control updates
  /// as it is dragged.
  bool floating = true;
  int labelsMode = 0;
  int blur = 15;
  int fillOpacity = 40;
  int radius = 32;
  int edgeMargin = 18;

  @override
  void initState() {
    super.initState();
    // This page edits the bar, so it must stay visible on top of it.
    floatingBarKeepVisible.value = true;
    _load();
    for (final Listenable listenable in <Listenable>[
      ServiceConfig.floatingBottomBarNotifier,
      ServiceConfig.bottomBarLabelsModeNotifier,
      ServiceConfig.bottomBarStyleNotifier,
    ]) {
      listenable.addListener(_onSettingsChanged);
    }
  }

  @override
  void dispose() {
    floatingBarKeepVisible.value = false;
    for (final Listenable listenable in <Listenable>[
      ServiceConfig.floatingBottomBarNotifier,
      ServiceConfig.bottomBarLabelsModeNotifier,
      ServiceConfig.bottomBarStyleNotifier,
    ]) {
      listenable.removeListener(_onSettingsChanged);
    }
    super.dispose();
  }

  Future<void> _load() async {
    prefs = await SharedPreferences.getInstance();
    _read();
  }

  /// Pulls the current values back in, so the "restore defaults" button and
  /// the playground both land here too.
  void _read() {
    if (!mounted) return;
    setState(() {
      floating = ServiceConfig.floatingBottomBar;
      labelsMode = ServiceConfig.bottomBarLabelsMode;
      blur = ServiceConfig.bottomBarBlur;
      fillOpacity = ServiceConfig.bottomBarFillOpacity;
      radius = ServiceConfig.bottomBarRadius;
      edgeMargin = ServiceConfig.bottomBarEdgeMargin;
    });
  }

  void _onSettingsChanged() => _read();

  void _restoreDefaults() {
    ServiceConfig.setFloatingBottomBar(true);
    ServiceConfig.setBottomBarLabelsMode(0);
    ServiceConfig.setBottomBarBlur(15);
    ServiceConfig.setBottomBarFillOpacity(40);
    ServiceConfig.setBottomBarRadius(32);
    ServiceConfig.setBottomBarEdgeMargin(18);
    _read();
  }

  /// One of the shape sliders: the steps are whole numbers, so the divisions
  /// match the range.
  Widget _slider({
    required String title,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
    String? valueLabel,
  }) {
    return SliderCustomizationItem(
      title: title,
      valueLabel: valueLabel ?? value.toString(),
      value: value.toDouble(),
      min: min.toDouble(),
      max: max.toDouble(),
      divisions: max - min,
      enabled: floating,
      onChanged: (newValue) => onChanged(newValue.round()),
    );
  }

  String get _labelsModeKey => PreferencesOptions.bottomBarLabelsMode.entries
      .firstWhere(
        (entry) => entry.value == labelsMode,
        orElse: () => PreferencesOptions.bottomBarLabelsMode.entries.first,
      )
      .key;

  @override
  Widget build(BuildContext context) {
    final SharedPreferences? sharedPreferences = prefs;
    if (sharedPreferences == null) {
      return Scaffold(
        appBar: AppBar(title: Text('Floating bottom bar'.i18n)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('Floating bottom bar'.i18n),
        actions: [
          IconButton(
            tooltip: 'Restore defaults'.i18n,
            icon: const Icon(Icons.restart_alt),
            onPressed: _restoreDefaults,
          ),
        ],
      ),
      body: ListView(
        padding: withBottomBarClearance(
          context,
          const EdgeInsets.only(bottom: 32),
        ),
        children: [
          SwitchCustomizationItem(
            title: "Floating bottom bar".i18n,
            subtitle:
                "Use the floating bar instead of the classic navigation bar"
                    .i18n,
            switchValue: floating,
            sharedConfigKey: PreferencesKeys.enableFloatingBottomBar,
            onChanged: (value) {
              ServiceConfig.setFloatingBottomBar(value);
              setState(() => floating = value);
            },
          ),
          DropdownCustomizationItem<int>(
            title: "Bottom bar labels".i18n,
            subtitle: "Decide whether the tabs show their labels".i18n,
            dropdownValues: PreferencesOptions.bottomBarLabelsMode,
            selectedDropdownKey: _labelsModeKey,
            sharedConfigKey: PreferencesKeys.bottomBarLabelsMode,
            enabled: floating,
            onChanged: () {
              final int value = PreferencesUtils.getOrDefault<int>(
                sharedPreferences,
                PreferencesKeys.bottomBarLabelsMode,
              )!;
              ServiceConfig.setBottomBarLabelsMode(value);
              setState(() => labelsMode = value);
            },
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              "Floating bar shape".i18n,
              style: titleTextStyle,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              "Tune the blur, opacity, corner radius and edge margin of the floating bar"
                  .i18n,
              style: subtitleTextStyle,
            ),
          ),
          _slider(
            title: "Blur".i18n,
            value: blur,
            min: 0,
            max: 40,
            onChanged: (value) {
              ServiceConfig.setBottomBarBlur(value);
              setState(() => blur = value);
            },
          ),
          _slider(
            title: "Opacity".i18n,
            value: fillOpacity,
            valueLabel: "$fillOpacity%",
            min: 35,
            max: 100,
            onChanged: (value) {
              ServiceConfig.setBottomBarFillOpacity(value);
              setState(() => fillOpacity = value);
            },
          ),
          _slider(
            title: "Corner radius".i18n,
            value: radius,
            min: 0,
            max: 48,
            onChanged: (value) {
              ServiceConfig.setBottomBarRadius(value);
              setState(() => radius = value);
            },
          ),
          _slider(
            title: "Edge margin".i18n,
            value: edgeMargin,
            min: 0,
            max: 24,
            onChanged: (value) {
              ServiceConfig.setBottomBarEdgeMargin(value);
              setState(() => edgeMargin = value);
            },
          ),
          // Sample rows, so the page is long enough to scroll and the bar has
          // something to frost while the sliders are being judged. They are
          // only here for that, and the heading says so.
          if (floating) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
              child: Text(
                "Sample movements, only to see the floating bar over some content"
                    .i18n,
                style: subtitleTextStyle,
              ),
            ),
            for (final _SampleRecord record in _sampleRecords)
              _SampleRow(record),
          ],
        ],
      ),
    );
  }
}

/// One of the sample rows at the bottom of the page.
class _SampleRow extends StatelessWidget {
  const _SampleRow(this.record);

  final _SampleRecord record;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: record.color,
            child: Icon(record.icon, size: 18, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.label.i18n,
                  style: theme.textTheme.bodyLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Container(
                  height: 8,
                  width: 70,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
          Text(record.amount, style: theme.textTheme.bodyLarge),
        ],
      ),
    );
  }
}

class _SampleRecord {
  const _SampleRecord(this.label, this.icon, this.color, this.amount);

  final String label;
  final IconData icon;
  final Color color;
  final String amount;
}

const List<_SampleRecord> _sampleRecords = <_SampleRecord>[
  _SampleRecord("Salary", Icons.work_outline, Color(0xFF2E7D32), "7.186,32"),
  _SampleRecord(
    "Transport",
    Icons.directions_bus_outlined,
    Color(0xFF1565C0),
    "-2,50",
  ),
  _SampleRecord("Home", Icons.home_outlined, Color(0xFFC62828), "-51,64"),
];
