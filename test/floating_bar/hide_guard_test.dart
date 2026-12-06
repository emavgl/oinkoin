import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/components/floating-bar/floating-bar-items.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';

/// A bar hidden while a keyboard is up must stay hidden even though the bar
/// shows itself again on an upward scroll.
void main() {
  Widget harness(BottomBarController controller) => MaterialApp(
    home: Scaffold(
      body: BottomBar(
        controller: controller,
        layout: floatingBarLayout(FloatingBarTuning.oneUiMatte),
        theme: floatingBarThemeData(
          theme: ThemeData(useMaterial3: true),
          tuning: FloatingBarTuning.oneUiMatte,
        ),
        scrollBehavior: const BottomBarScrollBehavior(hideOnScroll: false),
        showIcon: false,
        body: const FloatingBarBodyInset(
          child: SizedBox.expand(child: Text('page')),
        ),
        child: floatingBarItems(
          key: const ValueKey<String>('bar'),
          compact: true,
          tuning: FloatingBarTuning.oneUiMatte,
          colorScheme: ThemeData(useMaterial3: true).colorScheme,
          selectedIndex: 0,
          onSelected: (_) {},
          onLongPressed: (_) {},
          children: const [
            BottomBarItem(label: Text('Home'), icon: Icon(Icons.home)),
          ],
        ),
      ),
    ),
  );

  testWidgets('the guard keeps the bar hidden', (tester) async {
    final controller = BottomBarController();
    addTearDown(controller.dispose);
    var typing = true;
    final guard = keepBottomBarHiddenWhile(controller, () => typing);

    await tester.pumpWidget(harness(controller));
    await tester.pumpAndSettle();

    controller.hide();
    await tester.pumpAndSettle();
    expect(controller.isVisible, isFalse);

    // Whatever makes the bar show itself again (a scroll, a layout pass), the
    // guard puts it straight back while the keyboard is up.
    controller.show();
    await tester.pumpAndSettle();
    expect(
      controller.isVisible,
      isFalse,
      reason: 'hidden again while typing',
    );

    // Once the keyboard closes the bar is free to be shown.
    typing = false;
    controller.show();
    await tester.pumpAndSettle();
    expect(controller.isVisible, isTrue);

    controller.visibility.removeListener(guard);
  });
}
