import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/budgets/budget-forecast-widgets.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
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

/// Paints the bar and hands back its pixels: a marker that is not painted cannot
/// be noticed any other way.
class _Pixels {
  final ByteData data;
  final int width;

  _Pixels(this.data, this.width);

  int _channel(int x, int y, int index) =>
      data.buffer.asUint8List()[(y * width + x) * 4 + index];

  int _r(int x, int y) => _channel(x, y, 0);
  int _g(int x, int y) => _channel(x, y, 1);
  int _a(int x, int y) => _channel(x, y, 3);

  /// The fill and the marker: the budget colour or the error colour, fully
  /// opaque. A red less saturated than this is one of the two tints below.
  bool solid(int x, int y) =>
      _a(x, y) > 200 && _r(x, y) > 150 && _r(x, y) - _g(x, y) > 60;

  /// The stretch between today and an overshooting projection, and the region
  /// past the budget: red, but faded.
  bool tinted(int x, int y) =>
      _a(x, y) > 60 && _a(x, y) < 200 && _r(x, y) - _g(x, y) > 20;

  /// The budget tick, which is neutral grey rather than red.
  bool grey(int x, int y) => _a(x, y) > 150 && (_r(x, y) - _g(x, y)).abs() < 20;
}

Future<void> _pump(
  WidgetTester tester,
  BudgetProjection projection, {
  double width = 200,
}) async {
  // The default surface is 800 px wide: widen it, or the bar is squeezed and the
  // widths below mean nothing.
  tester.view.physicalSize = Size(width, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: RepaintBoundary(
          key: const Key('bar'),
          child: SizedBox(
            width: width,
            child: BudgetProgressBar(
              projection: projection,
              color: const Color(0xFFFF0000),
            ),
          ),
        ),
      ),
    ),
  ));
}

Future<_Pixels> _paint(WidgetTester tester, BudgetProjection projection) async {
  await _pump(tester, projection);
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('bar')));
  final image = await tester.runAsync(() => boundary.toImage());
  final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba));
  return _Pixels(data!, image!.width);
}

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  // A 200 px bar, so a share maps straight onto a pixel: 1200 of budget is
  // 200 px, 300 spent is 50 px, 900 projected is 150 px.
  testWidgets('spent, budget and projection each get their own mark',
      (tester) async {
    final pixels = await _paint(tester, _projection(spent: 300, projected: 900));
    expect(pixels.solid(10, 8), isTrue, reason: 'what was spent is solid');
    expect(pixels.solid(100, 8), isFalse,
        reason: 'between spent and the projection the bar is empty');
    expect(pixels.solid(150, 8), isTrue, reason: 'a dash of the marker at 75%');
    expect(pixels.solid(150, 5), isFalse, reason: 'the marker is dashed');
    expect(pixels.grey(197, 8), isTrue, reason: 'the budget tick at the end');
  });

  testWidgets('an overshooting projection is still drawn whole',
      (tester) async {
    // 1100 spent, 1200 of budget, heading to 1500. Scaling to the budget alone
    // pushed the marker onto the last pixel, where the rounded clip ate it.
    final pixels =
        await _paint(tester, _projection(spent: 1100, projected: 1500));
    expect(pixels.solid(140, 8), isTrue, reason: 'spent, inside the budget');
    expect(pixels.grey(160, 8), isTrue,
        reason: 'the budget tick now sits three quarters along');
    expect(pixels.tinted(170, 8), isTrue,
        reason: 'the stretch between today and the projection is flagged');
    expect(pixels.solid(197, 8), isTrue, reason: 'the marker reaches the end');
  });

  testWidgets('a cycle already past its budget marks the overspend',
      (tester) async {
    final pixels =
        await _paint(tester, _projection(spent: 1400, projected: 1700));
    expect(pixels.solid(100, 8), isTrue, reason: 'spent, inside the budget');
    expect(pixels.solid(150, 8), isTrue,
        reason: 'spent past the budget is in the error colour');
    expect(pixels.tinted(180, 8), isTrue,
        reason: 'the rest of the way is still to come');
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

  // The test font gives every glyph a square em, so the labels are twice as wide
  // as on a device: the widths here are generous on purpose.
  testWidgets('each count sits under its own mark', (tester) async {
    await _pump(tester, _projection(spent: 300, projected: 900), width: 1600);
    final bar = tester.getRect(find.byKey(const Key('bar')));
    final spent = tester.getRect(find.textContaining('300'));
    final budget = tester.getRect(find.textContaining('1,200'));
    final forecast = tester.getRect(find.textContaining('Forecast'));

    expect(spent.center.dx - bar.left, closeTo(400, 2),
        reason: 'the count under the fill, at a quarter of the bar');
    expect(spent.top, greaterThanOrEqualTo(bar.top + 16),
        reason: 'and under the bar');
    expect(forecast.left, greaterThan(spent.right), reason: 'left to right');
    expect(budget.left, greaterThan(forecast.right),
        reason: 'the budget sits past the projection when it is further out');
  });

  testWidgets('the counts stay inside the bar, in the order of their marks',
      (tester) async {
    for (final projection in [
      _projection(spent: 300, projected: 900),
      _projection(spent: 1100, projected: 1500),
      _projection(spent: 1400, projected: 1700),
    ]) {
      await _pump(tester, projection, width: 2400);
      final bar = tester.getRect(find.byKey(const Key('bar')));
      final rects = [
        for (final text in [
          formatCurrencyAmount(projection.spent, 'EUR'),
          formatCurrencyAmount(projection.target, 'EUR'),
          'Forecast',
        ])
          tester.getRect(find.textContaining(text)),
      ]..sort((a, b) => a.left.compareTo(b.left));
      for (var i = 0; i < rects.length; i++) {
        expect(rects[i].left, greaterThanOrEqualTo(bar.left - 0.5),
            reason: 'no count leaves the bar on the left');
        expect(rects[i].right, lessThanOrEqualTo(bar.right + 0.5),
            reason: 'no count leaves the bar on the right');
        if (i > 0) {
          expect(rects[i].left, greaterThanOrEqualTo(rects[i - 1].right),
              reason: 'the counts do not overlap');
        }
      }
    }
  });

  testWidgets('when they cannot all fit, the counts thin out', (tester) async {
    await _pump(tester, _projection(spent: 300, projected: 900), width: 240);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Forecast'), findsOneWidget);
    expect(find.textContaining('300'), findsNothing,
        reason: 'two counts beat overlapping ones');
    final label = tester.getRect(find.textContaining('Forecast'));
    final bar = tester.getRect(find.byKey(const Key('bar')));
    expect(label.left, greaterThanOrEqualTo(bar.left - 0.5));
    expect(label.right, lessThanOrEqualTo(bar.right + 0.5));
  });
}
