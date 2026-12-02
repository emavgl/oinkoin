import 'package:intl/intl.dart';
import 'package:piggybank/models/record.dart';

/// Loads the fresh set of records a statistics view should display.
///
/// Statistics pages work on a snapshot of the records passed by the caller.
/// When a record is edited or deleted from one of their record lists, the
/// snapshot must be rebuilt from the same source (e.g. the homepage filters)
/// so the list, charts and summary stay in sync with the database.
typedef RecordsLoader = Future<List<Record?>> Function();

class DateTimeSeriesRecord {
  DateTime? time;
  double value;

  DateTimeSeriesRecord(this.time, this.value);
}

class StringSeriesRecord {
  DateTime? timestamp;
  String? key;
  double value;
  DateFormat formatter;

  StringSeriesRecord(this.timestamp, this.value, this.formatter) {
    this.key = this.formatter.format(this.timestamp!);
  }

  StringSeriesRecordFromDateTimeSeriesRecord(
      DateTimeSeriesRecord dsr, DateFormat formatter) {
    this.timestamp = dsr.time;
    this.formatter = formatter;
    this.key = this.formatter.format(this.timestamp!);
    this.value = dsr.value;
  }
}

enum AggregationMethod { DAY, WEEK, MONTH, YEAR, NOT_AGGREGATED }

enum GroupByType { category, tag, wallet, records }
