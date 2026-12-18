import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/statistics/statistics-utils.dart';
import 'package:sankey_diagram_flutter/sankey_diagram_flutter.dart';

/// How records are grouped into a column of the Sankey diagram.
enum SankeyDimension { category, tag, wallet, title }

/// How the Sankey flows (links) are coloured.
enum SankeyFlowColorMode {
  /// Links fade between the colours of the connected category/group nodes.
  categoryColors,

  /// Income flows are green and expense flows are red, like amount colours in
  /// the rest of the app.
  incomeExpenses,
}

/// Where the optional tags layer sits on the expense side of the diagram.
enum SankeyTagPlacement { none, beforeCategories, afterCategories }

/// Describes how the exported Sankey is composed.
///
/// Money always flows through a Total node. On the expense side the Categories
/// column is always present; an optional Tags layer can be placed before the
/// categories or after them, and an optional Titles column can split the
/// expense groups further.
@immutable
class SankeyComposition {
  const SankeyComposition({
    this.incomeDimension = SankeyDimension.category,
    this.tagPlacement = SankeyTagPlacement.none,
    this.showTitles = false,
  });

  final SankeyDimension incomeDimension;
  final SankeyTagPlacement tagPlacement;
  final bool showTitles;

  /// Bucket columns between Total and the optional Titles column.
  List<SankeyDimension> get bucketStages => [
    if (tagPlacement == SankeyTagPlacement.beforeCategories)
      SankeyDimension.tag,
    SankeyDimension.category,
    if (tagPlacement == SankeyTagPlacement.afterCategories) SankeyDimension.tag,
  ];

  int get categoryStageIndex =>
      tagPlacement == SankeyTagPlacement.beforeCategories ? 1 : 0;

  /// Zero-based column holding Categories and the artificial Savings node.
  int get categoryColumn => 2 + categoryStageIndex;

  /// Zero-based column holding the optional Titles layer.
  int get titleColumn => 2 + bucketStages.length;

  bool get hasDetailColumn => showTitles;

  /// Total number of columns (Income, Total, bucket stages, optional Titles).
  int get columnCount => titleColumn + (showTitles ? 1 : 0);

  SankeyComposition copyWith({
    SankeyDimension? incomeDimension,
    SankeyTagPlacement? tagPlacement,
    bool? showTitles,
  }) {
    return SankeyComposition(
      incomeDimension: incomeDimension ?? this.incomeDimension,
      tagPlacement: tagPlacement ?? this.tagPlacement,
      showTitles: showTitles ?? this.showTitles,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SankeyComposition &&
          incomeDimension == other.incomeDimension &&
          tagPlacement == other.tagPlacement &&
          showTitles == other.showTitles;

  @override
  int get hashCode => Object.hash(incomeDimension, tagPlacement, showTitles);
}

/// Interactive choices the user made on the rendered Sankey.
///
/// [collapsedGroups] holds expense-group keys whose detail layer is hidden.
/// [visibleDetailsByGroup] holds explicit detail item keys to show for a
/// group; when absent, the default top items are shown and the rest go into
/// the group's "Others" node.
@immutable
class SankeyInteraction {
  const SankeyInteraction({
    this.collapsedGroups = const <String>{},
    this.visibleDetailsByGroup = const <String, Set<String>>{},
  });

  final Set<String> collapsedGroups;
  final Map<String, Set<String>> visibleDetailsByGroup;

  bool isGroupCollapsed(String parentKey) =>
      collapsedGroups.contains(parentKey);

  Set<String>? explicitDetailsFor(String parentKey) =>
      visibleDetailsByGroup[parentKey];

  SankeyInteraction copyWith({
    Set<String>? collapsedGroups,
    Map<String, Set<String>>? visibleDetailsByGroup,
  }) {
    return SankeyInteraction(
      collapsedGroups: collapsedGroups ?? this.collapsedGroups,
      visibleDetailsByGroup:
          visibleDetailsByGroup ?? this.visibleDetailsByGroup,
    );
  }
}

/// One selectable item in a detail group (for example an expense title).
class SankeyDetailItem {
  const SankeyDetailItem({
    required this.key,
    required this.label,
    required this.amount,
  });

  final String key;
  final String label;
  final double amount;
}

/// Everything the interactive editor needs to know about one expense group's
/// detail items.
class SankeyDetailGroupInfo {
  const SankeyDetailGroupInfo({
    required this.parentKey,
    required this.parentLabel,
    required this.items,
    required this.defaultVisibleKeys,
    required this.alwaysOtherValue,
    required this.minVisibleAmount,
  });

  final String parentKey;
  final String parentLabel;
  final List<SankeyDetailItem> items;
  final Set<String> defaultVisibleKeys;

  /// Items smaller than this would not have room for their label and are
  /// therefore always merged into "<Group> - Others".
  final double minVisibleAmount;

  /// Value of records without a detail (blank title/no tags), always merged
  /// into the group's "Others" node.
  final double alwaysOtherValue;
}

/// Builds the Sankey nodes and links for the records being exported.
///
/// Values are converted to the default currency (like statistics and the PDF
/// report). Unspent income is shown as an artificial `Savings` expense
/// category, while spending above income is fed by the artificial `Deficit`
/// source. Wallet transfers become wallet-to-wallet flows when the middle
/// column is Wallets.
class SankeyService {
  static const double _minFlow = 1e-6;
  static const double _minNodeHeight = 4.5;
  static const double _estimatedDiagramHeight = 600.0;
  static const double _estimatedNodePadding = 28.0;
  static const double _estimatedVerticalPadding = 8.0;
  static const String _totalId = 'total';
  static const String _savingsId = 'savings';
  static const String _deficitId = 'deficit';
  static const String _othersKey = '__others__';
  static const String _noWalletKey = 'wallet:__none__';
  static const String _noTagKey = 'tag:__none__';

  static const Color _totalColor = Color(0xFF546E7A);
  static const Color _othersColor = Color(0xFF78909C);
  static const Color _savingsColor = Color(0xFF2E7D32);
  static const Color _deficitColor = Color(0xFFC62828);
  static const Color _flowGreenColor = Color(0xFF2E7D32);
  static const Color _flowRedColor = Color(0xFFC62828);
  static const Color _flowNeutralColor = Color(0xFF607D8B);
  static const Color _noWalletColor = Color(0xFF78909C);
  static const Color _noTagColor = Color(0xFF78909C);

  static SankeyData buildDiagram({
    required List<Record?> records,
    SankeyComposition composition = const SankeyComposition(),
    SankeyInteraction interaction = const SankeyInteraction(),
    List<Wallet> wallets = const [],
    int maxItemsPerColumn = 8,
    bool darkBackground = false,
    bool showInteractiveMarkers = false,
    SankeyFlowColorMode flowColorMode = SankeyFlowColorMode.categoryColors,
  }) {
    final walletCurrencyMap = buildWalletCurrencyMap(wallets);
    final walletById = <int, Wallet>{
      for (final wallet in wallets)
        if (wallet.id != null) wallet.id!: wallet,
    };

    final flowRecords = _parseFlowRecords(records, walletCurrencyMap);
    if (flowRecords.isEmpty) {
      return const SankeyData(nodes: [], links: []);
    }

    final data = _buildTotalFlow(
      flowRecords,
      composition,
      interaction,
      walletById,
      maxItemsPerColumn,
      darkBackground,
      showInteractiveMarkers,
    );
    return _applyFlowColors(data, flowColorMode, darkBackground);
  }

  static SankeyData _applyFlowColors(
    SankeyData data,
    SankeyFlowColorMode mode,
    bool darkBackground,
  ) {
    if (mode != SankeyFlowColorMode.incomeExpenses) return data;
    final green = _legible(_flowGreenColor, darkBackground);
    final red = _legible(_flowRedColor, darkBackground);
    final neutral = _legible(_flowNeutralColor, darkBackground);
    return SankeyData(
      nodes: data.nodes,
      links: [
        for (final link in data.links)
          link.copyWith(color: _flowLinkColor(link, green, red, neutral)),
      ],
    );
  }

  static Color _flowLinkColor(
    SankeyLink link,
    Color green,
    Color red,
    Color neutral,
  ) {
    final source = link.sourceId;
    final target = link.targetId;
    if (source == _deficitId) return red;
    if (target == _savingsId) return green;
    if (source.startsWith('income:')) return green;
    if (source.startsWith('expense:') ||
        target.startsWith('expense:') ||
        target.startsWith('detail:') ||
        source == _totalId) {
      return red;
    }
    return neutral;
  }

  static List<_FlowRecord> _parseFlowRecords(
    List<Record?> records,
    Map<int, String?> walletCurrencyMap,
  ) {
    final flowRecords = <_FlowRecord>[];
    for (final record in records) {
      if (record == null || record.isTransfer) continue;
      final rawValue = getRecordValueInDefaultCurrency(
        record,
        walletCurrencyMap,
      );
      final amount = rawValue.abs();
      if (amount < _minFlow) continue;

      final categoryType = record.category?.categoryType;
      final bool isIncome;
      if (categoryType == CategoryType.income) {
        isIncome = true;
      } else if (categoryType == CategoryType.expense) {
        isIncome = false;
      } else {
        if (rawValue == 0) continue;
        isIncome = rawValue > 0;
      }

      final rawName = record.category?.name?.trim();
      final title = record.title?.trim() ?? '';
      final tags =
          record.tags
              .map((tag) => tag.trim())
              .where((tag) => tag.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      flowRecords.add(
        _FlowRecord(
          amount: amount,
          isIncome: isIncome,
          walletId: record.walletId,
          categoryName: (rawName == null || rawName.isEmpty)
              ? 'Uncategorized'.i18n
              : rawName,
          categoryColor: record.category?.color,
          title: title,
          tags: tags,
        ),
      );
    }
    return flowRecords;
  }

  /// Returns the detail items available under each expense group so the UI
  /// can let the user pick which ones to keep visible.
  static Map<String, SankeyDetailGroupInfo> detailGroups({
    required List<Record?> records,
    required SankeyComposition composition,
    List<Wallet> wallets = const [],
    int maxItemsPerColumn = 8,
  }) {
    if (!composition.showTitles) return const {};
    final walletCurrencyMap = buildWalletCurrencyMap(wallets);
    final walletById = <int, Wallet>{
      for (final wallet in wallets)
        if (wallet.id != null) wallet.id!: wallet,
    };
    final flowRecords = _parseFlowRecords(records, walletCurrencyMap);
    final incomeFlows = flowRecords.where((flow) => flow.isIncome).toList();
    final expenseFlows = flowRecords.where((flow) => !flow.isIncome).toList();
    final totalIncome = incomeFlows.fold<double>(
      0.0,
      (sum, flow) => sum + flow.amount,
    );
    final totalExpense = expenseFlows.fold<double>(
      0.0,
      (sum, flow) => sum + flow.amount,
    );
    final stages = _buildStageBuckets(
      expenseFlows,
      composition,
      walletById,
      maxItemsPerColumn,
      false,
      totalIncome,
      totalExpense,
    );
    final parentStage = stages.last;
    final parentLabels = {
      for (final bucket in parentStage.limited.nodes) bucket.key: bucket.label,
    };
    final aggregators = _collectDetailAggregators(
      expenseFlows,
      parentStage.dimension,
      SankeyDimension.title,
      parentStage.limited,
      walletById,
    );
    final minValue = _minValueForDetailColumn(totalExpense, maxItemsPerColumn);
    final defaultPlan = _planDefaultDetails(
      aggregators,
      maxItemsPerColumn,
      minValue,
    );

    final result = <String, SankeyDetailGroupInfo>{};
    aggregators.forEach((parentKey, aggregator) {
      final parentLabel = parentLabels[parentKey] ?? parentKey;
      final missing = aggregator.buckets[_othersKey];
      final named =
          aggregator.buckets.values
              .where((bucket) => bucket.key != _othersKey)
              .toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      result[parentKey] = SankeyDetailGroupInfo(
        parentKey: parentKey,
        parentLabel: parentLabel,
        items: [
          for (final bucket in named)
            SankeyDetailItem(
              key: bucket.key,
              label: bucket.label,
              amount: bucket.value,
            ),
        ],
        defaultVisibleKeys: {
          for (final bucket
              in defaultPlan[parentKey]?.kept ?? const <_Bucket>[])
            bucket.key,
        },
        alwaysOtherValue: missing?.value ?? 0.0,
        minVisibleAmount: minValue,
      );
    });
    return result;
  }

  static SankeyData _buildTotalFlow(
    List<_FlowRecord> flowRecords,
    SankeyComposition composition,
    SankeyInteraction interaction,
    Map<int, Wallet> walletById,
    int maxItems,
    bool darkBackground,
    bool showInteractiveMarkers,
  ) {
    final incomeFlows = flowRecords.where((flow) => flow.isIncome).toList();
    final expenseFlows = flowRecords.where((flow) => !flow.isIncome).toList();
    final rawIncome = incomeFlows.fold<double>(
      0.0,
      (sum, flow) => sum + flow.amount,
    );
    final rawExpense = expenseFlows.fold<double>(
      0.0,
      (sum, flow) => sum + flow.amount,
    );
    if (rawIncome < _minFlow && rawExpense < _minFlow) {
      return const SankeyData(nodes: [], links: []);
    }

    final savings = math.max(0.0, rawIncome - rawExpense);
    final deficit = math.max(0.0, rawExpense - rawIncome);
    final incomeAgg = _collectBuckets(
      incomeFlows,
      composition.incomeDimension,
      walletById,
    );
    final incomeLimited = incomeAgg.limit(
      maxItems,
      darkBackground: darkBackground,
      minValue: _minValueForColumn(rawIncome + deficit, maxItems),
    );
    final stages = _buildStageBuckets(
      expenseFlows,
      composition,
      walletById,
      maxItems,
      darkBackground,
      rawIncome,
      rawExpense,
    );

    final _DetailLayer? detailLayer;
    if (composition.showTitles) {
      final parentStage = stages.last;
      detailLayer = _buildDetailLayer(
        expenseFlows,
        parentStage.dimension,
        SankeyDimension.title,
        parentStage.limited,
        walletById,
        maxItems,
        darkBackground,
        interaction,
        minValue: _minValueForDetailColumn(rawExpense, maxItems),
        showInteractiveMarkers: showInteractiveMarkers,
        column: composition.titleColumn,
      );
    } else {
      detailLayer = null;
    }

    final nodes = <SankeyNode>[
      for (final bucket in incomeLimited.nodes)
        _bucketNode(_incomeId(bucket.key), bucket, 0),
      if (deficit >= _minFlow)
        _plainNode(
          id: _deficitId,
          label: 'Deficit'.i18n,
          color: _legible(_deficitColor, darkBackground),
          column: 0,
        ),
      _plainNode(
        id: _totalId,
        label: 'Total'.i18n,
        color: _legible(_totalColor, darkBackground),
        column: 1,
      ),
    ];

    for (var i = 0; i < stages.length; i++) {
      final stage = stages[i];
      final isTitleParent = composition.showTitles && i == stages.length - 1;
      for (final bucket in stage.limited.nodes) {
        if (isTitleParent) {
          nodes.add(
            _plainNode(
              id: _expenseId(bucket.key),
              label: _expenseNodeLabel(
                bucket.label,
                bucket.key,
                interaction,
                showInteractiveMarkers,
                detailLayer,
              ),
              color: bucket.color,
              column: stage.column,
              metadata: _expenseNodeMetadata(
                detailLayer,
                bucket.key,
                bucket.label,
                interaction,
              ),
            ),
          );
        } else {
          nodes.add(_bucketNode(_expenseId(bucket.key), bucket, stage.column));
        }
      }
    }

    if (detailLayer != null) {
      nodes.addAll(detailLayer.nodes);
    }
    if (savings >= _minFlow) {
      nodes.add(
        _plainNode(
          id: _savingsId,
          label: 'Savings'.i18n,
          color: _legible(_savingsColor, darkBackground),
          column: composition.categoryColumn,
        ),
      );
    }

    final links = <SankeyLink>[
      for (final bucket in incomeLimited.nodes)
        if (bucket.value >= _minFlow)
          SankeyLink(
            sourceId: _incomeId(bucket.key),
            targetId: _totalId,
            value: bucket.value,
          ),
      if (deficit >= _minFlow)
        SankeyLink(sourceId: _deficitId, targetId: _totalId, value: deficit),
      if (savings >= _minFlow)
        SankeyLink(sourceId: _totalId, targetId: _savingsId, value: savings),
    ];

    final firstStage = stages.first;
    for (final bucket in firstStage.limited.nodes) {
      if (bucket.value >= _minFlow) {
        links.add(
          SankeyLink(
            sourceId: _totalId,
            targetId: _expenseId(bucket.key),
            value: bucket.value,
          ),
        );
      }
    }

    for (var i = 0; i < stages.length - 1; i++) {
      final fromStage = stages[i];
      final toStage = stages[i + 1];
      final rawFlows = _stageFlows(
        expenseFlows,
        fromStage.dimension,
        toStage.dimension,
        walletById,
      );
      final mapped = _remapFlows(
        rawFlows,
        fromStage.limited.keyMap,
        toStage.limited.keyMap,
      );
      mapped.forEach((fromKey, row) {
        row.forEach((toKey, value) {
          if (value >= _minFlow) {
            links.add(
              SankeyLink(
                sourceId: _expenseId(fromKey),
                targetId: _expenseId(toKey),
                value: value,
              ),
            );
          }
        });
      });
    }

    if (detailLayer != null) {
      links.addAll(detailLayer.links);
    }

    return SankeyData(nodes: nodes, links: links);
  }

  static List<_StageBuckets> _buildStageBuckets(
    List<_FlowRecord> expenseFlows,
    SankeyComposition composition,
    Map<int, Wallet> walletById,
    int maxItems,
    bool darkBackground,
    double rawIncome,
    double rawExpense,
  ) {
    final savings = math.max(0.0, rawIncome - rawExpense);
    final stages = <_StageBuckets>[];
    var index = 0;
    for (final dimension in composition.bucketStages) {
      final aggregator = _collectBuckets(expenseFlows, dimension, walletById);
      final columnTotal = dimension == SankeyDimension.category
          ? rawExpense + savings
          : rawExpense;
      final limited = aggregator.limit(
        maxItems,
        darkBackground: darkBackground,
        minValue: _minValueForColumn(columnTotal, maxItems),
      );
      stages.add(
        _StageBuckets(
          dimension: dimension,
          limited: limited,
          column: 2 + index,
        ),
      );
      index++;
    }
    return stages;
  }

  static Map<String, Map<String, double>> _stageFlows(
    List<_FlowRecord> expenseFlows,
    SankeyDimension fromDimension,
    SankeyDimension toDimension,
    Map<int, Wallet> walletById,
  ) {
    final flows = <String, Map<String, double>>{};
    for (final flow in expenseFlows) {
      final fromRefs = _refsFor(flow, fromDimension, walletById);
      final toRefs = _refsFor(flow, toDimension, walletById);
      for (final fromRef in fromRefs) {
        for (final toRef in toRefs) {
          final value = flow.amount * fromRef.fraction * toRef.fraction;
          if (value < _minFlow) continue;
          _addFlow(flows, fromRef.key, toRef.key, value);
        }
      }
    }
    return flows;
  }

  static Map<String, _BucketAggregator> _collectDetailAggregators(
    Iterable<_FlowRecord> expenseFlows,
    SankeyDimension expenseDimension,
    SankeyDimension detailDimension,
    _LimitedBuckets expenseLimited,
    Map<int, Wallet> walletById,
  ) {
    final parentLabels = {
      for (final bucket in expenseLimited.nodes) bucket.key: bucket.label,
    };
    final aggregators = <String, _BucketAggregator>{};
    for (final flow in expenseFlows) {
      final parentRefs = _refsFor(flow, expenseDimension, walletById);
      final detailRefs = _detailRefsFor(flow, detailDimension, walletById);
      for (final parentRef in parentRefs) {
        final parentKey = expenseLimited.keyMap[parentRef.key]!;
        final parentLabel = parentLabels[parentKey] ?? parentRef.label;
        final aggregator = aggregators.putIfAbsent(
          parentKey,
          _BucketAggregator.new,
        );
        for (final detailRef in detailRefs) {
          final value = flow.amount * parentRef.fraction * detailRef.fraction;
          if (value < _minFlow) continue;
          if (detailRef.key == _othersKey) {
            aggregator.add(
              _othersKey,
              _parentOthersLabel(parentLabel),
              _othersColor,
              value,
            );
          } else {
            aggregator.add(
              detailRef.key,
              detailRef.label,
              detailRef.color,
              value,
            );
          }
        }
      }
    }
    return aggregators;
  }

  /// Builds the optional detail column under each expense group. Remaining
  /// items and records with no value (blank title, no tags) are grouped per
  /// parent into a "<Parent> - Others" node. Nodes too small to show a label
  /// are aggregated into that Others node too, so no unlabeled line is drawn.
  static _DetailLayer _buildDetailLayer(
    Iterable<_FlowRecord> expenseFlows,
    SankeyDimension expenseDimension,
    SankeyDimension detailDimension,
    _LimitedBuckets expenseLimited,
    Map<int, Wallet> walletById,
    int maxItems,
    bool darkBackground,
    SankeyInteraction interaction, {
    required double minValue,
    required bool showInteractiveMarkers,
    required int column,
  }) {
    final parentLabels = {
      for (final bucket in expenseLimited.nodes) bucket.key: bucket.label,
    };
    final aggregators = _collectDetailAggregators(
      expenseFlows,
      expenseDimension,
      detailDimension,
      expenseLimited,
      walletById,
    );
    final defaultPlan = _planDefaultDetails(aggregators, maxItems, minValue);
    final availableParents = {
      for (final entry in aggregators.entries)
        if (entry.value.buckets.values.any(
          (bucket) => bucket.key != _othersKey && bucket.value >= _minFlow,
        ))
          entry.key,
    };
    final renderedParents = <String>{};

    final nodes = <SankeyNode>[];
    final links = <SankeyLink>[];
    aggregators.forEach((parentKey, aggregator) {
      if (interaction.isGroupCollapsed(parentKey)) return;
      final parentLabel = parentLabels[parentKey] ?? parentKey;
      final explicit = interaction.explicitDetailsFor(parentKey);
      final List<_Bucket> kept;
      final double othersValue;
      if (explicit == null) {
        final plan = defaultPlan[parentKey];
        if (plan == null) return;
        kept = plan.kept;
        othersValue = plan.othersValue;
      } else {
        final selection = _resolveExplicitDetails(
          aggregator,
          explicit,
          minValue,
        );
        if (selection == null) return;
        kept = selection.kept;
        othersValue = selection.othersValue;
      }
      if (kept.isEmpty) return;
      renderedParents.add(parentKey);

      for (final bucket in kept) {
        if (bucket.value < _minFlow) continue;
        final label = showInteractiveMarkers
            ? _withMarker(bucket.label, '⋯')
            : bucket.label;
        nodes.add(
          _plainNode(
            id: _detailId('$parentKey|${bucket.key}'),
            label: label,
            color: _legible(
              bucket.color ?? ColorUtils.fromSeed(bucket.label),
              darkBackground,
            ),
            column: column,
            metadata: {
              'kind': 'detail',
              'parentKey': parentKey,
              'parentLabel': parentLabel,
              'detailKey': bucket.key,
              'isOthers': false,
              'label': bucket.label,
            },
          ),
        );
        links.add(
          SankeyLink(
            sourceId: _expenseId(parentKey),
            targetId: _detailId('$parentKey|${bucket.key}'),
            value: bucket.value,
          ),
        );
      }

      if (othersValue >= _minFlow) {
        final othersLabel = _parentOthersLabel(parentLabel);
        nodes.add(
          _plainNode(
            id: _detailId('$parentKey|$_othersKey'),
            label: othersLabel,
            color: _legible(_othersColor, darkBackground),
            column: column,
            metadata: {
              'kind': 'detail',
              'parentKey': parentKey,
              'parentLabel': parentLabel,
              'detailKey': _othersKey,
              'isOthers': true,
              'label': othersLabel,
            },
          ),
        );
        links.add(
          SankeyLink(
            sourceId: _expenseId(parentKey),
            targetId: _detailId('$parentKey|$_othersKey'),
            value: othersValue,
          ),
        );
      }
    });

    return _DetailLayer(
      nodes: nodes,
      links: links,
      availableParents: availableParents,
      renderedParents: renderedParents,
    );
  }

  static Map<String, _ParentDetailPlan> _planDefaultDetails(
    Map<String, _BucketAggregator> aggregators,
    int maxItems,
    double minValue,
  ) {
    final namedByParent = <String, List<_Bucket>>{};
    final totalByParent = <String, double>{};
    aggregators.forEach((parentKey, aggregator) {
      final named =
          aggregator.buckets.values
              .where((bucket) => bucket.key != _othersKey)
              .toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      namedByParent[parentKey] = named;
      totalByParent[parentKey] = aggregator.total;
    });

    final visibleParents =
        totalByParent.entries
            .where(
              (entry) => entry.value >= minValue && entry.value >= _minFlow,
            )
            .map((entry) => entry.key)
            .toList()
          ..sort((a, b) => totalByParent[b]!.compareTo(totalByParent[a]!));
    final maxNodes = maxItems > 0 ? maxItems : 1 << 30;
    if (visibleParents.length > maxNodes) {
      visibleParents.removeRange(maxNodes, visibleParents.length);
    }

    final keptByParent = <String, List<_Bucket>>{
      for (final parent in visibleParents) parent: <_Bucket>[],
    };
    final othersByParent = <String, double>{
      for (final parent in visibleParents) parent: totalByParent[parent]!,
    };
    final nextIndex = <String, int>{
      for (final parent in visibleParents) parent: 0,
    };
    var budgetLeft = maxItems > 0 ? maxItems : 1 << 30;

    while (true) {
      String? bestParent;
      _Bucket? bestBucket;
      var bestCost = 0;
      for (final parent in visibleParents) {
        final named = namedByParent[parent]!;
        final index = nextIndex[parent]!;
        if (index >= named.length) continue;
        final bucket = named[index];
        if (bucket.value < minValue) {
          nextIndex[parent] = named.length;
          continue;
        }
        final newOthers = othersByParent[parent]! - bucket.value;
        final valid = newOthers >= minValue || newOthers < _minFlow;
        if (!valid) {
          nextIndex[parent] = named.length;
          continue;
        }
        final hadKept = keptByParent[parent]!.isNotEmpty;
        final othersRemain = newOthers >= minValue;
        final cost = othersRemain ? (hadKept ? 1 : 2) : (hadKept ? 0 : 1);
        if (cost > budgetLeft) continue;
        if (bestBucket == null || bucket.value > bestBucket.value) {
          bestParent = parent;
          bestBucket = bucket;
          bestCost = cost;
        }
      }
      if (bestParent == null || bestBucket == null) break;
      keptByParent[bestParent]!.add(bestBucket);
      othersByParent[bestParent] =
          othersByParent[bestParent]! - bestBucket.value;
      nextIndex[bestParent] = nextIndex[bestParent]! + 1;
      budgetLeft -= bestCost;
    }

    final result = <String, _ParentDetailPlan>{};
    for (final parent in visibleParents) {
      var kept = keptByParent[parent]!;
      var othersValue = othersByParent[parent]!;
      if (othersValue > _minFlow && othersValue < minValue && kept.isNotEmpty) {
        final largest = kept.first;
        kept = [
          _Bucket(
            key: largest.key,
            label: largest.label,
            color: largest.color,
            value: largest.value + othersValue,
          ),
          ...kept.skip(1),
        ];
        othersValue = 0.0;
      }
      result[parent] = _ParentDetailPlan(
        kept: List<_Bucket>.unmodifiable(kept),
        othersValue: othersValue >= _minFlow ? othersValue : 0.0,
      );
    }
    return result;
  }

  static _DetailSelection? _resolveExplicitDetails(
    _BucketAggregator aggregator,
    Set<String> visible,
    double minValue,
  ) {
    final total = aggregator.total;
    if (total < minValue || total < _minFlow) return null;
    final named =
        aggregator.buckets.values
            .where((bucket) => bucket.key != _othersKey)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final kept = <_Bucket>[];
    var othersValue = aggregator.buckets[_othersKey]?.value ?? 0.0;
    for (final bucket in named) {
      if (visible.contains(bucket.key)) {
        kept.add(bucket);
      } else {
        othersValue += bucket.value;
      }
    }
    if (othersValue > _minFlow && othersValue < minValue && kept.isNotEmpty) {
      final largest = kept.first;
      kept[0] = _Bucket(
        key: largest.key,
        label: largest.label,
        color: largest.color,
        value: largest.value + othersValue,
      );
      othersValue = 0.0;
    }
    return _DetailSelection(
      kept: kept,
      othersValue: othersValue >= _minFlow ? othersValue : 0.0,
    );
  }

  static List<_GroupRef> _detailRefsFor(
    _FlowRecord flow,
    SankeyDimension dimension,
    Map<int, Wallet> walletById,
  ) {
    if (dimension == SankeyDimension.title && flow.title.isEmpty) {
      return const [
        _GroupRef(
          key: _othersKey,
          label: '',
          color: _othersColor,
          fraction: 1.0,
        ),
      ];
    }
    if (dimension == SankeyDimension.tag && flow.tags.isEmpty) {
      return const [
        _GroupRef(
          key: _othersKey,
          label: '',
          color: _othersColor,
          fraction: 1.0,
        ),
      ];
    }
    return _refsFor(flow, dimension, walletById);
  }

  static String _parentOthersLabel(String parentLabel) {
    final others = 'Others'.i18n;
    return parentLabel == others ? others : '$parentLabel - $others';
  }

  static _BucketAggregator _collectBuckets(
    Iterable<_FlowRecord> flows,
    SankeyDimension dimension,
    Map<int, Wallet> walletById,
  ) {
    final aggregator = _BucketAggregator();
    for (final flow in flows) {
      for (final ref in _refsFor(flow, dimension, walletById)) {
        aggregator.add(
          ref.key,
          ref.label,
          ref.color,
          flow.amount * ref.fraction,
        );
      }
    }
    return aggregator;
  }

  static List<_GroupRef> _refsFor(
    _FlowRecord flow,
    SankeyDimension dimension,
    Map<int, Wallet> walletById,
  ) {
    switch (dimension) {
      case SankeyDimension.category:
        return [
          _GroupRef(
            key: 'category:${flow.categoryName}',
            label: flow.categoryName,
            color: flow.categoryColor,
            fraction: 1.0,
          ),
        ];
      case SankeyDimension.wallet:
        final key = _walletKey(flow.walletId);
        return [
          _GroupRef(
            key: key,
            label: _walletLabel(flow.walletId, walletById),
            color: _walletColor(flow.walletId, walletById),
            fraction: 1.0,
          ),
        ];
      case SankeyDimension.title:
        if (flow.title.isEmpty) {
          return [
            _GroupRef(
              key: _othersKey,
              label: 'Others'.i18n,
              color: _othersColor,
              fraction: 1.0,
            ),
          ];
        }
        return [
          _GroupRef(
            key: 'title:${flow.title}',
            label: flow.title,
            color: ColorUtils.fromSeed('title:${flow.title}'),
            fraction: 1.0,
          ),
        ];
      case SankeyDimension.tag:
        if (flow.tags.isEmpty) {
          return [
            _GroupRef(
              key: _noTagKey,
              label: 'No tag'.i18n,
              color: _noTagColor,
              fraction: 1.0,
            ),
          ];
        }
        final fraction = 1.0 / flow.tags.length;
        return [
          for (final tag in flow.tags)
            _GroupRef(
              key: 'tag:$tag',
              label: tag,
              color: ColorUtils.fromSeed('tag:$tag'),
              fraction: fraction,
            ),
        ];
    }
  }

  static void _addFlow(
    Map<String, Map<String, double>> flows,
    String from,
    String to,
    double value,
  ) {
    flows
        .putIfAbsent(from, () => <String, double>{})
        .update(to, (current) => current + value, ifAbsent: () => value);
  }

  static double _minValueForColumn(
    double columnTotal,
    int maxItems, {
    int? estimatedNodes,
  }) {
    if (columnTotal <= 0) return 0;
    final nodes = estimatedNodes ?? (maxItems > 0 ? maxItems : 1);
    final available =
        _estimatedDiagramHeight -
        (_estimatedVerticalPadding * 2) -
        math.max(0, nodes - 1) * _estimatedNodePadding;
    if (available <= _minNodeHeight) return columnTotal;
    return columnTotal * (_minNodeHeight / available);
  }

  static double _minValueForDetailColumn(double columnTotal, int maxItems) {
    final nodes = maxItems > 0 ? maxItems * 2 : 2;
    return _minValueForColumn(columnTotal, maxItems, estimatedNodes: nodes);
  }

  static String _expenseNodeLabel(
    String label,
    String key,
    SankeyInteraction interaction,
    bool showInteractiveMarkers,
    _DetailLayer? detailLayer,
  ) {
    final hasDetail = detailLayer?.availableParents.contains(key) ?? false;
    final isRendered = detailLayer?.renderedParents.contains(key) ?? false;
    if (!showInteractiveMarkers || !hasDetail) {
      return label;
    }
    final marker = interaction.isGroupCollapsed(key) || !isRendered
        ? '\u25B8'
        : '\u25BE';
    return _withMarker(label, marker);
  }

  static Map<String, dynamic> _expenseNodeMetadata(
    _DetailLayer? detailLayer,
    String key,
    String label,
    SankeyInteraction interaction,
  ) {
    return {
      'kind': 'expenseGroup',
      'parentKey': key,
      'label': label,
      'hasDetail': detailLayer?.availableParents.contains(key) ?? false,
      'isRendered': detailLayer?.renderedParents.contains(key) ?? false,
      'isCollapsed': interaction.isGroupCollapsed(key),
    };
  }

  static String _withMarker(String label, String marker) {
    const maxBaseLength = 22;
    final base = label.length <= maxBaseLength
        ? label
        : '${label.substring(0, maxBaseLength - 1)}…';
    return '$base $marker';
  }

  static Map<String, Map<String, double>> _remapFlows(
    Map<String, Map<String, double>> flows,
    Map<String, String> fromMap,
    Map<String, String> toMap,
  ) {
    final result = <String, Map<String, double>>{};
    flows.forEach((from, row) {
      final mappedFrom = fromMap[from];
      if (mappedFrom == null) return;
      row.forEach((to, value) {
        final mappedTo = toMap[to];
        if (mappedTo == null) return;
        _addFlow(result, mappedFrom, mappedTo, value);
      });
    });
    return result;
  }

  static String _walletKey(int? walletId) =>
      walletId == null ? _noWalletKey : 'wallet:$walletId';

  static String _walletLabel(int? walletId, Map<int, Wallet> walletById) {
    if (walletId == null) return 'No wallet'.i18n;
    final wallet = walletById[walletId];
    if (wallet != null) return wallet.name;
    return 'Wallet #$walletId';
  }

  static Color _walletColor(int? walletId, Map<int, Wallet> walletById) {
    if (walletId == null) return _noWalletColor;
    final wallet = walletById[walletId];
    return wallet?.color ?? ColorUtils.fromSeed(wallet?.name ?? '$walletId');
  }

  static SankeyNode _bucketNode(
    String id,
    _NodeBucket bucket,
    int column, {
    Map<String, dynamic>? metadata,
  }) {
    return _plainNode(
      id: id,
      label: bucket.label,
      color: bucket.color,
      column: column,
      metadata: metadata,
    );
  }

  static SankeyNode _plainNode({
    required String id,
    required String label,
    required Color color,
    required int column,
    Map<String, dynamic>? metadata,
  }) {
    return SankeyNode(
      id: id,
      label: _truncateLabel(label),
      color: color,
      column: column,
      metadata: metadata,
    );
  }

  /// Keeps node colors visible on the chosen export background.
  static Color _legible(Color color, bool darkBackground) {
    final luminance = color.computeLuminance();
    if (darkBackground && luminance < 0.12) {
      return ColorUtils.lighten(color, 0.4);
    }
    if (!darkBackground && luminance > 0.78) {
      return ColorUtils.darken(color, 0.45);
    }
    return color;
  }

  static String _truncateLabel(String label) {
    const maxLength = 24;
    if (label.length <= maxLength) return label;
    return '${label.substring(0, maxLength - 1)}…';
  }

  static String _incomeId(String key) => 'income:$key';
  static String _expenseId(String key) => 'expense:$key';
  static String _detailId(String key) => 'detail:$key';
}

class _FlowRecord {
  const _FlowRecord({
    required this.amount,
    required this.isIncome,
    required this.walletId,
    required this.categoryName,
    required this.categoryColor,
    required this.title,
    required this.tags,
  });

  final double amount;
  final bool isIncome;
  final int? walletId;
  final String categoryName;
  final Color? categoryColor;
  final String title;
  final List<String> tags;
}

class _GroupRef {
  const _GroupRef({
    required this.key,
    required this.label,
    required this.color,
    required this.fraction,
  });

  final String key;
  final String label;
  final Color? color;
  final double fraction;
}

class _Bucket {
  _Bucket({
    required this.key,
    required this.label,
    required this.color,
    this.value = 0.0,
  });

  final String key;
  final String label;
  final Color? color;
  double value;
}

class _BucketAggregator {
  final Map<String, _Bucket> buckets = <String, _Bucket>{};

  double get total =>
      buckets.values.fold<double>(0.0, (sum, bucket) => sum + bucket.value);

  bool containsKey(String key) => buckets.containsKey(key);

  void ensure(String key, String label, Color? color) {
    buckets.putIfAbsent(
      key,
      () => _Bucket(key: key, label: label, color: color),
    );
  }

  void add(String key, String label, Color? color, double value) {
    final existing = buckets[key];
    if (existing != null) {
      existing.value += value;
    } else {
      buckets[key] = _Bucket(
        key: key,
        label: label,
        color: color,
        value: value,
      );
    }
  }

  _LimitedBuckets limit(
    int maxItems, {
    required bool darkBackground,
    String? othersLabel,
    double minValue = 0.0,
  }) {
    final customOthersLabel = othersLabel ?? 'Others'.i18n;
    final existingOthers = buckets[SankeyService._othersKey];
    final named =
        buckets.values
            .where((bucket) => bucket.key != SankeyService._othersKey)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));

    final eligible = named.where((bucket) => bucket.value >= minValue).toList();
    final belowMin = named.where((bucket) => bucket.value < minValue).toList();
    final totalCount = eligible.length + (existingOthers == null ? 0 : 1);

    int keepCount;
    if (maxItems <= 0) {
      keepCount = eligible.length;
    } else if (totalCount <= maxItems && belowMin.isEmpty) {
      keepCount = eligible.length;
    } else {
      keepCount = math.min(eligible.length, math.max(0, maxItems - 1));
    }

    final kept = eligible.take(keepCount).toList();
    final rest = [...belowMin, ...eligible.skip(keepCount)];
    double othersValue = existingOthers?.value ?? 0.0;
    for (final bucket in rest) {
      othersValue += bucket.value;
    }

    // A remainder too small to show its own label is merged into the largest
    // visible node instead of drawing a line to an unlabeled node.
    double extraToLargest = 0.0;
    if (othersValue > SankeyService._minFlow &&
        othersValue < minValue &&
        kept.isNotEmpty) {
      extraToLargest = othersValue;
      othersValue = 0.0;
    }

    final keptNodes = <_NodeBucket>[
      for (var i = 0; i < kept.length; i++)
        _NodeBucket(
          key: kept[i].key,
          label: kept[i].label,
          color: SankeyService._legible(
            kept[i].color ?? ColorUtils.fromSeed(kept[i].label),
            darkBackground,
          ),
          value: kept[i].value + (i == 0 ? extraToLargest : 0.0),
        ),
    ];
    final includeOthers =
        (othersValue >= minValue && othersValue > SankeyService._minFlow) ||
        (keptNodes.isEmpty && othersValue > SankeyService._minFlow);
    final nodes = <_NodeBucket>[
      ...keptNodes,
      if (includeOthers)
        _NodeBucket(
          key: SankeyService._othersKey,
          label: customOthersLabel,
          color: SankeyService._legible(
            SankeyService._othersColor,
            darkBackground,
          ),
          value: othersValue,
        ),
    ]..sort((a, b) => b.value.compareTo(a.value));

    final keptKeys = kept.map((bucket) => bucket.key).toSet();
    final mergedIntoKey = extraToLargest > 0 ? kept.first.key : null;
    return _LimitedBuckets(
      nodes: nodes,
      keyMap: {
        for (final bucket in named)
          bucket.key: keptKeys.contains(bucket.key)
              ? bucket.key
              : (mergedIntoKey ?? SankeyService._othersKey),
        if (existingOthers != null)
          SankeyService._othersKey: mergedIntoKey ?? SankeyService._othersKey,
      },
    );
  }
}

class _StageBuckets {
  const _StageBuckets({
    required this.dimension,
    required this.limited,
    required this.column,
  });

  final SankeyDimension dimension;
  final _LimitedBuckets limited;
  final int column;
}

class _DetailLayer {
  const _DetailLayer({
    required this.nodes,
    required this.links,
    required this.availableParents,
    required this.renderedParents,
  });

  final List<SankeyNode> nodes;
  final List<SankeyLink> links;
  final Set<String> availableParents;
  final Set<String> renderedParents;
}

class _ParentDetailPlan {
  const _ParentDetailPlan({required this.kept, required this.othersValue});

  final List<_Bucket> kept;
  final double othersValue;
}

class _DetailSelection {
  const _DetailSelection({required this.kept, required this.othersValue});

  final List<_Bucket> kept;
  final double othersValue;
}

class _LimitedBuckets {
  const _LimitedBuckets({required this.nodes, required this.keyMap});

  final List<_NodeBucket> nodes;
  final Map<String, String> keyMap;

  double get total =>
      nodes.fold<double>(0.0, (sum, bucket) => sum + bucket.value);
}

class _NodeBucket {
  const _NodeBucket({
    required this.key,
    required this.label,
    required this.color,
    required this.value,
  });

  final String key;
  final String label;
  final Color color;
  final double value;
}
