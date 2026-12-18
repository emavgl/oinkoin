import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/record.dart';

/// Refund/payback helpers.
///
/// A refund is a normal record that points at an original movement through
/// [Record.refundOfRecordId]. It keeps the original category, may land in a
/// different wallet, and stores the opposite cash-flow sign. The original is
/// never modified.

/// All refund records linked to [originalId].
List<Record> linkedRefundsFor(
  String? originalId,
  Iterable<Record?> allRecords,
) {
  if (originalId == null) return const [];
  return allRecords
      .whereType<Record>()
      .where((record) => record.refundOfRecordId == originalId)
      .toList();
}

/// Ids of originals that have at least one linked refund.
Set<String> refundedOriginalIds(Iterable<Record?> records) => records
    .whereType<Record>()
    .map((record) => record.refundOfRecordId)
    .whereType<String>()
    .toSet();

/// Whether [record] must be excluded from the forecast: refund movements are
/// noise, and so is the original movement they settle.
bool isExcludedFromForecast(Record? record, Set<String> refundedOriginals) {
  if (record == null) return false;
  if (record.isRefund) return true;
  return record.id != null && refundedOriginals.contains(record.id);
}

/// Opposite cash-flow sign for a refund of [original].
///
/// An expense (negative) is refunded with a positive value; an income
/// (positive) is reversed with a negative value.
int refundSignFor(Record original) =>
    (original.value ?? 0) < 0 ? 1 : -1;

/// Absolute value of [record] in the default currency, falling back to the raw
/// value when no conversion is configured.
double magnitudeInDefaultCurrency(
  Record record,
  Map<int, String?> walletCurrencyMap,
) =>
    convertRecordValueToDefaultCurrency(record, walletCurrencyMap).abs();

/// Total already refunded for [originalId], expressed in the default currency.
/// [excludeRefundId] lets validation while editing a refund ignore itself.
double refundedTotalInDefaultCurrency(
  String? originalId,
  Iterable<Record?> allRecords,
  Map<int, String?> walletCurrencyMap, {
  String? excludeRefundId,
}) {
  return linkedRefundsFor(originalId, allRecords)
      .where((refund) => refund.id != excludeRefundId)
      .fold<double>(
        0.0,
        (sum, refund) =>
            sum + magnitudeInDefaultCurrency(refund, walletCurrencyMap),
      );
}

/// Remaining amount that can still be refunded for [original], in the default
/// currency (or raw when no default currency/conversion is available).
double remainingRefundableInDefaultCurrency(
  Record original,
  Iterable<Record?> allRecords,
  Map<int, String?> walletCurrencyMap, {
  String? excludeRefundId,
}) {
  final originalAmount = magnitudeInDefaultCurrency(original, walletCurrencyMap);
  final refunded = refundedTotalInDefaultCurrency(
    original.id,
    allRecords,
    walletCurrencyMap,
    excludeRefundId: excludeRefundId,
  );
  final remaining = originalAmount - refunded;
  return remaining < 0 ? 0.0 : remaining;
}

/// Converts an amount expressed in the default currency into [currency],
/// falling back to [amount] when no conversion is available.
double convertDefaultAmountToCurrency(double amount, String? currency) {
  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency == null ||
      defaultCurrency.isEmpty ||
      currency == null ||
      currency.isEmpty ||
      currency == defaultCurrency) {
    return amount;
  }
  final converted = convertAmount(amount, defaultCurrency, currency);
  return converted != null && converted.isFinite ? converted : amount;
}

/// Converts an entered amount in [currency] to the default currency, falling
/// back to [amount] when no conversion is available.
double convertCurrencyAmountToDefault(double amount, String? currency) {
  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency == null ||
      defaultCurrency.isEmpty ||
      currency == null ||
      currency.isEmpty ||
      currency == defaultCurrency) {
    return amount;
  }
  final converted = convertAmount(amount, currency, defaultCurrency);
  return converted != null && converted.isFinite ? converted : amount;
}
