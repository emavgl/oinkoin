import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/records/components/days-summary-box-card.dart';
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-summary-card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final dynatrace = Category('Dynatrace', categoryType: CategoryType.expense);
final salary = Category('Salary', categoryType: CategoryType.income);

Record record(double value, Category category, {int day = 1}) => Record(
      value,
      'Test',
      category,
      DateTime.utc(2026, 7, day),
      timeZoneName: 'UTC',
    );

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'colorizeAmounts': true});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
  });

  Future<void> pumpSummary(
    WidgetTester tester, {
    required List<Record?> records,
    GroupByType groupByType = GroupByType.category,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatisticsSummaryCard(
              records: records,
              groupByType: groupByType,
              showRecordsToggle: true,
              onGroupByTypeChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
      'a net-positive expense category is shown with + and green '
      'instead of a positive expense magnitude', (tester) async {
    await pumpSummary(tester, records: [
      record(-100, dynatrace),
      record(300, dynatrace),
      record(1000, salary),
    ]);

    final row = find.text('+200.00 (100.00%)');
    expect(row, findsOneWidget);
    expect(tester.widget<Text>(row).style?.color, Colors.green.shade700);

    final header = find.text('+200.00');
    expect(header, findsOneWidget);
    expect(tester.widget<Text>(header).style?.color, Colors.green.shade700);
  });

  testWidgets(
      'a net-negative income category is shown with - and red instead of '
      'a positive income magnitude', (tester) async {
    await pumpSummary(tester, records: [
      record(100, salary),
      record(-300, salary),
      record(-50, dynatrace),
    ]);

    final row = find.text('-200.00 (100.00%)');
    expect(row, findsOneWidget);
    expect(tester.widget<Text>(row).style?.color, Colors.red.shade700);

    final header = find.text('-200.00');
    expect(header, findsOneWidget);
    expect(tester.widget<Text>(header).style?.color, Colors.red.shade700);
  });

  testWidgets('a normal expense keeps the positive magnitude convention',
      (tester) async {
    await pumpSummary(tester, records: [
      record(-100, dynatrace),
      record(30, dynatrace),
    ]);

    final row = find.text('70.00 (100.00%)');
    expect(row, findsOneWidget);
    expect(tester.widget<Text>(row).style?.color, Colors.red.shade700);
    expect(find.text('+70.00 (100.00%)'), findsNothing);
  });

  testWidgets('a tag row with an opposite net sign is also signed',
      (tester) async {
    final r1 = record(-100, dynatrace)..tags = {'infra'};
    final r2 = record(300, dynatrace)..tags = {'infra'};
    await pumpSummary(
      tester,
      records: [r1, r2],
      groupByType: GroupByType.tag,
    );

    final row = find.text('+200.00 (100.00%)');
    expect(row, findsOneWidget);
    expect(tester.widget<Text>(row).style?.color, Colors.green.shade700);
  });

  testWidgets('DaysSummaryBox signs a reverse net on the homepage summary',
      (tester) async {
    final records = [record(-100, dynatrace), record(300, dynatrace)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: DaysSummaryBox(
              records,
              walletLabel: 'All wallets',
              walletBalanceString: '200.00',
              showWalletRow: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final amount = find.text('+200.00');
    expect(amount, findsOneWidget);
    expect(tester.widget<Text>(amount).style?.color, Colors.green.shade700);
  });

  testWidgets('OverviewCard shows the opposite net with its sign',
      (tester) async {
    final records = [record(-100, dynatrace), record(300, dynatrace)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OverviewCard(
            DateTime(2026, 7, 1),
            DateTime(2026, 7, 31),
            records,
            AggregationMethod.DAY,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('+200.00'), findsOneWidget);
    expect(find.text('200.00'), findsNothing);
  });

  group('formatNetAmountForStatistics', () {
    test('keeps magnitude for the expected direction and signs reversals', () {
      expect(
        formatNetAmountForStatistics(-70, expectedSign: -1),
        '70.00',
      );
      expect(
        formatNetAmountForStatistics(70, expectedSign: 1),
        '70.00',
      );
      expect(
        formatNetAmountForStatistics(200, expectedSign: -1),
        '+200.00',
      );
      expect(
        formatNetAmountForStatistics(-200, expectedSign: 1),
        '-200.00',
      );
    });
  });
}
