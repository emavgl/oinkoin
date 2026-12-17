import 'package:flutter/material.dart';
import 'package:piggybank/components/record_subtitle.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/records-per-day.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/edit-record-page.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/services/transfer-icon-service.dart';

import '../../components/category_icon_circle.dart';
import '../../services/database/database-interface.dart';
import '../../settings/constants/record-subtitle-options.dart';

class RecordsPerDayCard extends StatefulWidget {
  /// RecordsCard renders a MovementPerDay object as a Card
  /// The card contains an header with date and the balance of the day
  /// and a body, containing the list of movements included in the MovementsPerDay object
  /// refreshParentMovementList is a callback method called every time the card may change
  /// for example, from the deletion of a record or the editing of the record.
  /// The callback should re-fetch the newest version of the records list from the database and rebuild the card

  final Function? onListBackCallback;
  final RecordsPerDay _movementDay;
  final Map<int, String?> walletCurrencyMap;
  final bool isSelectMode;
  final Set<String> selectedRecordIds;
  final void Function(String)? onRecordLongPressed;
  final void Function(String)? onRecordTapped;

  /// Called with the day's date when the date header is tapped (e.g. to
  /// start a new entry pre-dated to that day). Null means no action.
  final void Function(DateTime date)? onDateTapped;

  const RecordsPerDayCard(this._movementDay,
      {this.onListBackCallback,
      this.walletCurrencyMap = const {},
      this.isSelectMode = false,
      this.selectedRecordIds = const {},
      this.onRecordLongPressed,
      this.onRecordTapped,
      this.onDateTapped});

  @override
  _RecordsPerDayCardState createState() => _RecordsPerDayCardState();
}

class _RecordsPerDayCardState extends State<RecordsPerDayCard>
    with AutomaticKeepAliveClientMixin {
  final _titleFontStyle = const TextStyle(fontSize: 18.0);
  final _currencyFontStyle =
      const TextStyle(fontSize: 18.0, fontWeight: FontWeight.normal);

  List<RecordSubtitleField> _subtitleFields = const [];
  String _subtitleSeparator = recordSubtitleSeparators[defaultRecordSubtitleSeparator]!;
  int? _noteMaxLines;
  Set<RecordSubtitleField> _newLineFields = const {};
  Map<int, Wallet> _walletsById = {};
  final DatabaseInterface _database = ServiceConfig.database;

  @override
  bool get wantKeepAlive => true;

  /// Effective wallet→currency map: uses the passed-in map when non-empty,
  /// otherwise falls back to each wallet's own currency from _walletsById.
  Map<int, String?> get _effectiveCurrencyMap {
    if (widget.walletCurrencyMap.isNotEmpty) return widget.walletCurrencyMap;
    final defaultCurrency = getDefaultCurrency();
    return {
      for (final entry in _walletsById.entries)
        entry.key:
            (entry.value.currency != null && entry.value.currency!.isNotEmpty)
                ? entry.value.currency
                : defaultCurrency,
    };
  }

  @override
  void initState() {
    super.initState();
    _loadWallets();
  }

  void _loadPreferences() {
    final prefs = ServiceConfig.sharedPreferences!;
    _subtitleFields = RecordSubtitleSettings.visibleFields(prefs);
    _subtitleSeparator = RecordSubtitleSettings.separator(prefs);
    _noteMaxLines = RecordSubtitleSettings.noteMaxLines(prefs);
    _newLineFields = RecordSubtitleSettings.newLineFields(prefs);
  }

  Future<void> _loadWallets() async {
    if (!ServiceConfig.walletsEnabled) {
      if (mounted && _walletsById.isNotEmpty) {
        setState(() {
          _walletsById = {};
        });
      }
      return;
    }
    final wallets = await _database.getAllWallets(
        profileId: ProfileService.instance.activeProfileId);
    if (!mounted) return;
    setState(() {
      _walletsById = {
        for (final w in wallets)
          if (w.id != null) w.id!: w
      };
    });
  }

  Color? _amountColor(Record record) =>
      getRecordAmountColor(record, Theme.of(context).brightness);

  Widget _buildRecordAmountWidget(Record record) {
    final wallet =
        record.walletId != null ? _walletsById[record.walletId] : null;

    final effectiveMap = _effectiveCurrencyMap;
    // For destination-view copies, the received amount is in the destination
    // wallet's currency, so look up transferWalletId instead of walletId.
    final currencyWalletId = recordCurrencyWalletId(record);
    final recordCurrency = currencyWalletId != null
        ? effectiveMap[currencyWalletId]
        : wallet?.currency;

    final color = _amountColor(record);
    final style = color != null
        ? _currencyFontStyle.copyWith(color: color)
        : _currencyFontStyle;

    // No currency info at all — fall back to plain number
    final Widget content;
    final transferContent = buildTransferAmountWidget(record, effectiveMap,
        mainStyle: style);
    if (transferContent != null) {
      content = transferContent;
    } else if (recordCurrency == null || recordCurrency.isEmpty) {
      content = Text(getCurrencyValueString(record.value), style: style);
    } else {
      content = buildAmountWithCurrencyWidget(record.value!, recordCurrency,
          mainStyle: style,
          brightness: Theme.of(context).brightness,
          neutralColor: color == null);
    }

    return ValueListenableBuilder<bool>(
      valueListenable: ServiceConfig.privacyModeHiddenNotifier,
      builder: (context, hidden, _) =>
          hidden ? obscuredAmountTextWidget(style) : content,
    );
  }

  bool _dayHasMixedCurrencies(List<Record?> records) {
    final effectiveMap = _effectiveCurrencyMap;
    final currencies = <String?>{};
    for (final r in records) {
      if (r == null) continue;
      final c = effectiveMap[recordCurrencyWalletId(r)];
      if (c != null && c.isNotEmpty) {
        currencies.add(c);
        if (currencies.length > 1) return true;
      }
    }
    return currencies.length > 1;
  }

  double _dayBalanceNumeric() {
    final records = balanceRelevantRecords(widget._movementDay.records ?? []);
    if (records.isEmpty) return 0.0;
    final effectiveMap = _effectiveCurrencyMap;
    if (!_dayHasMixedCurrencies(records)) {
      return computeConvertedTotal(records, effectiveMap).total;
    }
    final defaultCurrency = getDefaultCurrency();
    if (defaultCurrency != null) {
      return computeTotalInCurrency(records, effectiveMap, defaultCurrency)
          .total;
    }
    return computeConvertedTotal(records, effectiveMap).total;
  }

  String _formatDayBalance() {
    final records = balanceRelevantRecords(widget._movementDay.records ?? []);
    // A day made up entirely of internal transfers has nothing to sum into a
    // meaningful balance — leave the header blank rather than show 0.
    if (records.isEmpty) return '';

    final effectiveMap = _effectiveCurrencyMap;
    final allSameCurrency = !_dayHasMixedCurrencies(records);

    if (allSameCurrency) {
      final result = computeConvertedTotal(records, effectiveMap);
      if (result.currency != null && result.currency!.isNotEmpty) {
        return formatAmountWithCurrency(result.total, result.currency!);
      }
      final defaultCurrency = getDefaultCurrency();
      if (defaultCurrency != null && defaultCurrency.isNotEmpty) {
        return formatAmountWithCurrency(result.total, defaultCurrency);
      }
      return getCurrencyValueString(result.total);
    } else {
      // Mixed currencies — show only in default currency
      final defaultCurrency = getDefaultCurrency();
      if (defaultCurrency != null) {
        final result =
            computeTotalInCurrency(records, effectiveMap, defaultCurrency);
        return formatCurrencyAmount(result.total, defaultCurrency);
      }
      return formatRecordsTotalResult(
          computeConvertedTotal(records, effectiveMap));
    }
  }

  Widget _buildMovements() {
    /// Returns a ListView with all the movements contained in the MovementPerDay object
    return ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        shrinkWrap: true,
        itemCount: widget._movementDay.records!.length,
        separatorBuilder: (context, index) {
          return Divider(
            thickness: 0.5,
            endIndent: 10,
            indent: 10,
          );
        },
        padding: const EdgeInsets.all(6.0),
        itemBuilder: /*1*/ (context, i) {
          return _buildMovementRow(widget._movementDay.records![i]!);
        });
  }

  Widget _buildLeading(Record movement, bool isSelected) {
    final transferIcon = TransferIconService.icon;
    final transferEmoji = TransferIconService.iconEmoji;
    final isUncategorizedTransfer = movement.isTransfer && movement.category == null;
    final base = CategoryIconCircle(
      iconEmoji: isUncategorizedTransfer
          ? transferEmoji
          : movement.category?.iconEmoji,
      iconDataFromDefaultIconSet: isUncategorizedTransfer
          ? transferIcon
          : movement.category?.icon ?? Icons.swap_horiz,
      backgroundColor: isUncategorizedTransfer
          ? TransferIconService.color
          : movement.category?.color,
      overlayIcon: movement.recurrencePatternId != null ? Icons.repeat : null,
      topOverlayIcon: movement.isTransfer && movement.category != null &&
              transferEmoji == null
          ? transferIcon
          : null,
      topOverlayEmoji: movement.isTransfer && movement.category != null
          ? transferEmoji
          : null,
      topOverlayBackgroundColor: movement.isTransfer && movement.category != null
          ? TransferIconService.color
          : null,
    );
    if (!widget.isSelectMode) return base;
    return Stack(
      alignment: Alignment.center,
      children: [
        base,
        AnimatedOpacity(
          opacity: isSelected ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 150),
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.88),
            ),
            child: const Icon(Icons.check, color: Colors.white, size: 20),
          ),
        ),
      ],
    );
  }

  Widget _buildMovementRow(Record movement) {
    /// Returns a ListTile rendering the single movement row

    final isSelected = widget.isSelectMode &&
        movement.id != null &&
        widget.selectedRecordIds.contains(movement.id);
    final canSelect = !movement.isFutureRecord && movement.id != null;
    final Widget? subtitle = _buildSubtitle(movement);

    final listTile = ListTile(
      onTap: widget.isSelectMode && canSelect
          ? () => widget.onRecordTapped?.call(movement.id!)
          : !widget.isSelectMode
              ? () async {
                  // Destination-view copies carry a modified value (received
                  // amount, not original) — always edit the canonical DB record.
                  final recordToEdit =
                      movement.isDestinationTransferView && movement.id != null
                          ? (await _database.getRecordById(movement.id!)) ??
                              movement
                          : movement;
                  await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (context) => EditRecordPage(
                                passedRecord: recordToEdit,
                                readOnly: movement.isFutureRecord,
                              )));
                  if (widget.onListBackCallback != null)
                    await widget.onListBackCallback!();
                }
              : null,
      onLongPress:
          widget.isSelectMode || movement.isFutureRecord || movement.id == null
              ? null
              : () => widget.onRecordLongPressed?.call(movement.id!),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _titleFor(movement),
            style: _titleFontStyle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: subtitle,
            ),
        ],
      ),
      trailing: _buildRecordAmountWidget(movement),
      leading: _buildLeading(movement, isSelected),
    );

    Widget result = Container(
      color: isSelected
          ? Theme.of(context)
              .colorScheme
              .primaryContainer
              .withValues(alpha: 0.4)
          : null,
      child: listTile,
    );

    // Apply reduced opacity for future records
    if (movement.isFutureRecord) {
      return Opacity(
        opacity: 0.5,
        child: result,
      );
    }

    return result;
  }

  String? _walletNameFor(Record movement) {
    if (!ServiceConfig.walletsEnabled ||
        movement.isFutureRecord ||
        movement.walletId == null ||
        !_walletsById.containsKey(movement.walletId)) {
      return null;
    }
    if (movement.isTransfer &&
        movement.transferWalletId != null &&
        _walletsById.containsKey(movement.transferWalletId)) {
      return "${_walletsById[movement.walletId]!.name} → "
          "${_walletsById[movement.transferWalletId]!.name}";
    }
    return _walletsById[movement.walletId]!.name;
  }

  /// The time of day, or null when the record has no explicit time.
  ///
  /// Midnight is the app's representation of a record without a time (see
  /// EditRecordPage), so old date-only records don't show "00:00".
  String? _timeLabelFor(Record movement) {
    final local = movement.localDateTime;
    if (local.hour == 0 && local.minute == 0) return null;
    return TimeOfDay.fromDateTime(local).format(context);
  }

  String _titleFor(Record movement) {
    return movement.title == null || movement.title!.trim().isEmpty
        ? movement.category?.name ?? "Transfer".i18n
        : movement.title!;
  }

  String? _categoryNameFor(Record movement) {
    final name = movement.category?.name;
    if (name == null || name.isEmpty) return null;
    // The category is already used as the title when the record has no title.
    if (movement.title == null || movement.title!.trim().isEmpty) return null;
    return name;
  }

  Widget? _buildSubtitle(Record movement) {
    final visibleFields = _subtitleFields;
    if (visibleFields.isEmpty) return null;
    final time = _timeLabelFor(movement);
    final category = _categoryNameFor(movement);
    final wallet = _walletNameFor(movement);
    final tags = movement.tags.toList();
    final description = movement.description?.trim();
    final note = description == null || description.isEmpty ? null : description;

    final hasContent = visibleFields.any((field) => switch (field) {
          RecordSubtitleField.time => time != null,
          RecordSubtitleField.category => category != null,
          RecordSubtitleField.wallet => wallet != null,
          RecordSubtitleField.tags => tags.isNotEmpty,
          RecordSubtitleField.note => note != null,
        });
    if (!hasContent) return null;

    return RecordSubtitle(
      fields: visibleFields,
      separator: _subtitleSeparator,
      textStyle: TextStyle(
        fontSize: 14.0,
        color: Theme.of(context).textTheme.bodySmall?.color,
      ),
      time: time,
      category: category,
      wallet: wallet,
      tags: tags,
      note: note,
      noteMaxLines: _noteMaxLines,
      newLineFields: _newLineFields,
    );
  }

  /// Day header (day number plus weekday/month). Tapping it starts a new
  /// entry pre-dated to that day when [RecordsPerDayCard.onDateTapped] is set.
  Widget _buildDateHeader() {
    final content = Row(
      children: [
        Text(
          widget._movementDay.dateTime!.day.toString(),
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 0, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(extractWeekdayString(widget._movementDay.dateTime!),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.right),
                Text(
                    extractMonthString(widget._movementDay.dateTime!) +
                        ' ' +
                        extractYearString(widget._movementDay.dateTime!),
                    style: TextStyle(fontSize: 13),
                    textAlign: TextAlign.right)
              ],
            ))
      ],
    );
    final onDateTapped = widget.onDateTapped;
    if (onDateTapped == null) return content;
    return InkWell(
      onTap: () => onDateTapped(widget._movementDay.dateTime!),
      borderRadius: BorderRadius.circular(4),
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _loadPreferences();
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 5, 0, 5),
      child: Container(
          child: Column(
        children: <Widget>[
          Padding(
              padding: const EdgeInsets.fromLTRB(15, 8, 8, 0),
              child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildDateHeader(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 0, 22, 0),
                      child: ValueListenableBuilder<bool>(
                        valueListenable: ServiceConfig.privacyModeHiddenNotifier,
                        builder: (context, hidden, _) {
                          final dayBalance = _formatDayBalance();
                          final style = TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.normal,
                              color: getAmountColor(_dayBalanceNumeric(),
                                  Theme.of(context).brightness));
                          // Transfer-only days have no balance; keep them blank.
                          if (hidden && dayBalance.isNotEmpty) {
                            return obscuredAmountTextWidget(style);
                          }
                          return Text(
                            dayBalance,
                            style: style,
                            overflow: TextOverflow.ellipsis,
                          );
                        },
                      ),
                    )
                  ])),
          new Divider(
            thickness: 0.5,
          ),
          _buildMovements(),
        ],
      )),
    );
  }
}
