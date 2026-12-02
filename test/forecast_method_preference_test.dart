import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-defaults-values.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/constants/preferences-options.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('defaults to auto (no forced method)', () async {
    expect(
      PreferencesDefaultValues.defaultValues[PreferencesKeys.forecastMethod],
      'auto',
    );
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    expect(getForcedForecastMethod(), isNull);
  });

  test('maps the stored value to a method', () async {
    for (final method in ForecastMethod.values) {
      SharedPreferences.setMockInitialValues(
          {PreferencesKeys.forecastMethod: method.name});
      ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
      expect(getForcedForecastMethod(), method, reason: method.name);
    }
  });

  test('ignores a value it does not know', () async {
    SharedPreferences.setMockInitialValues(
        {PreferencesKeys.forecastMethod: 'lstm'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    expect(getForcedForecastMethod(), isNull);
  });

  test('every dropdown value is a real method or auto', () {
    for (final value in PreferencesOptions.forecastMethod.values) {
      if (value == 'auto') continue;
      expect(ForecastMethod.values.map((m) => m.name), contains(value));
    }
    // "Auto" first: it is the recommended default.
    expect(PreferencesOptions.forecastMethod.values.first, 'auto');
  });
}
