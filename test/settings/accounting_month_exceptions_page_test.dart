import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/accounting-month-exceptions-page.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('adds, edits and removes exceptions for different months', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.homepageRecordsMonthStartDay: 23,
      PreferencesKeys.accountingMonthExceptions: ['2026-12-15'],
    });
    final previous = ServiceConfig.sharedPreferences;
    final prefs = await SharedPreferences.getInstance();
    ServiceConfig.sharedPreferences = prefs;
    addTearDown(() => ServiceConfig.sharedPreferences = previous);

    await tester.pumpWidget(
      MaterialApp(home: AccountingMonthExceptionsPage(prefs: prefs)),
    );

    Future<void> enterDate(String value) async {
      final dialog = find.byType(DatePickerDialog);
      final localizations = MaterialLocalizations.of(tester.element(dialog));
      await tester.tap(find.byTooltip(localizations.inputDateModeButtonLabel));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        value,
      );
      await tester.tap(find.text(localizations.okButtonLabel));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Add exception'));
    await tester.pumpAndSettle();
    await enterDate('04/04/2028');
    expect(prefs.getStringList(PreferencesKeys.accountingMonthExceptions), [
      '2026-12-15',
      '2028-04-04',
    ]);

    final aprilException = find.widgetWithText(ListTile, 'May 2028');
    await tester.tap(aprilException);
    await tester.pumpAndSettle();
    await enterDate('04/09/2028');
    expect(prefs.getStringList(PreferencesKeys.accountingMonthExceptions), [
      '2026-12-15',
      '2028-04-09',
    ]);

    await tester.tap(
      find.descendant(of: aprilException, matching: find.byTooltip('Delete')),
    );
    await tester.pumpAndSettle();
    expect(prefs.getStringList(PreferencesKeys.accountingMonthExceptions), [
      '2026-12-15',
    ]);
  });
}
