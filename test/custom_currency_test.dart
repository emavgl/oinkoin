import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/currency.dart';
import 'package:piggybank/settings/currencies-page.dart';

void main() {
  group('UserCurrency', () {
    test('should create a regular currency without custom fields', () {
      final currency = UserCurrency(
        isoCode: 'EUR',
        ratioToMain: 1.0,
      );

      expect(currency.isoCode, equals('EUR'));
      expect(currency.ratioToMain, equals(1.0));
      expect(currency.customSymbol, isNull);
      expect(currency.customName, isNull);
      expect(currency.isCustom, isFalse);
    });

    test('should create a custom currency with custom fields', () {
      final currency = UserCurrency(
        isoCode: 'MYC',
        ratioToMain: 2.5,
        customSymbol: 'M',
        customName: 'My Currency',
      );

      expect(currency.isoCode, equals('MYC'));
      expect(currency.ratioToMain, equals(2.5));
      expect(currency.customSymbol, equals('M'));
      expect(currency.customName, equals('My Currency'));
      expect(currency.isCustom, isTrue);
    });

    test('should serialize to JSON with custom fields', () {
      final currency = UserCurrency(
        isoCode: 'MYC',
        ratioToMain: 2.5,
        customSymbol: 'M',
        customName: 'My Currency',
      );

      final json = currency.toJson();

      expect(json['isoCode'], equals('MYC'));
      expect(json['ratioToMain'], equals(2.5));
      expect(json['customSymbol'], equals('M'));
      expect(json['customName'], equals('My Currency'));
    });

    test('should serialize to JSON without optional fields', () {
      final currency = UserCurrency(
        isoCode: 'EUR',
        ratioToMain: 1.0,
      );

      final json = currency.toJson();

      expect(json['isoCode'], equals('EUR'));
      expect(json['ratioToMain'], equals(1.0));
      expect(json.containsKey('customSymbol'), isFalse);
      expect(json.containsKey('customName'), isFalse);
    });

    test('should deserialize from JSON with custom fields', () {
      final json = {
        'isoCode': 'MYC',
        'ratioToMain': 2.5,
        'customSymbol': 'M',
        'customName': 'My Currency',
      };

      final currency = UserCurrency.fromJson(json);

      expect(currency.isoCode, equals('MYC'));
      expect(currency.ratioToMain, equals(2.5));
      expect(currency.customSymbol, equals('M'));
      expect(currency.customName, equals('My Currency'));
    });

    test('should deserialize from JSON without custom fields', () {
      final json = {
        'isoCode': 'EUR',
        'ratioToMain': 1.0,
      };

      final currency = UserCurrency.fromJson(json);

      expect(currency.isoCode, equals('EUR'));
      expect(currency.ratioToMain, equals(1.0));
      expect(currency.customSymbol, isNull);
      expect(currency.customName, isNull);
    });

    test('should create copy with updated values', () {
      final original = UserCurrency(
        isoCode: 'MYC',
        ratioToMain: 2.5,
        customSymbol: 'M',
        customName: 'My Currency',
      );

      final copy = original.copyWith(ratioToMain: 3.0);

      expect(copy.isoCode, equals('MYC'));
      expect(copy.ratioToMain, equals(3.0));
      expect(copy.customSymbol, equals('M'));
      expect(copy.customName, equals('My Currency'));
    });

    test('decimalDigits defaults to null (use global default)', () {
      final currency = UserCurrency(isoCode: 'EUR', ratioToMain: 1.0);
      expect(currency.decimalDigits, isNull);
    });

    test('should serialize decimalDigits to JSON when set', () {
      final currency =
          UserCurrency(isoCode: 'BTC', ratioToMain: 45000, decimalDigits: 8);

      final json = currency.toJson();

      expect(json['decimalDigits'], equals(8));
    });

    test('should omit decimalDigits from JSON when null', () {
      final currency = UserCurrency(isoCode: 'EUR', ratioToMain: 1.0);

      final json = currency.toJson();

      expect(json.containsKey('decimalDigits'), isFalse);
    });

    test('should deserialize decimalDigits from JSON', () {
      final json = {
        'isoCode': 'BTC',
        'ratioToMain': 45000.0,
        'decimalDigits': 8,
      };

      final currency = UserCurrency.fromJson(json);

      expect(currency.decimalDigits, equals(8));
    });

    test('should deserialize with null decimalDigits when absent', () {
      final json = {'isoCode': 'EUR', 'ratioToMain': 1.0};

      final currency = UserCurrency.fromJson(json);

      expect(currency.decimalDigits, isNull);
    });

    test('copyWith updates decimalDigits', () {
      final original =
          UserCurrency(isoCode: 'BTC', ratioToMain: 45000, decimalDigits: 8);

      final copy = original.copyWith(decimalDigits: 4);

      expect(copy.decimalDigits, equals(4));
      expect(copy.isoCode, equals('BTC'));
    });
  });

  group('CurrencyInfo', () {
    test('should return symbol from intl for standard currencies', () {
      final usd = CurrencyInfo.byCode('USD');
      expect(usd?.symbol, isNotEmpty);
    });

    test('should list Nano (XNO) among the cryptocurrencies', () {
      final xno = CurrencyInfo.byCode('XNO');
      expect(xno, isNotNull);
      expect(xno?.name, equals('Nano'));
      expect(CurrencyInfo.byCode('xno')?.isoCode, equals('XNO'));
    });

    test('should return isoCode as symbol when intl fails', () {
      final info = CurrencyInfo(isoCode: 'XYZ', name: 'Test Currency');
      expect(info.symbol, equals('XYZ'));
    });

    test('should add custom currency', () {
      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(
            isoCode: 'MYC', name: 'My Currency', customSymbol: 'M'),
      );

      final found = CurrencyInfo.byCode('MYC');
      expect(found, isNotNull);
      expect(found?.name, equals('My Currency'));
      expect(found?.symbol, equals('M'));
    });

    test('should update existing custom currency', () {
      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(
            isoCode: 'MYC', name: 'My Currency', customSymbol: 'M'),
      );

      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(
            isoCode: 'MYC', name: 'Updated Currency', customSymbol: 'X'),
      );

      final found = CurrencyInfo.byCode('MYC');
      expect(found?.name, equals('Updated Currency'));
      expect(found?.symbol, equals('X'));
    });

    test('should remove a custom currency', () {
      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(
            isoCode: 'REM1', name: 'Removable', customSymbol: 'R'),
      );
      expect(CurrencyInfo.byCode('REM1'), isNotNull);

      expect(CurrencyInfo.removeCustomCurrency('REM1'), isTrue);
      expect(CurrencyInfo.byCode('REM1'), isNull);
      expect(
        CurrencyInfo.customCurrencies.where((c) => c.isoCode == 'REM1'),
        isEmpty,
      );
    });

    test('should remove a custom currency regardless of code case', () {
      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(isoCode: 'REM2', name: 'Removable 2'),
      );

      expect(CurrencyInfo.removeCustomCurrency('rem2'), isTrue);
      expect(CurrencyInfo.byCode('REM2'), isNull);
    });

    test('should not remove unknown or built-in currencies', () {
      expect(CurrencyInfo.removeCustomCurrency('NOPE'), isFalse);
      expect(CurrencyInfo.removeCustomCurrency('USD'), isFalse);
      expect(CurrencyInfo.byCode('USD'), isNotNull);
    });

    test('should allow re-adding a removed custom currency', () {
      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(isoCode: 'REM3', name: 'Old', customSymbol: 'O'),
      );
      CurrencyInfo.removeCustomCurrency('REM3');

      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(isoCode: 'REM3', name: 'New', customSymbol: 'N'),
      );

      final found = CurrencyInfo.byCode('REM3');
      expect(found?.name, equals('New'));
      expect(found?.symbol, equals('N'));
    });

    test('should return null for non-existent currency', () {
      final found = CurrencyInfo.byCode('NONEXISTENT');
      expect(found, isNull);
    });

    test('should find both built-in and custom currencies', () {
      CurrencyInfo.addCustomCurrency(
        const CurrencyInfo(
            isoCode: 'MYC', name: 'My Currency', customSymbol: 'M'),
      );

      final found = CurrencyInfo.byCode('USD');
      expect(found, isNotNull);
      expect(found?.isoCode, equals('USD'));

      final customFound = CurrencyInfo.byCode('MYC');
      expect(customFound, isNotNull);
      expect(customFound?.isoCode, equals('MYC'));
    });

    test('should prefer built-in currency over custom with same code', () {
      final info =
          CurrencyInfo(isoCode: 'USD', name: 'Custom USD', customSymbol: 'U');
      CurrencyInfo.addCustomCurrency(info);

      final found = CurrencyInfo.byCode('USD');
      expect(found?.name, equals('US Dollar'));
    });
  });

  group('UserCurrencyConfig', () {
    test('should return list of iso codes', () {
      final config = UserCurrencyConfig(
        mainCurrency: 'EUR',
        currencies: [
          UserCurrency(isoCode: 'EUR', ratioToMain: 1.0),
          UserCurrency(isoCode: 'USD', ratioToMain: 1.1),
        ],
      );

      expect(config.isoCodes, containsAll(['EUR', 'USD']));
      expect(config.isoCodes.length, equals(2));
    });

    test('should get currency by code', () {
      final config = UserCurrencyConfig(
        mainCurrency: 'EUR',
        currencies: [
          UserCurrency(isoCode: 'USD', ratioToMain: 1.1),
        ],
      );

      final usd = config.getByCode('USD');
      expect(usd, isNotNull);
      expect(usd?.ratioToMain, equals(1.1));
    });

    test('should return null for non-existent code', () {
      final config = UserCurrencyConfig(
        mainCurrency: 'EUR',
        currencies: [
          UserCurrency(isoCode: 'USD', ratioToMain: 1.1),
        ],
      );

      final notFound = config.getByCode('GBP');
      expect(notFound, isNull);
    });
  });
}
