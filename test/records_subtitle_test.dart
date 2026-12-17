import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/records-per-day.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/components/records-per-day-card.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/constants/record-subtitle-options.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';

void main() {
  final food = Category(
    'Food',
    categoryType: CategoryType.expense,
    color: Colors.green,
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'UTC';
    await initializeDateFormatting('en_US');
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  Future<void> setPreferences(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.walletsEnabled: true,
      PreferencesKeys.showCurrencySymbol: true,
      PreferencesKeys.defaultCurrency: 'EUR',
      ...values,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    ServiceConfig.perCurrencyNumberFormatCache.clear();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> pumpCard(
    WidgetTester tester, {
    required Record record,
    double width = 420,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: SingleChildScrollView(
              child: RecordsPerDayCard(
                RecordsPerDay(DateTime(2026, 12, 15), records: [record]),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('record subtitle shows time, wallet, tags and note together', (
    tester,
  ) async {
    late int walletId;
    await tester.runAsync(() async {
      await TestDatabaseHelper.setupTestDatabase();
      walletId = await ServiceConfig.database.addWallet(Wallet('Main Card'));
    });
    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.showWalletInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: true,
      PreferencesKeys.homepageRecordNotesVisible: 2,
    });

    final record = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15, 12, 30),
      description: 'Lunch with the team',
      tags: {'food', 'work'},
      walletId: walletId,
      timeZoneName: 'UTC',
    );

    await pumpCard(tester, record: record, width: 420);

    expect(tester.takeException(), isNull);
    expect(find.text('12:30 PM'), findsOneWidget);
    expect(find.text('Main Card'), findsOneWidget);
    expect(find.text('food'), findsOneWidget);
    expect(find.text('work'), findsOneWidget);
    expect(find.text('Lunch with the team'), findsOneWidget);
    expect(find.byType(Chip), findsNWidgets(2));
    final noteText = tester.widget<Text>(find.text('Lunch with the team'));
    expect(noteText.maxLines, 2);
    expect(noteText.overflow, TextOverflow.ellipsis);

    bool comesBefore(Finder first, Finder second) {
      final a = tester.getTopLeft(first);
      final b = tester.getTopLeft(second);
      if ((a.dy - b.dy).abs() > 1) return a.dy < b.dy;
      return a.dx < b.dx;
    }

    expect(comesBefore(find.text('12:30 PM'), find.text('Main Card')), isTrue);
    expect(
      comesBefore(find.text('Main Card'), find.text('Lunch with the team')),
      isTrue,
    );
    expect(
      comesBefore(find.text('Lunch with the team'), find.text('food')),
      isTrue,
    );
    expect(comesBefore(find.text('food'), find.text('work')), isTrue);
  });

  testWidgets('subtitle metadata wraps onto multiple lines in a narrow row', (
    tester,
  ) async {
    late int walletId;
    await tester.runAsync(() async {
      await TestDatabaseHelper.setupTestDatabase();
      walletId = await ServiceConfig.database.addWallet(
        Wallet('Wallet with a fairly long name'),
      );
    });
    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.showWalletInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: true,
      PreferencesKeys.homepageRecordNotesVisible: 0,
    });

    final record = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15, 12, 30),
      tags: {'food', 'work', 'team'},
      walletId: walletId,
      timeZoneName: 'UTC',
    );

    await pumpCard(tester, record: record, width: 420);

    expect(tester.takeException(), isNull);
    expect(find.text('12:30 PM'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('team')).dy,
      greaterThan(tester.getTopLeft(find.text('12:30 PM')).dy),
      reason:
          'the subtitle must wrap onto multiple lines instead of overflowing',
    );
  });

  testWidgets('time is hidden when the preference is off or time is midnight', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await TestDatabaseHelper.setupTestDatabase();
    });
    await setPreferences({
      PreferencesKeys.showTimeInRecordList: false,
      PreferencesKeys.visualiseTagsInMainPage: false,
    });

    final record = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15, 12, 30),
      timeZoneName: 'UTC',
    );

    await pumpCard(tester, record: record);
    expect(find.text('12:30 PM'), findsNothing);

    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: false,
    });
    final midnightRecord = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15),
      timeZoneName: 'UTC',
    );
    await pumpCard(tester, record: midnightRecord);
    expect(find.text('12:00 AM'), findsNothing);
  });

  testWidgets('category can be shown without duplicating the title fallback', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await TestDatabaseHelper.setupTestDatabase();
    });
    await setPreferences({
      PreferencesKeys.showCategoryInRecordList: true,
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.showWalletInRecordList: false,
      PreferencesKeys.visualiseTagsInMainPage: false,
      PreferencesKeys.homepageRecordNotesVisible: 0,
      PreferencesKeys.recordSubtitleOrder: [
        'category',
        'time',
        'wallet',
        'tags',
        'note',
      ],
    });

    final record = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15, 12, 30),
      timeZoneName: 'UTC',
    );
    await pumpCard(tester, record: record);
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('12:30 PM'), findsOneWidget);

    // With no title the category is already the title; don't repeat it.
    final untitled = Record(
      -12.5,
      null,
      food,
      DateTime.utc(2026, 12, 15),
      timeZoneName: 'UTC',
    );
    await setPreferences({
      PreferencesKeys.showCategoryInRecordList: true,
      PreferencesKeys.showTimeInRecordList: false,
      PreferencesKeys.showWalletInRecordList: false,
      PreferencesKeys.visualiseTagsInMainPage: false,
      PreferencesKeys.homepageRecordNotesVisible: 0,
    });
    await pumpCard(tester, record: untitled);
    expect(find.text('Food'), findsOneWidget);
  });

  testWidgets('note can be inline or on its own line', (tester) async {
    await tester.runAsync(() async {
      await TestDatabaseHelper.setupTestDatabase();
    });
    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: false,
      PreferencesKeys.homepageRecordNotesVisible: 1,
      PreferencesKeys.recordSubtitleNewLineFields: [],
    });
    final record = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15, 12, 30),
      description: 'Hi',
      timeZoneName: 'UTC',
    );

    await pumpCard(tester, record: record);
    expect(
      tester.getTopLeft(find.text('12:30 PM')).dy,
      closeTo(tester.getTopLeft(find.text('Hi')).dy, 1.0),
      reason: 'with the option off, the note joins the subtitle fields',
    );

    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: false,
      PreferencesKeys.homepageRecordNotesVisible: 1,
      PreferencesKeys.recordSubtitleNewLineFields: ['note'],
    });
    await pumpCard(tester, record: record);
    expect(
      tester.getTopLeft(find.text('Hi')).dy,
      greaterThan(tester.getTopLeft(find.text('12:30 PM')).dy),
      reason: 'with the option on, the note is on a new line',
    );
  });

  testWidgets('any field can start on a new line, not only the note', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await TestDatabaseHelper.setupTestDatabase();
    });
    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.showCategoryInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: false,
      PreferencesKeys.homepageRecordNotesVisible: 0,
      PreferencesKeys.recordSubtitleOrder: [
        'time',
        'category',
        'wallet',
        'note',
        'tags',
      ],
      PreferencesKeys.recordSubtitleNewLineFields: [],
    });
    final record = Record(
      -12.5,
      'Lunch',
      food,
      DateTime.utc(2026, 12, 15, 12, 30),
      timeZoneName: 'UTC',
    );

    await pumpCard(tester, record: record, width: 600);
    expect(
      tester.getTopLeft(find.text('12:30 PM')).dy,
      closeTo(tester.getTopLeft(find.text('Food')).dy, 1.0),
      reason: 'inline by default',
    );

    await setPreferences({
      PreferencesKeys.showTimeInRecordList: true,
      PreferencesKeys.showCategoryInRecordList: true,
      PreferencesKeys.visualiseTagsInMainPage: false,
      PreferencesKeys.homepageRecordNotesVisible: 0,
      PreferencesKeys.recordSubtitleOrder: [
        'time',
        'category',
        'wallet',
        'note',
        'tags',
      ],
      PreferencesKeys.recordSubtitleNewLineFields: ['category'],
    });
    await pumpCard(tester, record: record, width: 600);
    expect(
      tester.getTopLeft(find.text('Food')).dy,
      greaterThan(tester.getTopLeft(find.text('12:30 PM')).dy),
      reason: 'a field marked new-line starts below the previous line',
    );
  });

  testWidgets(
    'subtitle settings restore legacy flags and save order + separator',
    (tester) async {
      await setPreferences({
        PreferencesKeys.visualiseTagsInMainPage: true,
        PreferencesKeys.showWalletInRecordList: false,
        PreferencesKeys.showTimeInRecordList: false,
        PreferencesKeys.homepageRecordNotesVisible: 0,
      });
      final prefs = ServiceConfig.sharedPreferences!;
      expect(RecordSubtitleSettings.visibleFields(prefs), [
        RecordSubtitleField.tags,
      ]);

      await RecordSubtitleSettings.save(
        prefs,
        order: const [
          RecordSubtitleField.note,
          RecordSubtitleField.time,
          RecordSubtitleField.category,
          RecordSubtitleField.wallet,
          RecordSubtitleField.tags,
        ],
        visible: const {
          RecordSubtitleField.time: true,
          RecordSubtitleField.category: false,
          RecordSubtitleField.wallet: false,
          RecordSubtitleField.tags: false,
          RecordSubtitleField.note: true,
        },
        separatorKey: 'space',
      );

      expect(RecordSubtitleSettings.order(prefs), const [
        RecordSubtitleField.note,
        RecordSubtitleField.time,
        RecordSubtitleField.category,
        RecordSubtitleField.wallet,
        RecordSubtitleField.tags,
      ]);
      expect(RecordSubtitleSettings.visibleFields(prefs), const [
        RecordSubtitleField.note,
        RecordSubtitleField.time,
      ]);
      expect(RecordSubtitleSettings.separator(prefs), ' ');
      expect(recordSubtitleSeparators['dot'], ' · ');
      expect(recordSubtitleSeparators.containsKey('none'), isFalse);
      expect(recordSubtitleSeparators.containsKey('apostrophe'), isFalse);
    },
  );
}
