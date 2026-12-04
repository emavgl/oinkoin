import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  testWidgets('the estimate is a dashed marker, the fill stays what was spent',
      (tester) async {
    // 200 px wide: 25% spent, 75% projected.
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RepaintBoundary(
            key: const Key('bar'),
            child: SizedBox(
              width: 200,
              child: BudgetProgressBar(
                projection: _projection(spent: 300, projected: 900),
                color: const Color(0xFFFF0000),
              ),
            ),
          ),
        ),
      ),
    ));

    final image = await tester.runAsync(() =>
        tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('bar')))
            .toImage());
    final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba));
    final width = image!.width;
    bool redAt(int x, int y) {
      final offset = (y * width + x) * 4;
      final data = bytes!.buffer.asUint8List();
      return data[offset] > 180 && data[offset + 1] < 100;
    }

    expect(redAt(10, 4), isTrue, reason: 'what was spent is solid');
    expect(redAt(100, 4), isFalse,
        reason: 'between spent and the projection the bar is empty, not striped');
    expect(redAt(150, 2), isTrue, reason: 'a dash of the marker at 75%');
    expect(redAt(150, 5), isFalse, reason: 'the marker is dashed, not a solid bar');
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
