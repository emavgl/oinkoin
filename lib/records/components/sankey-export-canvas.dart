import 'package:flutter/material.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:sankey_diagram_flutter/sankey_diagram_flutter.dart';

/// The fixed-size canvas captured into the exported Sankey PNG.
///
/// It is shown scaled down as a live preview and rendered at its full logical
/// size (times the export pixel ratio) when the user taps Generate. The
/// "Made with Oinkoin" line is intentionally untranslated so the signature is
/// the same in every language.
class SankeyExportCanvas extends StatelessWidget {
  static const double width = 1200;
  static const double height = 900;
  static const String brandSignature = 'Made with Oinkoin';

  final SankeyData data;
  final String title;
  final String dateRangeLabel;
  final List<String> columnHeaders;
  final bool darkBackground;
  final bool showAmounts;
  final bool interactive;
  final void Function(SankeyNode node)? onNodeTap;
  final void Function(SankeyLayoutLink link)? onLinkTap;

  const SankeyExportCanvas({
    super.key,
    required this.data,
    required this.title,
    required this.dateRangeLabel,
    required this.columnHeaders,
    required this.darkBackground,
    required this.showAmounts,
    this.interactive = false,
    this.onNodeTap,
    this.onLinkTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color background = darkBackground
        ? const Color(0xFF121417)
        : Colors.white;
    final Color titleColor = darkBackground
        ? Colors.white
        : const Color(0xFF1B2430);
    final Color mutedColor = darkBackground
        ? Colors.white70
        : const Color(0xFF5F6B7A);
    final Color dividerColor = darkBackground
        ? Colors.white24
        : const Color(0xFFD7DDE5);
    final Color labelColor = darkBackground
        ? Colors.white
        : const Color(0xFF1B2430);
    final Color valueColor = darkBackground
        ? Colors.white70
        : const Color(0xFF4A5563);
    final Color labelBackground = darkBackground
        ? const Color(0xCC1E2228)
        : const Color(0xCCFFFFFF);

    return SizedBox(
      width: width,
      height: height,
      child: ColoredBox(
        color: background,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(44, 34, 44, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                  Text(
                    dateRangeLabel,
                    style: TextStyle(
                      color: mutedColor,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(height: 1.5, color: dividerColor),
              const SizedBox(height: 18),
              _buildColumnHeaders(mutedColor),
              const SizedBox(height: 10),
              Expanded(
                child: data.nodes.isEmpty
                    ? Center(
                        child: Text(
                          'No records to export'.i18n,
                          style: TextStyle(
                            color: mutedColor,
                            fontSize: 20,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final size = Size(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          );
                          final labelStyle = TextStyle(
                            color: labelColor,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          );
                          final valueStyle = TextStyle(
                            color: valueColor,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          );
                          final style = SankeyStyle(
                            backgroundColor: Colors.transparent,
                            nodeWidth: 14,
                            nodePadding: 28,
                            nodeRadius: 5,
                            linkOpacity: darkBackground ? 0.5 : 0.38,
                            hoverOpacity: 0.6,
                            dimOpacity: 0.12,
                            sortOrder: SortOrder.byValue,
                            legendPosition: LegendPosition.hidden,
                            showTooltip: false,
                            showNodeLabels: true,
                            animationDuration: Duration.zero,
                            labelStyle: labelStyle,
                            valueStyle: valueStyle,
                            labelBackgroundColor: labelBackground,
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            labelBorderRadius: 6,
                            horizontalPadding: 0,
                            verticalPadding: 8,
                          );
                          final valueFormatter = showAmounts
                              ? _formatAmount
                              : (double _) => '';
                          final diagram = SankeyDiagram(
                            key: ValueKey<bool>(interactive),
                            data: data,
                            height: size.height,
                            onNodeTap: interactive ? onNodeTap : null,
                            onLinkTap: interactive ? onLinkTap : null,
                            style: style,
                            legendItems: const [],
                            buyerLabel: '',
                            sellerLabel: '',
                            valueFormatter: valueFormatter,
                          );
                          final layout = SankeyLayout.compute(
                            data: data,
                            size: size,
                            style: style,
                          );
                          final tinyLabels = _buildTinyNodeLabels(
                            layout,
                            style,
                            valueFormatter,
                            labelBackground,
                            size,
                          );
                          final hitTargets = interactive
                              ? _buildLabelHitTargets(
                                  context,
                                  layout,
                                  style,
                                  valueFormatter,
                                )
                              : const <Widget>[];
                          final content = Stack(
                            children: [
                              Positioned.fill(child: diagram),
                              ...tinyLabels,
                              ...hitTargets,
                            ],
                          );
                          if (!interactive) {
                            return IgnorePointer(
                              child: SizedBox(
                                width: size.width,
                                height: size.height,
                                child: content,
                              ),
                            );
                          }
                          return SizedBox(
                            width: size.width,
                            height: size.height,
                            child: content,
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  brandSignature,
                  style: TextStyle(
                    color: mutedColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTinyNodeLabels(
    SankeyLayoutResult layout,
    SankeyStyle style,
    String Function(double) valueFormatter,
    Color labelBackground,
    Size size,
  ) {
    final targets = <Widget>[];
    final labelStyle = style.labelStyle ?? style.resolvedLabelStyle;
    final valueStyle = style.valueStyle ?? style.resolvedValueStyle;
    for (final ln in layout.nodes.values) {
      // The library skips labels for nodes shorter than 4px. Draw the chip
      // here so an explicitly selected tiny detail still shows title + amount.
      if (ln.rect.height >= 4.0) continue;
      final isBuyer = ln.column == 0;
      final valueText = valueFormatter(ln.value);
      final span = isBuyer
          ? TextSpan(
              text: '${ln.node.label} ',
              style: labelStyle,
              children: [TextSpan(text: valueText, style: valueStyle)],
            )
          : TextSpan(
              children: [
                TextSpan(text: '$valueText ', style: valueStyle),
                TextSpan(text: ln.node.label, style: labelStyle),
              ],
            );
      final chip = DecoratedBox(
        key: ValueKey<String>('sankey-tiny-label-${ln.node.id}'),
        decoration: BoxDecoration(
          color: labelBackground,
          borderRadius: BorderRadius.circular(style.labelBorderRadius),
        ),
        child: Padding(
          padding: style.labelPadding,
          child: Text.rich(span, maxLines: 1, softWrap: false),
        ),
      );
      final pos = Positioned(
        left: isBuyer ? ln.rect.right + 4 : null,
        right: isBuyer ? null : size.width - ln.rect.left + 4,
        top: ln.rect.center.dy,
        child: FractionalTranslation(
          translation: const Offset(0, -0.5),
          child: chip,
        ),
      );
      targets.add(pos);
    }
    return targets;
  }

  List<Widget> _buildLabelHitTargets(
    BuildContext context,
    SankeyLayoutResult layout,
    SankeyStyle style,
    String Function(double) valueFormatter,
  ) {
    if (onNodeTap == null) return const [];
    final font = Theme.of(context).textTheme.bodyMedium;
    final fontStyle = TextStyle(
      fontFamily: font?.fontFamily,
      fontFamilyFallback: font?.fontFamilyFallback,
    );
    final valueStyle = fontStyle.merge(style.resolvedValueStyle);
    final targets = <Widget>[];

    for (final ln in layout.nodes.values) {
      final kind = ln.node.metadata?['kind'];
      if (kind != 'expenseGroup' && kind != 'detail') continue;
      final labelStyle = fontStyle
          .merge(style.resolvedLabelStyle)
          .copyWith(color: style.labelStyle?.color ?? ln.node.color);
      final isBuyer = ln.column == 0;
      final valueText = valueFormatter(ln.value);
      final span = isBuyer
          ? TextSpan(
              text: '${ln.node.label} ',
              style: labelStyle,
              children: [TextSpan(text: valueText, style: valueStyle)],
            )
          : TextSpan(
              children: [
                TextSpan(text: '$valueText ', style: valueStyle),
                TextSpan(text: ln.node.label, style: labelStyle),
              ],
            );
      final tp = TextPainter(
        text: span,
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final chipWidth = tp.width + style.labelPadding.horizontal;
      final chipHeight = tp.height + style.labelPadding.vertical;
      tp.dispose();

      const gap = 4.0;
      final chipX = isBuyer
          ? ln.rect.right + gap
          : ln.rect.left - chipWidth - gap;
      final chipY = ln.rect.center.dy - chipHeight / 2;
      final hitRect = Rect.fromLTWH(
        chipX,
        chipY,
        chipWidth,
        chipHeight,
      ).inflate(6);
      targets.add(
        Positioned.fromRect(
          rect: hitRect,
          child: GestureDetector(
            key: ValueKey<String>('sankey-label-hit-${ln.node.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onNodeTap!.call(ln.node),
            child: const SizedBox.expand(),
          ),
        ),
      );
    }
    return targets;
  }

  Widget _buildColumnHeaders(Color color) {
    if (columnHeaders.isEmpty) return const SizedBox.shrink();
    final textStyle = TextStyle(
      color: color,
      fontSize: 16,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    );
    return SizedBox(
      height: 24,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final count = columnHeaders.length;
          final children = <Widget>[];
          for (var i = 0; i < count; i++) {
            final header = columnHeaders[i];
            if (header.isEmpty) continue;
            final child = Text(
              header,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            );
            if (i == 0) {
              children.add(Positioned(left: 0, child: child));
            } else if (i == count - 1) {
              children.add(Positioned(right: 0, child: child));
            } else {
              children.add(
                Positioned(
                  left: maxWidth * i / (count - 1),
                  child: FractionalTranslation(
                    translation: const Offset(-0.5, 0),
                    child: child,
                  ),
                ),
              );
            }
          }
          return Stack(clipBehavior: Clip.none, children: children);
        },
      ),
    );
  }

  static String _formatAmount(double value) =>
      formatDefaultCurrencyAmount(value);
}
