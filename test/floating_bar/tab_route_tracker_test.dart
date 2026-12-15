import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/components/tab-route-tracker.dart';

void main() {
  testWidgets('tracks pages and modal sheets across their transitions', (
    tester,
  ) async {
    final tracker = TabRouteTracker(() {});
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: <NavigatorObserver>[tracker],
        home: const Scaffold(body: Text('root')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tracker.hasSubPage, isFalse);
    expect(tracker.hasModalSheet, isFalse);

    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          body: Builder(
            builder: (innerContext) => ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: innerContext,
                builder: (_) => const Text('sheet'),
              ),
              child: const Text('open sheet'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tracker.hasSubPage, isTrue);
    expect(tracker.hasModalSheet, isFalse);

    await tester.tap(find.text('open sheet'));
    await tester.pumpAndSettle();
    expect(tracker.hasSubPage, isTrue);
    expect(tracker.hasModalSheet, isTrue);

    navigatorKey.currentState!.pop();
    await tester.pump();
    expect(
      tracker.hasModalSheet,
      isTrue,
      reason: 'still closing: the bar has to wait for the exit animation',
    );
    await tester.pumpAndSettle();
    expect(tracker.hasModalSheet, isFalse);
    expect(tracker.hasSubPage, isTrue);

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(tracker.hasSubPage, isFalse);
  });
}
