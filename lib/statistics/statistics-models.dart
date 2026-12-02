import 'package:intl/intl.dart';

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

  /// Value already recorded in this bin (magnitude).
  double observedValue = 0;

  /// Estimated value for the part of the bin that has not happened yet
  /// (magnitude). Zero when the bin is fully observed.
  double forecastValue = 0;

  /// True when [forecastValue] comes from the forecast engine.
  bool hasForecast = false;

  StringSeriesRecord(this.timestamp, this.value, this.formatter) {
    this.key = this.formatter.format(this.timestamp!);
    this.observedValue = this.value;
  }

  StringSeriesRecordFromDateTimeSeriesRecord(
      DateTimeSeriesRecord dsr, DateFormat formatter) {
    this.timestamp = dsr.time;
    this.formatter = formatter;
    this.key = this.formatter.format(this.timestamp!);
    this.value = dsr.value;
    this.observedValue = dsr.value;
  }
}

enum AggregationMethod { DAY, WEEK, MONTH, YEAR, NOT_AGGREGATED }

enum GroupByType { category, tag, wallet, records }
