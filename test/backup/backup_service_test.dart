import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/currency.dart';
import 'package:piggybank/models/profile.dart';
import 'package:piggybank/models/record-tag-association.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/recurrent-period.dart';
import 'package:piggybank/models/recurrent-record-pattern.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/backup-service.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/settings/backup-retention-period.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart' as testlib;

import './backup_service_test.mocks.dart';

@GenerateMocks([DatabaseInterface])
void main() {
  late MockDatabaseInterface mockDatabase;
  late Directory testDir;

  late List<Category?> categories;
  late List<Record?> records;
  late List<RecurrentRecordPattern> recurrentPatterns;
  late List<RecordTagAssociation> recordTagAssociations;
  late List<Budget> budgets;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    mockDatabase = MockDatabaseInterface();

    // Mock data
    categories = [
      Category("Rent", iconCodePoint: 1, categoryType: CategoryType.expense),
      Category("Food", iconCodePoint: 2, categoryType: CategoryType.expense),
      Category("Salary", iconCodePoint: 3, categoryType: CategoryType.income),
    ];
    records = [
      Record(
        -300,
        "April Rent",
        categories[0],
        DateTime.parse("2020-04-02 10:30:00"),
        id: '1',
        tags: ["rent", "house"].toSet(),
      ),
      Record(
        -300,
        "May Rent",
        categories[0],
        DateTime.parse("2020-05-01 10:30:00"),
        id: '2',
        tags: ["rent", "monthly"].toSet(),
      ),
      Record(
        -30,
        "Pizza",
        categories[1],
        DateTime.parse("2020-05-01 09:30:00"),
        id: '3',
        tags: ["food", "dinner"].toSet(),
      ),
      Record(
        1700,
        "Salary",
        categories[2],
        DateTime.parse("2020-05-02 09:30:00"),
        id: '4',
        tags: ["income", "job"].toSet(),
      ),
      Record(
        -30,
        "Restaurant",
        categories[1],
        DateTime.parse("2020-05-02 10:30:00"),
        id: '5',
        tags: ["food", "lunch"].toSet(),
      ),
      Record(
        -60.5,
        "Groceries",
        categories[1],
        DateTime.parse("2020-05-03 10:30:00"),
        id: '6',
        tags: ["food", "supermarket"].toSet(),
      ),
    ];
    recurrentPatterns = [
      RecurrentRecordPattern(
        1,
        "Rent",
        categories[0],
        DateTime.parse("2020-05-03 10:30:00"),
        RecurrentPeriod.EveryMonth,
        tags: ["rent", "monthly"].toSet(),
      ),
    ];

    recordTagAssociations = [
      RecordTagAssociation(recordId: '1', tagName: "rent"),
      RecordTagAssociation(recordId: '1', tagName: "house"),
      RecordTagAssociation(recordId: '2', tagName: "rent"),
      RecordTagAssociation(recordId: '2', tagName: "monthly"),
      RecordTagAssociation(recordId: '3', tagName: "food"),
      RecordTagAssociation(recordId: '3', tagName: "dinner"),
      RecordTagAssociation(recordId: '4', tagName: "income"),
      RecordTagAssociation(recordId: '4', tagName: "job"),
      RecordTagAssociation(recordId: '5', tagName: "food"),
      RecordTagAssociation(recordId: '5', tagName: "lunch"),
      RecordTagAssociation(recordId: '6', tagName: "food"),
      RecordTagAssociation(recordId: '6', tagName: "supermarket"),
    ];
    budgets = [
      Budget(
        id: 21,
        name: 'Monthly food',
        targetAmount: 450,
        budgetType: BudgetType.expense,
        startDate: DateTime(2020, 4, 1),
        recurrentPeriod: RecurrentPeriod.EveryMonth,
        categoryNames: ['Food'],
        tags: ['planned', 'home'],
        legacyExcludedTags: ['surprise'],
        walletIds: [10],
        categoryTagOrLogic: false,
        tagLogic: TagLogic.or,
        legacyExcludedTagLogic: TagLogic.notAll,
        isArchived: true,
        profileId: 7,
      ),
    ];

    when(mockDatabase.getAllRecords()).thenAnswer((_) async => records);
    when(mockDatabase.getAllCategories()).thenAnswer((_) async => categories);
    when(mockDatabase.getRecurrentRecordPatterns())
        .thenAnswer((_) async => recurrentPatterns);
    when(mockDatabase.getAllRecordTagAssociations())
        .thenAnswer((_) async => recordTagAssociations);
    when(mockDatabase.getBudgets()).thenAnswer((_) async => budgets);
    when(mockDatabase.getAllWallets()).thenAnswer((_) async => []);
    when(mockDatabase.addWallet(any)).thenAnswer((_) async => 1);
    when(mockDatabase.getDefaultWallet()).thenAnswer((_) async => null);
    when(mockDatabase.getAllProfiles()).thenAnswer((_) async => []);
    when(mockDatabase.getDefaultProfile()).thenAnswer((_) async => null);
    when(mockDatabase.addProfile(any)).thenAnswer((_) async => 1);

    when(mockDatabase.addCategory(any)).thenAnswer((_) async => 0);
    when(mockDatabase.addRecord(any)).thenAnswer((_) async => 'generated-id');
    when(mockDatabase.addRecordsInBatch(any, preserveIds: anyNamed('preserveIds'))).thenAnswer((_) async => null);
    when(mockDatabase.addRecurrentRecordPattern(any))
        .thenAnswer((_) async => null);
    when(mockDatabase.addBudget(argThat(isA<Budget>())))
        .thenAnswer((_) async => 0);
    when(mockDatabase.getRecurrentRecordPattern(any))
        .thenAnswer((_) async => null);
    when(mockDatabase.getMatchingRecord(any)).thenAnswer((_) async => null);

    // Swap database
    BackupService.database = mockDatabase;

    testDir = Directory("test/temp");
    const MethodChannel channel = MethodChannel(
      'dev.fluttercommunity.plus/package_info',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
          if (methodCall.method == 'getAll') {
            return <String, dynamic>{
              'appName': 'ABC',
              'packageName': 'A.B.C',
              'version': '1.0.0',
              'buildNumber': '67',
            };
          }
          return null;
        });
    const MethodChannel channel2 = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel2, (MethodCall methodCall) async {
          // The real platform side answers with a path string; returning the
          // Directory object itself cannot be encoded by StandardMethodCodec.
          return testDir.path;
        });

    // Mock SharedPreferences
    final Map<String, Object> prefStore = {};
    const MethodChannel prefsChannel = MethodChannel(
      'plugins.flutter.io/shared_preferences',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(prefsChannel, (MethodCall methodCall) async {
          if (methodCall.method == 'getAll') {
            return <String, dynamic>{};
          }
          if (methodCall.method == 'setString') {
            final args = methodCall.arguments as Map;
            prefStore[args['key'] as String] = args['value'] as String;
            return true;
          }
          if (methodCall.method == 'remove') {
            final args = methodCall.arguments as Map;
            prefStore.remove(args['key'] as String);
            return true;
          }
          if (methodCall.method == 'getString') {
            final args = methodCall.arguments as Map;
            return prefStore[args['key'] as String];
          }
          if (methodCall.method == 'clear') {
            prefStore.clear();
            return true;
          }
          return null;
        });
  });

  tearDownAll(() async {
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  testlib.setUp(() async {
    clearInteractions(mockDatabase);
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
    await testDir.create(recursive: true);
  });

  test('encryptData encrypts the data correctly', () {
    const data = 'This is a test string';
    const password = 'testpassword';

    final encryptedData = BackupService.encryptData(data, password);

    // Ensure the encrypted data is not the same as the original data
    expect(encryptedData, isNot(data));
    // Ensure the encrypted data is a valid Base64 string
    expect(() => base64.decode(encryptedData), returnsNormally);
  });

  test('decryptData decrypts the data correctly', () {
    const data = 'This is a test string';
    const password = 'testpassword';

    final encryptedData = BackupService.encryptData(data, password);
    final decryptedData = BackupService.decryptData(encryptedData, password);

    // Ensure the decrypted data matches the original data
    expect(decryptedData, data);
  });

  test('decryptData fails with incorrect password', () {
    const data = 'This is a test string';
    const password = 'testpassword';
    const wrongPassword = 'wrongpassword';

    final encryptedData = BackupService.encryptData(data, password);

    // Ensure decryption fails with the wrong password
    expect(
      () => BackupService.decryptData(encryptedData, wrongPassword),
      throwsA(isA<ArgumentError>()),
    );
  });

  testlib.test(
    'createJsonBackupFile creates a backup file with tags',
    () async {
      final backupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
      );

      expect(await backupFile.exists(), isTrue);
      final backupContent = await backupFile.readAsString();
      final backupMap = jsonDecode(backupContent);

      expect(backupMap['categories'].length, categories.length);
      expect(backupMap['records'].length, records.length);
      expect(
        backupMap['recurrent_record_patterns'].length,
        recurrentPatterns.length,
      );
      expect(
        backupMap['record_tag_associations'].length,
        recordTagAssociations.length,
      );

      // Verify tags are NOT in records (as they are now separate)
      expect(backupMap['records'][0], isNot(contains('tags')));
      expect(backupMap['records'][1], isNot(contains('tags')));

      // recurrent_patterns still have tags
      expect(backupMap['recurrent_record_patterns'][0], contains('tags'));

      // Verify record tag associations
      expect(backupMap['record_tag_associations'][0]['record_id'], '1');
      expect(backupMap['record_tag_associations'][0]['tag_name'], "rent");
      expect(backupMap['record_tag_associations'][1]['record_id'], '1');
      expect(backupMap['record_tag_associations'][1]['tag_name'], "house");
    },
  );

  testlib.test('uncategorized transfers survive plaintext and encrypted backup round-trips', () async {
    final originalRecords = records;
    final transfer = Record(
      -125,
      'Wallet transfer',
      null,
      DateTime.parse('2020-05-04 10:30:00'),
      id: '7',
      walletId: 10,
      transferWalletId: 11,
      transferValue: 125,
    );
    final originWallet = Wallet('Origin wallet', id: 10);
    final destinationWallet = Wallet('Destination wallet', id: 11);
    final restoredRecords = <Record?>[];
    var nextWalletId = 100;

    records = [...originalRecords, transfer];
    when(mockDatabase.getAllWallets())
        .thenAnswer((_) async => [originWallet, destinationWallet]);
    when(mockDatabase.addWallet(any)).thenAnswer((_) async => nextWalletId++);
    when(mockDatabase.getWalletById(any)).thenAnswer((_) async => null);
    when(mockDatabase.addRecordsInBatch(any, preserveIds: anyNamed('preserveIds')))
        .thenAnswer((Invocation invocation) async {
          final List<Record?> imported = invocation.positionalArguments[0];
          restoredRecords.addAll(imported);
        });

    try {
      final backupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
      );
      final backupMap =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      final transferMap = (backupMap['records'] as List).firstWhere(
        (entry) => entry['id'] == transfer.id,
      ) as Map;

      expect(transferMap['category_name'], isNull);
      expect(transferMap['category_type'], isNull);
      expect(transferMap['wallet_id'], 10);
      expect(transferMap['transfer_wallet_id'], 11);

      final result = await BackupService.importDataFromBackupFile(backupFile);

      expect(result, isTrue);
      final restoredTransfer = restoredRecords.singleWhere(
        (record) => record?.id == transfer.id,
      )!;
      expect(restoredTransfer.category, isNull);
      expect(restoredTransfer.isTransfer, isTrue);
      expect(restoredTransfer.value, -125);
      expect(restoredTransfer.transferValue, 125);
      expect(restoredTransfer.walletId, 100);
      expect(restoredTransfer.transferWalletId, 101);

      final encryptedBackupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
        backupFileName: 'encrypted_transfer.obackup.json',
        encryptionPassword: 'testpassword',
      );
      final encryptedContent = await encryptedBackupFile.readAsString();
      expect(() => jsonDecode(encryptedContent), throwsFormatException);

      restoredRecords.clear();
      final encryptedResult = await BackupService.importDataFromBackupFile(
        encryptedBackupFile,
        encryptionPassword: 'testpassword',
      );
      expect(encryptedResult, isTrue);
      final restoredEncryptedTransfer = restoredRecords.singleWhere(
        (record) => record?.id == transfer.id,
      )!;
      expect(restoredEncryptedTransfer.category, isNull);
      expect(restoredEncryptedTransfer.isTransfer, isTrue);
      expect(restoredEncryptedTransfer.transferValue, 125);
    } finally {
      records = originalRecords;
      when(mockDatabase.getAllWallets()).thenAnswer((_) async => []);
      when(mockDatabase.addWallet(any)).thenAnswer((_) async => 1);
      when(mockDatabase.getWalletById(any)).thenAnswer((_) async => null);
      when(mockDatabase.addRecordsInBatch(any, preserveIds: anyNamed('preserveIds'))).thenAnswer((_) async {});
      clearInteractions(mockDatabase);
    }
  });

  testlib.test('budget backup round-trip preserves filters, archive state, and remaps wallet and profile IDs', () async {
    final sourceProfile = Profile('Source profile', id: 7);
    final sourceWallet = Wallet('Food wallet', id: 10, profileId: 7);
    final importedBudgets = <Budget>[];

    when(mockDatabase.getAllProfiles())
        .thenAnswer((_) async => [sourceProfile]);
    when(mockDatabase.getAllWallets()).thenAnswer((_) async => [sourceWallet]);
    when(mockDatabase.getDefaultProfile()).thenAnswer((_) async => null);
    when(mockDatabase.getDefaultWallet()).thenAnswer((_) async => null);
    when(mockDatabase.addProfile(any)).thenAnswer((_) async => 200);
    when(mockDatabase.addWallet(any)).thenAnswer((_) async => 300);
    when(mockDatabase.getWalletById(any)).thenAnswer((_) async => null);
    when(mockDatabase.addBudget(argThat(isA<Budget>())))
        .thenAnswer((Invocation invocation) async {
          importedBudgets.add(invocation.positionalArguments[0] as Budget);
          return 0;
        });

    try {
      final backupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
      );
      final backupMap =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      final backupBudget = (backupMap['budgets'] as List).single as Map;

      expect(backupMap['budgets'], hasLength(1));
      expect(jsonDecode(backupBudget['wallet_ids'] as String), [10]);
      expect(backupBudget['is_archived'], 1);
      expect(jsonDecode(backupBudget['category_names'] as String), ['Food']);
      expect(jsonDecode(backupBudget['tags'] as String), ['planned', 'home']);
      expect(backupBudget['tag_or_logic'], TagLogic.or.index);
      expect(
        jsonDecode(backupBudget['excluded_tags'] as String),
        ['surprise'],
      );
      expect(backupBudget['excluded_tag_logic'], TagLogic.notAll.index);
      expect(
        backupBudget['recurrent_period'],
        RecurrentPeriod.EveryMonth.index,
      );

      // The unqualified call is used while creating the backup; the
      // profile-qualified call is used while restoring wallets.
      when(mockDatabase.getAllWallets(profileId: anyNamed('profileId')))
          .thenAnswer((_) async => []);

      final result = await BackupService.importDataFromBackupFile(backupFile);

      expect(result, isTrue);
      expect(importedBudgets, hasLength(1));
      final imported = importedBudgets.single;
      expect(imported.id, isNull);
      expect(imported.name, 'Monthly food');
      expect(imported.targetAmount, 450);
      expect(imported.budgetType, BudgetType.expense);
      expect(imported.startDate, DateTime(2020, 4, 1));
      expect(imported.recurrentPeriod, RecurrentPeriod.EveryMonth);
      expect(imported.categoryNames, ['Food']);
      expect(imported.tags, ['planned', 'home']);
      expect(imported.tagLogic, TagLogic.or);
      expect(imported.legacyExcludedTags, ['surprise']);
      expect(imported.legacyExcludedTagLogic, TagLogic.notAll);
      expect(imported.walletIds, [300]);
      expect(imported.categoryTagOrLogic, isFalse);
      expect(imported.isArchived, isTrue);
      expect(imported.profileId, 200);

      importedBudgets.clear();
      when(mockDatabase.getAllWallets())
          .thenAnswer((_) async => [sourceWallet]);
      final encryptedBackupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
        backupFileName: 'encrypted_budget.obackup.json',
        encryptionPassword: 'testpassword',
      );
      final encryptedResult = await BackupService.importDataFromBackupFile(
        encryptedBackupFile,
        encryptionPassword: 'testpassword',
      );

      expect(encryptedResult, isTrue);
      expect(importedBudgets, hasLength(1));
      expect(importedBudgets.single.walletIds, [300]);
      expect(importedBudgets.single.isArchived, isTrue);
      expect(importedBudgets.single.profileId, 200);
    } finally {
      budgets = [];
      when(mockDatabase.getAllProfiles()).thenAnswer((_) async => []);
      when(mockDatabase.getAllWallets()).thenAnswer((_) async => []);
      when(mockDatabase.getAllWallets(profileId: anyNamed('profileId')))
          .thenAnswer((_) async => []);
      when(mockDatabase.addProfile(any)).thenAnswer((_) async => 1);
      when(mockDatabase.addWallet(any)).thenAnswer((_) async => 1);
      when(mockDatabase.getWalletById(any)).thenAnswer((_) async => null);
      when(mockDatabase.addBudget(argThat(isA<Budget>())))
          .thenAnswer((_) async => 0);
      clearInteractions(mockDatabase);
    }
  });

  testlib.test('createJsonBackupFile encrypts the backup file', () async {
    const encryptionPassword = 'testpassword';
    final backupFile = await BackupService.createJsonBackupFile(
      directoryPath: testDir.path,
      encryptionPassword: encryptionPassword,
    );

    expect(await backupFile.exists(), isTrue);
    final backupContent = await backupFile.readAsString();

    // Ensure the content is encrypted (not a valid JSON)
    expect(() => jsonDecode(backupContent), throwsFormatException);
  });

  testlib.test(
    'importDataFromBackupFile imports data from a backup file including tags',
    () async {
      // Mock addRecord and addRecurrentRecordPattern to capture arguments
      final capturedRecords = <Record?>[];
      final capturedRecurrentPatterns = <RecurrentRecordPattern>[];

      when(mockDatabase.addRecordsInBatch(any, preserveIds: anyNamed('preserveIds')))
          .thenAnswer((Invocation invocation) async {
            final List<Record?> records = invocation.positionalArguments[0];
            capturedRecords.addAll(records);
          });

      when(mockDatabase.addRecurrentRecordPattern(any))
          .thenAnswer((Invocation invocation) async {
            final RecurrentRecordPattern pattern =
                invocation.positionalArguments[0];
            capturedRecurrentPatterns.add(pattern);
            return null;
          });

      final backupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
      );

      final result = await BackupService.importDataFromBackupFile(backupFile);

      expect(result, isTrue);
      verify(mockDatabase.addCategory(any)).called(categories.length);
      verify(mockDatabase.addRecordsInBatch(
              argThat(isA<List<Record?>>()),
              preserveIds: anyNamed('preserveIds')))
          .called(1);
      verify(mockDatabase.addRecurrentRecordPattern(any))
          .called(recurrentPatterns.length);

      // Verify tags ARE populated on records from the backup's tag associations
      // (the fix populates record.tags before calling addRecordsInBatch)
      expect(capturedRecords[0]!.tags, isNotEmpty);
      expect(capturedRecords[0]!.tags, containsAll(['rent', 'house']));
      expect(capturedRecords[1]!.tags, containsAll(['rent', 'monthly']));

      // recurrent_pattern still have tags
      expect(capturedRecurrentPatterns[0].tags, isNotEmpty);
    },
  );

  testlib.test('importDataFromBackupFile decrypts and imports data from an encrypted backup file including tags', () async {
    const encryptionPassword = 'testpassword';
    final capturedRecords = <Record?>[];
    final capturedRecurrentPatterns = <RecurrentRecordPattern>[];

    when(mockDatabase.addRecordsInBatch(any, preserveIds: anyNamed('preserveIds')))
        .thenAnswer((Invocation invocation) async {
          final List<Record?> records = invocation.positionalArguments[0];
          capturedRecords.addAll(records);
        });

    when(mockDatabase.addRecurrentRecordPattern(any)).thenAnswer((
      Invocation invocation,
    ) async {
      final RecurrentRecordPattern pattern = invocation.positionalArguments[0];
      capturedRecurrentPatterns.add(pattern);
      return null;
    });

    final backupFile = await BackupService.createJsonBackupFile(
      directoryPath: testDir.path,
      encryptionPassword: encryptionPassword,
    );

    final result = await BackupService.importDataFromBackupFile(
      backupFile,
      encryptionPassword: encryptionPassword,
    );

    expect(result, isTrue);
    verify(mockDatabase.addCategory(any)).called(categories.length);
    verify(mockDatabase.addRecurrentRecordPattern(any))
        .called(recurrentPatterns.length);

    // Verify tags ARE populated on records
    expect(capturedRecords[0]!.tags, isNotEmpty);
    expect(capturedRecords[0]!.tags, containsAll(['rent', 'house']));

    // Recurrent patterns still have tags
    expect(capturedRecurrentPatterns[0].tags, isNotEmpty);
  });

  testlib.test(
    'importDataFromBackupFile fails with incorrect decryption password',
    () async {
      const encryptionPassword = 'testpassword';
      final backupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
        encryptionPassword: encryptionPassword,
      );

      final result = await BackupService.importDataFromBackupFile(
        backupFile,
        encryptionPassword: 'wrongpassword',
      );

      expect(result, isFalse);
    },
  );

  testlib.test('removeOldBackups removes files older than one week', () async {
    // Create test files
    final now = DateTime.now();
    final oldFile = File('${testDir.path}/old_obackup.json');
    final newFile = File('${testDir.path}/new_obackup.json');

    await oldFile.writeAsString('Old backup');
    await newFile.writeAsString('New backup');

    // Set the creation date of the old file to more than one week ago
    final oldFileCreationDate = now.subtract(Duration(days: 8));
    await oldFile.setLastModified(oldFileCreationDate);

    // Ensure files exist
    expect(await oldFile.exists(), isTrue);
    expect(await newFile.exists(), isTrue);

    // Call the method
    await BackupService.removeOldBackups(BackupRetentionPeriod.WEEK, testDir);

    // Check results
    expect(await oldFile.exists(), isFalse);
    expect(await newFile.exists(), isTrue);
  });

  testlib.test('removeOldBackups removes files older than one month', () async {
    // Create test files
    final now = DateTime.now();
    final oldFile = File('${testDir.path}/old_obackup.json');
    final newFile = File('${testDir.path}/new_obackup.json');

    await oldFile.writeAsString('Old backup');
    await newFile.writeAsString('New backup');

    // Set the creation date of the old file to more than one month ago
    final oldFileCreationDate = now.subtract(Duration(days: 31));
    await oldFile.setLastModified(oldFileCreationDate);

    // Ensure files exist
    expect(await oldFile.exists(), isTrue);
    expect(await newFile.exists(), isTrue);

    // Call the method
    await BackupService.removeOldBackups(BackupRetentionPeriod.MONTH, testDir);

    // Check results
    expect(await oldFile.exists(), isFalse);
    expect(await newFile.exists(), isTrue);
  });

  testlib.test(
    'getBackupDirectory falls back to the default directory when no custom folder is set',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(PreferencesKeys.backupFolderPath);

      expect(await BackupService.getBackupDirectory(),
          await BackupService.getDefaultBackupDirectory());
    },
  );

  testlib.test(
    'getBackupDirectory returns the custom folder when set',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          PreferencesKeys.backupFolderPath, '${testDir.path}/custom');

      expect(await BackupService.getBackupDirectory(),
          '${testDir.path}/custom');

      await prefs.remove(PreferencesKeys.backupFolderPath);
    },
  );

  testlib.test(
    'getDateLatestBackup looks for backups in the custom folder',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final customDir = Directory('${testDir.path}/custom');
      await customDir.create(recursive: true);
      await File('${customDir.path}/oinkoin_obackup.json').writeAsString('{}');
      await prefs.setString(
          PreferencesKeys.backupFolderPath, customDir.path);

      final latestBackup = await BackupService.getDateLatestBackup();

      expect(latestBackup, isNotNull);

      await prefs.remove(PreferencesKeys.backupFolderPath);
    },
  );

  testlib.test(
    'importDataFromBackupFile handles missing record_tag_associations',
    () async {
      // Create a backup file without record_tag_associations
      final backupMap = {
        'categories': categories.map((c) => c!.toMap()).toList(),
        'records': records.map((r) => r!.toMap()).toList(),
        'recurrent_record_patterns': recurrentPatterns
            .map((rp) => rp.toMap())
            .toList(),
        // Intentionally omitting record_tag_associations
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'package_name': 'com.example.test',
        'version': '1.0.0',
        'database_version': '1',
      };

      final backupFile = File('${testDir.path}/backup_no_tags.json');
      await backupFile.writeAsString(jsonEncode(backupMap));

      final result = await BackupService.importDataFromBackupFile(backupFile);

      expect(result, isTrue);
    },
  );

  testlib.test(
    'importDataFromBackupFile handles empty record_tag_associations array',
    () async {
      // Create a backup file with empty record_tag_associations array
      final backupMap = {
        'categories': categories.map((c) => c!.toMap()).toList(),
        'records': records.map((r) => r!.toMap()).toList(),
        'recurrent_record_patterns': recurrentPatterns
            .map((rp) => rp.toMap())
            .toList(),
        'record_tag_associations': [], // Empty array
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'package_name': 'com.example.test',
        'version': '1.0.0',
        'database_version': '1',
      };

      final backupFile = File('${testDir.path}/backup_empty_tags.json');
      await backupFile.writeAsString(jsonEncode(backupMap));

      final result = await BackupService.importDataFromBackupFile(backupFile);

      expect(result, isTrue);
    },
  );

  testlib.test('createJsonBackupFile includes user_currencies when set', () async {
    final prefs = await SharedPreferences.getInstance();
    const userCurrenciesJson =
        '{"mainCurrency":"EUR","currencies":[{"isoCode":"EUR","ratioToMain":1.0},{"isoCode":"USD","ratioToMain":0.92}]}';
    await prefs.setString(PreferencesKeys.userCurrencies, userCurrenciesJson);

    final backupFile = await BackupService.createJsonBackupFile(
      directoryPath: testDir.path,
    );

    expect(await backupFile.exists(), isTrue);
    final backupContent = await backupFile.readAsString();
    final backupMap = jsonDecode(backupContent);

    expect(backupMap, contains('user_currencies'));
    expect(backupMap['user_currencies'], userCurrenciesJson);

    await prefs.remove(PreferencesKeys.userCurrencies);
  });

  testlib.test(
    'createJsonBackupFile omits user_currencies when not set',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(PreferencesKeys.userCurrencies);

      final backupFile = await BackupService.createJsonBackupFile(
        directoryPath: testDir.path,
      );

      expect(await backupFile.exists(), isTrue);
      final backupContent = await backupFile.readAsString();
      final backupMap = jsonDecode(backupContent);

      expect(backupMap.containsKey('user_currencies'), isFalse);
    },
  );

  testlib.test('importDataFromBackupFile restores user_currencies to SharedPreferences', () async {
    const userCurrenciesJson =
        '{"mainCurrency":"USD","currencies":[{"isoCode":"USD","ratioToMain":1.0},{"isoCode":"EUR","ratioToMain":1.08}]}';

    final backupMap = {
      'categories': categories.map((c) => c!.toMap()).toList(),
      'records': records.map((r) => r!.toMap()).toList(),
      'recurrent_record_patterns': recurrentPatterns
          .map((rp) => rp.toMap())
          .toList(),
      'record_tag_associations': recordTagAssociations
          .map((a) => a.toMap())
          .toList(),
      'wallets': [],
      'user_currencies': userCurrenciesJson,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'package_name': 'com.example.test',
      'version': '1.0.0',
      'database_version': '1',
    };

    final backupFile = File('${testDir.path}/backup_with_currencies.json');
    await backupFile.writeAsString(jsonEncode(backupMap));

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(PreferencesKeys.userCurrencies);

    final result = await BackupService.importDataFromBackupFile(backupFile);

    expect(result, isTrue);
    expect(prefs.getString(PreferencesKeys.userCurrencies), userCurrenciesJson);

    await prefs.remove(PreferencesKeys.userCurrencies);
  });

  testlib.test(
    'importDataFromBackupFile handles missing user_currencies gracefully',
    () async {
      final backupMap = {
        'categories': categories.map((c) => c!.toMap()).toList(),
        'records': records.map((r) => r!.toMap()).toList(),
        'recurrent_record_patterns': recurrentPatterns
            .map((rp) => rp.toMap())
            .toList(),
        'record_tag_associations': recordTagAssociations
            .map((a) => a.toMap())
            .toList(),
        'wallets': [],
        // No user_currencies key — simulating an old backup
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'package_name': 'com.example.test',
        'version': '1.0.0',
        'database_version': '1',
      };

      final backupFile = File('${testDir.path}/backup_no_currencies.json');
      await backupFile.writeAsString(jsonEncode(backupMap));

      final result = await BackupService.importDataFromBackupFile(backupFile);

      expect(result, isTrue);
    },
  );

  testlib.test('user_currencies round-trip: backup and restore preserves data', () async {
    const userCurrenciesJson =
        '{"mainCurrency":"GBP","currencies":[{"isoCode":"GBP","ratioToMain":1.0},{"isoCode":"JPY","ratioToMain":190.5}]}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PreferencesKeys.userCurrencies, userCurrenciesJson);

    // Create backup
    final backupFile = await BackupService.createJsonBackupFile(
      directoryPath: testDir.path,
    );

    // Clear prefs to simulate fresh install
    await prefs.remove(PreferencesKeys.userCurrencies);
    expect(prefs.getString(PreferencesKeys.userCurrencies), isNull);

    // Restore
    final result = await BackupService.importDataFromBackupFile(backupFile);
    expect(result, isTrue);
    expect(prefs.getString(PreferencesKeys.userCurrencies), userCurrenciesJson);

    await prefs.remove(PreferencesKeys.userCurrencies);
  });

  testlib.test('importDataFromBackupFile loads custom currencies into CurrencyInfo before restoring wallets', () async {
    const userCurrenciesJson =
        '{"mainCurrency":"USD","currencies":[{"isoCode":"USD","ratioToMain":1.0},{"isoCode":"MYC","ratioToMain":2.5,"customSymbol":"M","customName":"My Currency"}]}';

    final backupMap = {
      'categories': categories.map((c) => c!.toMap()).toList(),
      'records': records.map((r) => r!.toMap()).toList(),
      'recurrent_record_patterns': recurrentPatterns
          .map((rp) => rp.toMap())
          .toList(),
      'record_tag_associations': recordTagAssociations
          .map((a) => a.toMap())
          .toList(),
      'wallets': [],
      'user_currencies': userCurrenciesJson,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'package_name': 'com.example.test',
      'version': '1.0.0',
      'database_version': '1',
    };

    final backupFile = File('${testDir.path}/backup_with_custom_currency.json');
    await backupFile.writeAsString(jsonEncode(backupMap));

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(PreferencesKeys.userCurrencies);

    final result = await BackupService.importDataFromBackupFile(backupFile);

    expect(result, isTrue);

    // Verify custom currency is loaded into CurrencyInfo
    final customCurrency = CurrencyInfo.byCode('MYC');
    expect(customCurrency, isNotNull);
    expect(customCurrency?.name, equals('My Currency'));
    expect(customCurrency?.symbol, equals('M'));

    // Verify regular currency still works
    final usd = CurrencyInfo.byCode('USD');
    expect(usd, isNotNull);

    await prefs.remove(PreferencesKeys.userCurrencies);
  });
}
