import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/components/floating-bar/floating-bar-items.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';

void main() {
  testWidgets('tapping a bar item asks for haptic feedback', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color.fromARGB(255, 255, 214, 91),
      ),
      useMaterial3: true,
    );
    var index = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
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
              body: const BottomBarBodyPadding(
                child: Center(child: Text('body')),
              ),
              child: floatingBarItems(
                key: const ValueKey<String>('bar-items'),
                compact: false,
                tuning: FloatingBarTuning.oneUiMatte,
                colorScheme: theme.colorScheme,
                selectedIndex: index,
                onSelected: (i) => setState(() => index = i),
                onLongPressed: (_) {},
                children: const [
                  BottomBarItem(
                    label: Text('Home'),
                    icon: Icon(Icons.home_outlined),
                  ),
                  BottomBarItem(
                    label: Text('Settings'),
                    icon: Icon(Icons.settings_outlined),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    final haptic = calls.where((c) => c.method == 'HapticFeedback.vibrate');
    expect(index, 1);
    expect(haptic, hasLength(1));
    // A virtual key tick, which Android ROMs such as One UI honour, rather
    // than the clock tick that `selectionClick` maps to.
    expect(haptic.first.arguments, 'HapticFeedbackType.lightImpact');
  });
}
