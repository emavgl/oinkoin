import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/categories/categories-grid.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/components/floating-bar/floating-bar-items.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/category-type.dart';

void main() {
  testWidgets('the last category clears the floating bar', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 850 * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.view.padding = FakeViewPadding(bottom: 48 * 3);
    addTearDown(tester.view.reset);

    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color.fromARGB(255, 255, 214, 91),
      ),
      useMaterial3: true,
    );
    final categories = [
      for (int i = 1; i <= 40; i++)
        Category(
          'Category $i',
          color: Colors.blue,
          categoryType: CategoryType.expense,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: BottomBar(
            layout: floatingBarLayout(FloatingBarTuning.oneUiMatte),
            theme: floatingBarThemeData(
              theme: theme,
              tuning: FloatingBarTuning.oneUiMatte,
            ),
            scrollBehavior: const BottomBarScrollBehavior(
              hideOnScroll: false,
            ),
            showIcon: false,
            body: FloatingBarBodyInset(
              child: Scaffold(
                body: CategoriesGrid(
                  categories,
                  enableManualSorting: false,
                  onChangeOrder: (_) {},
                ),
              ),
            ),
            child: floatingBarItems(
              key: const ValueKey<String>('bar'),
              compact: false,
              tuning: FloatingBarTuning.oneUiMatte,
              colorScheme: theme.colorScheme,
              selectedIndex: 0,
              onSelected: (_) {},
              onLongPressed: (_) {},
              children: const [
                BottomBarItem(label: Text('Home'), icon: Icon(Icons.home)),
                BottomBarItem(
                  label: Text('Settings'),
                  icon: Icon(Icons.settings),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Scroll all the way down.
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).last,
    );
    final position = scrollable.position;
    // ignore: avoid_print
    print(
      'max=${position.maxScrollExtent} viewport=${position.viewportDimension} '
      'padding=${MediaQuery.of(tester.element(find.byType(CategoriesGrid))).padding.bottom}',
    );
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    // The last category must be fully above the bar.
    final last = tester.getRect(find.text('Category 40'));
    final bar = tester.getRect(find.byType(BottomBarItems));
    // ignore: avoid_print
    print('last=$last barTop=${bar.top}');
    expect(last.bottom, lessThanOrEqualTo(bar.top));
  });
}
