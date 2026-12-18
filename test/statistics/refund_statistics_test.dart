import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/records/components/days-summary-box-card.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-summary-card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final dynatrace = Category('Dynatrace', categoryType: CategoryType.expense);

Record rec(double value, {String? id, String? refundOf}) => Record(
      value,
      'Test',
      dynatrace,
      DateTime.utc(2026, 7, 1),
      id: id,
      refundOfRecordId: refundOf,
      timeZoneName: 'UTC',
    );

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'colorizeAmounts': true});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
  });

  testWidgets(
      'a refund of an expense appears in Income with the original category, '
      'not as a positive expense', (tester) async {
    final original = rec(-100, id: 'orig');
    final refund = rec(100, id: 'ref', refundOf: 'orig');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatisticsSummaryCard(
              records: [original, refund],
              groupByType: GroupByType.category,
              showRecordsToggle: true,
              onGroupByTypeChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Both sections show their 100 magnitude; zero positive expense is hidden.
    final rows = find.text('100.00 (100.00%)');
    expect(rows, findsNWidgets(2));
    final colors = rows
        .evaluate()
        .map((e) => (e.widget as Text).style?.color)
        .toSet();
    expect(colors, {Colors.red.shade700, Colors.green.shade700});
    expect(find.text('Dynatrace'), findsNWidgets(2));
  });

  testWidgets('only a refund shows only in Income, never in Expenses',
      (tester) async {
    final refund = rec(100, id: 'ref', refundOf: 'orig');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatisticsSummaryCard(
              records: [refund],
              groupByType: GroupByType.category,
              showRecordsToggle: true,
              onGroupByTypeChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('100.00 (100.00%)'), findsOneWidget);
    expect(find.text('Dynatrace'), findsOneWidget);
    final row = tester.widget<Text>(find.text('100.00 (100.00%)'));
    expect(row.style?.color, Colors.green.shade700);
  });

  testWidgets('homepage summary classifies refund as Income and keeps balance',
      (tester) async {
    final original = rec(-100, id: 'orig');
    final refund = rec(100, id: 'ref', refundOf: 'orig');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: DaysSummaryBox(
              [original, refund],
              walletLabel: 'All wallets',
              walletBalanceString: '0.00',
              showWalletRow: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('100.00'), findsNWidgets(2)); // Income and Expenses
    expect(find.text('0.00'), findsOneWidget); // Balance
  });
}
