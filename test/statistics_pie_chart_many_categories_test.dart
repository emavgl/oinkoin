import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/categories-pie-chart.dart';
import 'package:piggybank/statistics/tags-pie-chart.dart';
import 'package:piggybank/statistics/wallets-pie-chart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

Future<int> _countColorfulPixels(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('boundary')),
  );
  int colorful = 0;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final bytes = data!.buffer.asUint8List();
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width ~/ 2; x++) {
        final i = (y * image.width + x) * 4;
        final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2];
        final mx = [r, g, b].reduce((a, b) => a > b ? a : b);
        final mn = [r, g, b].reduce((a, b) => a < b ? a : b);
        if (mx - mn > 40) colorful++;
      }
    }
  });
  return colorful;
}

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'Europe/Vienna';
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
  });

  Future<void> pumpChart(WidgetTester tester, Widget chart) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: const Key('boundary'),
            child: SizedBox(width: 400, child: chart),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('pie charts render with "All" and more than 11 entries', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'statisticsPieChartNumberOfCategoriesToDisplay': 999,
      'statisticsPieChartUseCategoryColors': false,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();

    final records = <Record?>[];
    for (var i = 0; i < 13; i++) {
      final category = Category('Cat$i', categoryType: CategoryType.expense);
      records.add(
        Record(
          -(100.0 - i),
          'r$i',
          category,
          DateTime.utc(2026, 1, i + 1),
          tags: {'tag$i'},
        ),
      );
    }
    final wallets = <int, Wallet>{
      for (var i = 0; i < 13; i++) i: Wallet('Wallet$i', id: i),
    };

    await pumpChart(tester, CategoriesPieChart(records));
    expect(tester.takeException(), isNull);
    expect(await _countColorfulPixels(tester), greaterThan(500));

    await pumpChart(tester, TagsPieChart(records));
    expect(tester.takeException(), isNull);
    expect(await _countColorfulPixels(tester), greaterThan(500));

    final walletRecords = <Record?>[
      for (var i = 0; i < 13; i++)
        Record(
          -(100.0 - i),
          'r$i',
          Category('Cat$i', categoryType: CategoryType.expense),
          DateTime.utc(2026, 1, i + 1),
          walletId: i,
        ),
    ];
    await pumpChart(
      tester,
      WalletsPieChart(
        walletRecords,
        walletMap: {for (final e in wallets.entries) e.key: e.value},
      ),
    );
    expect(tester.takeException(), isNull);
    expect(await _countColorfulPixels(tester), greaterThan(500));
  });
}
