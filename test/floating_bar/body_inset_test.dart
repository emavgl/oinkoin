import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/components/floating-bar/floating-bar-items.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';

void main() {
  testWidgets('body stops above the system nav bar', (tester) async {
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
              child: Builder(
                builder: (context) {
                  return const SizedBox.expand(child: Text('page'));
                },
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

    // The page box ends exactly one system inset above the screen bottom.
    final pageRect = tester.getRect(find.text('page'));
    final screenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(pageRect.bottom, moreOrLessEquals(screenHeight - 48, epsilon: 1.0));

    // The bar itself still sits above the system inset, whole.
    final barRect = tester.getRect(find.byType(BottomBarItems));
    expect(barRect.bottom, lessThanOrEqualTo(pageRect.bottom + 0.01));

    // Inside the page, that inset is gone: what is left is the bar's own
    // footprint, enough to keep scroll content clear of it.
    final padding = MediaQuery.of(
      tester.element(find.text('page')),
    ).padding.bottom;
    expect(padding, greaterThanOrEqualTo(barRect.height));
  });
}
