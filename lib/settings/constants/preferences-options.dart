import 'package:piggybank/i18n.dart';
import 'package:piggybank/settings/constants/overview-time-interval.dart';

import '../backup-retention-period.dart';
import 'homepage-time-interval.dart';

class PreferencesOptions {
  /// Index of the "Black" theme style: it behaves like the dark theme
  /// (ThemeMode.dark) but the generated dark theme uses pure black (#000000)
  /// surfaces, which suits AMOLED screens. Kept here so the dropdown and the
  /// theme builder agree on the same value.
  static const int blackThemeMode = 3;

  static Map<String, int> get themeStyleDropdown => {
        "System".i18n: 0,
        "Light".i18n: 1,
        "Dark".i18n: 2,
        "Black".i18n: blackThemeMode,
      };

  static Map<String, int> get themeColorDropdown => {
        "Default".i18n: 0,
        "System".i18n: 1,
        "Monthly Image".i18n: 2,
      };

  /// Locale tags the language picker can store, keyed by their label.
  ///
  /// The picker itself adds a localized "System" entry on top of this. It is
  /// kept separate and free of `.i18n` lookups so backup validation can check
  /// a restored value without translations having to be loaded first.
  static const Map<String, String> languageLocaleLabels = {
    "Arabic (Saudi Arabia)": "ar-SA",
    "བོད་སྐད།": "bo",
    "Catalan": "ca",
    "Dansk": "da",
    "Deutsch": "de",
    "English (US)": "en-US",
    "English (UK)": "en-GB",
    "Español": "es",
    "Français": "fr",
    "hrvatski (Hrvatska)": "hr",
    "Italiano": "it",
    "日本語": "ja",
    "Ελληνικά": "el",
    "हिन्दी": "hi",
    "नेपाली": "ne",
    "ଓଡ଼ିଆ (ଭାରତ)": "or-IN",
    "polski (Polska)": "pl",
    "Português (Brazil)": "pt-BR",
    "Português (Portugal)": "pt-PT",
    "Pусский язык": "ru",
    "Türkçe": "tr",
    "தமிழ் (இந்தியா)": "ta-IN",
    "Україна": "uk-UA",
    "Veneto": "vec-IT",
    "简化字": "zh-CN",
    "繁體中文": "zh-TW",
    "Հայերեն": "hy",
  };

  /// Every value [languageDropdown] can store, the "system" passthrough
  /// included. A restored language preference is accepted exactly when it is
  /// in here, so a language added to the picker is backed up and restored
  /// without touching any second list.
  static Set<String> get languageLocaleValues =>
      {'system', ...languageLocaleLabels.values};

  static Map<String, String> get languageDropdown => {
        "System".i18n: "system",
        ...languageLocaleLabels,
      };

  static Map<String, int> get firstDayOfWeekDropdown => {
        "Default (System)".i18n: 0,
        "Monday".i18n: 1,
        "Sunday".i18n: 7,
        "Saturday".i18n: 6,
      };

  static Map<String, String> get dateFormatDropdown => {
        "System".i18n: "system",
        "31/01/2020": "dd/MM/yyyy",
        "01/31/2020": "MM/dd/yyyy",
        "2020-01-31": "yyyy-MM-dd",
        "31 Jan 2020": "d MMM yyyy",
        "Jan 31, 2020": "MMM d, yyyy",
      };

  static final Map<String, int> decimalDigits = {
    "0": 0,
    "1": 1,
    "2": 2,
    "3": 3,
    "4": 4,
    "5": 5,
    "6": 6,
    "7": 7,
    "8": 8,
  };

  static Map<String, String> get groupSeparators => {
        "none".i18n: "",
        "dot".i18n: ".",
        "comma".i18n: ",",
        "space".i18n: "\u00A0",
        "underscore".i18n: "_",
        "apostrophe".i18n: "'",
      };

  static Map<String, String> get decimalSeparators => {
        "dot".i18n: ".",
        "comma".i18n: ",",
      };

  static Map<String, int> get homepageTimeInterval => {
        "Records of the current month".i18n:
            HomepageTimeInterval.CurrentMonth.index,
        "Records of the current year".i18n:
            HomepageTimeInterval.CurrentYear.index,
        "All records".i18n: HomepageTimeInterval.All.index,
        "Records of the current week".i18n:
            HomepageTimeInterval.CurrentWeek.index,
      };

  static Map<String, int> get monthDaysMap => {
        for (var i = 1; i <= 31; i++) "${"Day".i18n} $i": i,
      };

  static Map<String, int> get homepageOverviewWidgetTimeInterval => {
        "Displayed records".i18n: OverviewTimeInterval.DisplayedRecords.index,
        "Records of the current month".i18n:
            OverviewTimeInterval.FixCurrentMonth.index,
        "Records of the current year".i18n:
            OverviewTimeInterval.FixCurrentYear.index,
        "All records".i18n: OverviewTimeInterval.FixAllRecords.index,
      };

  static Map<String, int> get backupRetentionPeriods => {
        "Never delete".i18n: BackupRetentionPeriod.ALWAYS.index,
        "Weekly".i18n: BackupRetentionPeriod.WEEK.index,
        "Monthly".i18n: BackupRetentionPeriod.MONTH.index,
      };

  static Map<String, int> get showNotesOnHomepage => {
        "Don't show".i18n: 0,
        "Show at most one row".i18n: 1,
        "Show at most two rows".i18n: 2,
        "Show at most three rows".i18n: 3,
        "Show all rows".i18n: 1000,
      };

  static Map<String, int> get numberOfCategoriesForPieChart => {
        "4": 4,
        "5": 5,
        "6": 6,
        "8": 8,
        "10": 10,
        "All".i18n: 999,
      };

  /// Values are the stable identifiers stored in the preferences; the keys are
  /// what the user reads in the dropdown.
  static Map<String, int> get amountInputKeyboardType => {
        "Phone keyboard (with math symbols)".i18n: 0,
        "Number keyboard".i18n: 1,
        "InApp keyboard".i18n: 2,
      };

  static Map<String, int> get currencySymbolPosition => {
        "Default".i18n: 0,
        "Left".i18n: 1,
        "Right".i18n: 2,
      };

  static Map<String, int> get currencySymbolSpacing => {
        "With space".i18n: 0,
        "Without space".i18n: 1,
      };

  static Map<String, int> get inAppKeyboardScaleOptions => {
        "Small".i18n: 0,
        "Medium".i18n: 1,
        "Large".i18n: 2,
      };

  static Map<String, int> get inAppKeyboardBackgroundColorOptions => {
        "Default".i18n: 0,
        "Black".i18n: 1,
        "White".i18n: 2,
        "Navy".i18n: 3,
        "Forest".i18n: 4,
        "Slate".i18n: 5,
        "Grey".i18n: 6,
        "Page background".i18n: 7,
        "Light grey".i18n: 8,
      };

  static Map<String, int> get inAppKeyboardButtonColorOptions => {
        "Default".i18n: 0,
        "Black".i18n: 1,
        "White".i18n: 2,
        "Light grey".i18n: 3,
        "Dark grey".i18n: 4,
      };

  static Map<String, int> get inAppKeyboardTextColorOptions => {
        "Auto".i18n: 0,
        "White".i18n: 1,
        "Black".i18n: 2,
      };

  /// When the floating bottom bar hides its labels.
  static Map<String, int> get bottomBarLabelsMode => {
        "Auto".i18n: 0,
        "Always shown".i18n: 1,
        "Always hidden".i18n: 2,
      };

  static Map<String, int> get walletBalanceMode => {
        "Always the latest value".i18n: 0,
        "Value at the end of the time interval".i18n: 1,
      };
}
