import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/balance-chart-models.dart';
import 'package:piggybank/statistics/balance-comparison-chart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

ComparisonData _period({
  required double expenses,
  required double income,
  double expensesForecast = 0,
  double incomeForecast = 0,
}) {
  final data = ComparisonData('W1', DateTime(2026, 12, 1), expenses, income);
  data.expensesForecast = expensesForecast;
  data.incomeForecast = incomeForecast;
  return data;
}

charts.Series<ComparisonData, String> _series(
  List<charts.Series<ComparisonData, String>> series,
  String id,
) =>
    series.firstWhere((s) => s.id == id, orElse: () => throw StateError('no $id'));

String? _category(
  List<charts.Series<ComparisonData, String>> series,
  String id,
) =>
    _series(series, id).seriesCategory;

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  group('balance chart series', () {
    final data = {
      'W1': _period(
        expenses: 219,
        income: 20,
        expensesForecast: 99,
        incomeForecast: 3,
      ),
    };
    final split = BalanceChartSeriesFactory(showNetView: false)
        .createSeries(data, false);

    test('carry the estimate of each side, not only the recorded amounts', () {
      expect(_series(split, expensesForecastSeriesId).measureFn(0), 99);
      expect(_series(split, incomeForecastSeriesId).measureFn(0), 3);
      expect(_series(split, 'Expenses').measureFn(0), 219);
      expect(_series(split, 'Income').measureFn(0), 20);
    });

    test('pair each estimate with its own quantity so the bars stack', () {
      expect(_category(split, expensesForecastSeriesId),
          _category(split, 'Expenses'));
      expect(_category(split, incomeForecastSeriesId),
          _category(split, 'Income'));
      // Two different quantities must not share a stack.
      expect(_category(split, 'Expenses'), isNot(_category(split, 'Income')));
    });

    test('list the estimate before the recorded series (it stacks on top)', () {
      final ids = split.map((s) => s.id).toList();
      expect(ids.indexOf(expensesForecastSeriesId),
          lessThan(ids.indexOf('Expenses')));
      expect(ids.indexOf(incomeForecastSeriesId), lessThan(ids.indexOf('Income')));
    });

    test('the net view has its own estimated segment', () {
      final ids = BalanceChartSeriesFactory(showNetView: true)
          .createSeries(data, false)
          .map((s) => s.id)
          .toList();
      expect(ids.indexOf(netForecastSeriesId), lessThan(ids.indexOf('NetSavings')));
    });
  });

  testWidgets('the chart renders with an estimated segment', (tester) async {
    final data = {
      'W1': _period(
        expenses: 219,
        income: 20,
        expensesForecast: 99,
        incomeForecast: 3,
      ),
      'W2': _period(expenses: 0, income: 0),
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 300,
          child: BalanceComparisonChart(
            data: data,
            showNetView: false,
            showCumulativeLine: false,
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}
