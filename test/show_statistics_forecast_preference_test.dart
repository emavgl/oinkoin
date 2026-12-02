import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-defaults-values.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/preferences-utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The settings switch reads the preference with `!`, so a missing default
/// would throw the first time the page is opened. It also gates the forecast
/// in the chart, which reads it through [getShowStatisticsForecast].
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('key and default are registered', () {
    expect(PreferencesKeys.showStatisticsForecast, 'showStatisticsForecast');
    expect(
      PreferencesDefaultValues.defaultValues[
          PreferencesKeys.showStatisticsForecast],
      true,
    );
  });

  test('the switch can read a value before the user touches it', () async {
    final prefs = await SharedPreferences.getInstance();
    final value = PreferencesUtils.getOrDefault<bool>(
        prefs, PreferencesKeys.showStatisticsForecast);
    expect(value, true);
  });

  test('stores false and true', () async {
    for (final stored in [false, true]) {
      SharedPreferences.setMockInitialValues({
        PreferencesKeys.showStatisticsForecast: stored,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(
        PreferencesUtils.getOrDefault<bool>(
            prefs, PreferencesKeys.showStatisticsForecast),
        stored,
      );
    }
  });

  test('the chart-facing getter follows the preference', () async {
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    expect(getShowStatisticsForecast(), isTrue);

    SharedPreferences.setMockInitialValues({
      PreferencesKeys.showStatisticsForecast: false,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    expect(getShowStatisticsForecast(), isFalse);
  });
}
