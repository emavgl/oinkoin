import 'package:flutter/material.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:piggybank/i18n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../components/floating-bar/floating-bar-body.dart';
import '../helpers/date_picker_utils.dart';
import '../helpers/datetime-utility-functions.dart';
import '../models/accounting-calendar.dart';
import '../services/home-widget-service.dart';
import '../services/logger.dart';
import 'accounting-calendar-preferences.dart';
import 'constants/preferences-keys.dart';

class AccountingMonthExceptionsPage extends StatefulWidget {
  const AccountingMonthExceptionsPage({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  State<AccountingMonthExceptionsPage> createState() =>
      _AccountingMonthExceptionsPageState();
}

class _AccountingMonthExceptionsPageState
    extends State<AccountingMonthExceptionsPage> {
  static final _logger = Logger.withClass(AccountingMonthExceptionsPage);
  bool _saving = false;

  Future<void> _pickDate({DateTime? existing}) async {
    final today = DateTime.now();
    final date = await showDatePicker(
      context: context,
      locale: I18n.locale,
      initialDate: existing ?? today,
      firstDate: existing == null
          ? DateTime(1)
          : DateTime(existing.year, existing.month),
      lastDate: existing == null
          ? DateTime(9999, 12, 31)
          : DateTime(existing.year, existing.month + 1, 0),
      helpText: 'New accounting month start'.i18n,
      builder: (context, child) =>
          DatePickerUtils.buildDatePickerWithFirstDayOfWeek(
            context,
            child,
            getFirstDayOfWeekIndex(),
          ),
    );
    if (date == null || !mounted) return;
    await _save(date, remove: false);
  }

  Future<void> _save(DateTime date, {required bool remove}) async {
    if (_saving) return;
    setState(() => _saving = true);
    final dates = getAccountingCalendar().exceptions;
    dates.removeWhere(
      (value) =>
          AccountingCalendar.monthKey(value) ==
          AccountingCalendar.monthKey(date),
    );
    if (!remove) dates.add(date);
    dates.sort();
    try {
      final saved = await widget.prefs.setStringList(
        PreferencesKeys.accountingMonthExceptions,
        dates.map(AccountingCalendar.encodeException).toList(),
      );
      if (!saved)
        throw StateError('Could not write accounting month exceptions');
      await HomeWidgetService.refreshAll();
    } catch (error, stackTrace) {
      _logger.handle(error, stackTrace, 'Saving accounting month exceptions');
      try {
        await widget.prefs.reload();
      } catch (error, stackTrace) {
        _logger.handle(
          error,
          stackTrace,
          'Reloading accounting month exceptions',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save accounting month exceptions.'.i18n),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final calendar = getAccountingCalendar();
    return Scaffold(
      appBar: AppBar(title: Text('Accounting month exceptions'.i18n)),
      body: ListView(
        padding: withBottomBarClearance(context, EdgeInsets.zero),
        children: [
          ListTile(
            subtitle: Text(
              'Choose a new start date to move the boundary between two accounting months.'
                  .i18n,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.add),
            title: Text('Add exception'.i18n),
            onTap: _saving ? null : () => _pickDate(),
          ),
          for (final date in calendar.exceptions)
            ListTile(
              title: Text(getMonthStr(calendar.labelFor(date))),
              subtitle: Text(getDateStr(date)),
              onTap: _saving ? null : () => _pickDate(existing: date),
              trailing: IconButton(
                tooltip: 'Delete'.i18n,
                icon: const Icon(Icons.delete_outline),
                onPressed: _saving ? null : () => _save(date, remove: true),
              ),
            ),
        ],
      ),
    );
  }
}
