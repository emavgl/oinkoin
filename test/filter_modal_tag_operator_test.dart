import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/components/tag_chip.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/records/components/filter_modal_content.dart';

void main() {
  testWidgets('tag chips support select-all and an AND/OR/NOT operator', (
    tester,
  ) async {
    List<Category?>? appliedCategories;
    List<String>? appliedTags;
    bool? appliedCategoryOr;
    TagLogic? appliedTagLogic;
    final leisure = Category('Leisure', categoryType: CategoryType.expense);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FilterModalContent(
            categories: [leisure],
            tags: const ['tag1', 'tag2', 'tag3'],
            currentlySelectedCategories: [leisure],
            currentlySelectedTags: const [],
            currentCategoryTagOrLogic: false,
            currentTagLogic: TagLogic.and,
            onApplyFilters: (categories, selectedTags, categoryOr, tagLogic) {
              appliedCategories = categories;
              appliedTags = selectedTags;
              appliedCategoryOr = categoryOr;
              appliedTagLogic = tagLogic;
            },
          ),
        ),
      ),
    );

    final scrollable = find.byType(Scrollable).first;
    await tester.tap(find.text('Filter by Tags'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('filter-tag-tag1')),
      100,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();

    // Select all tags from the corner action.
    await tester.tap(find.byKey(const ValueKey('filter-special-select-all')));
    await tester.pumpAndSettle();
    for (final tag in ['tag1', 'tag2', 'tag3']) {
      expect(
        tester
            .widget<TagChip>(find.byKey(ValueKey('filter-tag-$tag')))
            .isSelected,
        isTrue,
      );
    }

    // Deselect all, then choose tag1 + tag2.
    await tester.tap(find.byKey(const ValueKey('filter-special-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-tag-tag1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-tag-tag2')));
    await tester.pumpAndSettle();

    // Tag operator: NOT ALL.
    final tagLogic = find.byKey(const ValueKey('filter-tag-logic'));
    await tester.scrollUntilVisible(tagLogic, 100, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(tagLogic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('NOT ALL').last);
    await tester.pumpAndSettle();

    // Categories vs Tags: switch the dropdown from AND to OR.
    final categoryLogic = find.byKey(
      const ValueKey('filter-category-tag-logic'),
    );
    await tester.scrollUntilVisible(categoryLogic, 100, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(categoryLogic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OR').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Apply Filters'));
    await tester.pumpAndSettle();

    expect(appliedCategories, [leisure]);
    expect(appliedTags, ['tag1', 'tag2']);
    expect(appliedTagLogic, TagLogic.notAll);
    expect(appliedCategoryOr, isTrue);
  });
}
