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

  /// Where the bar itself starts: the rows above it hold the projection's count.
  final int barTop;

  _Pixels(this.data, this.width, this.barTop);

  int _channel(int x, int y, int index) =>
      data.buffer.asUint8List()[((barTop + y) * width + x) * 4 + index];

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

  /// The tick that marks a value: painted down the whole barrel of the bar. Rows
  /// 0 and 11 are left out, where the tick's ends are anti-aliased.
  bool tick(int x) {
    for (var y = 2; y <= 10; y++) {
      if (!solid(x, y)) return false;
    }
    return true;
  }

  /// A striped region paints a diagonal band down each column, so no column is
  /// painted from top to bottom. A solid one has no such gaps, and an empty one
  /// paints nothing.
  bool striped(int from, int to) {
    var striped = false;
    var blank = 0;
    for (var x = from; x < to; x++) {
      var painted = 0;
      for (var y = 1; y < 11; y++) {
        if (_a(x, y) > 120) painted++;
      }
      if (painted >= 10) return false;
      if (painted == 0) blank++;
      if (painted > 0 && painted < 10) striped = true;
    }
    return striped && blank < (to - from);
  }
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

Future<_Pixels> _paint(WidgetTester tester, BudgetProjection projection,
    {double width = 200}) async {
  await _pump(tester, projection, width: width);
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('bar')));
  final image = await tester.runAsync(() => boundary.toImage());
  final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba));
  final canvas = tester.getRect(find.byKey(const Key('budget-bar-canvas')));
  final origin = tester.getTopLeft(find.byKey(const Key('bar')));
  return _Pixels(data!, image!.width, (canvas.top - origin.dy).round());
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
  testWidgets('spent, budget and projection each get a tick', (tester) async {
    final pixels = await _paint(tester, _projection(spent: 300, projected: 900));
    expect(pixels.tick(50), isTrue, reason: 'a tick where today stands');
    expect(pixels.grey(197, 8), isTrue, reason: 'a tick where the budget is');
    expect(pixels.solid(150, 8), isTrue, reason: 'a dash of the projection');
    expect(pixels.solid(150, 5), isFalse, reason: 'which is dashed');
    // Short of the tick at 50, which is two pixels wide and would read as filled.
    expect(pixels.striped(0, 45), isTrue, reason: 'the fill is striped');
    expect(pixels.striped(60, 140), isFalse,
        reason: 'between today and the projection there is nothing');
  });

  testWidgets('an overshooting projection is still drawn whole',
      (tester) async {
    // 1100 spent, 1200 of budget, heading to 1500. Scaling to the budget alone
    // pushed the marker onto the last pixel, where the rounded clip ate it.
    final pixels =
        await _paint(tester, _projection(spent: 1100, projected: 1500));
    expect(pixels.tick(146), isTrue, reason: 'today, three quarters along');
    expect(pixels.grey(160, 8), isTrue, reason: 'the budget, past the midpoint');
    expect(pixels.tinted(170, 8), isTrue,
        reason: 'the stretch between today and the projection is flagged');
    expect(pixels.solid(197, 8), isTrue, reason: 'the projection reaches the end');
  });

  testWidgets('a cycle already past its budget marks the overspend',
      (tester) async {
    final pixels =
        await _paint(tester, _projection(spent: 1400, projected: 1700));
    expect(pixels.striped(10, 130), isTrue, reason: 'striped, inside the budget');
    expect(pixels.solid(150, 8), isTrue,
        reason: 'spent past the budget is in the error colour, solid');
    expect(pixels.tinted(180, 8), isTrue, reason: 'the rest is still to come');
  });

  testWidgets('the projection sits above the bar, today and the budget below',
      (tester) async {
    // A wide bar, so the counts have room to sit on their marks.
    await _pump(tester, _projection(spent: 300, projected: 900), width: 1600);
    final bar = tester.getRect(find.byKey(const Key('budget-bar-canvas')));
    final left = tester.getTopLeft(find.byKey(const Key('bar'))).dx;
    final forecast = tester.getRect(find.textContaining('Forecast'));
    final spent = tester.getRect(find.textContaining('300'));
    final budget = tester.getRect(find.textContaining('1,200'));

    expect(forecast.bottom, lessThanOrEqualTo(bar.top),
        reason: 'what will be is above');
    expect(spent.top, greaterThanOrEqualTo(bar.bottom),
        reason: 'what is, is below');
    expect(spent.center.dx - left, closeTo(400, 2),
        reason: 'the count under the fill, at a quarter of the bar');
    expect(forecast.center.dx - left, closeTo(1200, 2),
        reason: 'the count over the dashes');
    expect(budget.left, greaterThanOrEqualTo(bar.left),
        reason: 'the budget count stays inside the bar');
    expect(budget.right, lessThanOrEqualTo(bar.right + 0.5));
  });

  testWidgets('the counts stay inside the bar, in the order of their marks',
      (tester) async {
    for (final projection in [
      _projection(spent: 300, projected: 900),
      _projection(spent: 1100, projected: 1500),
      _projection(spent: 1400, projected: 1700),
    ]) {
      await _pump(tester, projection, width: 2400);
      final bar = tester.getRect(find.byKey(const Key('budget-bar-canvas')));
      final rects = [
        for (final text in [
          formatCurrencyAmount(projection.spent, 'EUR'),
          formatCurrencyAmount(projection.target, 'EUR'),
        ])
          tester.getRect(find.textContaining(text)),
      ];
      for (final rect in rects) {
        expect(rect.left, greaterThanOrEqualTo(bar.left - 0.5),
            reason: 'no count leaves the bar on the left');
        expect(rect.right, lessThanOrEqualTo(bar.right + 0.5),
            reason: 'no count leaves the bar on the right');
      }
      if (projection.spent <= projection.target) {
        expect(rects[0].left, lessThanOrEqualTo(rects[1].left),
            reason: 'today sits left of the budget while it is under it');
      }
    }
  });

  testWidgets('when they cannot all fit, the counts thin out', (tester) async {
    await _pump(tester, _projection(spent: 300, projected: 900), width: 160);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Forecast'), findsOneWidget,
        reason: 'the projection is the one worth reading');
  });
}
