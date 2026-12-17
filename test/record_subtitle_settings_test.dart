import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/record-subtitle-customization-item.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.visualiseTagsInMainPage: true,
      PreferencesKeys.showWalletInRecordList: false,
      PreferencesKeys.showTimeInRecordList: false,
      PreferencesKeys.homepageRecordNotesVisible: 0,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
  });

  testWidgets('record subtitle dialog saves checkboxes, order and separator', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RecordSubtitleCustomizationItem(
            title: 'Record subtitle',
            subtitle: 'Choose what to show under each record',
          ),
        ),
      ),
    );

    await tester.tap(find.text('Record subtitle'));
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Time'), findsOneWidget);
    expect(find.text('Category'), findsOneWidget);
    expect(find.text('Wallet'), findsOneWidget);
    expect(find.text('Note'), findsOneWidget);
    expect(find.text('Tags'), findsOneWidget);
    expect(find.text('Separator'), findsOneWidget);

    // Enable time, category and note; tags is already enabled.
    await tester.tap(find.text('Time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Category'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Note'));
    await tester.pumpAndSettle();

    // The note row limit and the per-field new-line switches appear once
    // fields are selected.
    expect(find.text('Number of rows to display'), findsOneWidget);
    expect(find.text('Show on a new line'), findsNWidgets(3));
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('record-subtitle-newline-note')),
          )
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('record-subtitle-newline-time')),
          )
          .value,
      isFalse,
    );

    // Time can also start on a new line.
    await tester.tap(
      find.byKey(const ValueKey('record-subtitle-newline-time')),
    );
    await tester.pumpAndSettle();

    // Note row limit stays in the Note options.
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show at most two rows').last);
    await tester.pumpAndSettle();

    // Move Note up once: time, category, note, wallet, tags.
    final noteTile = find.byKey(const ValueKey('record-subtitle-field-note'));
    await tester.tap(
      find.descendant(of: noteTile, matching: find.byIcon(Icons.arrow_upward)),
    );
    await tester.pumpAndSettle();

    // The separator is a dropdown with the same localized labels as the
    // number-format separator choices.
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('space').last);
    await tester.pumpAndSettle();

    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('12:30 PM'), findsOneWidget);
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Lunch with a friend'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'tag'), findsOneWidget);

    final prefs = ServiceConfig.sharedPreferences!;
    expect(prefs.getStringList(PreferencesKeys.recordSubtitleOrder), [
      'time',
      'category',
      'note',
      'wallet',
      'tags',
    ]);
    expect(prefs.getString(PreferencesKeys.recordSubtitleSeparator), 'space');
    expect(
      prefs.getStringList(PreferencesKeys.recordSubtitleNewLineFields),
      unorderedEquals(['note', 'time']),
    );
    expect(prefs.getBool(PreferencesKeys.recordSubtitleNoteOnNewLine), isTrue);
    expect(prefs.getBool(PreferencesKeys.showTimeInRecordList), isTrue);
    expect(prefs.getBool(PreferencesKeys.showCategoryInRecordList), isTrue);
    expect(prefs.getBool(PreferencesKeys.showWalletInRecordList), isFalse);
    expect(prefs.getBool(PreferencesKeys.visualiseTagsInMainPage), isTrue);
    expect(prefs.getInt(PreferencesKeys.homepageRecordNotesVisible), 2);
  });

  testWidgets('wallet option is disabled when the wallets feature is off', (
    tester,
  ) async {
    await ServiceConfig.sharedPreferences!.setBool(
      PreferencesKeys.walletsEnabled,
      false,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RecordSubtitleCustomizationItem(
            title: 'Record subtitle',
            subtitle: 'Choose what to show under each record',
          ),
        ),
      ),
    );
    await tester.tap(find.text('Record subtitle'));
    await tester.pumpAndSettle();

    final walletTile = find.ancestor(
      of: find.text('Wallet'),
      matching: find.byType(CheckboxListTile),
    );
    final tile = tester.widget<CheckboxListTile>(walletTile);
    expect(tile.enabled, isFalse);
    expect(tile.onChanged, isNull);
  });
}
