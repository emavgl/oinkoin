import 'dart:math';

import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/bar-chart-card.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/forecast-hatch.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastResult;
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final _food = Category('Food',
    color: Colors.red, categoryType: CategoryType.expense);

/// Records are created as UTC instants labelled 'UTC', so their local day is
/// the day they were built with on any host time zone.
Record _expense(DateTime day, double value) => Record(
    -value,
    'x',
    _food,
    DateTime.utc(day.year, day.month, day.day),
    timeZoneName: 'UTC');

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
  });

  group('forecast hatch geometry', () {
    test('covers the whole bar, at 45 degrees', () {
      final bounds = Rectangle<int>(10, 20, 30, 50);
      final segments = forecastHatchSegments(bounds, 6);

      expect(segments, isNotEmpty);
      // Every stripe runs from the bottom edge to the top edge, same slope.
      for (final (a, b) in segments) {
        expect(b.y - a.y, -50); // top - bottom
        expect(b.x - a.x, 50); // same length: 45 degrees
      }
      // Stripes start left of the bar and keep going until the far edge, so
      // no part of the bar is left unhatched.
      expect(segments.first.$1.x, lessThanOrEqualTo(bounds.left));
      expect(segments.last.$1.x + 6, greaterThanOrEqualTo(bounds.width));
    });

    test('no stripes for a degenerate bar', () {
      expect(forecastHatchSegments(Rectangle<int>(0, 0, 0, 10), 6), isEmpty);
      expect(forecastHatchSegments(Rectangle<int>(0, 0, 10, 0), 6), isEmpty);
      expect(forecastHatchSegments(Rectangle<int>(0, 0, 10, 10), 0), isEmpty);
    });
  });

  testWidgets('draws the forecast segment without throwing', (tester) async {
    // History relative to today, because the card reads DateTime.now().
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final history = <Record>[];
    for (var i = 200; i >= 0; i--) {
      history.add(_expense(DateTime(today.year, today.month, today.day - i),
          i % 7 == 0 ? 90 : 12));
    }
    final from = DateTime(today.year, today.month, 1);
    final to = DateTime(today.year, today.month + 1, 0);
    final visible = history
        .where((r) => !r.dateTime.isBefore(from) && !r.dateTime.isAfter(to))
        .toList();
    final forecast = forecastStatisticsChart(
      records: visible,
      history: history,
      aggregationMethod: AggregationMethod.WEEK,
      from: from,
      to: to,
      now: DateTime.now(),
    );
    expect(forecast.hasForecast, isTrue);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 400,
          child: BarChartCard(
            from,
            to,
            visible,
            AggregationMethod.WEEK,
            forecast: forecast,
          ),
        ),
      ),
    ));
    // Let the bar animation finish, otherwise the segments have zero height and
    // the decorator has nothing to paint.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(tester.takeException(), isNull);
    // The estimate is drawn in the bars only: the chart must not repeat the
    // projected total in a caption (the overview card carries that number).
    expect(find.textContaining('Forecast'), findsNothing);
  });

  testWidgets('the overview card shows the projected total next to the real one',
      (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final history = <Record>[
      for (var i = 200; i >= 0; i--)
        _expense(DateTime(today.year, today.month, today.day - i), 12),
    ];
    final from = DateTime(today.year, today.month, 1);
    final to = DateTime(today.year, today.month + 1, 0);
    final visible = history
        .where((r) => !r.dateTime.isBefore(from) && !r.dateTime.isAfter(to))
        .toList();
    final forecast = forecastStatisticsChart(
      records: visible,
      history: history,
      aggregationMethod: AggregationMethod.WEEK,
      from: from,
      to: to,
      now: DateTime.now(),
    );

    Future<void> pump(ForecastResult? value) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: OverviewCard(
              from,
              to,
              visible,
              AggregationMethod.WEEK,
              forecast: value,
            ),
          ),
        ));

    await pump(forecast);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Forecast'), findsOneWidget);
    // Before the period's own statistics, the same place it takes when a bar is
    // selected.
    final forecastY = tester.getTopLeft(find.textContaining('Forecast')).dy;
    final averageY = tester.getTopLeft(find.textContaining('Average of')).dy;
    final medianY = tester.getTopLeft(find.textContaining('Median of')).dy;
    expect(forecastY, lessThan(averageY));
    expect(forecastY, lessThan(medianY));

    // And it must disappear when there is nothing to estimate.
    await pump(null);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Forecast'), findsNothing);
  });

  testWidgets('a selected forecast bar shows the estimate beside the recorded part',
      (tester) async {
    // Regression guard: tapping a bar that is only an estimate used to hand the
    // card the *recorded* amount, which for a future bin is 0 — the card read
    // 0 EUR next to a bar that visibly reached the estimate.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = DateTime(today.year, today.month, 1);
    final to = DateTime(today.year, today.month + 1, 0);

    final visible = [_expense(from, 40)];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OverviewCard(
          from,
          to,
          visible,
          AggregationMethod.WEEK,
          // A fully future bin: nothing recorded, only the estimate.
          selectedAmount: 0,
          selectedDate: from,
          selectedForecast: 1087,
          selectedRecords: const [],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    // The number is where the bin is heading (recorded + estimate), the same
    // line and format the period uses.
    expect(find.textContaining('Forecast'), findsOneWidget);
    expect(find.byType(ForecastLine), findsOneWidget);
    // Same place as the period line: above the statistics of the period.
    final forecastY = tester.getTopLeft(find.textContaining('Forecast')).dy;
    final averageY = tester.getTopLeft(find.textContaining('Average of')).dy;
    expect(forecastY, lessThan(averageY));
  });

  testWidgets('the year view really feeds the estimate into the bars',
      (tester) async {
    // Regression guard: the chart matches forecast bins to bars by bin start.
    // If that lookup breaks, the future bars silently fall back to zero.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final history = <Record>[];
    for (var i = 400; i >= 0; i--) {
      history.add(_expense(DateTime(today.year, today.month, today.day - i), 40));
    }
    final from = DateTime(today.year, 1, 1);
    final to = DateTime(today.year, 12, 31);
    final visible = history
        .where((r) => !r.dateTime.isBefore(from) && !r.dateTime.isAfter(to))
        .toList();
    final forecast = forecastStatisticsChart(
      records: visible,
      history: history,
      aggregationMethod: AggregationMethod.MONTH,
      from: from,
      to: to,
      now: DateTime.now(),
    );
    expect(forecast.hasForecast, isTrue);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 400,
          child: BarChartCard(
            from,
            to,
            visible,
            AggregationMethod.MONTH,
            forecast: forecast,
          ),
        ),
      ),
    ));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);

    final chart = tester.widget<charts.BarChart>(find.byType(charts.BarChart));
    final forecastSeries =
        chart.seriesList.firstWhere((s) => s.id == forecastSeriesId);
    // Length of the series, not a hardcoded 12: a chart may carry a bin just
    // outside the range when the host time zone shifts a boundary.
    final values = [
      for (var i = 0; i < chart.seriesList.first.data.length; i++)
        forecastSeries.measureFn(i) ?? 0,
    ];
    expect(values.where((v) => v > 0), isNotEmpty,
        reason: 'the estimated segments are all zero: the bin lookup failed');
  });

  testWidgets('without a forecast there is no caption', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final history = <Record>[
      for (var i = 40; i >= 0; i--)
        _expense(DateTime(today.year, today.month, today.day - i), 20),
    ];
    final from = DateTime(today.year, today.month, 1);
    final to = DateTime(today.year, today.month + 1, 0);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 400,
          child: BarChartCard(
            from,
            to,
            history
                .where((r) =>
                    !r.dateTime.isBefore(from) && !r.dateTime.isAfter(to))
                .toList(),
            AggregationMethod.WEEK,
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Forecast'), findsNothing);
  });
}
