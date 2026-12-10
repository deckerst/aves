import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/explorer/page.dart';
import 'package:aves/widgets/filter_grids/albums_page.dart';
import 'package:aves/widgets/filter_grids/tags_page.dart';
import 'package:aves/widgets/home/home_page.dart';
import 'package:aves/widgets/navigation/nav_item.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const NavBarContent({
  super.key,
  // collection loaded in the `CollectionPage`, if any
  final CollectionLens? currentCollection,
}) extends StatefulWidget {
  @override
  State<NavBarContent> createState() => _NavBarContentState();
}

class _NavBarContentState extends State<NavBarContent> {
  String? _lastRoute;

  @override
  void initState() {
    super.initState();
    _registerWidget(widget);
  }

  @override
  void didUpdateWidget(covariant NavBarContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregisterWidget(oldWidget);
    _registerWidget(widget);
  }

  @override
  void dispose() {
    _unregisterWidget(widget);
    super.dispose();
  }

  void _registerWidget(NavBarContent widget) {
    widget.currentCollection?.filterChangeNotifier.addListener(_onCollectionFilterChanged);
  }

  void _unregisterWidget(NavBarContent widget) {
    widget.currentCollection?.filterChangeNotifier.removeListener(_onCollectionFilterChanged);
  }

  @override
  Widget build(BuildContext context) {
    final items = context.select<Settings, List<AvesNavItem>>((v) => v.bottomNavigationActions);

    final bottomTheme = BottomNavigationBarTheme.of(context);
    final selectedIconTheme = bottomTheme.selectedIconTheme!;
    final unselectedIconTheme = bottomTheme.unselectedIconTheme!;
    final currentIndex = _getCurrentIndex(context, items);

    return Row(
      children: items.mapIndexed((index, item) {
        final selected = index == currentIndex;
        return Expanded(
          child: Tooltip(
            message: item.getText(context),
            preferBelow: false,
            child: InkResponse(
              onTap: () => _goTo(context, items, index),
              child: SizedBox(
                height: kMinInteractiveDimension,
                child: AnimatedTheme(
                  data: Theme.of(context).copyWith(
                    iconTheme: selected ? selectedIconTheme : unselectedIconTheme,
                  ),
                  child: item.getIcon(context),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  void _onCollectionFilterChanged() => setState(() {});

  int? _getCurrentIndex(BuildContext context, List<AvesNavItem> items) {
    // current route may be null during navigation
    final currentRoute = context.currentRouteName ?? _lastRoute;
    _lastRoute = currentRoute;

    final currentItem = items.firstWhereOrNull((item) {
      var itemRoute = item.route;
      if (itemRoute == HomePage.routeName) {
        switch (settings.homePage) {
          case HomePageSetting.collection:
            itemRoute = CollectionPage.routeName;
          case HomePageSetting.albums:
            itemRoute = AlbumListPage.routeName;
          case HomePageSetting.tags:
            itemRoute = TagListPage.routeName;
          case HomePageSetting.explorer:
            itemRoute = ExplorerPage.routeName;
        }
      }

      if (currentRoute != itemRoute) return false;

      switch (itemRoute) {
        case CollectionPage.routeName:
          final currentFilters = widget.currentCollection?.filters ?? {};
          return const SetEquality().equals(currentFilters, item.filters ?? {});
        default:
          return true;
      }
    });
    final currentIndex = currentItem != null ? items.indexOf(currentItem) : null;
    return currentIndex;
  }

  void _goTo(BuildContext context, List<AvesNavItem> items, int index) {
    final item = items[index];
    item.goTo(context, topLevel: null);
  }
}
