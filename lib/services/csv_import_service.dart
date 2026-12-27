import 'dart:math';

import 'package:csv/csv.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/csv_import_mapping.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/database/exceptions.dart';
import 'package:piggybank/services/logger.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';

/// Result of a CSV import operation.
class CsvImportResult {
  final int imported;
  final int skippedDuplicates;
  final int skippedErrors;
  final int totalRows;

  const CsvImportResult({
    required this.imported,
    required this.skippedDuplicates,
    required this.skippedErrors,
    required this.totalRows,
  });

  bool get isSuccess => imported > 0;
}

/// Preview generated from a CSV before import.
class CsvImportPreview {
  final Record? sampleRecord;
  final Map<String, String>? sampleCsvRow;
  final int totalParsableRows;
  final int unparseableRows;
  final List<String> uniqueCategories;
  final List<String> uniqueTags;
  final List<String> uniqueWallets;
  final DateTime? earliestDate;
  final DateTime? latestDate;
  final List<String> warnings;

  const CsvImportPreview({
    this.sampleRecord,
    this.sampleCsvRow,
    required this.totalParsableRows,
    required this.unparseableRows,
    required this.uniqueCategories,
    required this.uniqueTags,
    this.uniqueWallets = const [],
    this.earliestDate,
    this.latestDate,
    this.warnings = const [],
  });
}

/// Result of parsing a CSV string.
class CsvParseResult {
  final List<String> headers;
  final List<Map<String, String>> rows;

  const CsvParseResult(this.headers, this.rows);
}

/// Counts how many of the known date orders can read each value of a date
/// column, one value at a time.
///
/// Lets callers scan a large CSV in small batches instead of whole columns:
/// feed every value with [add], then read [format] once all rows are seen.
class DateFormatDetector {
  final List<int> _matches = List.filled(
    CsvImportService._dateOrders.length,
    0,
  );

  /// Adds one cell of the date column to the running counts.
  void add(String? value) {
    if (value == null) return;
    final dateStr = CsvImportService._splitDateTime(value.trim()).first;
    for (int i = 0; i < CsvImportService._dateOrders.length; i++) {
      final format = CsvImportService._dateOrders[i];
      if (CsvImportService._splitDate(dateStr, format) != null) {
        _matches[i]++;
      }
    }
  }

  /// The date order that read the most values added so far.
  ///
  /// Ties go to the first order in the list, which keeps the day first when
  /// the values do not tell day and month apart. Returns null when no value
  /// was a date.
  String? get format {
    final best = _matches.reduce(max);
    if (best == 0) return null;
    return CsvImportService._dateOrders[_matches.indexOf(best)];
  }
}

/// Service for parsing, mapping, and importing records from CSV data.
///
/// Mirrors the behaviour of `scripts/oinkoin_from_csv_importer.py` but imports
/// directly into the database using the same duplicate-handling logic as
/// [BackupService.importDataFromBackupFile].
class CsvImportService {
  static final _logger = Logger.withClass(CsvImportService);

  /// Supported date formats for parsing (ordered by likelihood).
  static const _dateFormats = [
    'yyyy-MM-dd HH:mm:ss',
    'dd/MM/yyyy HH:mm:ss',
    'MM/dd/yyyy HH:mm:ss',
    'dd-MM-yyyy HH:mm:ss',
    'dd.MM.yyyy HH:mm:ss',
    'yyyy/MM/dd HH:mm:ss',
    'yyyy-MM-dd',
    'dd/MM/yyyy',
    'MM/dd/yyyy',
    'dd-MM-yyyy',
    'dd.MM.yyyy',
    'yyyy/MM/dd',
    'yyyyMMdd',
  ];

  /// One format for each order of day, month and year in [_dateFormats].
  /// Separators do not matter when a date is split.
  static const _dateOrders = [
    'yyyy-MM-dd',
    'dd/MM/yyyy',
    'MM/dd/yyyy',
    'yyyyMMdd',
  ];

  // ---------------------------------------------------------------------------
  // Parsing
  // ---------------------------------------------------------------------------

  /// Parses raw CSV content into a [CsvParseResult] with header names and row maps.
  ///
  /// The [content] is assumed to be UTF-8 with an optional BOM prefix.
  /// Each row is a `Map<String, String>` keyed by the (trimmed) header name.
  static CsvParseResult parseCsv(String content) {
    _logger.debug('Parsing CSV content (${content.length} chars)');

    // Strip optional BOM
    if (content.startsWith('\uFEFF')) {
      content = content.substring(1);
    }

    // Normalise line endings so \r\n works with eol: '\n'
    content = content.replaceAll('\r\n', '\n');

    // Auto-detect delimiter from first 4096 chars
    final sniffSample = content.length > 4096
        ? content.substring(0, 4096)
        : content;
    final delimiter = _detectDelimiter(sniffSample);

    final codec = Csv(fieldDelimiter: delimiter, dynamicTyping: false);
    final List<List<dynamic>> raw = codec.decode(content);

    if (raw.isEmpty) {
      _logger.warning('CSV parsing produced 0 rows');
      return CsvParseResult([], []);
    }

    // Normalise headers — trim whitespace, use original case
    final headers = raw.first
        .map((h) => h.toString().trim())
        .where((h) => h.isNotEmpty)
        .toList();

    if (headers.isEmpty) {
      _logger.warning('CSV has no valid headers after normalisation');
      return CsvParseResult(headers, []);
    }
    _logger.debug('Found ${headers.length} headers: ${headers.join(", ")}');

    final rows = <Map<String, String>>[];
    int skippedEmpty = 0;
    for (int i = 1; i < raw.length; i++) {
      final row = raw[i];
      if (row.every((cell) => cell.toString().trim().isEmpty)) {
        skippedEmpty++;
        continue; // skip completely empty rows
      }
      final map = <String, String>{};
      for (int j = 0; j < headers.length; j++) {
        map[headers[j]] = j < row.length ? row[j].toString().trim() : '';
      }
      rows.add(map);
    }

    _logger.info(
      'Parsed ${rows.length} data rows ($skippedEmpty empty skipped) '
      'with ${headers.length} columns (delimiter: "${delimiter}")',
    );
    _logger.debug(
      'First row sample: ${rows.isNotEmpty ? rows.first.values.where((v) => v.isNotEmpty).join(" | ") : "<none>"}',
    );
    return CsvParseResult(headers, rows);
  }

  /// Heuristically detects the CSV delimiter from a sample.
  static String _detectDelimiter(String sample) {
    // Count occurrences of common delimiters
    final counts = <String, int>{',': 0, ';': 0, '\t': 0};
    for (final char in sample.split('')) {
      if (counts.containsKey(char)) {
        counts[char] = counts[char]! + 1;
      }
    }
    // Return the delimiter with the highest count, default to comma
    final best = counts.entries.reduce((a, b) => a.value > b.value ? a : b);
    return best.value > 0 ? best.key : ',';
  }

  // ---------------------------------------------------------------------------
  // Auto-mapping
  // ---------------------------------------------------------------------------

  /// Automatically maps CSV columns to Oinkoin fields using heuristics
  /// matching the Python script's logic.
  static CsvImportMapping autoMap(List<String> headers) {
    final lower = headers.map((h) => h.toLowerCase()).toList();

    String? findExact(List<String> candidates) {
      for (final c in candidates) {
        final idx = lower.indexOf(c);
        if (idx != -1) return headers[idx];
      }
      return null;
    }

    String? findContaining(List<String> candidates) {
      for (int i = 0; i < lower.length; i++) {
        for (final c in candidates) {
          if (lower[i].contains(c)) return headers[i];
        }
      }
      return null;
    }

    final mapping = CsvImportMapping(
      titleColumn: findExact(['title', 'name']),
      valueColumn: findContaining(['money', 'amount', 'value']),
      datetimeColumn: findContaining(['date', 'time', 'timestamp']),
      categoryColumn: findExact(['category', 'categoria']),
      descriptionColumn: findContaining(['description', 'note', 'memo']),
      tagsColumn: findContaining(['tags', 'tag', 'labels']),
      walletColumn: findContaining(['wallet', 'account']),
    );
    _logger.info(
      'Auto-mapped columns: '
      'title=${mapping.titleColumn ?? "<none>"} '
      'value=${mapping.valueColumn ?? "<none>"} '
      'datetime=${mapping.datetimeColumn ?? "<none>"} '
      'category=${mapping.categoryColumn ?? "<none>"} '
      'description=${mapping.descriptionColumn ?? "<none>"} '
      'tags=${mapping.tagsColumn ?? "<none>"} '
      'wallet=${mapping.walletColumn ?? "<none>"}',
    );
    return mapping;
  }

  // ---------------------------------------------------------------------------
  // Value parsing
  // ---------------------------------------------------------------------------

  /// Parses a monetary string value into a double.
  ///
  /// Handles currency symbols, thousand separators, and locale-aware decimal
  /// separators (period vs comma) by detecting which format the string uses.
  static double? parseMoney(String? value) {
    if (value == null) return null;
    final valStr = value.trim();
    if (valStr.isEmpty) return null;

    // Handle negative values in parentheses e.g. "(50.00)" — check BEFORE stripping
    if (valStr.startsWith('(') && valStr.endsWith(')')) {
      final inner = valStr.substring(1, valStr.length - 1).trim();
      final innerClean = inner.replaceAll(RegExp(r'[^\d,.\-]'), '');
      if (innerClean.isNotEmpty) {
        final parsed = parseMoney('-$innerClean');
        return parsed;
      }
      return null;
    }

    // Strip everything except digits, comma, period, and leading minus
    var clean = valStr.replaceAll(RegExp(r'[^\d,.\-]'), '');

    if (clean.isEmpty) return null;

    // Determine which is the decimal separator:
    // If both comma and period present, the one that appears last is decimal.
    if (clean.contains(',') && clean.contains('.')) {
      final lastComma = clean.lastIndexOf(',');
      final lastDot = clean.lastIndexOf('.');
      if (lastDot > lastComma) {
        // period is decimal → strip commas (thousands)
        clean = clean.replaceAll(',', '');
      } else {
        // comma is decimal → strip periods (thousands)
        clean = clean.replaceAll('.', '').replaceAll(',', '.');
      }
    } else if (clean.contains(',')) {
      // Only comma present
      // If it's at position -3 (e.g. "100,00"), treat as decimal
      if (clean.length - clean.lastIndexOf(',') <= 3 &&
          clean.indexOf(',') == clean.lastIndexOf(',')) {
        clean = clean.replaceAll(',', '.');
      } else {
        // Otherwise treat as thousands separator and remove
        clean = clean.replaceAll(',', '');
      }
    } else if (clean.contains('.')) {
      // Only period present — apply same heuristic as comma:
      // if there are >3 digits after the last period (e.g. "1.000"),
      // or multiple periods (e.g. "1.000.000"), treat as thousands
      // separator and remove; otherwise it's the decimal separator.
      if (clean.length - clean.lastIndexOf('.') > 3 ||
          clean.indexOf('.') != clean.lastIndexOf('.')) {
        clean = clean.replaceAll('.', '');
      }
      // Otherwise, period is already the decimal separator — leave as-is.
    }

    try {
      final result = double.parse(clean);
      _logger.debug('parseMoney: "$valStr" → $result');
      return result;
    } catch (e) {
      _logger.debug('parseMoney: "$valStr" failed to parse — $e');
      return null;
    }
  }

  /// Finds the date format that reads the most [values] of a date column.
  ///
  /// "03/04/2024" alone does not tell whether the day or the month comes
  /// first, but another row such as "03/25/2024" does. When formats read the
  /// same number of values, the first one in [_dateOrders] is returned.
  /// Returns null when no value is a date.
  static String? detectDateFormat(Iterable<String?> values) {
    final detector = DateFormatDetector();
    for (final value in values) {
      detector.add(value);
    }
    final format = detector.format;
    if (format != null) {
      _logger.debug('detectDateFormat: "$format"');
    }
    return format;
  }

  /// Parses a date/time string into UTC milliseconds-since-epoch.
  ///
  /// Supports ISO 8601, common slash/dash/dot date formats, Unix timestamps
  /// in seconds and milliseconds.
  ///
  /// [dateFormat] is the format of the whole column, see [detectDateFormat].
  /// It is tried before the others.
  static int? parseToMs(String? value, {String? dateFormat}) {
    if (value == null) return null;
    final valStr = value.trim();
    if (valStr.isEmpty) return null;

    // Try explicit date formats first (before plain number)
    for (final fmt in [?dateFormat, ..._dateFormats]) {
      final parsed = _tryParseFormat(valStr, fmt);
      if (parsed != null) {
        _logger.debug('parseToMs: "$valStr" → format "$fmt" → $parsed');
        return parsed;
      }
    }

    // Try plain number (Unix timestamp) after named formats
    final numVal = double.tryParse(valStr);
    if (numVal != null) {
      if (numVal < 10000000000) {
        final ms = (numVal * 1000).round();
        _logger.debug('parseToMs: "$valStr" → Unix seconds → $ms');
        return ms;
      } else {
        final ms = numVal.round();
        _logger.debug('parseToMs: "$valStr" → Unix ms → $ms');
        return ms;
      }
    }

    // Try ISO 8601
    final dt = DateTime.tryParse(valStr);
    if (dt != null) {
      // Interpret as local time in the user's timezone, then convert to UTC
      final location = tz.getLocation(ServiceConfig.localTimezone);
      final local = tz.TZDateTime(
        location,
        dt.year,
        dt.month,
        dt.day,
        dt.hour,
        dt.minute,
        dt.second,
        dt.millisecond,
      );
      final ms = local.toUtc().millisecondsSinceEpoch;
      _logger.debug('parseToMs: "$valStr" → ISO 8601 → $ms');
      return ms;
    }

    _logger.debug('parseToMs: "$valStr" → null (unrecognised format)');
    return null;
  }

  /// Splits a date string according to format character positions.
  /// For example, format 'yyyyMMdd' splits '20240115' into [2024, 01, 15].
  static List<String> _splitByFormat(String dateStr, String format) {
    // Count consecutive identical format chars
    final groups = <_FmtGroup>[];
    int i = 0;
    while (i < format.length) {
      final char = format[i];
      int j = i;
      while (j < format.length && format[j] == char) j++;
      groups.add(_FmtGroup(char, j - i));
      i = j;
    }
    final result = <String>[];
    int pos = 0;
    for (final g in groups) {
      final len = g.len.clamp(0, dateStr.length - pos);
      result.add(dateStr.substring(pos, pos + len));
      pos += len;
    }
    return result;
  }

  /// Attempts to parse [value] according to [format] and returns milliseconds
  /// since epoch, or null on failure.
  static int? _tryParseFormat(String value, String format) {
    try {
      final parts = _splitDateTime(value);
      final dateStr = parts[0];
      final timeStr = parts.length > 1 ? parts[1] : '00:00:00';

      final dateParts = _splitDate(dateStr, format);
      if (dateParts == null) return null;

      final timeParts = timeStr.split(':');
      final hour = timeParts.isNotEmpty ? int.tryParse(timeParts[0]) ?? 0 : 0;
      final minute = timeParts.length > 1 ? int.tryParse(timeParts[1]) ?? 0 : 0;
      final second = timeParts.length > 2 ? int.tryParse(timeParts[2]) ?? 0 : 0;

      // Interpret as local time in the user's timezone, then convert to UTC
      final location = tz.getLocation(ServiceConfig.localTimezone);
      final dt = tz.TZDateTime(
        location,
        dateParts[0],
        dateParts[1],
        dateParts[2],
        hour,
        minute,
        second,
      ).toUtc();
      return dt.millisecondsSinceEpoch;
    } catch (_) {
      return null;
    }
  }

  static List<String> _splitDateTime(String value) {
    // Split on space or 'T'
    final tIdx = value.indexOf('T');
    if (tIdx != -1) {
      return [value.substring(0, tIdx), value.substring(tIdx + 1)];
    }
    return value.split(' ');
  }

  static List<int>? _splitDate(String dateStr, String format) {
    // Determine order from format string
    final yIdx = format.indexOf('y');
    final mIdx = format.indexOf('M');
    final dIdx = format.indexOf('d');

    if (yIdx == -1 || mIdx == -1 || dIdx == -1) return null;

    // Try splitting by common separators first
    var parts = dateStr.split(RegExp(r'[/\-.]'));

    // If no separators found in the date string AND the format has no
    // separators (e.g., yyyyMMdd), split by format group lengths.
    if (parts.length == 1 && dateStr.length >= 6) {
      final formatHasOnlyAlpha = !format.contains(RegExp(r'[^a-zA-Z]'));
      if (formatHasOnlyAlpha) {
        parts = _splitByFormat(dateStr, format);
      }
    }

    if (parts.length < 3) return null;

    // Build order list: (index, type)
    final orderIndices = <int>[yIdx, mIdx, dIdx];
    final orderTypes = <String>['y', 'm', 'd'];
    // Sort by index (simple bubble sort for 3 elements)
    for (int i = 0; i < 2; i++) {
      for (int j = i + 1; j < 3; j++) {
        if (orderIndices[i] > orderIndices[j]) {
          final tmpIdx = orderIndices[i];
          orderIndices[i] = orderIndices[j];
          orderIndices[j] = tmpIdx;
          final tmpType = orderTypes[i];
          orderTypes[i] = orderTypes[j];
          orderTypes[j] = tmpType;
        }
      }
    }

    int year = 0, month = 0, day = 0;
    for (int i = 0; i < 3 && i < parts.length; i++) {
      final val = int.tryParse(parts[i]);
      if (val == null) return null;
      switch (orderTypes[i]) {
        case 'y':
          // A year in front has four digits: "24.12.26" starts with the day.
          if (i == 0 && val < 100) return null;
          year = val >= 100 ? val : 2000 + val;
          break;
        case 'm':
          month = val;
          break;
        case 'd':
          day = val;
          break;
      }
    }

    if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }

    return [year, month, day];
  }

  // ---------------------------------------------------------------------------
  // Preview
  // ---------------------------------------------------------------------------

  /// Builds a preview from the parsed CSV and mapping.
  static CsvImportPreview buildPreview(
    List<Map<String, String>> rows,
    CsvImportMapping mapping,
  ) {
    _logger.info('Building preview: ${rows.length} rows');

    int parsable = 0;
    int unparseable = 0;
    final categories = <String>{};
    final tags = <String>{};
    final wallets = <String>{};
    int? earliestMs;
    int? latestMs;

    Record? sampleRecord;
    Map<String, String>? sampleCsvRow;

    final dateFormat = detectDateFormat(
      rows.map((row) => row[mapping.datetimeColumn]),
    );

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final value = parseMoney(row[mapping.valueColumn]);
      final dateMs = parseToMs(
        row[mapping.datetimeColumn],
        dateFormat: dateFormat,
      );
      final cat = row[mapping.categoryColumn] ?? 'Uncategorized';

      if (value != null && dateMs != null) {
        parsable++;
        categories.add(cat);

        if (earliestMs == null || dateMs < earliestMs) earliestMs = dateMs;
        if (latestMs == null || dateMs > latestMs) latestMs = dateMs;

        if (mapping.tagsColumn != null) {
          final raw = row[mapping.tagsColumn];
          if (raw != null && raw.isNotEmpty) {
            final parsed = _splitTags(raw);
            _logger.debug('Row $i: tags "$raw" → ${parsed.length} tag(s)');
            for (final t in parsed) {
              tags.add(t);
            }
          }
        }

        if (mapping.walletColumn != null) {
          final w = row[mapping.walletColumn];
          if (w != null && w.trim().isNotEmpty) {
            wallets.add(w.trim());
          }
        }

        // Keep first parsable row as sample
        sampleCsvRow ??= Map.from(row);
        if (sampleRecord == null) {
          sampleRecord = rowToRecord(row, mapping, dateFormat: dateFormat);
          _logger.debug('Row $i selected as preview sample');
        }
      } else {
        unparseable++;
        _logger.debug('Row $i: unparseable (value=$value, date=$dateMs)');
      }
    }

    final warnings = <String>[];
    if (!mapping.hasMinimumMapping) {
      warnings.add(
        'Amount and Date/Time columns must be mapped for records to be imported.',
      );
    }
    if (unparseable > 0) {
      warnings.add(
        '$unparseable row(s) could not be parsed and will be skipped.',
      );
    }
    if (parsable == 0) {
      warnings.add('No records can be imported with the current mapping.');
    }

    final preview = CsvImportPreview(
      sampleRecord: sampleRecord,
      sampleCsvRow: sampleCsvRow,
      totalParsableRows: parsable,
      unparseableRows: unparseable,
      uniqueCategories: categories.toList()..sort(),
      uniqueTags: tags.toList()..sort(),
      uniqueWallets: wallets.toList()..sort(),
      earliestDate: earliestMs != null
          ? DateTime.fromMillisecondsSinceEpoch(earliestMs, isUtc: true)
          : null,
      latestDate: latestMs != null
          ? DateTime.fromMillisecondsSinceEpoch(latestMs, isUtc: true)
          : null,
      warnings: warnings,
    );
    _logger.info(
      'Preview: $parsable parsable, $unparseable unparseable, '
      '${categories.length} categories, ${tags.length} tags, '
      '${wallets.length} wallets, ${warnings.length} warnings',
    );
    return preview;
  }

  // ---------------------------------------------------------------------------
  // Import
  // ---------------------------------------------------------------------------

  /// Imports records from the parsed CSV rows into the database.
  ///
  ///  - Categories are inserted with [ElementAlreadyExists] catch.
  ///  - Records use [DatabaseInterface.addRecordsInBatchNoDuplicateCheck], so
  ///    every CSV row is imported as-is, unlike
  ///    [BackupService.importDataFromBackupFile] which relies on
  ///    [DatabaseInterface.addRecordsInBatch] to skip duplicates.
  ///  - Tags are inserted after records are committed.
  static Future<CsvImportResult> importRecords(
    List<Map<String, String>> rows,
    CsvImportMapping mapping, {
    DatabaseInterface? database,
    void Function(double progress)? onProgress,
  }) async {
    final db = database ?? ServiceConfig.database;
    _logger.info('Starting CSV import: ${rows.length} rows');
    _logger.debug(
      'Mapping: value=${mapping.valueColumn}, datetime=${mapping.datetimeColumn}, '
      'category=${mapping.categoryColumn}, wallet=${mapping.walletColumn}',
    );

    final dateFormat = detectDateFormat(
      rows.map((row) => row[mapping.datetimeColumn]),
    );

    // 1. Collect unique categories
    final categoryMap = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final val = parseMoney(row[mapping.valueColumn]);
      if (val == null) continue;
      final dateMs = parseToMs(
        row[mapping.datetimeColumn],
        dateFormat: dateFormat,
      );
      if (dateMs == null) continue;

      final catName = row[mapping.categoryColumn] ?? 'Uncategorized';
      final catType = val < 0 ? CategoryType.expense : CategoryType.income;
      final catKey = '$catName|${catType.index}';

      if (!categoryMap.containsKey(catKey)) {
        final color = _randomColor();
        categoryMap[catKey] = {
          'name': catName,
          'category_type': catType.index,
          'last_used': dateMs,
          'record_count': 0,
          'color': color,
          'is_archived': 0,
          'sort_order': categoryMap.length,
          'icon': 63, // default question mark icon
        };
      }
    }

    // 2. Insert categories (skip duplicates)
    int categoriesInserted = 0;
    for (final entry in categoryMap.entries) {
      final cat = Category(
        entry.value['name'],
        categoryType: CategoryType.values[entry.value['category_type']],
      );
      cat.lastUsed = DateTime.fromMillisecondsSinceEpoch(
        entry.value['last_used'],
        isUtc: true,
      );
      try {
        await db.addCategory(cat);
        categoriesInserted++;
      } catch (e) {
        if (e is ElementAlreadyExists) {
          // already exists — skip silently
        } else {
          _logger.warning('Failed to insert category "${cat.name}": $e');
        }
      }
    }
    _logger.info(
      'Categories: $categoriesInserted new / ${categoryMap.length - categoriesInserted} existing',
    );
    _logger.debug('Category map has ${categoryMap.length} unique entries');
    onProgress?.call(0.15);

    // 3. Build records (only parsable rows)
    final records = <Record>[];
    int skippedErrors = 0;

    // Resolve wallets lazily — cache by name to avoid repeated DB calls
    final walletCache = <String, Wallet>{};
      final defaultWallet = await db.getDefaultWalletForProfile(
          ProfileService.instance.activeProfileId);

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final value = parseMoney(row[mapping.valueColumn]);
      final dateMs = parseToMs(
        row[mapping.datetimeColumn],
        dateFormat: dateFormat,
      );

      if (value == null || dateMs == null) {
        skippedErrors++;
        _logger.debug('Row $i: skipped (value=$value, date=$dateMs)');
        continue;
      }

      int? walletId;
      if (mapping.walletColumn != null) {
        final walletName = row[mapping.walletColumn]?.trim() ?? '';
        if (walletName.isEmpty) {
          walletId = defaultWallet?.id;
          _logger.debug(
            'Row $i: wallet column mapped but empty → default wallet ID $walletId',
          );
        } else {
          if (!walletCache.containsKey(walletName)) {
            _logger.debug('Row $i: resolving wallet "$walletName"');
            walletCache[walletName] = await _getOrCreateWallet(walletName, db);
          }
          walletId = walletCache[walletName]!.id;
          _logger.debug('Row $i: wallet "$walletName" → ID $walletId');
        }
      } else {
        walletId = defaultWallet?.id;
        _logger.debug(
          'Row $i: no wallet column mapped → default wallet ID $walletId',
        );
      }

      final record = rowToRecord(
        row,
        mapping,
        walletId: walletId,
        dateFormat: dateFormat,
      );
      records.add(record);

      // Report progress every 50 rows during record building.
      if (i > 0 && i % 50 == 0) {
        onProgress?.call(0.15 + 0.65 * (i / rows.length));
      }
    }
    _logger.info(
      'Built ${records.length} records ($skippedErrors parse errors)',
    );
    onProgress?.call(0.80);

    final totalBeforeBatch = records.length;

    // 4. Insert records — uses addRecordsInBatchNoDuplicateCheck so every CSV
    //    row is imported as a distinct transaction.  The original duplicate
    //    detection (INSERT OR IGNORE) was too aggressive for CSV imports,
    //    flagging same-day same-amount transactions as duplicates even when
    //    their descriptions differed.
    _logger.info('Inserting $totalBeforeBatch records...');
    await db.addRecordsInBatchNoDuplicateCheck(records);
    onProgress?.call(0.95);

    // 5. Report results.  Since no deduplication is performed all parsable
    //    records are imported, so the duplicate count is always 0.
    _logger.info(
      'Import complete: $totalBeforeBatch inserted, '
      '$skippedErrors parse errors, '
      'total records in DB now: ${(await db.getAllRecords()).length}',
    );

    return CsvImportResult(
      imported: totalBeforeBatch,
      skippedDuplicates: 0,
      skippedErrors: skippedErrors,
      totalRows: rows.length,
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Converts a parsed CSV row to a [Record] using the given mapping.
  static Record rowToRecord(
    Map<String, String> row,
    CsvImportMapping mapping, {
    int? walletId,
    String? dateFormat,
  }) {
    final value = parseMoney(row[mapping.valueColumn]) ?? 0.0;
    final dateMs =
        parseToMs(row[mapping.datetimeColumn], dateFormat: dateFormat) ??
        DateTime.now().toUtc().millisecondsSinceEpoch;
    final utcDateTime = DateTime.fromMillisecondsSinceEpoch(
      dateMs,
      isUtc: true,
    );
    final catName = row[mapping.categoryColumn] ?? 'Uncategorized';
    final catType = value < 0 ? CategoryType.expense : CategoryType.income;

    final category = Category(catName, categoryType: catType);
    final tags = _splitTags(row[mapping.tagsColumn]);

    _logger.debug(
      'rowToRecord: value=$value, date=${utcDateTime.toIso8601String()}, '
      'category="$catName", tags=$tags, walletId=$walletId, '
      'title="${row[mapping.titleColumn] ?? ""}"',
    );

    return Record(
      value,
      row[mapping.titleColumn] ?? '',
      category,
      utcDateTime,
      description: row[mapping.descriptionColumn],
      timeZoneName: ServiceConfig.localTimezone,
      walletId: walletId,
      tags: tags.toSet(),
    );
  }

  /// Splits a raw tags string by semicolon or comma.
  static List<String> _splitTags(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];
    return raw
        .split(RegExp(r'[;,]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }

  /// Generates a random category color matching `scripts/oinkoin_from_csv_importer.py`.
  static String _randomColor() {
    final rng = Random();
    return '255:${rng.nextInt(205) + 50}:${rng.nextInt(205) + 50}:${rng.nextInt(205) + 50}';
  }

  /// Returns an existing wallet by name (case-insensitive), or creates a new
  /// one in the current profile. New wallets are not marked as default.
  static Future<Wallet> _getOrCreateWallet(
    String walletName,
    DatabaseInterface db,
  ) async {
    final trimmed = walletName.trim();
    if (trimmed.isEmpty) {
    final defaultWallet = await db.getDefaultWalletForProfile(
        ProfileService.instance.activeProfileId);
      _logger.debug(
        '_getOrCreateWallet: empty name → default wallet "${defaultWallet!.name}" (ID ${defaultWallet.id})',
      );
      return defaultWallet;
    }

    // Look up by name (case-insensitive) in the current profile
    Wallet? existing;
    try {
      existing = await db.getWalletByName(
        trimmed,
        ProfileService.instance.activeProfileId,
      );
    } catch (_) {
      // getWalletByName may throw on some implementations; fall through
    }

    if (existing != null) {
      _logger.debug(
        '_getOrCreateWallet: found existing wallet "${existing.name}" (ID ${existing.id})',
      );
      return existing;
    }

    // Create a new wallet
    _logger.info('_getOrCreateWallet: creating new wallet "$trimmed"');
    final wallet = Wallet(trimmed, initialAmount: 0);
    final newId = await db.addWallet(wallet);
    final created = await db.getWalletById(newId);
    _logger.info(
      '_getOrCreateWallet: created wallet "${created!.name}" (ID ${created.id})',
    );
    return created;
  }
}

/// Internal helper for splitting date strings by format groups.
class _FmtGroup {
  final String char;
  final int len;
  const _FmtGroup(this.char, this.len);
}
