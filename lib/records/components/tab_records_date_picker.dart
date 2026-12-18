import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:month_picker_dialog/month_picker_dialog.dart';
import 'package:piggybank/i18n.dart';

import '../../components/year-picker.dart' as yp;
import '../../helpers/datetime-utility-functions.dart';
import '../../helpers/date_picker_utils.dart';
import '../../helpers/records-utility-functions.dart';
import '../../premium/splash-screen.dart';
import '../../services/service-config.dart';
import '../../settings/accounting-calendar-preferences.dart';
import '../controllers/tab_records_controller.dart';

class TabRecordsDatePicker extends StatelessWidget {
  final TabRecordsController controller;
  final VoidCallback onDateSelected;

  const TabRecordsDatePicker({
    Key? key,
    required this.controller,
    required this.onDateSelected,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    var isDarkMode = Theme.of(context).brightness == Brightness.dark;
    var boxBackgroundColor = isDarkMode
        ? Theme.of(context).colorScheme.primaryContainer
        : Theme.of(context).colorScheme.secondary;

    return SimpleDialog(
      title: Text('Time period'.i18n),
      children: <Widget>[
        _buildDialogOption(
          context,
          title: "Month".i18n,
          icon: FontAwesomeIcons.calendarDays.data,
          color: boxBackgroundColor,
          onPressed: () => _pickMonth(context),
        ),
        _buildDialogOption(
          context,
          title: "Year".i18n,
          subtitle:
              !ServiceConfig.isPremium ? "Available on Oinkoin Pro".i18n : null,
          icon: FontAwesomeIcons.calendarDay.data,
          color: boxBackgroundColor,
          enabled: ServiceConfig.isPremium,
          onPressed: ServiceConfig.isPremium
              ? () => _pickYear(context)
              : () => _goToPremiumSplashScreen(context),
        ),
        _buildDialogOption(
          context,
          title: "Date Range".i18n,
          subtitle:
              !ServiceConfig.isPremium ? "Available on Oinkoin Pro".i18n : null,
          icon: FontAwesomeIcons.calendarWeek.data,
          color: boxBackgroundColor,
          enabled: ServiceConfig.isPremium,
          onPressed: ServiceConfig.isPremium
              ? () => _pickDateRange(context)
              : () => _goToPremiumSplashScreen(context),
        ),
        _buildDialogOption(
          context,
          title: "All".i18n,
          subtitle:
              !ServiceConfig.isPremium ? "Available on Oinkoin Pro".i18n : null,
          icon: FontAwesomeIcons.calendar.data,
          color: boxBackgroundColor,
          enabled: ServiceConfig.isPremium,
          onPressed: ServiceConfig.isPremium
              ? () => _pickAllTime(context)
              : () => _goToPremiumSplashScreen(context),
        ),
        if (controller.customIntervalFrom != null)
          _buildDialogOption(
            context,
            title: "Reset to default dates".i18n,
            icon: FontAwesomeIcons.calendarXmark.data,
            color: boxBackgroundColor,
            onPressed: () => _resetToDefault(context),
          ),
      ],
    );
  }

  Widget _buildDialogOption(
    BuildContext context, {
    required String title,
    String? subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
    bool enabled = true,
  }) {
    return SimpleDialogOption(
      onPressed: onPressed,
      child: ListTile(
        title: Text(title),
        subtitle: subtitle != null ? Text(subtitle) : null,
        enabled: enabled,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
          ),
          child: Icon(
            icon,
            size: 20,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Future<void> _pickMonth(BuildContext context) async {
    final initialDate = controller.accountingMonthLabel;
    final calendar = getAccountingCalendar();
    final exceptions = calendar.exceptions;
    final lastException = exceptions.isEmpty
        ? initialDate
        : calendar.labelFor(exceptions.last);
    final lastDate = [
      DateTime(DateTime.now().year + 1, 12),
      initialDate,
      lastException,
    ].reduce((a, b) => a.isAfter(b) ? a : b);

    DateTime? dateTime = await showMonthPicker(
      context: context,
      lastDate: lastDate,
      initialDate: initialDate,
    );

    if (dateTime == null || !context.mounted) return;
    await controller.selectAccountingMonth(dateTime);
    if (!context.mounted) return;
    onDateSelected();
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _pickYear(BuildContext context) async {
    DateTime currentDate = DateTime.now();
    DateTime initialDate = DateTime(currentDate.year, 1);
    DateTime lastDate = DateTime(currentDate.year + 1, 1);
    DateTime firstDate = DateTime(1950, currentDate.month);

    DateTime? yearPicked = await yp.showYearPicker(
      firstDate: firstDate,
      lastDate: lastDate,
      initialDate: initialDate,
      context: context,
    );

    if (yearPicked != null) {
      DateTime from = DateTime(yearPicked.year, 1, 1);
      DateTime to = DateTime(yearPicked.year, 12, 31, 23, 59);
      String header = getYearStr(from);

      updateAndClose(context, from, to, header, null);
    }
  }

  Future<void> _pickDateRange(BuildContext context) async {
    DateTime currentDate = DateTime.now();
    DateTime lastDate = DateTime(currentDate.year + 1, currentDate.month + 1);
    DateTime firstDate = DateTime(1970);
    DateTimeRange initialDateTimeRange = DateTimeRange(
      start: DateTime.now().subtract(Duration(days: 7)),
      end: currentDate,
    );

    // Get user's first day of week preference
    int firstDayOfWeek = getFirstDayOfWeekIndex();

    DateTimeRange? dateTimeRange = await showDateRangePicker(
      context: context,
      firstDate: firstDate,
      lastDate: lastDate,
      initialDateRange: initialDateTimeRange,
      locale: I18n.locale,
      builder: (BuildContext context, Widget? child) {
        return DatePickerUtils.buildDatePickerWithFirstDayOfWeek(
            context, child, firstDayOfWeek);
      },
    );

    if (dateTimeRange != null) {
      DateTime from = DateTime(
        dateTimeRange.start.year,
        dateTimeRange.start.month,
        dateTimeRange.start.day,
      );
      DateTime to = DateTime(
        dateTimeRange.end.year,
        dateTimeRange.end.month,
        dateTimeRange.end.day,
        23,
        59,
      );
      String header = getDateRangeStr(from, to);

      updateAndClose(context, from, to, header, to.month);
    }
  }

  Future<void> _pickAllTime(BuildContext context) async {
    DateTime currentDate = DateTime.now();
    DateTime? firstRecordDate =
        await getDateTimeFirstRecord(ServiceConfig.database);
    // Fall back to today if there are no records yet, so the range collapses
    // to "nothing to show" instead of a meaningless placeholder like 1970.
    DateTime from = firstRecordDate ?? currentDate;
    DateTime to = getEndOfMonth(currentDate.year, currentDate.month);
    String header = "All".i18n;

    if (!context.mounted) return;
    updateAndClose(context, from, to, header, null);
  }

  void updateAndClose(BuildContext context, DateTime from, DateTime to,
      String header, int? backgroundImageIndex) async {
    if (backgroundImageIndex != null) {
      controller.backgroundImageIndex = backgroundImageIndex;
    }
    await controller.updateCustomInterval(from, to, header);
    await controller.updateRecurrentRecordsAndFetchRecords();
    onDateSelected();
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _resetToDefault(BuildContext context) async {
    await controller.resetHomepageInterval();
    controller.backgroundImageIndex = DateTime.now().month;
    await controller.updateRecurrentRecordsAndFetchRecords();
    controller.onStateChanged();
    onDateSelected();
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _goToPremiumSplashScreen(BuildContext context) async {
    Navigator.of(context, rootNavigator: true).pop('dialog');
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => PremiumSplashScreen()),
    );
  }
}
