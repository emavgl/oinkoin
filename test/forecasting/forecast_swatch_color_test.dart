import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/statistics/forecast-summary.dart';

void main() {
  testWidgets('the swatch takes the series hue, or stays neutral', (tester) async {
    const neutral = Colors.grey;

    Future<ForecastSwatch> pump(ForecastSwatch widget) async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Center(child: widget))),
      );
      return tester.widget<ForecastSwatch>(find.byType(ForecastSwatch));
    }

    final red = await pump(ForecastSwatch.tinted(
        tint: Colors.red, neutral: neutral));
    expect(red.fill.r, Colors.red.r, reason: 'fill keeps the hue');
    expect(red.fill.a, lessThan(255), reason: 'fill stays faded');

    final grey = await pump(ForecastSwatch.tinted(neutral: neutral));
    expect(grey.fill.r, neutral.r);
    expect(grey.stripe.r, neutral.r);

    // A balance has no single hue.
    expect(grey.fill.a, lessThan(red.fill.a),
        reason: 'the neutral swatch is the fainter of the two');
  });
}
