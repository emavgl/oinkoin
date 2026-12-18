// file: edit-record-page.dart

import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';
import 'package:piggybank/categories/categories-tab-page-view.dart';
import 'package:piggybank/components/tag_chip.dart';
import 'package:piggybank/helpers/alert-dialog-builder.dart';
import 'package:piggybank/helpers/amount-input-utils.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/helpers/refund-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/recurrent-period.dart';
import 'package:piggybank/premium/splash-screen.dart';
import 'package:piggybank/premium/util-widgets.dart';
import 'package:piggybank/components/amount_input_field.dart';
import 'package:piggybank/components/markup_text.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/logger.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/services/transfer-exchange-rate-service.dart';

import '../components/category_icon_circle.dart';
import '../helpers/date_picker_utils.dart';
import '../models/recurrent-record-pattern.dart';
import '../models/wallet.dart';
import '../settings/constants/preferences-keys.dart';
import '../settings/preferences-utils.dart';
import 'refund-record-page.dart';
import 'components/custom_interval_dialog.dart';
import 'components/tag_selection_dialog.dart';
import 'components/wallet_transfer_row.dart';

class EditRecordPage extends StatefulWidget {
  final Record? passedRecord;
  final Category? passedCategory;
  final RecurrentRecordPattern? passedRecurrentRecordPattern;
  final bool readOnly;
  final Wallet? initialWallet;
  final Wallet? initialDestinationWallet;
  final bool isTransferFlow;

  /// Pre-selected record date (e.g. from tapping a day header on the
  /// homepage). Only the date part is used; the time stays "now".
  /// Null means today.
  final DateTime? initialDate;

  EditRecordPage(
      {Key? key,
      this.passedRecord,
      this.passedCategory,
      this.passedRecurrentRecordPattern,
      this.readOnly = false,
      this.initialWallet,
      this.initialDestinationWallet,
      this.isTransferFlow = false,
      this.initialDate})
      : super(key: key);

  @override
  EditRecordPageState createState() => EditRecordPageState(this.passedRecord,
      this.passedCategory, this.passedRecurrentRecordPattern, this.readOnly);
}

class EditRecordPageState extends State<EditRecordPage> {
  final _logger = Logger.withContext('EditRecordPage');
  DatabaseInterface database = ServiceConfig.database;
  TextEditingController _textEditingController = TextEditingController();
  late final AmountExpressionResolver _amountExpressionResolver;
  final _receivedAmountController = TextEditingController();
  bool _receivedAmountIsManual = false;
  bool _updatingReceivedAmount = false;
  final _formKey = GlobalKey<FormState>();
  Record? record;

  Record? passedRecord;
  Category? passedCategory;
  bool readOnly = false;
  bool isTransferFlow = false;
  RecurrentRecordPattern? passedRecurrentRecordPattern;

  RecurrentPeriod? recurrentPeriod;
  int? recurrentPeriodIndex;
  int? _customIntervalValue;
  CustomIntervalUnit? _customIntervalUnit;

  late String currency;
  DateTime? lastCharInsertedMillisecond;
  late bool enableRecordNameSuggestions;
  late String categorySign;

  DateTime? localDisplayDate;
  DateTime? localDisplayEndDate;

  Set<String> _selectedTags = {};
  Set<String> _suggestedTags = {};

  Wallet? _selectedWallet;
  Wallet? _selectedDestinationWallet;
  int _totalWalletCount = 0;
  final _walletNameSizeGroup = AutoSizeGroup();
  final _dateTimeSizeGroup = AutoSizeGroup();

  bool _hasTime = false;
  TimeOfDay? _selectedTime;

  DateTime? _originalUtcDateTime;
  double? _originalValue;
  double? _originalTransferValue;
  List<Record> _linkedRefunds = const [];
  double _refundedTotalDefault = 0;
  double _remainingRefundableDefault = 0;
  bool _refundsLoaded = false;

  EditRecordPageState(this.passedRecord, this.passedCategory,
      this.passedRecurrentRecordPattern, this.readOnly);

  static final recurrentIntervalDropdownList = [
    DropdownMenuItem<int>(
        value: RecurrentPeriod.EveryDay.index,
        child: Text("Every day".i18n, style: TextStyle(fontSize: 18.0))),
    DropdownMenuItem<int>(
        value: RecurrentPeriod.EveryWeek.index,
        child: Text("Every week".i18n, style: TextStyle(fontSize: 18.0))),
    DropdownMenuItem<int>(
        value: RecurrentPeriod.EveryTwoWeeks.index,
        child: Text("Every two weeks".i18n, style: TextStyle(fontSize: 18.0))),
    DropdownMenuItem<int>(
        value: RecurrentPeriod.EveryFourWeeks.index,
        child: Text("Every four weeks".i18n, style: TextStyle(fontSize: 18.0))),
    DropdownMenuItem<int>(
      value: RecurrentPeriod.EveryMonth.index,
      child: Text("Every month".i18n, style: TextStyle(fontSize: 18.0)),
    ),
    DropdownMenuItem<int>(
      value: RecurrentPeriod.EveryThreeMonths.index,
      child: Text("Every three months".i18n, style: TextStyle(fontSize: 18.0)),
    ),
    DropdownMenuItem<int>(
      value: RecurrentPeriod.EveryFourMonths.index,
      child: Text("Every four months".i18n, style: TextStyle(fontSize: 18.0)),
    ),
    DropdownMenuItem<int>(
      value: RecurrentPeriod.EveryYear.index,
      child: Text("Every year".i18n, style: TextStyle(fontSize: 18.0)),
    ),
    DropdownMenuItem<int>(
      value: RecurrentPeriod.Custom.index,
      child: Text("Custom".i18n, style: TextStyle(fontSize: 18.0)),
    ),
  ];

  @override
  void initState() {
    super.initState();
    isTransferFlow = widget.isTransferFlow ||
        passedRecord?.isTransfer == true ||
        passedRecurrentRecordPattern?.transferWalletId != null;
    enableRecordNameSuggestions = PreferencesUtils.getOrDefault<bool>(
        ServiceConfig.sharedPreferences!,
        PreferencesKeys.enableRecordNameSuggestions)!;

    // Loading parameters passed to the page

    if (passedRecord != null) {
      // I am editing an existing record
      record = passedRecord;
      // Capture original values to detect changes for pattern-linked records
      _originalUtcDateTime = passedRecord!.utcDateTime;
      _originalValue = passedRecord!.value;
      _originalTransferValue = passedRecord!.transferValue;
      // Use the localDateTime getter for display purposes
      localDisplayDate = passedRecord!.localDateTime;
      // Initialize time if the record has a non-midnight time
      final localDT = passedRecord!.localDateTime;
      if (localDT.hour != 0 || localDT.minute != 0) {
        _hasTime = true;
        _selectedTime = TimeOfDay(hour: localDT.hour, minute: localDT.minute);
      }
      final v = record!.value!.abs();
      _textEditingController.text = v % 1 == 0
          ? v.toInt().toString()
          : v.toString().replaceAll('.', getDecimalSeparator());
      if (record!.recurrencePatternId != null) {
        database
            .getRecurrentRecordPattern(record!.recurrencePatternId)
            .then((value) {
          if (value != null) {
            setState(() {
              recurrentPeriod = value.recurrentPeriod;
              recurrentPeriodIndex = value.recurrentPeriod!.index;
              localDisplayEndDate = value.localEndDate;
              _customIntervalValue = value.customIntervalValue;
              _customIntervalUnit = value.customIntervalUnit;
            });
          }
        });
      }
      // Initialize selected tags for existing record
      _selectedTags = Set.from(record!.tags);
      _loadRefundInfo();
    } else if (passedRecurrentRecordPattern != null) {
      // I am editing a recurrent pattern
      // Instantiate a new Record object from the pattern
      record = Record(
        passedRecurrentRecordPattern!.value,
        passedRecurrentRecordPattern!.title,
        passedRecurrentRecordPattern!.category,
        // The record's utcDateTime is from the pattern's utcDateTime
        passedRecurrentRecordPattern!.utcDateTime,
        // The record's timezone name is from the pattern's timezone name
        timeZoneName: passedRecurrentRecordPattern!.timeZoneName,
        description: passedRecurrentRecordPattern!.description,
        tags: passedRecurrentRecordPattern!.tags, // Pass tags from pattern
        walletId: passedRecurrentRecordPattern!.walletId,
        transferWalletId: passedRecurrentRecordPattern!.transferWalletId,
        transferValue: passedRecurrentRecordPattern!.transferValue,
        profileId: passedRecurrentRecordPattern!.profileId,
      );
      // Use the localDateTime for display
      localDisplayDate = passedRecurrentRecordPattern!.localDateTime;
      localDisplayEndDate = passedRecurrentRecordPattern!.localEndDate;
      // Initialize time if the recurrent pattern has a non-midnight time
      final localDT = passedRecurrentRecordPattern!.localDateTime;
      if (localDT.hour != 0 || localDT.minute != 0) {
        _hasTime = true;
        _selectedTime = TimeOfDay(hour: localDT.hour, minute: localDT.minute);
      }

      final v = record!.value!.abs();
      _textEditingController.text = v % 1 == 0
          ? v.toInt().toString()
          : v.toString().replaceAll('.', getDecimalSeparator());
      setState(() {
        recurrentPeriod = passedRecurrentRecordPattern!.recurrentPeriod;
        recurrentPeriodIndex =
            passedRecurrentRecordPattern!.recurrentPeriod!.index;
        _customIntervalValue =
            passedRecurrentRecordPattern!.customIntervalValue;
        _customIntervalUnit = passedRecurrentRecordPattern!.customIntervalUnit;
      });
      // Initialize selected tags for existing recurrent pattern
      _selectedTags = Set.from(passedRecurrentRecordPattern!.tags);
    } else {
      // I am adding a new record
      // Create a new record with a UTC timestamp and the current local timezone
      final now = DateTime.now();
      final preset = widget.initialDate;
      final recordDateTime = preset == null
          ? now
          : DateTime(
              preset.year, preset.month, preset.day, now.hour, now.minute);
      record = Record(
        null,
        null,
        passedCategory,
        recordDateTime.toUtc(),
        walletId: widget.initialWallet?.id,
        transferWalletId: widget.initialDestinationWallet?.id,
      );
      localDisplayDate = record!.localDateTime;
      _hasTime = true;
      _selectedTime = TimeOfDay(hour: now.hour, minute: now.minute);
      _selectedTags = {};
      if (record!.value == null) {
        final zeroText = buildZeroAmountText();
        if (zeroText != '0') {
          _textEditingController.value = _textEditingController.value.copyWith(
            text: zeroText,
            selection: TextSelection.collapsed(offset: zeroText.length),
            composing: TextRange.empty,
          );
          changeRecordValue(zeroText);
        }
      }
    }

    // Load most used tags for the current category
    if (record?.category != null) {
      _loadSuggestedTags();
    }

    // Load wallet
    _initWallet();

    // Keyboard listeners initializations (the same as before)
    _amountExpressionResolver = AmountExpressionResolver(
      _textEditingController,
      onSolved: changeRecordValue,
    );

    final isRefundRecord = record?.isRefund == true;
    final defaultNegative = isTransferFlow ||
        (isRefundRecord
            ? record?.category?.categoryType == CategoryType.income
            : record?.category?.categoryType == CategoryType.expense);
    categorySign = defaultNegative ? "-" : "+";

    String initialValue = record?.title ?? "";
    _typeAheadController.text = initialValue;
  }

  @override
  void dispose() {
    _amountExpressionResolver.dispose();
    _textEditingController.dispose();
    _receivedAmountController.dispose();
    _typeAheadController.dispose();
    super.dispose();
  }

  Widget _createAddNoteCard() {
    if (readOnly && record!.description == null) {
      return Container();
    }
    return Padding(
      padding:
          const EdgeInsets.only(bottom: 40.0, top: 10, right: 16, left: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: SizedBox(
              width: 40,
              child: Center(
                child: Icon(
                  Icons.notes,
                  size: 28,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Expanded(
            child: Semantics(
              identifier: 'note-field',
              child: TextFormField(
                  onChanged: (text) {
                    setState(() {
                      record!.description = text;
                    });
                  },
                  enabled: !readOnly,
                  style: TextStyle(
                      fontSize: 18.0,
                      color: Theme.of(context).colorScheme.onSurface),
                  initialValue: record!.description,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  decoration: InputDecoration(
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      hintText: "Add a note".i18n,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.fromLTRB(20, 10, 10, 10),
                      label: Text("Note"))),
            ),
          ),
        ],
      ),
    );
  }

  final TextEditingController _typeAheadController = TextEditingController();

  Widget _createTitleCard() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child: Center(
              child: Icon(
                Icons.title,
                size: 28,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: TypeAheadField<String>(
              controller: _typeAheadController,
              builder: (context, controller, focusNode) {
                return Semantics(
                  identifier: 'record-name-field',
                  child: TextFormField(
                      enabled: !readOnly,
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: (text) {
                        setState(() {
                          record!.title = text;
                        });
                      },
                      style: TextStyle(
                          fontSize: 18,
                          color: Theme.of(context).colorScheme.onSurface),
                      maxLines: 1,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          contentPadding: EdgeInsets.fromLTRB(20, 10, 10, 10),
                          border: InputBorder.none,
                          hintText: record!.category?.name ?? "Record name".i18n,
                          labelText: "Record name".i18n)),
                );
              },
              suggestionsCallback: (search) {
                if (search.isNotEmpty &&
                    enableRecordNameSuggestions &&
                    record!.category != null) {
                  return database.suggestedRecordTitles(
                      search, record!.category!.name!);
                }
                return null;
              },
              itemBuilder: (context, record) {
                return ListTile(
                  title: Text(record),
                );
              },
              onSelected: (selectedTitle) => {
                _typeAheadController.text = selectedTitle,
                setState(() {
                  record!.title = selectedTitle;
                })
              },
              hideOnEmpty: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _createCategoryCard() {
    final category = record!.category;
    // Transfers may have no category, so let the user remove one they set by
    // mistake. Other record types always have a category: their amount sign
    // and statistics depend on it.
    final showClearCategory = isTransferFlow && !readOnly && category != null;
    return InkWell(
      onTap: () async {
        if (readOnly || record!.isRefund || _linkedRefunds.isNotEmpty) return;
        dismissInAppKeyboard();
        final selectedCategory = await Navigator.push<Category?>(
          context,
          MaterialPageRoute(builder: (context) => CategoryTabPageView()),
        );
        if (selectedCategory != null) {
          setState(() {
            record!.category = selectedCategory;
            changeRecordValue(_textEditingController.text.toLowerCase());
          });
        }
      },
      child: Semantics(
        identifier: 'category-field',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              category != null
                  ? CategoryIconCircle(
                      iconEmoji: category.iconEmoji,
                      iconDataFromDefaultIconSet: category.icon,
                      backgroundColor: category.color)
                  : SizedBox(
                      width: 40,
                      child: Center(
                        child: Icon(
                          Icons.category_outlined,
                          size: 28,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                      ),
                    ),
              Expanded(
                child: Container(
                  margin: EdgeInsets.fromLTRB(20, 10, 10, 10),
                  child: Text(
                    category?.name ?? "Select the category".i18n,
                    style: TextStyle(
                      fontSize: 18,
                      color: category == null
                          ? Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant
                              .withValues(alpha: 0.5)
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              if (showClearCategory)
                Semantics(
                  identifier: 'clear-category-button',
                  child: IconButton(
                    icon: Icon(Icons.close,
                        size: 28,
                        color: Theme.of(context).colorScheme.onSurface),
                    onPressed: () {
                      setState(() {
                        record!.category = null;
                        changeRecordValue(
                            _textEditingController.text.toLowerCase());
                      });
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  goToPremiumSplashScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => PremiumSplashScreen()),
    );
  }

  Widget _createWalletCard() {
    final bool isExpense =
        record?.category?.categoryType == CategoryType.expense;
    return WalletTransferRow(
      selectedWallet: _selectedWallet,
      selectedDestinationWallet: _selectedDestinationWallet,
      showTransferSide:
          isTransferFlow || (isExpense && _totalWalletCount > 1),
      requireDestination: isTransferFlow,
      readOnly: readOnly,
      walletNameSizeGroup: _walletNameSizeGroup,
      onSourceChanged: (wallet) {
        if (wallet?.id == _selectedWallet?.id) return;
        setState(() {
          _selectedWallet = wallet;
          if (_selectedDestinationWallet?.id == wallet?.id) {
            _selectedDestinationWallet = null;
          }
          _resetReceivedAmount();
        });
      },
      onDestinationChanged: (wallet) {
        if (wallet?.id == _selectedDestinationWallet?.id) return;
        setState(() {
          _selectedDestinationWallet = wallet;
          _resetReceivedAmount();
        });
      },
    );
  }

  Widget _createDateAndRepeatCard() {
    final bool isRecordFromPattern = record!.recurrencePatternId != null;

    final bool showRepeatRow = record!.id == null || recurrentPeriod != null;
    final bool showEndDateRow = recurrentPeriod != null &&
        (!isRecordFromPattern || localDisplayEndDate != null);

    final bool canChangeRepeat = ServiceConfig.isPremium &&
        !readOnly &&
        record!.id == null &&
        record!.recurrencePatternId == null;
    final bool canChangeEndDate = !readOnly && !isRecordFromPattern;

    final bool showClearRepeat = record!.id == null &&
        record!.recurrencePatternId == null &&
        recurrentPeriod != null;
    final bool showClearEndDate =
        localDisplayEndDate != null && record!.recurrencePatternId == null;

    final bool showProLabel = !ServiceConfig.isPremium && !isRecordFromPattern;

    return _buildDateRepeatSection(
      showRepeatRow: showRepeatRow,
      showEndDateRow: showEndDateRow,
      canChangeRepeat: canChangeRepeat,
      canChangeEndDate: canChangeEndDate,
      showClearRepeat: showClearRepeat,
      showClearEndDate: showClearEndDate,
      showProLabel: showProLabel,
    );
  }

  Widget _buildDateRepeatSection({
    required bool showRepeatRow,
    required bool showEndDateRow,
    required bool canChangeRepeat,
    required bool canChangeEndDate,
    required bool showClearRepeat,
    required bool showClearEndDate,
    required bool showProLabel,
  }) {
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, showRepeatRow ? 0 : 12),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  identifier: 'date-field',
                  child: InkWell(
                    onTap: () async {
                      if (readOnly) return;
                      FocusScope.of(context).unfocus();
                      dismissInAppKeyboard();
                      DateTime initialDate = localDisplayDate ?? DateTime.now();
                      int firstDayOfWeek = getFirstDayOfWeekIndex();
                      DateTime? result = await showDatePicker(
                          context: context,
                          initialDate: initialDate,
                          firstDate: DateTime(1970),
                          lastDate: DateTime.now().add(Duration(days: 365)),
                          builder: (BuildContext context, Widget? child) {
                            return DatePickerUtils
                                .buildDatePickerWithFirstDayOfWeek(
                                    context, child, firstDayOfWeek);
                          });
                      if (result != null) {
                        setState(() {
                          localDisplayDate = result;
                          _hasTime = false;
                          _selectedTime = null;
                          record!.utcDateTime =
                              DateTime(result.year, result.month, result.day)
                                  .toUtc();
                          record!.timeZoneName = ServiceConfig.localTimezone;
                        });
                      }
                    },
                    child: Row(
                      children: [
                        SizedBox(
                          width: 40,
                          child: Center(
                            child: Icon(
                              Icons.calendar_today,
                              size: 28,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                        Flexible(
                          child: Container(
                            margin: EdgeInsets.fromLTRB(20, 10, 10, 10),
                            child: AutoSizeText(
                              getDateStr(localDisplayDate, shortYear: true),
                              maxLines: 1,
                              minFontSize: 10,
                              group: _dateTimeSizeGroup,
                              style: TextStyle(
                                  fontSize: 18,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Clock icon as separator — same Padding(horizontal: 8) as
              // the arrow_forward in the wallet row, so they align exactly.
              InkWell(
                onTap: () async {
                  if (readOnly) return;
                  FocusScope.of(context).unfocus();
                  dismissInAppKeyboard();
                  final TimeOfDay? result = await showTimePicker(
                    context: context,
                    initialTime: _selectedTime ?? TimeOfDay.now(),
                  );
                  if (result != null) {
                    setState(() {
                      _hasTime = true;
                      _selectedTime = result;
                      DateTime date = localDisplayDate ?? DateTime.now();
                      DateTime localDateTime = DateTime(date.year, date.month,
                          date.day, result.hour, result.minute);
                      record!.utcDateTime = localDateTime.toUtc();
                      record!.timeZoneName = ServiceConfig.localTimezone;
                    });
                  }
                },
                onLongPress: readOnly
                    ? null
                    : () {
                        setState(() {
                          _hasTime = false;
                          _selectedTime = null;
                          DateTime date = localDisplayDate ?? DateTime.now();
                          record!.utcDateTime =
                              DateTime(date.year, date.month, date.day).toUtc();
                          record!.timeZoneName = ServiceConfig.localTimezone;
                        });
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(
                    Icons.access_time,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: Semantics(
                  identifier: 'time-field',
                  child: InkWell(
                    onTap: () async {
                      if (readOnly) return;
                      FocusScope.of(context).unfocus();
                      dismissInAppKeyboard();
                      final TimeOfDay? result = await showTimePicker(
                        context: context,
                        initialTime: _selectedTime ?? TimeOfDay.now(),
                      );
                      if (result != null) {
                        setState(() {
                          _hasTime = true;
                          _selectedTime = result;
                          DateTime date = localDisplayDate ?? DateTime.now();
                          DateTime localDateTime = DateTime(date.year,
                              date.month, date.day, result.hour, result.minute);
                          record!.utcDateTime = localDateTime.toUtc();
                          record!.timeZoneName = ServiceConfig.localTimezone;
                        });
                      }
                    },
                    onLongPress: readOnly
                        ? null
                        : () {
                            setState(() {
                              _hasTime = false;
                              _selectedTime = null;
                              DateTime date =
                                  localDisplayDate ?? DateTime.now();
                              record!.utcDateTime =
                                  DateTime(date.year, date.month, date.day)
                                      .toUtc();
                              record!.timeZoneName =
                                  ServiceConfig.localTimezone;
                            });
                          },
                    child: Container(
                      margin: EdgeInsets.fromLTRB(20, 10, 10, 10),
                      child: AutoSizeText(
                        _hasTime && _selectedTime != null
                            ? _selectedTime!.format(context)
                            : "Add time".i18n,
                        maxLines: 1,
                        minFontSize: 10,
                        group: _dateTimeSizeGroup,
                        style: TextStyle(
                          fontSize: 18,
                          color: _hasTime && _selectedTime != null
                              ? Theme.of(context).colorScheme.onSurfaceVariant
                              : Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant
                                  .withValues(alpha: 0.4),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Visibility(
          visible: showRepeatRow,
          child: Column(
            children: [
              Divider(
                indent: 75,
                thickness: 1,
              ),
              Semantics(
                identifier: 'repeat-field',
                child: InkWell(
                    child: Padding(
                        padding: EdgeInsets.fromLTRB(
                            16, 0, 16, showEndDateRow ? 0 : 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 40,
                              child: Center(
                                child: Icon(Icons.repeat,
                                    size: 28,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant),
                              ),
                            ),
                            Expanded(
                              child: Container(
                                margin: EdgeInsets.only(left: 20, right: 10),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                        child: DropdownButton<int>(
                                      iconSize: 0.0,
                                      items: recurrentIntervalDropdownList,
                                      selectedItemBuilder: (context) =>
                                          recurrentIntervalDropdownList
                                              .map((item) {
                                        final period =
                                            RecurrentPeriod.values[item.value!];
                                        return Align(
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            recurrentPeriodDisplayString(period,
                                                customIntervalValue:
                                                    _customIntervalValue,
                                                customIntervalUnit:
                                                    _customIntervalUnit),
                                            style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.normal,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurfaceVariant),
                                          ),
                                        );
                                      }).toList(),
                                      onChanged: canChangeRepeat
                                          ? (value) async {
                                              if (value == null) return;
                                              if (value ==
                                                  RecurrentPeriod
                                                      .Custom.index) {
                                                // Open a dialog rather than
                                                // committing to Custom
                                                // immediately: this keeps
                                                // recurrentPeriod/Index
                                                // untouched (so the dropdown
                                                // stays on its previous
                                                // selection) unless the user
                                                // explicitly confirms a valid
                                                // interval. Dismissing via
                                                // the barrier, back button, or
                                                // Cancel all resolve to null.
                                                final result = await showDialog<
                                                    CustomIntervalSelection>(
                                                  context: context,
                                                  builder: (context) =>
                                                      CustomIntervalDialog(
                                                    initialValue:
                                                        _customIntervalValue,
                                                    initialUnit:
                                                        _customIntervalUnit,
                                                  ),
                                                );
                                                if (result == null) return;
                                                setState(() {
                                                  recurrentPeriodIndex = value;
                                                  recurrentPeriod =
                                                      RecurrentPeriod.Custom;
                                                  _customIntervalValue =
                                                      result.value;
                                                  _customIntervalUnit =
                                                      result.unit;
                                                });
                                              } else {
                                                setState(() {
                                                  recurrentPeriodIndex = value;
                                                  recurrentPeriod =
                                                      RecurrentPeriod
                                                          .values[value];
                                                });
                                              }
                                            }
                                          : null,
                                      onTap: () {
                                        FocusScope.of(context).unfocus();
                                        dismissInAppKeyboard();
                                      },
                                      value: recurrentPeriodIndex,
                                      underline: SizedBox(),
                                      isExpanded: true,
                                      hint: Text(
                                        "Not repeat".i18n,
                                        style: TextStyle(
                                            fontSize: 18,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant),
                                      ),
                                    )),
                                    Visibility(
                                      child: getProLabel(labelFontSize: 12.0),
                                      visible: showProLabel,
                                    ),
                                    Visibility(
                                      child: IconButton(
                                        icon: Icon(Icons.close,
                                            size: 28,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface),
                                        onPressed: () {
                                          setState(() {
                                            recurrentPeriod = null;
                                            recurrentPeriodIndex = null;
                                            _customIntervalValue = null;
                                            _customIntervalUnit = null;
                                          });
                                        },
                                      ),
                                      visible: showClearRepeat,
                                    )
                                  ],
                                ),
                              ),
                            )
                          ],
                        ))),
              ),
              // End Date Picker - visible when recurrent period is selected and end date is set
              Visibility(
                visible: showEndDateRow,
                child: Column(
                  children: [
                    Divider(
                      indent: 75,
                      thickness: 1,
                    ),
                    Semantics(
                      identifier: 'end-date-field',
                      child: InkWell(
                          onTap: canChangeEndDate
                              ? () async {
                                  FocusScope.of(context).unfocus();
                                  dismissInAppKeyboard();
                                  // Default to 30 days from now (not 1 year, which is confusing)
                                  DateTime initialDate = localDisplayEndDate ??
                                      DateTime.now().add(Duration(days: 30));
                                  int firstDayOfWeek = getFirstDayOfWeekIndex();
                                  DateTime? result = await showDatePicker(
                                      context: context,
                                      initialDate: initialDate,
                                      firstDate:
                                          localDisplayDate ?? DateTime(1970),
                                      lastDate: DateTime.now()
                                          .add(Duration(days: 365 * 10)),
                                      builder: (BuildContext context,
                                          Widget? child) {
                                        return DatePickerUtils
                                            .buildDatePickerWithFirstDayOfWeek(
                                                context, child, firstDayOfWeek);
                                      });
                                  if (result != null) {
                                    setState(() {
                                      localDisplayEndDate = result;
                                    });
                                  }
                                }
                              : null,
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 40,
                                    child: Center(
                                      child: Icon(
                                        Icons.event_busy,
                                        size: 28,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Container(
                                      margin:
                                          EdgeInsets.only(left: 20, right: 10),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  "End Date (optional)".i18n,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .onSurfaceVariant
                                                        .withValues(alpha: 0.7),
                                                  ),
                                                ),
                                                SizedBox(height: 4),
                                                Text(
                                                  localDisplayEndDate != null
                                                      ? getDateStr(
                                                          localDisplayEndDate!)
                                                      : "Not set".i18n,
                                                  style: TextStyle(
                                                    fontSize: 18,
                                                    color: localDisplayEndDate !=
                                                            null
                                                        ? Theme.of(context)
                                                            .colorScheme
                                                            .onSurface
                                                        : Theme.of(context)
                                                            .colorScheme
                                                            .onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Visibility(
                                            child: IconButton(
                                              icon: Icon(Icons.close,
                                                  size: 28,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurface),
                                              onPressed: () {
                                                setState(() {
                                                  localDisplayEndDate = null;
                                                });
                                              },
                                            ),
                                            visible: showClearEndDate,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ))),
                    ),
                  ],
                ),
              ),
            ],
          ),
        )
      ],
    );
  }

  Widget _createAmountCard() {
    final shouldAutofocus = !readOnly &&
        passedRecord == null &&
        passedRecurrentRecordPattern == null;

    return Container(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: IntrinsicHeight(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 16, top: 25, bottom: 10),
              child: SizedBox(
                width: 40,
                child: Center(
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.onSurface,
                        width: 2,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Center(
                      child: Text(
                        categorySign,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(right: 10),
                child: Semantics(
                  identifier: 'amount-field',
                  child: AmountInputField(
                    controller: _textEditingController,
                    labelText: "Amount".i18n,
                    suffixText: _isCrossCurrencyTransfer
                        ? _walletCurrency(_selectedWallet)
                        : null,
                    enabled: !readOnly,
                    allowNegative: false,
                    autofocus: shouldAutofocus,
                    onChanged: changeRecordValue,
                    currencyCode: _walletCurrency(_selectedWallet),
                    // Transfers must move a non-zero amount; expense/income
                    // records may legitimately be 0 (e.g. a reminder entry),
                    // so they keep the default validator which accepts 0.
                    validator: isTransferFlow
                        ? _validatePositiveTransferAmount
                        : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void changeRecordValue(String text) {
    var numericValue = tryParseCurrencyString(text);
    if (numericValue != null) {
      numericValue = numericValue.abs();
      final isRefundRecord = record?.isRefund == true;
      final negative = isTransferFlow ||
          (isRefundRecord
              ? record!.category?.categoryType == CategoryType.income
              : record!.category?.categoryType == CategoryType.expense);
      if (negative) numericValue = numericValue * -1;
      record!.value = numericValue;
    }
    if (mounted) {
      setState(() => _suggestReceivedAmount());
    }
  }

  String? _walletCurrency(Wallet? wallet) {
    final currency = wallet?.currency;
    if (currency != null && currency.isNotEmpty) return currency;
    return getDefaultCurrency();
  }

  bool get _isCrossCurrencyTransfer {
    if (!ServiceConfig.walletsEnabled ||
        _selectedWallet == null ||
        _selectedDestinationWallet == null) {
      return false;
    }
    final source = _walletCurrency(_selectedWallet);
    final destination = _walletCurrency(_selectedDestinationWallet);
    return source != null && destination != null && source != destination;
  }

  void _setReceivedAmountText(double? amount) {
    // Keep all saved digits; formatting for display must not change balances.
    var text = amount?.toString() ?? '';
    // Currency parsing does not accept scientific notation. Expand the
    // shortest double representation without rounding or adding digits.
    if (text.contains('e')) {
      final parts = text.split('e');
      final mantissa = parts[0].split('.');
      final digits = mantissa.join();
      final point = mantissa[0].length + int.parse(parts[1]);
      if (point <= 0) {
        text = '0.${'0' * -point}$digits';
      } else if (point >= digits.length) {
        text = '$digits${'0' * (point - digits.length)}';
      } else {
        text = '${digits.substring(0, point)}.${digits.substring(point)}';
      }
    }
    _updatingReceivedAmount = true;
    _receivedAmountController.text =
        text.replaceAll('.', getDecimalSeparator());
    _updatingReceivedAmount = false;
  }

  void _suggestReceivedAmount() {
    if (!_isCrossCurrencyTransfer || _receivedAmountIsManual || readOnly)
      return;
    final amount = record?.value == null
        ? null
        : convertAmount(
            record!.value!.abs(),
            _walletCurrency(_selectedWallet)!,
            _walletCurrency(_selectedDestinationWallet)!,
          );
    _setReceivedAmountText(
      amount != null && amount.isFinite && amount > 0 ? amount : null,
    );
  }

  void _resetReceivedAmount() {
    _receivedAmountIsManual = false;
    _setReceivedAmountText(null);
    _suggestReceivedAmount();
  }

  String? _validatePositiveTransferAmount(String? text) {
    final amount = text == null ? null : tryParseSignedCurrencyString(text);
    if (amount == null || !amount.isFinite || amount <= 0) {
      return "Please enter a positive amount.".i18n;
    }
    if (isMathExpression(text!)) return amountFormatErrorMessage();
    return null;
  }

  String? get _transferRateString {
    final sent = tryParseCurrencyString(_textEditingController.text);
    final received = tryParseSignedCurrencyString(_receivedAmountController.text);
    if (!_isCrossCurrencyTransfer || sent == null || received == null) return null;
    final rate = record
        ?.copyWith(
          value: -sent,
          transferWalletId: _selectedDestinationWallet!.id,
          transferValue: received,
        )
        .transferExchangeRate;
    if (rate == null) return null;
    final rateText = rate.toString().replaceAll('.', getDecimalSeparator());
    return '1 ${_walletCurrency(_selectedWallet)} = $rateText ${_walletCurrency(_selectedDestinationWallet)}';
  }

  Widget _createReceivedAmountCard() {
    if (!_isCrossCurrencyTransfer) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Semantics(
            identifier: 'received-amount-field',
            child: AmountInputField(
              controller: _receivedAmountController,
              labelText: "Amount received".i18n,
              suffixText: _walletCurrency(_selectedDestinationWallet),
              currencyCode: _walletCurrency(_selectedDestinationWallet),
              enabled: !readOnly,
              validator: _validatePositiveTransferAmount,
              onChanged: (_) {
                if (_updatingReceivedAmount || readOnly) return;
                setState(() => _receivedAmountIsManual = true);
              },
            ),
          ),
          if (_transferRateString != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_transferRateString!),
            ),
        ],
      ),
    );
  }

  /// Evaluates any pending math expression left in the amount field and
  /// updates the record value accordingly.
  ///
  /// The debounced listener that normally resolves expressions waits a couple
  /// of seconds after typing. Saving before it fires would otherwise persist a
  /// concatenated amount (e.g. "10.05+1234" -> 10.051234) because the raw
  /// expression's operators are stripped during parsing.
  void _resolvePendingAmountExpression() {
    _amountExpressionResolver.resolveNow();
    if (_isCrossCurrencyTransfer) {
      solveMathExpressionAndUpdateController(_receivedAmountController);
    }
  }

  /// Expense/income amounts may legitimately be zero: leaving the amount field
  /// empty saves the record with 0 instead of failing validation. Transfers
  /// still require a positive amount.
  void _applyEmptyAmountAsZero() {
    if (isTransferFlow || _textEditingController.text.trim().isNotEmpty) {
      return;
    }
    final zeroText = buildZeroAmountText();
    _textEditingController.text = zeroText;
    changeRecordValue(zeroText);
  }

  void _updateTransferValue() {
    final src = _walletCurrency(_selectedWallet);
    final dest = _walletCurrency(_selectedDestinationWallet);
    if (src == null || dest == null || record?.value == null) {
      record?.transferValue = null;
      return;
    }
    if (src == dest) {
      record!.transferValue = null;
      return;
    }
    record!.transferValue =
        tryParseCurrencyString(_receivedAmountController.text);
  }

  Future<void> _refreshTransferRatesIfCustomRate() async {
    if (!_isCrossCurrencyTransfer || !_receivedAmountIsManual) return;
    try {
      await TransferExchangeRateService.refresh(database);
    } catch (_) {}
  }

  void _appendTransferNoteToDescription() {
    final srcCurrency = _walletCurrency(_selectedWallet);
    final destCurrency = _walletCurrency(_selectedDestinationWallet);
    if (srcCurrency == null ||
        destCurrency == null ||
        record?.transferValue == null ||
        srcCurrency == destCurrency) {
      return;
    }
    final srcFormatted =
        formatCurrencyAmount(record!.value!.abs(), srcCurrency);
    final destFormatted =
        formatCurrencyAmount(record!.transferValue!, destCurrency);
    final rateString = _transferRateString;

    final buffer = StringBuffer();
    buffer.write('$srcFormatted → $destFormatted');
    if (rateString != null) {
      buffer.write(' ($rateString)');
    }

    final existing = record!.description?.trim();
    if (existing == null || existing.isEmpty) {
      record!.description = buffer.toString();
    } else if (!existing.contains(buffer.toString())) {
      record!.description = '$existing\n${buffer.toString()}';
    }
  }

  /// Titles typed by the user are stored without leading or trailing
  /// whitespace. Otherwise the suggestions would later show "Fuel" and
  /// "Fuel " as two separate entries.
  void _trimRecordTitle() {
    record?.title = record?.title?.trim();
  }

  addOrUpdateRecord() async {
    _resolvePendingAmountExpression();
    _trimRecordTitle();
    if (!await _validateRefundConstraints()) return;

    if (isTransferFlow &&
        (_selectedWallet?.id == null ||
            _selectedDestinationWallet?.id == null ||
            _selectedWallet!.id == _selectedDestinationWallet!.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: MarkupText(
              "Select both <b>origin</b> and <b>destination</b> wallets".i18n),
        ),
      );
      return;
    }

    if (ServiceConfig.walletsEnabled) {
      _updateTransferValue();
      record!.walletId = _selectedWallet?.id;
      record!.transferWalletId = _selectedDestinationWallet?.id;
    } else if (record!.id == null) {
      // New record while wallets are disabled: silently assign the default
      // wallet so that re-enabling wallets keeps data consistent. Existing
      // records keep their current wallet/transfer assignment untouched.
      final activeProfileId = ProfileService.instance.activeProfileId;
      record!.walletId =
          (await database.getDefaultWalletForProfile(activeProfileId))?.id;
    }
    record!.tags = _selectedTags; // Assign selected tags to the record
    _logger.debug('Saving record with ${_selectedTags.length} tags');
    if (record!.recurrencePatternId != null) {
      final dateChanged = _originalUtcDateTime != null &&
          record!.utcDateTime.millisecondsSinceEpoch !=
              _originalUtcDateTime!.millisecondsSinceEpoch;
      final amountChanged =
          _originalValue != null && record!.value != _originalValue;
      final receivedAmountChanged =
          (record!.transferValue ?? record!.value?.abs()) !=
              (_originalTransferValue ?? _originalValue?.abs());
      if (dateChanged || amountChanged || receivedAmountChanged) {
        record!.recurrencePatternId = null;
      }
    }
    if (record!.id == null) {
      _appendTransferNoteToDescription();
      await database.addRecord(record);
      await _rememberLastUsedWallet();
    } else {
      await database.updateRecordById(record!.id, record);
    }
    await _refreshTransferRatesIfCustomRate();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Stores the wallet used for a newly added record so the next one can
  /// default to it when "Remember last used wallet" is enabled.
  Future<void> _rememberLastUsedWallet() async {
    if (!ServiceConfig.walletsEnabled || isTransferFlow) return;
    final walletId = _selectedWallet?.id;
    final profileId = ProfileService.instance.activeProfileId;
    final prefs = ServiceConfig.sharedPreferences;
    if (walletId == null || profileId == null || prefs == null) return;
    await prefs.setInt(PreferencesKeys.lastUsedWalletId(profileId), walletId);
  }

  Future<void> _initWallet() async {
    if (!ServiceConfig.walletsEnabled) {
      // Wallets feature disabled: no wallet selection shown or restored.
      _selectedWallet = null;
      _selectedDestinationWallet = null;
      return;
    }
    final activeProfileId = ProfileService.instance.activeProfileId;
    final allWallets = await database.getAllWallets(profileId: activeProfileId);
    final activeWallets = allWallets.where((w) => !w.isArchived).toList();
    final visibleWallets = activeWallets.where((w) => !w.isHidden).toList();

    Wallet? walletToSelect;
    if (record?.walletId != null) {
      // Fall back to the Predefined Wallet if the assigned wallet no longer exists
      walletToSelect = await database.getWalletById(record!.walletId!) ??
          await database.getPredefinedWalletForProfile(activeProfileId) ??
          await database.getDefaultWalletForProfile(activeProfileId);
    } else {
      // When enabled, prefer the wallet used for the last recorded entry;
      // otherwise (or when that wallet is gone/hidden/archived) fall back to
      // the predefined wallet below.
      final prefs = ServiceConfig.sharedPreferences;
      final rememberLastUsed = prefs != null &&
          PreferencesUtils.getOrDefault<bool>(
              prefs, PreferencesKeys.rememberLastUsedWallet)!;
      if (rememberLastUsed && activeProfileId != null) {
        final lastUsedId =
            prefs.getInt(PreferencesKeys.lastUsedWalletId(activeProfileId));
        if (lastUsedId != null) {
          final lastUsed = await database.getWalletById(lastUsedId);
          if (lastUsed != null &&
              !lastUsed.isHidden &&
              !lastUsed.isArchived) {
            walletToSelect = lastUsed;
          }
        }
      }

      // Start with the predefined wallet for new records, but skip hidden
      // ones: a hidden wallet is out of the spending picture, so a new
      // record should not silently land on it while visible wallets exist.
      final predefined =
          await database.getPredefinedWalletForProfile(activeProfileId);
      if (walletToSelect == null && predefined != null && !predefined.isHidden) {
        walletToSelect = predefined;
      }
      if (walletToSelect == null && visibleWallets.length == 1) {
        walletToSelect = visibleWallets.first;
      }
      if (walletToSelect == null) {
        final defaultWallet =
            await database.getDefaultWalletForProfile(activeProfileId);
        if (defaultWallet != null && !defaultWallet.isHidden) {
          walletToSelect = defaultWallet;
        } else if (visibleWallets.isNotEmpty) {
          walletToSelect = visibleWallets.first;
        } else {
          // Every wallet is hidden: keep the user's configured preference.
          walletToSelect = predefined ?? defaultWallet;
        }
      }
    }

    if (mounted) {
      setState(() {
        _selectedWallet = walletToSelect;
        _totalWalletCount = activeWallets.isEmpty
            ? 0
            : visibleWallets.isEmpty
                ? activeWallets.length
                : visibleWallets.length +
                    (walletToSelect?.isHidden == true ? 1 : 0);
      });
    }

    // Load destination wallet if editing an existing transfer
    if (record?.transferWalletId != null) {
      final destWallet =
          await database.getWalletById(record!.transferWalletId!);
      if (destWallet != null && mounted) {
        setState(() {
          _selectedDestinationWallet = destWallet;
          if (record!.transferValue != null || passedRecord != null ||
              passedRecurrentRecordPattern != null) {
            _receivedAmountIsManual = true;
            _setReceivedAmountText(record!.transferValue ?? record!.value?.abs());
          } else if (readOnly) {
            // Legacy transfers without a received amount use the sent amount.
            _setReceivedAmountText(record!.value?.abs());
          } else {
            _suggestReceivedAmount();
          }
        });
      }
    }
  }

  Future<void> _loadSuggestedTags() async {
    if (record?.category != null) {
      Set<String> suggestedTags = Set();
      final mostUsedForCategory = (await database.getMostUsedTagsForCategory(
              record!.category!.name!, record!.category!.categoryType!))
          .take(4);
      final mostRecentTags = (await database.getRecentlyUsedTags()).take(4);
      suggestedTags.addAll(mostUsedForCategory);
      suggestedTags.addAll(mostRecentTags);
      suggestedTags.removeAll(_selectedTags);
      setState(() {
        _suggestedTags = suggestedTags;
      });
    }
  }

  recurrentPeriodHasBeenUpdated(RecurrentRecordPattern toSet) {
    bool recurrentPeriodHasChanged = toSet.recurrentPeriod!.index !=
        passedRecurrentRecordPattern!.recurrentPeriod!.index;
    // A custom interval can change (e.g. "every 3 months" -> "every 6 months")
    // without the RecurrentPeriod enum value itself changing.
    bool customIntervalHasChanged =
        toSet.recurrentPeriod == RecurrentPeriod.Custom &&
            (toSet.customIntervalValue !=
                    passedRecurrentRecordPattern!.customIntervalValue ||
                toSet.customIntervalUnit !=
                    passedRecurrentRecordPattern!.customIntervalUnit);
    // Compare the UTC timestamps
    bool startingDateHasChanged = toSet.utcDateTime.millisecondsSinceEpoch !=
        passedRecurrentRecordPattern!.utcDateTime.millisecondsSinceEpoch;
    return recurrentPeriodHasChanged ||
        customIntervalHasChanged ||
        startingDateHasChanged;
  }

  addOrUpdateRecurrentPattern({id}) async {
    _resolvePendingAmountExpression();
    _trimRecordTitle();

    // Assign wallet and transfer fields before creating the pattern
    if (ServiceConfig.walletsEnabled) {
      _updateTransferValue();
      record!.walletId = _selectedWallet?.id;
      record!.transferWalletId = _selectedDestinationWallet?.id;
    } else if (id == null) {
      // New recurrent pattern while wallets are disabled: silently assign the
      // default wallet. Existing patterns keep their wallet assignment.
      final activeProfileId = ProfileService.instance.activeProfileId;
      record!.walletId =
          (await database.getDefaultWalletForProfile(activeProfileId))?.id;
    }
    if (id == null) {
      _appendTransferNoteToDescription();
    }
    // Create a new recurrent pattern from the updated record
    RecurrentRecordPattern recordPattern = RecurrentRecordPattern.fromRecord(
      record!,
      recurrentPeriod!,
      id: id,
      utcEndDate: localDisplayEndDate?.toUtc(),
      customIntervalValue: recurrentPeriod == RecurrentPeriod.Custom
          ? _customIntervalValue
          : null,
      customIntervalUnit: recurrentPeriod == RecurrentPeriod.Custom
          ? _customIntervalUnit
          : null,
    );
    recordPattern.tags =
        _selectedTags; // Assign selected tags to the recurrent pattern
    if (id != null) {
      // Preserve utcLastUpdate from the existing pattern so that
      // generateRecurrentRecordsFromDateTime does not regenerate all records
      // from the start date (which would create duplicates and ignore the last
      // update position).
      final existingPattern = await database.getRecurrentRecordPattern(id);
      if (existingPattern != null) {
        recordPattern.utcLastUpdate = existingPattern.utcLastUpdate;
      }
      // Always use the current time to delete future records, not the pattern's
      // start date. Using the start date would delete all past historical records.
      final now = DateTime.now().toUtc();
      if (recurrentPeriodHasBeenUpdated(recordPattern)) {
        await database.deleteFutureRecordsByPatternId(id, now);
        await database.deleteRecurrentRecordPatternById(id);
        await database.addRecurrentRecordPattern(recordPattern);
      } else {
        await database.deleteFutureRecordsByPatternId(id, now);
        await database.updateRecordPatternById(id, recordPattern);
      }
    } else {
      await database.addRecurrentRecordPattern(recordPattern);
    }
    await _refreshTransferRatesIfCustomRate();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _openTagSelectionDialog() async {
    dismissInAppKeyboard();
    if (ServiceConfig.isPremium) {
      final selectedTags = await Navigator.push<Set<String>>(
        context,
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => TagSelectionDialog(
            initialSelectedTags: _selectedTags,
          ),
        ),
      );

      if (selectedTags != null) {
        _logger.debug(
            'Tag selection applied: ${selectedTags.length} tags selected');
        setState(() {
          _selectedTags = selectedTags;
        });
      }
    } else {
      _logger.debug('Tag selection blocked: not a premium user');
      goToPremiumSplashScreen();
    }
  }

  AppBar _getAppBar() {
    final bgColor = Theme.of(context).colorScheme.secondaryContainer;
    final fgColor = Theme.of(context).colorScheme.onSecondaryContainer;
    return AppBar(
        backgroundColor: bgColor,
        foregroundColor: fgColor,
        leading: BackButton(onPressed: () => Navigator.pop(context)),
        title: Text(
          readOnly ? 'View record'.i18n : 'Edit record'.i18n,
        ),
        actions: <Widget>[
          if (widget.passedRecord != null &&
              !readOnly &&
              !isTransferFlow &&
              record?.id != null &&
              record?.category != null &&
              record?.isRefund != true &&
              record!.value != null &&
              record!.value != 0 &&
              _refundsLoaded &&
              _remainingRefundableDefault > 1e-6)
            IconButton(
              icon: Semantics(
                identifier: "create-refund-button",
                child: const Icon(Icons.replay_rounded),
              ),
              tooltip: 'Create refund'.i18n,
              onPressed: _openCreateRefund,
            ),
          Visibility(
              visible: (widget.passedRecord != null ||
                      widget.passedRecurrentRecordPattern != null) &&
                  !readOnly,
              child: IconButton(
                  icon: Semantics(
                      identifier: "delete-button",
                      child: const Icon(Icons.delete)),
                  tooltip: 'Delete'.i18n,
                  onPressed: () async {
                    if (widget.passedRecord != null &&
                        !record!.isRefund &&
                        _linkedRefunds.isNotEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text("Delete linked refunds first".i18n),
                        ),
                      );
                      return;
                    }
                    AlertDialogBuilder deleteDialog =
                        AlertDialogBuilder("Critical action".i18n)
                            .addTrueButtonName("Yes".i18n)
                            .addFalseButtonName("No".i18n);
                    if (widget.passedRecord != null) {
                      deleteDialog = deleteDialog.addSubtitle(
                          "Do you really want to delete this record?".i18n);
                    } else {
                      deleteDialog = deleteDialog.addSubtitle(
                          "Do you really want to delete this recurrent record?"
                              .i18n);
                    }
                    var continueDelete = await showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return deleteDialog.build(context);
                        });
                    if (continueDelete) {
                      if (widget.passedRecord != null) {
                        await database.deleteRecordById(record!.id);
                        final restoreAmount =
                            PreferencesUtils.getOrDefault<bool>(
                                ServiceConfig.sharedPreferences!,
                                PreferencesKeys.restoreAmountOnDelete)!;
                        if (!restoreAmount &&
                            record!.walletId != null &&
                            record!.value != null) {
                          final wallet =
                              await database.getWalletById(record!.walletId!);
                          if (wallet != null) {
                            wallet.initialAmount += record!.value!;
                            await database.updateWallet(wallet.id!, wallet);
                          }
                        }
                      } else {
                        String patternId =
                            widget.passedRecurrentRecordPattern!.id!;
                        // Use the current UTC time when deleting future records
                        await database.deleteFutureRecordsByPatternId(
                            patternId, DateTime.now().toUtc());
                        await database
                            .deleteRecurrentRecordPatternById(patternId);
                      }
                      Navigator.pop(context);
                    }
                  })),
        ]);
  }

  Future<void> _loadRefundInfo() async {
    final current = record;
    if (current?.id == null) return;
    final profileId = current!.profileId ?? ProfileService.instance.activeProfileId;
    final allRecords = await database.getAllRecords(profileId: profileId);
    final wallets = ServiceConfig.walletsEnabled
        ? await database.getAllWallets(profileId: profileId)
        : <Wallet>[];
    final walletMap = buildWalletCurrencyMap(wallets);
    final refunds = current.isRefund
        ? const <Record>[]
        : linkedRefundsFor(current.id, allRecords);
    final refunded = current.isRefund
        ? 0.0
        : refundedTotalInDefaultCurrency(
            current.id,
            allRecords,
            walletMap,
          );
    final remaining = current.isRefund
        ? 0.0
        : remainingRefundableInDefaultCurrency(
            current,
            allRecords,
            walletMap,
          );
    if (!mounted) return;
    setState(() {
      _linkedRefunds = refunds;
      _refundedTotalDefault = refunded;
      _remainingRefundableDefault = remaining;
      _refundsLoaded = true;
    });
  }

  Future<void> _openCreateRefund() async {
    final current = record;
    if (current?.id == null) return;
    final persisted = await database.getRecordById(current!.id!) ?? current;
    if (!mounted) return;
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => RefundRecordPage(originalRecord: persisted),
      ),
    );
    if (created == true) {
      await _loadRefundInfo();
    }
  }

  String _formatStatusAmount(double value) {
    final currency = getDefaultCurrency();
    return currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(value, currency)
        : getCurrencyValueString(value);
  }

  Widget _createRefundStatusCard() {
    if (!_refundsLoaded || _linkedRefunds.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          const Icon(Icons.replay_rounded, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "Refunded: %s".i18n.fill([_formatStatusAmount(_refundedTotalDefault)]),
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> _validateRefundConstraints() async {
    final current = record;
    if (current == null) return true;
    final profileId = current.profileId ?? ProfileService.instance.activeProfileId;
    final allRecords = await database.getAllRecords(profileId: profileId);
    final wallets = ServiceConfig.walletsEnabled
        ? await database.getAllWallets(profileId: profileId)
        : <Wallet>[];
    final walletMap = buildWalletCurrencyMap(wallets);
    if (current.isRefund) {
      final originalId = current.refundOfRecordId;
      if (originalId == null) return true;
      final original = await database.getRecordById(originalId);
      if (original == null) return true;
      final remaining = remainingRefundableInDefaultCurrency(
        original,
        allRecords,
        walletMap,
        excludeRefundId: current.id,
      );
      final newAmount = magnitudeInDefaultCurrency(current, walletMap);
      if (newAmount > remaining + 1e-6) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Refund amount exceeds remaining amount".i18n),
            ),
          );
        }
        return false;
      }
      return true;
    }
    if (current.id != null) {
      final refunded =
          refundedTotalInDefaultCurrency(current.id, allRecords, walletMap);
      final newAmount = magnitudeInDefaultCurrency(current, walletMap);
      if (newAmount + 1e-6 < refunded) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "Cannot reduce amount below already refunded total".i18n,
              ),
            ),
          );
        }
        return false;
      }
    }
    return true;
  }

  Widget _getForm() {
    return Container(
      margin: EdgeInsets.only(bottom: 80),
      child: Form(
        key: _formKey,
        child: Column(children: [
          _createAmountCard(),
          _createRefundStatusCard(),
          Divider(height: 1),
          _createTitleCard(),
          Divider(height: 1),
          _createCategoryCard(),
          Divider(height: 1),
          if (ServiceConfig.walletsEnabled) ...[
            _createWalletCard(),
            _createReceivedAmountCard(),
            Divider(height: 1),
          ],
          _createDateAndRepeatCard(),
          Divider(height: 1),
          _createTagsSection(),
          Divider(height: 1),
          _createAddNoteCard(),
        ]),
      ),
    );
  }

  Widget _createTagsSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 40,
                child: Center(
                  child: Icon(
                    Icons.label_outline,
                    size: 28,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (readOnly && _selectedTags.isEmpty)
                Expanded(
                  child: Container(
                    margin: EdgeInsets.fromLTRB(20, 10, 10, 10),
                    child: Text(
                      "No tags applied.".i18n,
                      style: TextStyle(
                        fontSize: 18,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                ),
              if (!readOnly && _selectedTags.isEmpty)
                Expanded(
                  child: InkWell(
                    onTap: _openTagSelectionDialog,
                    child: Container(
                      margin: EdgeInsets.fromLTRB(20, 10, 10, 10),
                      width: double.infinity,
                      child: Text(
                        "Add tags".i18n,
                        style: TextStyle(
                          fontSize: 18,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_selectedTags.isNotEmpty)
                Flexible(
                  child: Container(
                    margin: EdgeInsets.fromLTRB(20, 10, 10, 10),
                    child: Wrap(
                      spacing: 8.0,
                      runSpacing: 4.0,
                      children: [
                        ..._selectedTags.map((tag) {
                          return TagChip(
                            labelText: tag,
                            isSelected: true,
                            onSelected: readOnly
                                ? null
                                : (selected) {
                                    setState(() {
                                      _selectedTags.remove(tag);
                                      _suggestedTags.add(tag);
                                    });
                                  },
                          );
                        }).toList(),
                        if (!readOnly)
                          TagChip(
                            labelText: "+",
                            isSelected: false,
                            onSelected: (selected) {
                              _openTagSelectionDialog();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (!readOnly && _suggestedTags.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.only(left: 60, bottom: 6),
              child: _createSuggestedTagsChips(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _createSuggestedTagsChips() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("Suggested tags".i18n,
            style: TextStyle(fontSize: 14, color: Colors.grey[600])),
        SizedBox(height: 5),
        Wrap(
          spacing: 8.0,
          runSpacing: 4.0,
          children: [
            ..._suggestedTags.map((tag) {
              return TagChip(
                labelText: tag,
                isSelected: _selectedTags.contains(tag),
                onSelected: readOnly
                    ? null
                    : (selected) {
                        setState(() {
                          if (selected) {
                            _selectedTags.add(tag);
                            _suggestedTags.remove(tag);
                          } else {
                            _selectedTags.remove(tag);
                          }
                        });
                      },
              );
            }).toList()
          ],
        ),
      ],
    );
  }

  isARecurrentPattern() {
    return recurrentPeriod != null && record?.recurrencePatternId == null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _getAppBar(),
      resizeToAvoidBottomInset: false,
      body: ValueListenableBuilder<double>(
        valueListenable: inAppKeyboardHeight,
        builder: (context, kbHeight, _) => SingleChildScrollView(
          padding: EdgeInsets.only(
            bottom:
                kbHeight + bottomBarClearance(context) + bottomBarFabSpace,
          ),
          child: _getForm(),
        ),
      ),
      floatingActionButton: readOnly
          ? null
          : ValueListenableBuilder<double>(
              valueListenable: inAppKeyboardHeight,
              builder: (context, kbHeight, child) => Padding(
                padding: EdgeInsets.only(bottom: kbHeight),
                child: child,
              ),
              child: FloatingActionButton(
                heroTag: null,
                onPressed: () async {
                  _resolvePendingAmountExpression();
                  _applyEmptyAmountAsZero();
                  if (_formKey.currentState!.validate()) {
                    if (isARecurrentPattern()) {
                      String? recurrentPatternId;
                      if (passedRecurrentRecordPattern != null) {
                        recurrentPatternId =
                            this.passedRecurrentRecordPattern!.id;
                      }
                      await addOrUpdateRecurrentPattern(
                        id: recurrentPatternId,
                      );
                    } else {
                      await addOrUpdateRecord();
                    }
                  }
                },
                tooltip: 'Save'.i18n,
                child: Semantics(
                    identifier: 'save-button', child: const Icon(Icons.save)),
              ),
            ),
    );
  }
}
