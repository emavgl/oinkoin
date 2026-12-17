import 'package:flutter/material.dart';
import 'package:piggybank/settings/constants/record-subtitle-options.dart';

/// Renders the ordered pieces of a homepage record subtitle.
///
/// Text fields follow the chosen separator, while tags keep their chip look and
/// wrap with the rest of the subtitle on a second line when needed.
class RecordSubtitle extends StatelessWidget {
  const RecordSubtitle({
    super.key,
    required this.fields,
    required this.separator,
    required this.textStyle,
    this.time,
    this.category,
    this.wallet,
    this.tags = const [],
    this.note,
    this.noteMaxLines,
    this.newLineFields = const {},
  });

  final List<RecordSubtitleField> fields;
  final String separator;
  final TextStyle textStyle;
  final String? time;
  final String? category;
  final String? wallet;
  final List<String> tags;
  final String? note;
  final int? noteMaxLines;
  final Set<RecordSubtitleField> newLineFields;

  List<Widget> _textChunksFor(RecordSubtitleField field) {
    switch (field) {
      case RecordSubtitleField.time:
        return time == null || time!.isEmpty
            ? const []
            : [Text(time!, style: textStyle)];
      case RecordSubtitleField.category:
        return category == null || category!.isEmpty
            ? const []
            : [Text(category!, style: textStyle)];
      case RecordSubtitleField.wallet:
        return wallet == null || wallet!.isEmpty
            ? const []
            : [Text(wallet!, style: textStyle)];
      case RecordSubtitleField.tags:
        return const [];
      case RecordSubtitleField.note:
        return note == null || note!.isEmpty
            ? const []
            : [
                Text(
                  note!,
                  style: textStyle,
                  softWrap: true,
                  maxLines: noteMaxLines,
                  overflow: noteMaxLines == null
                      ? TextOverflow.clip
                      : TextOverflow.ellipsis,
                ),
              ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final subtitleLines = <List<Widget>>[];
    var currentLine = <Widget>[];
    var currentLineHasContent = false;
    final bool showTags =
        fields.contains(RecordSubtitleField.tags) && tags.isNotEmpty;
    for (final field in fields) {
      if (field == RecordSubtitleField.tags) continue;
      final chunks = _textChunksFor(field);
      if (chunks.isEmpty) continue;
      if (newLineFields.contains(field) && currentLineHasContent) {
        subtitleLines.add(currentLine);
        currentLine = <Widget>[];
        currentLineHasContent = false;
      }
      if (currentLineHasContent && separator.isNotEmpty) {
        currentLine.add(Text(separator, style: textStyle));
      }
      currentLine.addAll(chunks);
      currentLineHasContent = true;
    }
    if (currentLineHasContent) subtitleLines.add(currentLine);

    final children = <Widget>[];
    for (var i = 0; i < subtitleLines.length; i++) {
      if (i > 0) children.add(const SizedBox(height: 2));
      children.add(
        Wrap(
          spacing: 0,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: subtitleLines[i],
        ),
      );
    }
    final bool hasSubtitleContent = subtitleLines.isNotEmpty;
    if (showTags) {
      children.add(
        Padding(
          padding: EdgeInsets.only(top: hasSubtitleContent ? 2 : 0),
          child: Wrap(
            spacing: 2,
            runSpacing: 2,
            children: [
              for (final tag in tags)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  child: Chip(
                    label: Text(tag, style: const TextStyle(fontSize: 12.0)),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}
