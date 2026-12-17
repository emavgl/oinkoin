import 'package:flutter/material.dart';
import 'package:piggybank/settings/record-subtitle-page.dart';
import 'package:piggybank/settings/style.dart';

/// Opens the full-screen Record subtitle settings page.
class RecordSubtitleCustomizationItem extends StatelessWidget {
  final String title;
  final String subtitle;

  const RecordSubtitleCustomizationItem({
    super.key,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => RecordSubtitlePage(title: title)),
        );
      },
      title: Text(title, style: titleTextStyle),
      subtitle: Text(subtitle, style: subtitleTextStyle),
      contentPadding: const EdgeInsets.fromLTRB(16, 0, 10, 10),
      trailing: const Icon(Icons.chevron_right),
    );
  }
}
