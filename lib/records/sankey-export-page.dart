import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/components/sankey-export-canvas.dart';
import 'package:piggybank/services/logger.dart';
import 'package:piggybank/services/platform-file-service.dart';
import 'package:piggybank/services/sankey-service.dart';
import 'package:piggybank/settings/components/setting-separator.dart';
import 'package:piggybank/settings/slider-customization-item.dart';
import 'package:piggybank/settings/style.dart';
import 'package:sankey_diagram_flutter/sankey_diagram_flutter.dart';

enum _GroupAction { toggle, pickItems }

/// Settings page for exporting the records currently shown as a Sankey PNG.
///
/// The chart preview stays on screen, the settings scroll below it and the
/// Generate button is pinned at the bottom so the preview is always painted
/// when it is captured.
class SankeyExportPage extends StatefulWidget {
  final List<Record?> records;
  final List<Wallet> wallets;
  final DateTime from;
  final DateTime to;
  final bool walletsEnabled;

  const SankeyExportPage({
    super.key,
    required this.records,
    required this.wallets,
    required this.from,
    required this.to,
    this.walletsEnabled = true,
  });

  @override
  State<SankeyExportPage> createState() => _SankeyExportPageState();
}

class _SankeyExportPageState extends State<SankeyExportPage> {
  static final _logger = Logger.withContext('SankeyExportPage');
  static const double _exportPixelRatio = 2.0;

  final GlobalKey _exportKey = GlobalKey();
  SankeyComposition _composition = const SankeyComposition();
  SankeyInteraction _interaction = const SankeyInteraction();
  bool _showAmounts = true;
  SankeyFlowColorMode _flowColorMode = SankeyFlowColorMode.categoryColors;
  bool _darkBackground = false;
  bool _appearanceInitialized = false;
  int _maxItemsPerColumn = 8;
  bool _generating = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_appearanceInitialized) {
      _appearanceInitialized = true;
      _darkBackground = Theme.of(context).brightness == Brightness.dark;
    }
  }

  List<SankeyDimension> get _sideDimensions => [
    SankeyDimension.category,
    SankeyDimension.tag,
    if (widget.walletsEnabled) SankeyDimension.wallet,
    SankeyDimension.title,
  ];

  void _updateComposition(SankeyComposition next) {
    setState(() {
      _composition = next;
      _interaction = const SankeyInteraction();
    });
  }

  void _onNodeTap(SankeyNode node) {
    final metadata = node.metadata;
    if (metadata == null) return;
    final kind = metadata['kind'];
    final parentKey = metadata['parentKey'] as String?;
    if (parentKey == null) return;

    if (kind == 'expenseGroup') {
      if (!_composition.showTitles) return;
      _showGroupActions(parentKey, metadata);
      return;
    }

    if (kind != 'detail') return;
    final detailKey = metadata['detailKey'] as String?;
    if (detailKey == null) return;
    final info = _detailInfo(parentKey);
    if (info == null) return;
    if (metadata['isOthers'] == true) {
      _showOthersActions(info);
      return;
    }
    _showDetailActions(parentKey, metadata, info, detailKey);
  }

  void _onLinkTap(SankeyLayoutLink link) {
    if (!_composition.showTitles) return;
    final target = link.targetNode.node;
    final source = link.sourceNode.node;
    final node = _isActionableNode(target)
        ? target
        : (_isActionableNode(source) ? source : null);
    if (node != null) _onNodeTap(node);
  }

  bool _isActionableNode(SankeyNode node) {
    final kind = node.metadata?['kind'];
    return kind == 'expenseGroup' || kind == 'detail';
  }

  SankeyDetailGroupInfo? _detailInfo(String parentKey) {
    final groups = SankeyService.detailGroups(
      records: widget.records,
      composition: _composition,
      wallets: widget.wallets,
      maxItemsPerColumn: _maxItemsPerColumn,
    );
    return groups[parentKey];
  }

  Future<void> _showGroupActions(
    String parentKey,
    Map<String, dynamic> metadata,
  ) async {
    final label = metadata['label'] as String? ?? parentKey;
    if (metadata['hasDetail'] != true) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(label),
          content: Text('No details available for this group.'.i18n),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('OK'.i18n),
            ),
          ],
        ),
      );
      return;
    }

    final wasRendered = metadata['isRendered'] == true;
    final wasCollapsed = _interaction.collapsedGroups.contains(parentKey);
    final isExpanded = wasRendered && !wasCollapsed;

    final action = await showDialog<_GroupAction>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(label),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, _GroupAction.toggle),
            child: Row(
              children: [
                Icon(isExpanded ? Icons.unfold_less : Icons.unfold_more),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isExpanded
                        ? 'Collapse details'.i18n
                        : 'Expand details'.i18n,
                  ),
                ),
              ],
            ),
          ),
          SimpleDialogOption(
            onPressed: () =>
                Navigator.pop(dialogContext, _GroupAction.pickItems),
            child: Row(
              children: [
                const Icon(Icons.checklist),
                const SizedBox(width: 12),
                Expanded(child: Text('Choose which items to show'.i18n)),
              ],
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Cancel'.i18n),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == _GroupAction.toggle) {
      _toggleGroup(
        parentKey,
        label,
        wasRendered: wasRendered,
        wasCollapsed: wasCollapsed,
      );
      return;
    }
    final info = _detailInfo(parentKey);
    if (info != null) {
      await _showDetailPicker(info);
    }
  }

  void _toggleGroup(
    String parentKey,
    String label, {
    required bool wasRendered,
    required bool wasCollapsed,
  }) {
    final collapsed = Set<String>.of(_interaction.collapsedGroups);
    final visibleByGroup = Map<String, Set<String>>.of(
      _interaction.visibleDetailsByGroup,
    );

    if (wasRendered && !wasCollapsed) {
      collapsed.add(parentKey);
      setState(() {
        _interaction = _interaction.copyWith(collapsedGroups: collapsed);
      });
      _showFeedback('%s details collapsed'.i18n.fill([label]));
      return;
    }

    collapsed.remove(parentKey);
    if (visibleByGroup[parentKey]?.isEmpty ?? false) {
      // Re-expanding a group whose selection was cleared goes back to the
      // default visible items.
      visibleByGroup.remove(parentKey);
    }
    if (!visibleByGroup.containsKey(parentKey)) {
      final info = _detailInfo(parentKey);
      if (info != null && info.defaultVisibleKeys.isEmpty) {
        final eligible = info.items
            .where((item) => item.amount >= info.minVisibleAmount)
            .toList();
        final pool = eligible.isNotEmpty ? eligible : info.items;
        final topKeys = pool.take(1).map((item) => item.key).toSet();
        if (topKeys.isNotEmpty) visibleByGroup[parentKey] = topKeys;
      }
    }
    setState(() {
      _interaction = _interaction.copyWith(
        collapsedGroups: collapsed,
        visibleDetailsByGroup: visibleByGroup,
      );
    });
    _showFeedback('%s details expanded'.i18n.fill([label]));
  }

  Future<void> _showDetailActions(
    String parentKey,
    Map<String, dynamic> metadata,
    SankeyDetailGroupInfo info,
    String detailKey,
  ) async {
    final detailLabel = metadata['label'] as String? ?? detailKey;
    final parentLabel = metadata['parentLabel'] as String? ?? parentKey;
    final othersLabel = _parentOthersLabel(parentLabel);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(detailLabel),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Row(
              children: [
                const Icon(Icons.merge_type),
                const SizedBox(width: 12),
                Expanded(child: Text('Merge into %s'.i18n.fill([othersLabel]))),
              ],
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Cancel'.i18n),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    _toggleDetail(parentKey, metadata, info, detailKey);
  }

  Future<void> _showOthersActions(SankeyDetailGroupInfo info) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(_parentOthersLabel(info.parentLabel)),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Row(
              children: [
                const Icon(Icons.checklist),
                const SizedBox(width: 12),
                Expanded(child: Text('Choose which items to show'.i18n)),
              ],
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Cancel'.i18n),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _showDetailPicker(info);
  }

  void _toggleDetail(
    String parentKey,
    Map<String, dynamic> metadata,
    SankeyDetailGroupInfo info,
    String detailKey,
  ) {
    final current =
        _interaction.visibleDetailsByGroup[parentKey] ??
        info.defaultVisibleKeys;
    final next = Set<String>.of(current);
    if (!next.remove(detailKey)) next.add(detailKey);
    final map = Map<String, Set<String>>.of(_interaction.visibleDetailsByGroup);
    final collapsed = Set<String>.of(_interaction.collapsedGroups);
    map[parentKey] = next;
    final parentLabel = metadata['parentLabel'] as String? ?? parentKey;
    final detailLabel = metadata['label'] as String? ?? detailKey;
    if (next.isEmpty) {
      collapsed.add(parentKey);
      setState(() {
        _interaction = _interaction.copyWith(
          collapsedGroups: collapsed,
          visibleDetailsByGroup: map,
        );
      });
      _showFeedback('%s details collapsed'.i18n.fill([parentLabel]));
      return;
    }
    collapsed.remove(parentKey);
    setState(() {
      _interaction = _interaction.copyWith(
        collapsedGroups: collapsed,
        visibleDetailsByGroup: map,
      );
    });
    _showFeedback(
      '%s moved to %s'.i18n.fill([
        detailLabel,
        _parentOthersLabel(parentLabel),
      ]),
    );
  }

  String _parentOthersLabel(String parentLabel) {
    final others = 'Others'.i18n;
    return parentLabel == others ? others : '$parentLabel - $others';
  }

  void _showFeedback(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _showDetailPicker(SankeyDetailGroupInfo info) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final visible =
                _interaction.visibleDetailsByGroup[info.parentKey] ??
                info.defaultVisibleKeys;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.parentLabel,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Choose which items to show'.i18n,
                      style: subtitleTextStyle,
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: math.min(
                        MediaQuery.sizeOf(context).height * 0.55,
                        80.0 + info.items.length * 64.0,
                      ),
                      child: ListView(
                        children: [
                          for (final item in info.items)
                            CheckboxListTile(
                              value: visible.contains(item.key),
                              title: Text(item.label),
                              subtitle: Text(
                                formatDefaultCurrencyAmount(item.amount),
                              ),
                              contentPadding: EdgeInsets.zero,
                              onChanged: (checked) {
                                final next = Set<String>.of(visible);
                                if (checked == true) {
                                  next.add(item.key);
                                } else {
                                  next.remove(item.key);
                                }
                                final map = Map<String, Set<String>>.of(
                                  _interaction.visibleDetailsByGroup,
                                );
                                final collapsed = Set<String>.of(
                                  _interaction.collapsedGroups,
                                );
                                map[info.parentKey] = next;
                                if (next.isEmpty) {
                                  collapsed.add(info.parentKey);
                                } else {
                                  collapsed.remove(info.parentKey);
                                }
                                setState(() {
                                  _interaction = _interaction.copyWith(
                                    collapsedGroups: collapsed,
                                    visibleDetailsByGroup: map,
                                  );
                                });
                                setSheetState(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text('OK'.i18n),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _dimensionLabel(SankeyDimension dimension) => switch (dimension) {
    SankeyDimension.category => 'Category'.i18n,
    SankeyDimension.tag => 'Tags'.i18n,
    SankeyDimension.wallet => 'Wallets'.i18n,
    SankeyDimension.title => 'Title'.i18n,
  };

  String _tagPlacementLabel(SankeyTagPlacement placement) =>
      switch (placement) {
        SankeyTagPlacement.none => 'None'.i18n,
        SankeyTagPlacement.beforeCategories => 'Before categories'.i18n,
        SankeyTagPlacement.afterCategories => 'After categories'.i18n,
      };

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      // Let the preview paint the latest settings before capturing it.
      await WidgetsBinding.instance.endOfFrame;
      final boundary =
          _exportKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('Sankey preview is not available');
      }

      final image = await boundary.toImage(pixelRatio: _exportPixelRatio);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        throw StateError('Could not encode the Sankey image');
      }

      final directory = await getApplicationDocumentsDirectory();
      final file = File(p.join(directory.path, 'oinkoin_sankey.png'));
      await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);

      final success = await PlatformFileService.shareOrSaveFile(
        filePath: file.path,
        suggestedName: 'oinkoin_sankey.png',
      );
      if (!mounted) return;
      if (success) {
        messenger?.showSnackBar(
          SnackBar(content: Text('Sankey diagram exported'.i18n)),
        );
      }
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to export Sankey diagram');
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not export the Sankey diagram'.i18n)),
      );
    } finally {
      if (mounted) {
        setState(() => _generating = false);
      }
    }
  }

  Widget _buildDropdown<T>({
    required Key key,
    required String label,
    required T value,
    required List<T> options,
    required String Function(T) display,
    required ValueChanged<T> onChanged,
    bool nullable = false,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            key: key,
            value: value,
            isExpanded: true,
            items: [
              for (final option in options)
                DropdownMenuItem<T>(
                  value: option,
                  child: Text(display(option)),
                ),
            ],
            onChanged: (selected) {
              if (selected == null && !nullable) return;
              onChanged(selected as T);
            },
          ),
        ),
      ),
    );
  }

  List<String> _columnHeaders() {
    final headers = <String>['Income'.i18n, ''];
    for (final dimension in _composition.bucketStages) {
      headers.add(
        dimension == SankeyDimension.category
            ? 'Expenses'.i18n
            : _dimensionLabel(dimension),
      );
    }
    if (_composition.showTitles) {
      headers.add('Title'.i18n);
    }
    return headers;
  }

  @override
  Widget build(BuildContext context) {
    final data = SankeyService.buildDiagram(
      records: widget.records,
      composition: _composition,
      interaction: _interaction,
      wallets: widget.wallets,
      maxItemsPerColumn: _maxItemsPerColumn,
      darkBackground: _darkBackground,
      flowColorMode: _flowColorMode,
      showInteractiveMarkers: !_generating && _composition.showTitles,
    );
    final canGenerate = data.nodes.isNotEmpty && !_generating;
    final columnHeaders = _columnHeaders();
    const infoText =
        'Uses the currently filtered records and period. Transfers are excluded.';

    return Scaffold(
      appBar: AppBar(title: Text('Export Sankey'.i18n)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: SizedBox(
              height: math.min(MediaQuery.sizeOf(context).height * 0.36, 360),
              child: Center(
                child: AspectRatio(
                  aspectRatio:
                      SankeyExportCanvas.width / SankeyExportCanvas.height,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: InteractiveViewer(
                      maxScale: 5.0,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: RepaintBoundary(
                          key: _exportKey,
                          child: SankeyExportCanvas(
                            data: data,
                            title: 'Money flow'.i18n,
                            dateRangeLabel: getDateRangeStr(
                              widget.from,
                              widget.to,
                            ),
                            columnHeaders: columnHeaders,
                            darkBackground: _darkBackground,
                            showAmounts: _showAmounts,
                            interactive:
                                !_generating && _composition.showTitles,
                            onNodeTap: _onNodeTap,
                            onLinkTap: _onLinkTap,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                if (_composition.showTitles)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Text(
                      'Tap a group, detail or flow in the preview to open the available actions.'
                          .i18n,
                      style: subtitleTextStyle,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(infoText.i18n, style: subtitleTextStyle),
                ),
                SettingSeparator(title: 'Composition'.i18n),
                _buildDropdown<SankeyDimension>(
                  key: const Key('sankey-income-dimension'),
                  label: 'Income'.i18n,
                  value: _composition.incomeDimension,
                  options: _sideDimensions,
                  display: _dimensionLabel,
                  onChanged: (value) => _updateComposition(
                    _composition.copyWith(incomeDimension: value),
                  ),
                ),
                _buildDropdown<SankeyTagPlacement>(
                  key: const Key('sankey-tag-placement'),
                  label: 'Tags'.i18n,
                  value: _composition.tagPlacement,
                  options: SankeyTagPlacement.values,
                  display: _tagPlacementLabel,
                  onChanged: (value) => _updateComposition(
                    _composition.copyWith(tagPlacement: value),
                  ),
                ),
                SwitchListTile(
                  key: const Key('sankey-show-titles'),
                  title: Text('Titles'.i18n),
                  value: _composition.showTitles,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  onChanged: (value) => _updateComposition(
                    _composition.copyWith(showTitles: value),
                  ),
                ),
                SliderCustomizationItem(
                  title: 'Items per column'.i18n,
                  valueLabel: '$_maxItemsPerColumn',
                  value: _maxItemsPerColumn.toDouble(),
                  min: 3,
                  max: 15,
                  divisions: 12,
                  onChanged: (value) {
                    setState(() => _maxItemsPerColumn = value.round());
                  },
                ),
                SwitchListTile(
                  title: Text('Show amounts'.i18n),
                  value: _showAmounts,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  onChanged: (value) => setState(() => _showAmounts = value),
                ),
                SettingSeparator(title: 'Colors'.i18n),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: SegmentedButton<SankeyFlowColorMode>(
                    key: const Key('sankey-flow-colors'),
                    segments: [
                      ButtonSegment<SankeyFlowColorMode>(
                        value: SankeyFlowColorMode.categoryColors,
                        label: Text('Category colors'.i18n),
                      ),
                      ButtonSegment<SankeyFlowColorMode>(
                        value: SankeyFlowColorMode.incomeExpenses,
                        label: Text('Red / green'.i18n),
                      ),
                    ],
                    selected: {_flowColorMode},
                    onSelectionChanged: (selection) {
                      setState(() => _flowColorMode = selection.first);
                    },
                  ),
                ),
                SettingSeparator(title: 'Background'.i18n),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: SegmentedButton<bool>(
                    segments: [
                      ButtonSegment<bool>(
                        value: false,
                        label: Text('Light'.i18n),
                        icon: const Icon(Icons.light_mode_outlined),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        label: Text('Dark'.i18n),
                        icon: const Icon(Icons.dark_mode_outlined),
                      ),
                    ],
                    selected: {_darkBackground},
                    onSelectionChanged: (selection) {
                      setState(() => _darkBackground = selection.first);
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Semantics(
            identifier: 'sankey-generate',
            child: FilledButton.icon(
              onPressed: canGenerate ? _generate : null,
              icon: _generating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download),
              label: Text('Generate'.i18n),
            ),
          ),
        ),
      ),
    );
  }
}
