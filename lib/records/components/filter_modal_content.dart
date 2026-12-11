import 'package:flutter/material.dart';
import 'package:piggybank/components/tag_chip.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/tag-logic.dart';

import '../../models/category-type.dart';

typedef FilterApplyCallback = void Function(
  List<Category?> selectedCategories,
  List<String> selectedTags,
  bool categoryTagOrLogic,
  TagLogic tagLogic,
);

class FilterModalContent extends StatefulWidget {
  final List<Category?> categories;
  final List<String> tags;
  final FilterApplyCallback onApplyFilters;

  final List<Category?> currentlySelectedCategories;
  final List<String> currentlySelectedTags;
  final bool currentCategoryTagOrLogic;
  final TagLogic currentTagLogic;

  const FilterModalContent({
    Key? key,
    required this.categories,
    required this.tags,
    required this.onApplyFilters,
    required this.currentlySelectedCategories,
    required this.currentlySelectedTags,
    required this.currentCategoryTagOrLogic,
    required this.currentTagLogic,
  }) : super(key: key);

  @override
  State<FilterModalContent> createState() => _FilterModalContentState();
}

class _FilterModalContentState extends State<FilterModalContent> {
  Set<Category?> _categoriesToShow = {};
  Set<String> _tagsToShow = {};

  List<Category?> _selectedCategories = [];
  List<String> _selectedTags = [];

  bool _categoryTagOrLogic = false;
  TagLogic _tagLogic = TagLogic.and;

  static const double _logicDropdownWidth = 112;

  final ScrollController _scrollController = ScrollController();
  bool _categoriesExpanded = true;
  bool _tagsExpanded = false;
  bool _logicExpanded = false;

  @override
  void initState() {
    super.initState();

    _categoriesToShow = widget.categories.toSet();
    _categoriesToShow.addAll(widget.currentlySelectedCategories);

    _tagsToShow = widget.tags.toSet();
    _tagsToShow.addAll(widget.currentlySelectedTags);

    _selectedCategories = List.from(widget.currentlySelectedCategories);
    _selectedTags = List.from(widget.currentlySelectedTags);

    _categoryTagOrLogic = widget.currentCategoryTagOrLogic;
    _tagLogic = widget.currentTagLogic;
    _tagsExpanded = _hasTags;
    _logicExpanded = _hasTags;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  bool get _hasSelections =>
      _selectedCategories.isNotEmpty || _hasTags;

  bool get _hasTags => _selectedTags.isNotEmpty;

  void _onApplyFilters() {
    widget.onApplyFilters(
      _selectedCategories,
      _selectedTags,
      _categoryTagOrLogic,
      _tagLogic,
    );
    Navigator.pop(context);
  }

  void _clearAllFilters() {
    setState(() {
      _selectedCategories = [];
      _selectedTags = [];
      _categoryTagOrLogic = false;
      _tagLogic = TagLogic.and;
      _categoriesExpanded = true;
      _tagsExpanded = false;
      _logicExpanded = false;
    });
  }

  List<Category?> _getCategoriesByType(CategoryType? type) {
    return _categoriesToShow
        .where((category) => category?.categoryType == type)
        .toList();
  }

  void _toggleCategory(Category? category, bool selected) {
    setState(() {
      if (selected) {
        _selectedCategories.add(category);
      } else {
        _selectedCategories.remove(category);
      }
      if (_hasTags) {
        _logicExpanded = true;
      }
    });
  }

  void _toggleTag(String tag, bool selected) {
    setState(() {
      if (selected) {
        _selectedTags.add(tag);
      } else {
        _selectedTags.remove(tag);
      }
      _logicExpanded = _hasTags;
    });
  }

  bool _allCategoriesSelected(List<Category?> categories) {
    return categories.isNotEmpty &&
        categories.every(_selectedCategories.contains);
  }

  void _toggleAllCategories(List<Category?> categories) {
    setState(() {
      if (_allCategoriesSelected(categories)) {
        _selectedCategories.removeWhere(categories.contains);
      } else {
        _selectedCategories = {..._selectedCategories, ...categories}.toList();
      }
      if (_hasTags) {
        _logicExpanded = true;
      }
    });
  }

  bool get _allTagsSelected =>
      _tagsToShow.isNotEmpty && _tagsToShow.every(_selectedTags.contains);

  void _toggleAllTags() {
    setState(() {
      if (_allTagsSelected) {
        _selectedTags = [];
      } else {
        _selectedTags = _tagsToShow.toList();
      }
      _logicExpanded = _hasTags;
    });
  }

  Widget _buildSectionHeader({
    required String title,
    required IconData icon,
    required bool expanded,
    required VoidCallback onTap,
    VoidCallback? onToggleAll,
    Key? toggleAllKey,
    bool allSelected = false,
    int count = 0,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 20, color: colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onToggleAll != null)
                IconButton(
                  key: toggleAllKey,
                  onPressed: onToggleAll,
                  tooltip: 'Select all'.i18n,
                  icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
                  visualDensity: VisualDensity.compact,
                ),
              if (count > 0)
                Container(
                  constraints: const BoxConstraints(minWidth: 24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    count.toString(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colorScheme.onPrimaryContainer,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              Icon(
                expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryChips(List<Category?> categories, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: categories.map((category) {
          return TagChip(
            labelText: category?.name ?? '',
            isSelected: _selectedCategories.contains(category),
            selectedColor: color.withValues(alpha: 0.2),
            onSelected: (selected) => _toggleCategory(category, selected),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildCategoryGroup({
    required String title,
    required List<Category?> categories,
    required Color color,
    required IconData icon,
  }) {
    if (categories.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
            IconButton(
              onPressed: () => _toggleAllCategories(categories),
              tooltip: 'Select all'.i18n,
              icon: Icon(
                _allCategoriesSelected(categories)
                    ? Icons.deselect
                    : Icons.select_all,
              ),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildCategoryChips(categories, color),
      ],
    );
  }

  Widget _buildCategoryOptions(
    List<Category?> expenseCategories,
    List<Category?> incomeCategories,
  ) {
    if (expenseCategories.isEmpty && incomeCategories.isEmpty) {
      return const SizedBox.shrink();
    }

    final hasBothTypes =
        expenseCategories.isNotEmpty && incomeCategories.isNotEmpty;
    if (!hasBothTypes) {
      final isExpense = expenseCategories.isNotEmpty;
      return _buildCategoryGroup(
        title: (isExpense ? 'Expense Categories' : 'Income Categories').i18n,
        categories: isExpense ? expenseCategories : incomeCategories,
        color: isExpense ? Colors.red[600]! : Colors.green[600]!,
        icon: isExpense
            ? Icons.remove_circle_outline
            : Icons.add_circle_outline,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCategoryGroup(
          title: 'Expense Categories'.i18n,
          categories: expenseCategories,
          color: Colors.red[600]!,
          icon: Icons.remove_circle_outline,
        ),
        Divider(color: Theme.of(context).colorScheme.outlineVariant),
        _buildCategoryGroup(
          title: 'Income Categories'.i18n,
          categories: incomeCategories,
          color: Colors.green[600]!,
          icon: Icons.add_circle_outline,
        ),
      ],
    );
  }

  Widget _buildTagOptions() {
    if (_tagsToShow.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          'No tags found'.i18n,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final tags = _tagsToShow.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final tag in tags)
            TagChip(
              key: ValueKey('filter-tag-$tag'),
              labelText: tag,
              isSelected: _selectedTags.contains(tag),
              onSelected: (selected) => _toggleTag(tag, selected),
            ),
        ],
      ),
    );
  }

  Widget _buildDropdownRow<T>({
    Key? key,
    required IconData icon,
    required String title,
    required T value,
    required List<T> options,
    required String Function(T) label,
    required ValueChanged<T> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
          ),
          SizedBox(
            width: _logicDropdownWidth,
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                key: key,
                value: value,
                isDense: true,
                isExpanded: true,
                borderRadius: BorderRadius.circular(8),
                items: [
                  for (final option in options)
                    DropdownMenuItem(
                      value: option,
                      child: Text(label(option)),
                    ),
                ],
                onChanged: (selected) {
                  if (selected != null) onChanged(selected);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _tagLogicLabel(TagLogic logic) => switch (logic) {
        TagLogic.and => 'AND',
        TagLogic.or => 'OR',
        TagLogic.not => 'NOT',
        TagLogic.notAll => 'NOT ALL',
      };

  Widget _buildTagLogicDropdown() {
    return _buildDropdownRow<TagLogic>(
      key: const ValueKey('filter-tag-logic'),
      icon: Icons.local_offer_outlined,
      title: 'Between Tags'.i18n,
      value: _tagLogic,
      options: TagLogic.values,
      label: _tagLogicLabel,
      onChanged: (logic) => setState(() => _tagLogic = logic),
    );
  }

  Widget _buildCategoryTagLogicDropdown() {
    // false = AND, true = OR, matching category_tag_or_logic in storage.
    return _buildDropdownRow<bool>(
      key: const ValueKey('filter-category-tag-logic'),
      icon: Icons.category_outlined,
      title: 'Between Categories and Tags'.i18n,
      value: _categoryTagOrLogic,
      options: const [false, true],
      label: (orLogic) => orLogic ? 'OR' : 'AND',
      onChanged: (orLogic) =>
          setState(() => _categoryTagOrLogic = orLogic),
    );
  }

  Widget _buildLogicOptions() {
    if (!_hasTags) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTagLogicDropdown(),
          if (_selectedCategories.isNotEmpty)
            _buildCategoryTagLogicDropdown(),
          _buildLogicExplanation(),
        ],
      ),
    );
  }

  Widget _buildLogicExplanation() {
    String? categoryPart;
    if (_selectedCategories.isNotEmpty) {
      final categories = _selectedCategories
          .map((category) => '**${category?.name ?? ''}**')
          .join(' OR ');
      categoryPart = '($categories)';
    }

    String? tagOperatorPart;
    if (_selectedTags.isNotEmpty) {
      final connector =
          _tagLogic == TagLogic.or || _tagLogic == TagLogic.not
              ? ' OR '
              : ' AND ';
      final tags =
          _selectedTags.map((tag) => '**$tag**').join(connector);
      tagOperatorPart =
          _tagLogic == TagLogic.not || _tagLogic == TagLogic.notAll
              ? 'NOT ($tags)'
              : '($tags)';
    }

    final tagPart = tagOperatorPart;

    String explanation = '';
    if (categoryPart != null && tagPart != null) {
      explanation =
          '$categoryPart ${_categoryTagOrLogic ? 'OR' : 'AND'} $tagPart';
    } else if (categoryPart != null) {
      explanation = categoryPart;
    } else if (tagPart != null) {
      explanation = tagPart;
    }

    return RichText(
      text: TextSpan(
        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
        children: _parseMarkdownText(
          'Showing records matching: %s'.i18n.fill([explanation]),
        ),
      ),
    );
  }

  List<TextSpan> _parseMarkdownText(String text) {
    final spans = <TextSpan>[];
    final expression = RegExp(r'\*\*(.*?)\*\*');
    var lastMatchEnd = 0;

    for (final match in expression.allMatches(text)) {
      if (match.start > lastMatchEnd) {
        spans.add(TextSpan(text: text.substring(lastMatchEnd, match.start)));
      }

      spans.add(
        TextSpan(
          text: match.group(1),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
      lastMatchEnd = match.end;
    }

    if (lastMatchEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastMatchEnd)));
    }

    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final expenseCategories = _getCategoriesByType(CategoryType.expense);
    final incomeCategories = _getCategoriesByType(CategoryType.income);

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Filters'.i18n,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_hasSelections)
                  IconButton(
                    onPressed: _clearAllFilters,
                    tooltip: 'Clear All Filters'.i18n,
                    icon: const Icon(Icons.restart_alt),
                  ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: 'Close'.i18n,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Divider(color: colorScheme.outlineVariant),
            const SizedBox(height: 4),
            Expanded(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.only(bottom: 8),
                children: [
                  _buildSectionHeader(
                    title: 'Filter by Categories'.i18n,
                    icon: Icons.category_outlined,
                    expanded: _categoriesExpanded,
                    count: _selectedCategories.length,
                    onTap: () => setState(
                      () => _categoriesExpanded = !_categoriesExpanded,
                    ),
                  ),
                  if (_categoriesExpanded)
                    _buildCategoryOptions(expenseCategories, incomeCategories),
                  if (_tagsToShow.isNotEmpty) ...[
                    Divider(color: colorScheme.outlineVariant),
                    _buildSectionHeader(
                      title: 'Filter by Tags'.i18n,
                      icon: Icons.local_offer_outlined,
                      expanded: _tagsExpanded,
                      count: _selectedTags.length,
                      onToggleAll: _toggleAllTags,
                      toggleAllKey: const ValueKey('filter-special-select-all'),
                      allSelected: _allTagsSelected,
                      onTap: () =>
                          setState(() => _tagsExpanded = !_tagsExpanded),
                    ),
                    if (_tagsExpanded) _buildTagOptions(),
                    if (_hasTags) ...[
                      Divider(color: colorScheme.outlineVariant),
                      _buildSectionHeader(
                        title: 'Filter Logic'.i18n,
                        icon: Icons.tune,
                        expanded: _logicExpanded,
                        onTap: () =>
                            setState(() => _logicExpanded = !_logicExpanded),
                      ),
                      if (_logicExpanded) _buildLogicOptions(),
                    ],
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _onApplyFilters,
                icon: const Icon(Icons.check),
                label: Text('Apply Filters'.i18n, textAlign: TextAlign.center),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
