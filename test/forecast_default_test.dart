import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-defaults-values.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the statistics forecast is on out of the box', () async {
    expect(
      PreferencesDefaultValues.defaultValues[PreferencesKeys.showStatisticsForecast],
      isTrue,
    );
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    expect(getShowStatisticsForecast(), isTrue);
  });

  test('and it can be turned off', () async {
    SharedPreferences.setMockInitialValues(
        {PreferencesKeys.showStatisticsForecast: false});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    expect(getShowStatisticsForecast(), isFalse);
  });
}
