import 'package:flutter/material.dart';
import 'package:piggybank/components/record_subtitle.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/record-subtitle-options.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Full-screen settings page for the homepage record subtitle: field
/// selection and order, separator, note options, tags, and a live preview.
class RecordSubtitlePage extends StatefulWidget {
  final String title;

  const RecordSubtitlePage({super.key, required this.title});

  @override
  State<RecordSubtitlePage> createState() => _RecordSubtitlePageState();
}

class _RecordSubtitlePageState extends State<RecordSubtitlePage> {
  SharedPreferences? _prefs;
  List<RecordSubtitleField> _order = [];
  Map<RecordSubtitleField, bool> _visible = {};
  String _separatorKey = defaultRecordSubtitleSeparator;
  int _noteRows = 1;
  Set<RecordSubtitleField> _newLineFields = {};
  Future<void> _saveChain = Future<void>.value();

  @override
  void initState() {
    super.initState();
    final prefs = ServiceConfig.sharedPreferences;
    _prefs = prefs;
    if (prefs != null) {
      _order = [
        for (final field in RecordSubtitleSettings.order(prefs))
          if (field != RecordSubtitleField.tags) field,
      ];
      _visible = {
        for (final field in recordSubtitleFields)
          field: RecordSubtitleSettings.isVisible(prefs, field),
      };
      _separatorKey = RecordSubtitleSettings.separatorKey(prefs);
      _noteRows = RecordSubtitleSettings.noteRows(prefs);
      _newLineFields = RecordSubtitleSettings.newLineFields(prefs);
    }
  }

  Future<void> _persistSnapshot({
    required List<RecordSubtitleField> order,
    required Map<RecordSubtitleField, bool> visible,
    required String separatorKey,
    required int noteRows,
    required Set<RecordSubtitleField> newLineFields,
  }) async {
    final prefs = _prefs;
    if (prefs == null) return;
    await RecordSubtitleSettings.save(
      prefs,
      order: order,
      visible: visible,
      separatorKey: separatorKey,
      noteRows: noteRows,
      newLineFields: newLineFields,
    );
  }

  void _update(VoidCallback change) {
    setState(change);
    final order = <RecordSubtitleField>[..._order, RecordSubtitleField.tags];
    final visible = Map<RecordSubtitleField, bool>.from(_visible);
    final separatorKey = _separatorKey;
    final noteRows = _noteRows;
    final newLineFields = Set<RecordSubtitleField>.from(_newLineFields);
    _saveChain = _saveChain.then(
      (_) => _persistSnapshot(
        order: order,
        visible: visible,
        separatorKey: separatorKey,
        noteRows: noteRows,
        newLineFields: newLineFields,
      ),
    );
  }

  String _fieldLabel(RecordSubtitleField field) {
    switch (field) {
      case RecordSubtitleField.time:
        return "Time".i18n;
      case RecordSubtitleField.category:
        return "Category".i18n;
      case RecordSubtitleField.wallet:
        return "Wallet".i18n;
      case RecordSubtitleField.tags:
        return "Tags".i18n;
      case RecordSubtitleField.note:
        return "Note".i18n;
    }
  }

  Widget _buildPreview(BuildContext context) {
    final theme = Theme.of(context);
    final bool walletsEnabled = ServiceConfig.walletsEnabled;
    final bool tagsVisible = _visible[RecordSubtitleField.tags] ?? false;
    final previewFields = <RecordSubtitleField>[
      for (final field in _order)
        if ((_visible[field] ?? false) &&
            (field != RecordSubtitleField.wallet || walletsEnabled))
          field,
      if (tagsVisible) RecordSubtitleField.tags,
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Preview".i18n,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 22,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Record name".i18n,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: RecordSubtitle(
                        fields: previewFields,
                        separator:
                            recordSubtitleSeparators[_separatorKey] ?? '',
                        textStyle: TextStyle(
                          fontSize: 13,
                          color: theme.textTheme.bodySmall?.color,
                        ),
                        time: TimeOfDay(hour: 12, minute: 30).format(context),
                        category: 'Food',
                        wallet: walletsEnabled ? 'Card' : null,
                        tags: const ['tag'],
                        note: 'Lunch with a friend',
                        noteMaxLines: _noteRows >= 1000 ? null : _noteRows,
                        newLineFields: _newLineFields,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildFieldWidgets(int index) {
    final field = _order[index];
    final isWalletField = field == RecordSubtitleField.wallet;
    final canToggle = !isWalletField || ServiceConfig.walletsEnabled;
    final isVisible = _visible[field] ?? false;

    final widgets = <Widget>[
      CheckboxListTile(
        key: ValueKey('record-subtitle-field-${field.name}'),
        value: isVisible,
        enabled: canToggle,
        onChanged: canToggle
            ? (value) => _update(() {
                _visible[field] = value ?? false;
              })
            : null,
        title: Text(_fieldLabel(field)),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        dense: true,
        secondary: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.arrow_upward),
              onPressed: !canToggle || index == 0
                  ? null
                  : () => _update(() {
                      final moved = _order.removeAt(index);
                      _order.insert(index - 1, moved);
                    }),
            ),
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.arrow_downward),
              onPressed: !canToggle || index == _order.length - 1
                  ? null
                  : () => _update(() {
                      final moved = _order.removeAt(index);
                      _order.insert(index + 1, moved);
                    }),
            ),
          ],
        ),
      ),
    ];

    if (isVisible) {
      if (field == RecordSubtitleField.note) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 0, 16, 4),
            child: DropdownButtonFormField<int>(
              key: ValueKey('subtitle-note-rows-$_noteRows'),
              initialValue: _noteRows,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: "Number of rows to display".i18n,
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              ),
              items: [
                DropdownMenuItem<int>(
                  value: 1,
                  child: Text("Show at most one row".i18n),
                ),
                DropdownMenuItem<int>(
                  value: 2,
                  child: Text("Show at most two rows".i18n),
                ),
                DropdownMenuItem<int>(
                  value: 3,
                  child: Text("Show at most three rows".i18n),
                ),
                DropdownMenuItem<int>(
                  value: 1000,
                  child: Text("Show all rows".i18n),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                _update(() {
                  _noteRows = value;
                });
              },
            ),
          ),
        );
      }
      widgets.add(
        SwitchListTile(
          key: ValueKey('record-subtitle-newline-${field.name}'),
          contentPadding: const EdgeInsets.fromLTRB(48, 0, 16, 0),
          dense: true,
          title: Text("Show on a new line".i18n),
          value: _newLineFields.contains(field),
          onChanged: (value) => _update(() {
            if (value) {
              _newLineFields.add(field);
            } else {
              _newLineFields.remove(field);
            }
          }),
        ),
      );
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final bool tagsVisible = _visible[RecordSubtitleField.tags] ?? false;

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: _buildPreview(context),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                for (var i = 0; i < _order.length; i++)
                  ..._buildFieldWidgets(i),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('subtitle-separator-$_separatorKey'),
                    initialValue: _separatorKey,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: "Separator".i18n,
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    items: [
                      for (final key in recordSubtitleSeparators.keys)
                        DropdownMenuItem<String>(
                          value: key,
                          child: Text(key.i18n),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _update(() {
                        _separatorKey = value;
                      });
                    },
                  ),
                ),
                const Divider(),
                CheckboxListTile(
                  key: const ValueKey('record-subtitle-field-tags'),
                  value: tagsVisible,
                  onChanged: (value) => _update(() {
                    _visible[RecordSubtitleField.tags] = value ?? false;
                  }),
                  title: Text(_fieldLabel(RecordSubtitleField.tags)),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  dense: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
