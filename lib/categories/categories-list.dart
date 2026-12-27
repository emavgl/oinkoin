import 'package:flutter/material.dart';
import 'package:piggybank/categories/edit-category-page.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/helpers/list-utility-functions.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/category.dart';

import '../components/category_icon_circle.dart';

class CategoriesList extends StatefulWidget {
  /// Renders the categories of a given categoryType as a vertical list.
  ///
  /// When [enableManualSorting] is true, drag handles are shown and the user
  /// can reorder the list. Each reorder calls [onReorderPending] with the
  /// updated list (not yet persisted).
  final List<Category?> categories;
  final void Function()? callback;
  final bool enableManualSorting;
  final void Function(List<Category?>)? onReorderPending;

  CategoriesList(
    this.categories, {
    this.callback,
    this.enableManualSorting = false,
    this.onReorderPending,
  });

  @override
  CategoriesListState createState() => CategoriesListState();
}

class CategoriesListState extends State<CategoriesList> {
  late List<Category?> _categories;
  final _biggerFont = const TextStyle(fontSize: 18.0);

  @override
  void initState() {
    super.initState();
    _categories = List.from(widget.categories);
  }

  @override
  void didUpdateWidget(CategoriesList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.categories != widget.categories) {
      _categories = List.from(widget.categories);
    }
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      _categories = moveListItem(_categories, oldIndex, newIndex);
    });
    widget.onReorderPending?.call(List.from(_categories));
  }

  Widget _buildCategories() {
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      itemCount: _categories.length,
      onReorderItem: _onReorder,
      // The page has an "add category" button: keep the last row above it.
      padding: withBottomBarClearance(
        context,
        const EdgeInsets.fromLTRB(6, 6, 6, 6 + bottomBarFabSpace),
      ),
      itemBuilder: (context, i) {
        final category = _categories[i]!;
        final isLast = i == _categories.length - 1;
        return Column(
          key: ValueKey('${category.categoryType!.index}:${category.name}'),
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildCategory(category, i),
            if (!isLast) const Divider(thickness: 0.5),
          ],
        );
      },
    );
  }

  Widget _buildCategory(Category category, int index) {
    final icon = CategoryIconCircle(
      iconEmoji: category.iconEmoji,
      iconDataFromDefaultIconSet: category.icon,
      backgroundColor: category.color,
      overlayIcon: category.isArchived ? Icons.archive : null,
    );
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: widget.enableManualSorting
          ? null
          : () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      EditCategoryPage(passedCategory: category),
                ),
              );
              if (widget.callback != null) widget.callback!();
            },
      child: Opacity(
        opacity: category.isArchived ? 0.8 : 1.0, // Dim the tile
        child: ListTile(
          leading: widget.enableManualSorting
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ReorderableDragStartListener(
                      index: index,
                      child: Icon(
                        Icons.drag_handle,
                        color: cs.onSurface.withValues(alpha: 0.35),
                      ),
                    ),
                    const SizedBox(width: 8),
                    icon,
                  ],
                )
              : icon,
          title: Text(category.name!, style: _biggerFont),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.all(15),
      child: _categories.isEmpty
          ? Column(
              children: <Widget>[
                Image.asset('assets/images/no_entry_2.png', width: 200),
                Text(
                  "No categories yet.".i18n,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22.0),
                ),
              ],
            )
          : _buildCategories(),
    );
  }
}
