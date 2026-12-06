import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/floating-bottom-bar-page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the page edits the bar prefs and restores the defaults', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.bottomBarBlur: 22,
      PreferencesKeys.bottomBarRadius: 8,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      MaterialApp(home: FloatingBottomBarPage()),
    );
    await tester.pumpAndSettle();

    // The page keeps the real bar on screen while it is open.
    expect(floatingBarKeepVisible.value, isTrue);
    expect(ServiceConfig.bottomBarBlur, 22);
    expect(ServiceConfig.bottomBarRadius, 8);

    // Dragging the first slider (blur) writes the preference straight away.
    await tester.ensureVisible(find.byType(Slider).first);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).first, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(ServiceConfig.bottomBarBlur, lessThan(22));

    // Restore defaults puts everything back.
    await tester.tap(find.byIcon(Icons.restart_alt));
    await tester.pumpAndSettle();
    expect(ServiceConfig.bottomBarBlur, 15);
    expect(ServiceConfig.bottomBarFillOpacity, 40);
    expect(ServiceConfig.bottomBarRadius, 32);
    expect(ServiceConfig.bottomBarEdgeMargin, 18);
    expect(ServiceConfig.floatingBottomBar, isTrue);
    expect(ServiceConfig.bottomBarLabelsMode, 0);
  });
}
