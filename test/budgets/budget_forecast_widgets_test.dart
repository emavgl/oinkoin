import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/budgets/budget-forecast-widgets.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

BudgetProjection _projection({
  required double spent,
  required double projected,
  double target = 1200,
}) =>
    BudgetProjection(
      spent: spent,
      projected: projected,
      target: target,
      daysLeft: 12,
      method: BudgetProjectionMethod.previousCycles,
    );

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  testWidgets('the line says Forecast and turns red past the target',
      (tester) async {
    Future<void> pump(BudgetProjection projection) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BudgetForecastLine(
                projection: projection,
                tint: Colors.red,
              ),
            ),
          ),
        );

    await pump(_projection(spent: 600, projected: 1100));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Forecast'), findsOneWidget);

    final calm = tester.widget<Text>(find.textContaining('Forecast'));
    await pump(_projection(spent: 600, projected: 1400));
    final over = tester.widget<Text>(find.textContaining('Forecast'));
    expect(over.style?.color, isNot(calm.style?.color),
        reason: 'overspending is the warning colour');
    expect(over.style?.fontWeight, FontWeight.w600);
  });

  testWidgets('the bar is visible in a column that starts at the left',
      (tester) async {
    // A painter without a child gets loose constraints here and would collapse
    // to zero width: no exception, no bar.
    for (final projection in [
      _projection(spent: 300, projected: 900),
      _projection(spent: 1200, projected: 1500),
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BudgetProgressBar(projection: projection, color: Colors.red),
            ],
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      final size = tester.getSize(find.byType(BudgetProgressBar));
      expect(size.width, tester.getSize(find.byType(Scaffold)).width,
          reason: 'the bar fills its column');
      expect(size.height, greaterThan(0));
    }
  });
}
