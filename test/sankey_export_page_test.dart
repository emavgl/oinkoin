import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/components/sankey-export-canvas.dart';
import 'package:piggybank/records/sankey-export-page.dart';
import 'package:piggybank/services/sankey-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:sankey_diagram_flutter/sankey_diagram_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

void main() {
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

  final salary = Category('Salary', categoryType: CategoryType.income);
  final food = Category('Food', categoryType: CategoryType.expense);

  List<Record> sampleRecords() => [
    Record(
      1000,
      'Paycheck',
      salary,
      DateTime(2023, 1, 1),
      walletId: 1,
      tags: {'work'},
    ),
    Record(
      -200,
      'Lunch',
      food,
      DateTime(2023, 1, 2),
      walletId: 1,
      tags: {'food'},
    ),
    Record(
      -100,
      'Dinner',
      food,
      DateTime(2023, 1, 3),
      walletId: 1,
      tags: {'food'},
    ),
  ];

  Widget buildPage({List<Record>? records, bool walletsEnabled = true}) {
    return MaterialApp(
      home: SankeyExportPage(
        records: records ?? sampleRecords(),
        wallets: [Wallet('Cash', id: 1, currency: 'EUR')],
        from: DateTime(2023, 1, 1),
        to: DateTime(2023, 1, 31),
        walletsEnabled: walletsEnabled,
      ),
    );
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      80,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the preview, composition settings and Generate', (
    tester,
  ) async {
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    expect(find.text('Export Sankey'), findsOneWidget);
    expect(find.text('Composition'), findsOneWidget);
    expect(find.byKey(const Key('sankey-income-dimension')), findsOneWidget);
    expect(find.byKey(const Key('sankey-tag-placement')), findsOneWidget);
    expect(find.text('Middle'), findsNothing);
    expect(find.text('Made with Oinkoin'), findsOneWidget);

    await scrollTo(tester, find.byKey(const Key('sankey-show-titles')));
    expect(find.byKey(const Key('sankey-show-titles')), findsOneWidget);
    await scrollTo(tester, find.text('Show amounts'));
    expect(find.text('Show amounts'), findsOneWidget);

    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNotNull);
  });

  testWidgets('tags can be placed before categories', (tester) async {
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    await scrollTo(tester, find.byKey(const Key('sankey-tag-placement')));
    await tester.tap(find.byKey(const Key('sankey-tag-placement')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Before categories').last);
    await tester.pumpAndSettle();

    final diagram = tester.widget<SankeyDiagram>(find.byType(SankeyDiagram));
    expect(diagram.data.nodeById('expense:tag:food'), isNotNull);
    expect(diagram.data.nodeById('expense:category:Food')!.column, 3);
    expect(diagram.data.nodeById('expense:tag:food')!.column, 2);
  });

  testWidgets('Titles switch adds the title detail layer', (tester) async {
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    await scrollTo(tester, find.byKey(const Key('sankey-show-titles')));
    await tester.tap(find.byKey(const Key('sankey-show-titles')));
    await tester.pumpAndSettle();

    final diagram = tester.widget<SankeyDiagram>(find.byType(SankeyDiagram));
    expect(
      diagram.data.nodeById('detail:category:Food|title:Lunch'),
      isNotNull,
    );
    expect(find.text('Title'), findsOneWidget);
  });

  testWidgets('preview nodes let the user expand and edit details', (
    tester,
  ) async {
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    await scrollTo(tester, find.byKey(const Key('sankey-show-titles')));
    await tester.tap(find.byKey(const Key('sankey-show-titles')));
    await tester.pumpAndSettle();

    SankeyDiagram diagram() =>
        tester.widget<SankeyDiagram>(find.byType(SankeyDiagram));
    const detailId = 'detail:category:Food|title:Lunch';
    const dinnerId = 'detail:category:Food|title:Dinner';
    expect(
      diagram().data.nodeById('expense:category:Food')!.label,
      'Food \u25BE',
    );
    expect(diagram().data.nodeById(detailId), isNotNull);
    expect(diagram().data.nodeById(dinnerId), isNotNull);

    // Tapping the painted label chip also opens the group dialog.
    await tester.tap(
      find.byKey(const ValueKey('sankey-label-hit-expense:category:Food')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Collapse details'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Tapping a flow ribbon opens the same dialog for its target group.
    final foodFlow = diagram().data.links.firstWhere(
      (link) =>
          link.sourceId == 'total' && link.targetId == 'expense:category:Food',
    );
    final sourceNode = diagram().data.nodeById(foodFlow.sourceId)!;
    final targetNode = diagram().data.nodeById(foodFlow.targetId)!;
    diagram().onLinkTap!(
      LayoutLink(
        link: foodFlow,
        sourceNode: LayoutNode(
          node: sourceNode,
          rect: Rect.zero,
          value: 0,
          column: 1,
        ),
        targetNode: LayoutNode(
          node: targetNode,
          rect: Rect.zero,
          value: 0,
          column: 2,
        ),
        sourceY: 0,
        targetY: 0,
        thickness: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Collapse details'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Tapping the Food group opens an action dialog; choose collapse.
    final foodGroup = diagram().data.nodes.firstWhere(
      (node) =>
          node.metadata?['kind'] == 'expenseGroup' &&
          node.metadata?['parentKey'] == 'category:Food',
    );
    diagram().onNodeTap!(foodGroup);
    await tester.pumpAndSettle();
    expect(find.text('Collapse details'), findsOneWidget);
    expect(find.text('Choose which items to show'), findsOneWidget);
    await tester.tap(find.text('Collapse details'));
    await tester.pumpAndSettle();
    expect(diagram().data.nodeById(detailId), isNull);
    expect(diagram().data.nodeById(dinnerId), isNull);

    // Tapping it again opens the dialog with Expand details.
    final foodGroupAgain = diagram().data.nodes.firstWhere(
      (node) => node.id == foodGroup.id,
    );
    diagram().onNodeTap!(foodGroupAgain);
    await tester.pumpAndSettle();
    expect(find.text('Expand details'), findsOneWidget);
    await tester.tap(find.text('Expand details'));
    await tester.pumpAndSettle();
    expect(diagram().data.nodeById(detailId), isNotNull);
    expect(diagram().data.nodeById(dinnerId), isNotNull);

    // Tapping a detail opens the merge dialog.
    final detailNode = diagram().data.nodeById(detailId);
    diagram().onNodeTap!(detailNode!);
    await tester.pumpAndSettle();
    expect(find.text('Lunch'), findsOneWidget);
    await tester.tap(find.textContaining('Merge into'));
    await tester.pumpAndSettle();
    expect(diagram().data.nodeById(detailId), isNull);
    expect(diagram().data.nodeById(dinnerId), isNotNull);
    final others = diagram().data.nodeById('detail:category:Food|__others__');
    expect(others, isNotNull);
    expect(others!.label, 'Food - Others');

    // Tapping Others opens its action dialog, then the picker to restore.
    diagram().onNodeTap!(others);
    await tester.pumpAndSettle();
    expect(find.text('Food - Others'), findsOneWidget);
    await tester.tap(find.text('Choose which items to show'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Lunch'));
    await tester.pumpAndSettle();
    expect(diagram().data.nodeById(detailId), isNotNull);
    await tester.tap(find.widgetWithText(TextButton, 'OK'));
    await tester.pumpAndSettle();
  });

  testWidgets('flow colors can switch to red/green', (tester) async {
    await tester.pumpWidget(buildPage());
    await tester.pumpAndSettle();

    final diagram = tester.widget<SankeyDiagram>(find.byType(SankeyDiagram));
    expect(diagram.data.links.every((link) => link.color == null), isTrue);

    await scrollTo(tester, find.byKey(const Key('sankey-flow-colors')));
    await tester.tap(find.text('Red / green'));
    await tester.pumpAndSettle();

    final colored = tester.widget<SankeyDiagram>(find.byType(SankeyDiagram));
    expect(colored.data.links.every((link) => link.color != null), isTrue);
    final incomeLink = colored.data.links.firstWhere(
      (link) => link.sourceId.startsWith('income:'),
    );
    expect(incomeLink.color, const Color(0xFF2E7D32));
  });

  testWidgets('hides wallet grouping when wallets are disabled', (
    tester,
  ) async {
    await tester.pumpWidget(buildPage(walletsEnabled: false));
    await tester.pumpAndSettle();

    expect(find.text('Wallets'), findsNothing);
  });

  testWidgets('disables Generate and shows the empty state with no records', (
    tester,
  ) async {
    await tester.pumpWidget(buildPage(records: <Record>[]));
    await tester.pumpAndSettle();

    expect(find.text('No records to export'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('tiny explicitly selected detail still shows title and amount', (
    tester,
  ) async {
    final data = SankeyService.buildDiagram(
      records: [
        Record(10000, 'Paycheck', salary, DateTime(2023, 1, 1), walletId: 1),
        Record(-5000, 'Big', food, DateTime(2023, 1, 2), walletId: 1),
        Record(-20, 'Fuel', food, DateTime(2023, 1, 3), walletId: 1),
      ],
      composition: const SankeyComposition(showTitles: true),
      interaction: const SankeyInteraction(
        visibleDetailsByGroup: {
          'category:Food': {'title:Fuel'},
        },
      ),
    );
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          child: RepaintBoundary(
            key: key,
            child: SankeyExportCanvas(
              data: data,
              title: 'Money flow',
              dateRangeLabel: 'Jan 2023',
              columnHeaders: const ['Income', '', 'Expenses', 'Title'],
              darkBackground: false,
              showAmounts: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.byKey(
      const ValueKey('sankey-tiny-label-detail:category:Food|title:Fuel'),
    );
    expect(label, findsOneWidget);
    expect(
      find.descendant(
        of: label,
        matching: find.textContaining('Fuel', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: label,
        matching: find.textContaining('20', findRichText: true),
      ),
      findsOneWidget,
    );
  });

  testWidgets('export canvas can be captured as a PNG', (tester) async {
    final key = GlobalKey();
    final data = SankeyService.buildDiagram(
      records: sampleRecords(),
      wallets: [Wallet('Cash', id: 1, currency: 'EUR')],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          child: RepaintBoundary(
            key: key,
            child: SankeyExportCanvas(
              data: data,
              title: 'Money flow',
              dateRangeLabel: 'Jan 2023',
              columnHeaders: const ['Income', '', 'Expenses'],
              darkBackground: false,
              showAmounts: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bytes = await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return byteData!.buffer.asUint8List();
    });

    expect(bytes!.sublist(0, 8), [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
    ]);
  });
}
