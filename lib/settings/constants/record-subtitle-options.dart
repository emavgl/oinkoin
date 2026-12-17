import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/preferences-utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The pieces that can appear in a record's subtitle on the homepage.
enum RecordSubtitleField { time, category, wallet, tags, note }

const List<RecordSubtitleField> recordSubtitleFields = [
  RecordSubtitleField.time,
  RecordSubtitleField.category,
  RecordSubtitleField.wallet,
  RecordSubtitleField.tags,
  RecordSubtitleField.note,
];

const List<RecordSubtitleField> defaultRecordSubtitleOrder = [
  RecordSubtitleField.time,
  RecordSubtitleField.category,
  RecordSubtitleField.wallet,
  RecordSubtitleField.note,
  RecordSubtitleField.tags,
];

/// Separator choices stored by key and rendered between subtitle fields.
///
/// The keys reuse the already-localized separator labels from the
/// number-formatting settings ("dot", "comma", "space", "underscore").
/// The "dot" choice renders the middle dot (·).
const Map<String, String> recordSubtitleSeparators = {
  'dot': ' · ',
  'comma': ', ',
  'space': ' ',
  'underscore': ' _ ',
};

const String defaultRecordSubtitleSeparator = 'space';

class RecordSubtitleSettings {
  /// The stored field order, with any missing fields appended in their default
  /// order so old/partial preferences still decode to a complete list.
  static List<RecordSubtitleField> order(SharedPreferences prefs) {
    final stored = prefs.getStringList(PreferencesKeys.recordSubtitleOrder);
    final result = <RecordSubtitleField>[];
    if (stored != null) {
      for (final name in stored) {
        final match = recordSubtitleFields.where((field) => field.name == name);
        if (match.isNotEmpty && !result.contains(match.first)) {
          result.add(match.first);
        }
      }
    }
    for (final field in defaultRecordSubtitleOrder) {
      if (!result.contains(field)) result.add(field);
    }
    // Tags are rendered as the sub-subtitle line below the other fields, so
    // they always sit last regardless of an older stored order.
    result.remove(RecordSubtitleField.tags);
    result.add(RecordSubtitleField.tags);
    return result;
  }

  static bool isVisible(SharedPreferences prefs, RecordSubtitleField field) {
    switch (field) {
      case RecordSubtitleField.time:
        return PreferencesUtils.getOrDefault<bool>(
            prefs, PreferencesKeys.showTimeInRecordList)!;
      case RecordSubtitleField.category:
        return PreferencesUtils.getOrDefault<bool>(
            prefs, PreferencesKeys.showCategoryInRecordList)!;
      case RecordSubtitleField.wallet:
        return PreferencesUtils.getOrDefault<bool>(
            prefs, PreferencesKeys.showWalletInRecordList)!;
      case RecordSubtitleField.tags:
        return PreferencesUtils.getOrDefault<bool>(
            prefs, PreferencesKeys.visualiseTagsInMainPage)!;
      case RecordSubtitleField.note:
        return PreferencesUtils.getOrDefault<int>(
                prefs, PreferencesKeys.homepageRecordNotesVisible)! >
            0;
    }
  }

  static List<RecordSubtitleField> visibleFields(SharedPreferences prefs) {
    return order(prefs).where((field) => isVisible(prefs, field)).toList();
  }

  static String separatorKey(SharedPreferences prefs) {
    final key = PreferencesUtils.getOrDefault<String>(
        prefs, PreferencesKeys.recordSubtitleSeparator);
    if (key != null && recordSubtitleSeparators.containsKey(key)) return key;
    return defaultRecordSubtitleSeparator;
  }

  static String separator(SharedPreferences prefs) {
    return recordSubtitleSeparators[separatorKey(prefs)]!;
  }

  /// Selected note line limit when notes are visible: null means show all.
  static int? noteMaxLines(SharedPreferences prefs) {
    final rows = PreferencesUtils.getOrDefault<int>(
        prefs, PreferencesKeys.homepageRecordNotesVisible)!;
    if (rows <= 0 || rows >= 1000) return null;
    return rows;
  }

  static int noteRows(SharedPreferences prefs) {
    final rows = PreferencesUtils.getOrDefault<int>(
        prefs, PreferencesKeys.homepageRecordNotesVisible)!;
    if (rows <= 0) return 1;
    if (rows >= 1000) return 1000;
    return rows;
  }

  /// Fields that start on their own line below the previous fields.
  ///
  /// Reads the per-field list; falls back to the older single note flag when
  /// upgrading from a build before the list existed.
  static Set<RecordSubtitleField> newLineFields(SharedPreferences prefs) {
    if (prefs.containsKey(PreferencesKeys.recordSubtitleNewLineFields)) {
      final stored = prefs.getStringList(
              PreferencesKeys.recordSubtitleNewLineFields) ??
          const <String>[];
      return {
        for (final name in stored)
          for (final field in recordSubtitleFields)
            if (field.name == name) field,
      };
    }
    final legacyNoteOnNewLine = PreferencesUtils.getOrDefault<bool>(
        prefs, PreferencesKeys.recordSubtitleNoteOnNewLine)!;
    return legacyNoteOnNewLine
        ? {RecordSubtitleField.note}
        : <RecordSubtitleField>{};
  }

  static Future<void> save(
    SharedPreferences prefs, {
    required List<RecordSubtitleField> order,
    required Map<RecordSubtitleField, bool> visible,
    required String separatorKey,
    int noteRows = 1,
    Set<RecordSubtitleField> newLineFields = const {},
  }) async {
    await prefs.setStringList(
      PreferencesKeys.recordSubtitleOrder,
      order.map((field) => field.name).toList(),
    );
    await prefs.setString(
      PreferencesKeys.recordSubtitleSeparator,
      recordSubtitleSeparators.containsKey(separatorKey)
          ? separatorKey
          : defaultRecordSubtitleSeparator,
    );
    await prefs.setStringList(
      PreferencesKeys.recordSubtitleNewLineFields,
      newLineFields.map((field) => field.name).toList(),
    );
    await prefs.setBool(PreferencesKeys.recordSubtitleNoteOnNewLine,
        newLineFields.contains(RecordSubtitleField.note));

    // Keep the old per-field preferences in sync for older versions and for
    // existing data migrated from before the single subtitle setting.
    await prefs.setBool(PreferencesKeys.showTimeInRecordList,
        visible[RecordSubtitleField.time] ?? false);
    await prefs.setBool(PreferencesKeys.showCategoryInRecordList,
        visible[RecordSubtitleField.category] ?? false);
    await prefs.setBool(PreferencesKeys.showWalletInRecordList,
        visible[RecordSubtitleField.wallet] ?? false);
    await prefs.setBool(PreferencesKeys.visualiseTagsInMainPage,
        visible[RecordSubtitleField.tags] ?? false);

    if (visible[RecordSubtitleField.note] ?? false) {
      final int rows =
          {1, 2, 3, 1000}.contains(noteRows) ? noteRows : 1;
      await prefs.setInt(PreferencesKeys.homepageRecordNotesVisible, rows);
    } else {
      await prefs.setInt(PreferencesKeys.homepageRecordNotesVisible, 0);
    }
  }
}
