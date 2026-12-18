import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/sankey-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:sankey_diagram_flutter/sankey_diagram_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

void main() {
  group('SankeyService', () {
    final salary = Category('Salary', categoryType: CategoryType.income);
    final food = Category('Food', categoryType: CategoryType.expense);
    final rent = Category('Rent', categoryType: CategoryType.expense);

    setUpAll(() async {
      tz.initializeTimeZones();
      ServiceConfig.localTimezone = 'Europe/Vienna';
      await initializeDateFormatting('en_US', null);
      SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
      ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
      ServiceConfig.currencyLocale = const Locale('en', 'US');
      setNumberFormatCache();
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    Record record(
      double value,
      Category category, {
      int? walletId,
      String title = 'title',
      Set<String> tags = const {},
      int? transferWalletId,
      double? transferValue,
    }) {
      return Record(
        value,
        title,
        category,
        DateTime(2023, 1, 1),
        id: '$value-${category.name}-$walletId-${title}-$transferWalletId',
        walletId: walletId,
        transferWalletId: transferWalletId,
        transferValue: transferValue,
        tags: tags,
      );
    }

    Map<String, double> inflowByNode(SankeyData data) {
      final result = <String, double>{};
      for (final link in data.links) {
        result.update(
          link.targetId,
          (value) => value + link.value,
          ifAbsent: () => link.value,
        );
      }
      return result;
    }

    Map<String, double> outflowByNode(SankeyData data) {
      final result = <String, double>{};
      for (final link in data.links) {
        result.update(
          link.sourceId,
          (value) => value + link.value,
          ifAbsent: () => link.value,
        );
      }
      return result;
    }

    double nodeValue(SankeyData data, String id) =>
        math.max(inflowByNode(data)[id] ?? 0, outflowByNode(data)[id] ?? 0);

    double linkValue(SankeyData data, String sourceId, String targetId) {
      return data.links
          .where((link) => link.sourceId == sourceId)
          .where((link) => link.targetId == targetId)
          .fold<double>(0.0, (sum, link) => sum + link.value);
    }

    void expectBalanced(SankeyData data) {
      final inflow = inflowByNode(data);
      final outflow = outflowByNode(data);
      for (final node in data.nodes) {
        final nodeInflow = inflow[node.id] ?? 0;
        final nodeOutflow = outflow[node.id] ?? 0;
        // Sources and sinks only send or receive, so they have nothing to
        // balance; intermediate nodes must carry the same amount in and out.
        if (nodeInflow == 0 || nodeOutflow == 0) continue;
        expect(
          nodeInflow - nodeOutflow,
          closeTo(0, 0.001),
          reason: 'node ${node.id} must balance',
        );
      }
    }

    test('record sign drives flow direction for refunds and paybacks', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(-100, food, walletId: 1),
          record(300, food, walletId: 1), // refund: positive inflow
          record(200, salary, walletId: 1),
          record(-50, salary, walletId: 1), // payback: negative outflow
        ],
      );

      expect(nodeValue(data, 'income:category:Food'), closeTo(300, 0.001));
      expect(nodeValue(data, 'expense:category:Food'), closeTo(100, 0.001));
      expect(nodeValue(data, 'income:category:Salary'), closeTo(200, 0.001));
      expect(nodeValue(data, 'expense:category:Salary'), closeTo(50, 0.001));
      expect(linkValue(data, 'total', 'savings'), closeTo(350, 0.001));
      expectBalanced(data);
    });

    test('unspent income becomes an artificial Savings expense category', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary, walletId: 1),
          record(-400, food, walletId: 1),
          record(-200, rent, walletId: 1),
        ],
      );

      expect(data.nodeById('income:category:Salary'), isNotNull);
      expect(data.nodeById('total'), isNotNull);
      expect(data.nodeById('expense:category:Food'), isNotNull);
      expect(data.nodeById('expense:category:Rent'), isNotNull);
      final savings = data.nodeById('savings');
      expect(savings, isNotNull);
      expect(savings!.label, 'Savings');
      expect(savings.column, 2);
      expect(nodeValue(data, 'total'), closeTo(1000, 0.001));
      expect(linkValue(data, 'total', 'savings'), closeTo(400, 0.001));
      expectBalanced(data);
    });

    test('spending above income adds a Deficit source', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(100, salary, walletId: 1),
          record(-150, food, walletId: 1),
        ],
      );

      expect(data.nodeById('savings'), isNull);
      final deficit = data.nodeById('deficit');
      expect(deficit, isNotNull);
      expect(deficit!.label, 'Deficit');
      expect(deficit.column, 0);
      expect(linkValue(data, 'deficit', 'total'), closeTo(50, 0.001));
      expect(
        linkValue(data, 'total', 'expense:category:Food'),
        closeTo(150, 0.001),
      );
      expectBalanced(data);
    });

    test('transfers are excluded from the Total composition', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary, walletId: 1),
          record(
            -500,
            food,
            walletId: 1,
            transferWalletId: 2,
            transferValue: 500,
          ),
        ],
      );

      expect(data.nodeById('expense:category:Food'), isNull);
      expect(linkValue(data, 'total', 'savings'), closeTo(1000, 0.001));
    });

    test('tags split a record amount without double counting', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary, walletId: 1, tags: {'work'}),
          record(-400, food, walletId: 1, tags: {'food', 'home'}),
          record(-100, rent, walletId: 1),
        ],
        composition: const SankeyComposition(
          incomeDimension: SankeyDimension.tag,
          tagPlacement: SankeyTagPlacement.beforeCategories,
        ),
      );

      expect(nodeValue(data, 'income:tag:work'), closeTo(1000, 0.001));
      expect(nodeValue(data, 'expense:tag:food'), closeTo(200, 0.001));
      expect(nodeValue(data, 'expense:tag:home'), closeTo(200, 0.001));
      expect(nodeValue(data, 'expense:tag:__none__'), closeTo(100, 0.001));
      expect(data.nodeById('expense:tag:__none__')!.label, 'No tag');
      expect(nodeValue(data, 'expense:category:Food'), closeTo(400, 0.001));
      expect(linkValue(data, 'total', 'savings'), closeTo(500, 0.001));
      expectBalanced(data);
    });

    test('items beyond the limit are combined into Others', () {
      final categories = [
        'Alpha',
        'Beta',
        'Gamma',
        'Delta',
      ].map((name) => Category(name, categoryType: CategoryType.expense));
      final expenses = <Record>[];
      var amount = 40.0;
      for (final category in categories) {
        expenses.add(record(-amount, category, walletId: 1));
        amount -= 10;
      }

      final data = SankeyService.buildDiagram(
        records: [record(500, salary, walletId: 1), ...expenses],
        maxItemsPerColumn: 3,
      );

      expect(data.nodeById('expense:category:Alpha'), isNotNull);
      expect(data.nodeById('expense:category:Beta'), isNotNull);
      expect(data.nodeById('expense:category:Gamma'), isNull);
      expect(data.nodeById('expense:category:Delta'), isNull);
      final others = data.nodeById('expense:__others__');
      expect(others, isNotNull);
      expect(others!.label, 'Others');
      expect(nodeValue(data, 'expense:__others__'), closeTo(30, 0.001));
      expectBalanced(data);
    });

    test('income can be grouped by wallet while expenses stay categories', () {
      final wallets = [Wallet('Cash', id: 1, currency: 'EUR')];
      final data = SankeyService.buildDiagram(
        records: [
          record(600, salary, walletId: 1),
          record(-200, food, walletId: 1),
        ],
        composition: const SankeyComposition(
          incomeDimension: SankeyDimension.wallet,
        ),
        wallets: wallets,
      );

      final incomeWallet = data.nodeById('income:wallet:1');
      expect(incomeWallet, isNotNull);
      expect(incomeWallet!.label, 'Cash');
      expect(data.nodeById('expense:category:Food'), isNotNull);
      expect(linkValue(data, 'income:wallet:1', 'total'), closeTo(600, 0.001));
      expectBalanced(data);
    });

    test('detail layer splits expense categories into top titles', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary),
          record(-300, food, title: 'Lunch'),
          record(-100, food, title: 'Dinner'),
          record(-200, rent, title: 'Rent'),
        ],
        composition: const SankeyComposition(showTitles: true),
      );

      const lunchId = 'detail:category:Food|title:Lunch';
      const dinnerId = 'detail:category:Food|title:Dinner';
      const rentDetailId = 'detail:category:Rent|title:Rent';
      expect(nodeValue(data, lunchId), closeTo(300, 0.001));
      expect(nodeValue(data, dinnerId), closeTo(100, 0.001));
      expect(nodeValue(data, rentDetailId), closeTo(200, 0.001));
      expect(data.nodeById(lunchId)!.column, 3);
      expect(
        linkValue(data, 'expense:category:Food', lunchId),
        closeTo(300, 0.001),
      );
      // Savings is an artificial expense category placed in the final column.
      expect(data.nodeById('savings')!.column, 2);
      expect(linkValue(data, 'total', 'savings'), closeTo(400, 0.001));
      expectBalanced(data);
    });

    test('detail layer combines titles beyond the limit and keeps balance', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary),
          record(-500, food, title: 'Big'),
          record(-200, food, title: 'Medium'),
          record(-100, food, title: 'Small'),
        ],
        composition: const SankeyComposition(showTitles: true),
        maxItemsPerColumn: 2,
      );

      expect(data.nodeById('detail:category:Food|title:Big'), isNotNull);
      expect(data.nodeById('detail:category:Food|title:Medium'), isNull);
      expect(data.nodeById('detail:category:Food|title:Small'), isNull);
      final others = data.nodeById('detail:category:Food|__others__');
      expect(others, isNotNull);
      expect(others!.label, 'Food - Others');
      expect(
        nodeValue(data, 'detail:category:Food|__others__'),
        closeTo(300, 0.001),
      );
      expectBalanced(data);
    });

    test('blank titles become Category - Others per expense group', () {
      final wallets = [Wallet('Cash', id: 1, currency: 'EUR')];
      final data = SankeyService.buildDiagram(
        records: [
          record(500, salary, walletId: 1),
          record(-200, food, walletId: 1, title: ''),
          record(-100, rent, walletId: 1, title: ''),
        ],
        composition: const SankeyComposition(showTitles: true),
        wallets: wallets,
      );

      // A parent whose only detail is "Others" does not get an extra layer.
      expect(
        data.nodes.where((node) => node.id.startsWith('detail:')),
        isEmpty,
      );
      expect(data.nodes.where((node) => node.label == 'No title'), isEmpty);
      expect(data.nodeById('savings')!.column, 2);
      expectBalanced(data);
    });

    test('interaction can collapse a single expense group', () {
      final records = [
        record(1000, salary),
        record(-300, food, title: 'Lunch'),
        record(-200, rent, title: 'Rent'),
      ];
      const composition = SankeyComposition(showTitles: true);
      final base = SankeyService.buildDiagram(
        records: records,
        composition: composition,
      );
      expect(base.nodeById('detail:category:Food|title:Lunch'), isNotNull);
      expect(base.nodeById('detail:category:Rent|title:Rent'), isNotNull);

      final collapsed = SankeyService.buildDiagram(
        records: records,
        composition: composition,
        interaction: const SankeyInteraction(
          collapsedGroups: {'category:Rent'},
        ),
      );
      expect(collapsed.nodeById('detail:category:Food|title:Lunch'), isNotNull);
      expect(collapsed.nodeById('detail:category:Rent|title:Rent'), isNull);
      expectBalanced(collapsed);
    });

    test(
      'explicit visible details keep selected titles and merge the rest',
      () {
        final records = [
          record(1000, salary),
          record(-300, food, title: 'Lunch'),
          record(-100, food, title: 'Dinner'),
          record(-50, food, title: 'Snack'),
        ];
        const composition = SankeyComposition(showTitles: true);

        final onlyLunch = SankeyService.buildDiagram(
          records: records,
          composition: composition,
          interaction: const SankeyInteraction(
            visibleDetailsByGroup: {
              'category:Food': {'title:Lunch'},
            },
          ),
        );
        expect(
          onlyLunch.nodeById('detail:category:Food|title:Lunch'),
          isNotNull,
        );
        expect(onlyLunch.nodeById('detail:category:Food|title:Dinner'), isNull);
        expect(onlyLunch.nodeById('detail:category:Food|title:Snack'), isNull);
        final others = onlyLunch.nodeById('detail:category:Food|__others__');
        expect(others, isNotNull);
        expect(others!.label, 'Food - Others');
        expect(
          nodeValue(onlyLunch, 'detail:category:Food|__others__'),
          closeTo(150, 0.001),
        );

        final allSelected = SankeyService.buildDiagram(
          records: records,
          composition: composition,
          interaction: const SankeyInteraction(
            visibleDetailsByGroup: {
              'category:Food': {'title:Lunch', 'title:Dinner', 'title:Snack'},
            },
          ),
        );
        expect(allSelected.nodeById('detail:category:Food|__others__'), isNull);
        expect(
          allSelected.nodeById('detail:category:Food|title:Snack'),
          isNotNull,
        );
        expectBalanced(allSelected);
      },
    );

    test('tiny nodes are aggregated instead of drawn without a label', () {
      final coffee = Category('Coffee', categoryType: CategoryType.expense);
      final data = SankeyService.buildDiagram(
        records: [
          record(10000, salary, walletId: 1),
          record(-5000, rent, walletId: 1),
          record(-4000, food, walletId: 1),
          record(-10, coffee, walletId: 1),
        ],
      );

      expect(data.nodeById('expense:category:Coffee'), isNull);
      expect(data.nodeById('expense:__others__'), isNull);
      final rentNode = data.nodeById('expense:category:Rent');
      final foodNode = data.nodeById('expense:category:Food');
      expect(rentNode, isNotNull);
      expect(foodNode, isNotNull);
      expect(
        linkValue(data, 'total', 'expense:category:Rent'),
        closeTo(5010, 0.001),
      );
      expect(
        linkValue(data, 'total', 'expense:category:Food'),
        closeTo(4000, 0.001),
      );
      expectBalanced(data);
    });

    test('several tiny nodes become a visible Others bucket', () {
      final coffee = Category('Coffee', categoryType: CategoryType.expense);
      final tea = Category('Tea', categoryType: CategoryType.expense);
      final data = SankeyService.buildDiagram(
        records: [
          record(10000, salary, walletId: 1),
          record(-5000, rent, walletId: 1),
          record(-4000, food, walletId: 1),
          record(-60, coffee, walletId: 1),
          record(-60, tea, walletId: 1),
        ],
      );

      expect(data.nodeById('expense:category:Coffee'), isNull);
      expect(data.nodeById('expense:category:Tea'), isNull);
      final others = data.nodeById('expense:__others__');
      expect(others, isNotNull);
      expect(others!.label, 'Others');
      expect(
        linkValue(data, 'total', 'expense:__others__'),
        closeTo(120, 0.001),
      );
      expectBalanced(data);
    });

    test('interactive markers show expand state and removable details', () {
      final records = [
        record(1000, salary),
        record(-300, food, title: 'Lunch'),
      ];
      const composition = SankeyComposition(showTitles: true);
      final expanded = SankeyService.buildDiagram(
        records: records,
        composition: composition,
        showInteractiveMarkers: true,
      );
      expect(expanded.nodeById('expense:category:Food')!.label, 'Food \u25BE');
      expect(
        expanded.nodeById('detail:category:Food|title:Lunch')!.label,
        'Lunch \u22EF',
      );

      final collapsed = SankeyService.buildDiagram(
        records: records,
        composition: composition,
        interaction: const SankeyInteraction(
          collapsedGroups: {'category:Food'},
        ),
        showInteractiveMarkers: true,
      );
      expect(collapsed.nodeById('expense:category:Food')!.label, 'Food \u25B8');
    });

    test('red/green flow colours mark income green and expenses red', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary, walletId: 1),
          record(-400, food, walletId: 1),
          record(-200, rent, walletId: 1),
        ],
        flowColorMode: SankeyFlowColorMode.incomeExpenses,
      );

      expect(
        data.links
            .firstWhere((l) => l.sourceId == 'income:category:Salary')
            .color,
        const Color(0xFF2E7D32),
      );
      expect(
        data.links
            .firstWhere((l) => l.targetId == 'expense:category:Food')
            .color,
        const Color(0xFFC62828),
      );
      expect(
        data.links.firstWhere((l) => l.targetId == 'savings').color,
        const Color(0xFF2E7D32),
      );

      final defaultColors = SankeyService.buildDiagram(
        records: [record(1000, salary), record(-400, food)],
      );
      expect(defaultColors.links.every((l) => l.color == null), isTrue);
    });

    test('tags after categories stay balanced and feed titles', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary),
          record(-400, food, title: 'Lunch', tags: {'a', 'b'}),
          record(-100, rent, title: 'Rent'),
        ],
        composition: const SankeyComposition(
          tagPlacement: SankeyTagPlacement.afterCategories,
          showTitles: true,
        ),
      );

      expect(nodeValue(data, 'expense:category:Food'), closeTo(400, 0.001));
      expect(nodeValue(data, 'expense:tag:a'), closeTo(200, 0.001));
      expect(nodeValue(data, 'expense:tag:b'), closeTo(200, 0.001));
      expect(data.nodeById('expense:tag:a')!.column, 3);
      const lunchUnderA = 'detail:tag:a|title:Lunch';
      const lunchUnderB = 'detail:tag:b|title:Lunch';
      expect(data.nodeById(lunchUnderA), isNotNull);
      expect(data.nodeById(lunchUnderB), isNotNull);
      expect(data.nodeById(lunchUnderA)!.column, 4);
      expect(nodeValue(data, lunchUnderA), closeTo(200, 0.001));
      expect(data.nodeById('savings')!.column, 2);
      expectBalanced(data);
    });

    test('tags before categories still allow a titles layer', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(1000, salary),
          record(-400, food, title: 'Lunch', tags: {'a'}),
        ],
        composition: const SankeyComposition(
          tagPlacement: SankeyTagPlacement.beforeCategories,
          showTitles: true,
        ),
      );

      expect(data.nodeById('expense:tag:a')!.column, 2);
      expect(data.nodeById('expense:category:Food')!.column, 3);
      final lunch = data.nodeById('detail:category:Food|title:Lunch');
      expect(lunch, isNotNull);
      expect(lunch!.column, 4);
      expect(
        linkValue(data, 'expense:tag:a', 'expense:category:Food'),
        closeTo(400, 0.001),
      );
      expectBalanced(data);
    });

    test('explicit selection can show a small title below the threshold', () {
      final data = SankeyService.buildDiagram(
        records: [
          record(10000, salary),
          record(-5000, food, title: 'Big'),
          record(-20, food, title: 'Fuel'),
        ],
        composition: const SankeyComposition(showTitles: true),
        interaction: const SankeyInteraction(
          visibleDetailsByGroup: {
            'category:Food': {'title:Fuel'},
          },
        ),
      );

      const fuelId = 'detail:category:Food|title:Fuel';
      expect(data.nodeById(fuelId), isNotNull);
      expect(
        linkValue(data, 'expense:category:Food', fuelId),
        closeTo(20, 0.001),
      );
      expect(data.nodeById('detail:category:Food|__others__'), isNotNull);
      expectBalanced(data);
    });

    test('detailGroups exposes items and default visible keys', () {
      final records = [
        record(1000, salary),
        record(-300, food, title: 'Lunch'),
        record(-100, food, title: 'Dinner'),
        record(-50, food, title: 'Snack'),
      ];
      const composition = SankeyComposition(showTitles: true);
      final info = SankeyService.detailGroups(
        records: records,
        composition: composition,
        maxItemsPerColumn: 2,
      )['category:Food'];
      expect(info, isNotNull);
      expect(info!.parentLabel, 'Food');
      expect(info.items.map((item) => item.label).toList(), [
        'Lunch',
        'Dinner',
        'Snack',
      ]);
      expect(info.items.first.amount, closeTo(300, 0.001));
      expect(info.defaultVisibleKeys, {'title:Lunch'});
      expect(info.alwaysOtherValue, 0);
    });
  });
}
