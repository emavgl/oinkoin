import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/model.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:timezone/timezone.dart' as tz;

import '../helpers/datetime-utility-functions.dart';

class Record extends Model {
  /// Stable identity of the record, preserved across backups. Uuid v4.
  String? id;
  double? value;
  String? title;
  String? description;
  Category? category;
  Set<String> tags = {};

  DateTime utcDateTime;
  String? timeZoneName;

  String? recurrencePatternId;

  /// Id of the original record this movement refunds/offsets, or null for a
  /// normal movement. A refund keeps the original category but stores the
  /// opposite cash-flow sign and may land in a different wallet.
  String? refundOfRecordId;

  int? walletId;
  int? transferWalletId;
  double? transferValue;
  int? profileId;
  int aggregatedValues =
      1; // internal variables - used to identified an aggregated records (statistics)

  // Flag to indicate if this is a future record (not persisted to database)
  bool isFutureRecord = false;

  // Transient: true when this copy represents the destination wallet's view of
  // a transfer (value = received amount in the destination wallet's currency;
  // walletId stays the source wallet, transferWalletId the destination).
  // Not persisted.
  bool isDestinationTransferView = false;

  // Transient: preserves the sent amount when value is replaced by the
  // received amount in a destination-only wallet view. Not persisted.
  double? sourceTransferValue;

  // Transient: true when a transfer record is shown in a wallet-filtered
  // view that includes only one of its two wallets (source or destination),
  // not both. In that case the amount should be colored by sign like a
  // normal record (value is already signed for that side's perspective)
  // instead of the neutral color transfers get when both sides - or no
  // wallet filter at all - are visible. Not persisted.
  bool isSingleSideTransferView = false;

  // Transient: integer id this record had inside a pre-UUID backup file. Set
  // only while importing such a backup, to remap its `record_tag_associations`
  // onto the new uuids. Never persisted.
  int? legacyBackupId;

  // Transient: insertion order of the database row (`rowid`), read by the
  // record queries that expose it. Breaks ties between records sharing the
  // same datetime, since uuids are not monotonic. Never persisted.
  int? creationOrder;

  Record(
    this.value,
    this.title,
    this.category,
    this.utcDateTime, {
    this.id,
    this.description,
    this.recurrencePatternId,
    this.refundOfRecordId,
    this.timeZoneName,
    this.walletId,
    this.transferWalletId,
    this.transferValue,
    this.profileId,
    Set<String>? tags,
    this.isFutureRecord = false,
  }) {
    if (timeZoneName == null) {
      timeZoneName = ServiceConfig.localTimezone;
    }
    if (tags != null) {
      this.tags = tags;
    }
  }

  /// Deserialize from database
  static Record fromMap(Map<String, dynamic> map) {
    final int? utcMillis = map['datetime'];
    final utcDateTime =
        DateTime.fromMillisecondsSinceEpoch(utcMillis!, isUtc: true);

    String? timezone = map['timezone'];
    if (timezone == null) {
      timezone = ServiceConfig.localTimezone;
    }

    // Current databases and backups store a uuid. Backups written before the
    // uuid migration store an integer id, which is kept aside for tag
    // association remapping during a legacy import.
    final rawId = map['id'];

    return Record(
      map['value'],
      map['title'],
      map['category'],
      utcDateTime,
      timeZoneName: timezone,
      id: rawId is String ? rawId : null,
      description: map['description'],
      recurrencePatternId: map['recurrence_id'],
      refundOfRecordId: map['refund_of_record_id'] as String?,
      walletId: map['wallet_id'] as int?,
      transferWalletId: map['transfer_wallet_id'] as int?,
      transferValue: (map['transfer_value'] as num?)?.toDouble(),
      profileId: map['profile_id'] as int?,
      tags:
          map['tags'] != null ? (map['tags'] as String).split(',').toSet() : {},
    )
      ..legacyBackupId = rawId is int ? rawId : null
      ..creationOrder = map['creation_order'] as int?;
  }

  /// Serialize to database
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'value': value,
      'datetime': utcDateTime
          .millisecondsSinceEpoch, // this will be same as the original
      'timezone': timeZoneName,
      'category_name': category?.name,
      'category_type': category?.categoryType?.index,
      'description': description,
      'recurrence_id': recurrencePatternId,
      'refund_of_record_id': refundOfRecordId,
      'wallet_id': walletId,
      'transfer_wallet_id': transferWalletId,
      'transfer_value': transferValue,
      'profile_id': profileId,
    };
  }

  bool get isTransfer => transferWalletId != null;

  bool get isRefund => refundOfRecordId != null;

  /// Destination currency units received per source currency unit sent.
  /// Derived from the stored amounts so historical transfers keep their rate.
  double? get transferExchangeRate {
    final sent = (sourceTransferValue ?? value)?.abs();
    final received = transferValue;
    if (!isTransfer ||
        sent == null ||
        received == null ||
        !sent.isFinite ||
        !received.isFinite ||
        sent <= 0 ||
        received <= 0) {
      return null;
    }
    final rate = received / sent;
    return rate.isFinite && rate > 0 ? rate : null;
  }

  Record copyWith({
    String? id,
    double? value,
    String? title,
    String? description,
    Category? category,
    Set<String>? tags,
    DateTime? utcDateTime,
    String? timeZoneName,
    String? recurrencePatternId,
    String? refundOfRecordId,
    int? walletId,
    int? transferWalletId,
    double? transferValue,
    int? profileId,
    bool? isFutureRecord,
    bool? isDestinationTransferView,
    bool? isSingleSideTransferView,
    double? sourceTransferValue,
  }) {
    final copy = Record(
      value ?? this.value,
      title ?? this.title,
      category ?? this.category,
      utcDateTime ?? this.utcDateTime,
      id: id ?? this.id,
      description: description ?? this.description,
      recurrencePatternId: recurrencePatternId ?? this.recurrencePatternId,
      refundOfRecordId: refundOfRecordId ?? this.refundOfRecordId,
      timeZoneName: timeZoneName ?? this.timeZoneName,
      walletId: walletId ?? this.walletId,
      transferWalletId: transferWalletId ?? this.transferWalletId,
      transferValue: transferValue ?? this.transferValue,
      profileId: profileId ?? this.profileId,
      tags: tags ?? this.tags,
      isFutureRecord: isFutureRecord ?? this.isFutureRecord,
    );
    copy.isDestinationTransferView =
        isDestinationTransferView ?? this.isDestinationTransferView;
    copy.isSingleSideTransferView =
        isSingleSideTransferView ?? this.isSingleSideTransferView;
    copy.sourceTransferValue = sourceTransferValue ?? this.sourceTransferValue;
    copy.creationOrder = creationOrder;
    return copy;
  }

  Map<String, dynamic> toCsvMap({Map<int, String>? walletNames}) {
    final walletName =
        walletId != null ? (walletNames?[walletId] ?? '') : '';
    return {
      'title': title,
      'value': value,
      'datetime': localDateTime.toIso8601String(),
      'category_name': category?.name,
      'category_type':
          category?.categoryType?.index == 1 ? "Income" : "Expense",
      'description': description,
      'tags': tags.join(":"),
      'wallet': walletName,
    };
  }

  tz.TZDateTime get localDateTime {
    return createTzDateTime(utcDateTime, timeZoneName!);
  }

  tz.TZDateTime get dateTime => localDateTime;

  /// YYYYMMDD string for grouping/sorting
  String get date {
    return localDateTime.year.toString().padLeft(4, '0') +
        localDateTime.month.toString().padLeft(2, '0') +
        localDateTime.day.toString().padLeft(2, '0');
  }
}
