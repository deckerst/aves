import 'dart:math';

import 'package:aves/app_mode.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/bars/floating_bar.dart';
import 'package:aves/widgets/common/basic/draggable_scrollbar/notifications.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/extensions/media_query.dart';
import 'package:aves/widgets/navigation/nav_bar/floating.dart';
import 'package:aves/widgets/navigation/nav_item.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const AppBottomNavBar({
  super.key,
  required final Stream<DraggableScrollbarEvent> events,
  // collection loaded in the `CollectionPage`, if any
  final CollectionLens? currentCollection,
}) extends StatefulWidget {
  static EdgeInsets getMargin(double safeBottomPadding) {
    return EdgeInsets.only(left: 8, top: 8, right: 8, bottom: max(8, safeBottomPadding + 4));
  }

  static const barHeight = kBottomNavigationBarHeight;

  static double getHeightWithMargin(double safeBottomPadding) {
    return barHeight + getMargin(safeBottomPadding).vertical;
  }

  @override
  State<AppBottomNavBar> createState() => _AppBottomNavBarState();
}

class _AppBottomNavBarState extends State<AppBottomNavBar> {
  String? _lastRoute;

  @override
  void initState() {
    super.initState();
    _registerWidget(widget);
  }

  @override
  void didUpdateWidget(covariant AppBottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregisterWidget(oldWidget);
    _registerWidget(widget);
  }

  @override
  void dispose() {
    _unregisterWidget(widget);
    super.dispose();
  }

  void _registerWidget(AppBottomNavBar widget) {
    widget.currentCollection?.filterChangeNotifier.addListener(_onCollectionFilterChanged);
  }

  void _unregisterWidget(AppBottomNavBar widget) {
    widget.currentCollection?.filterChangeNotifier.removeListener(_onCollectionFilterChanged);
  }

  @override
  Widget build(BuildContext context) {
    final items = context.select<Settings, List<AvesNavItem>>((v) => v.bottomNavigationActions);
    if (items.length < 2) return const SizedBox();

    final bottomTheme = BottomNavigationBarTheme.of(context);
    final selectedIconTheme = bottomTheme.selectedIconTheme!;
    final unselectedIconTheme = bottomTheme.unselectedIconTheme!;
    final currentIndex = _getCurrentIndex(context, items);

    final safeBottomPadding = context.select<MediaQueryData, double>((mq) => mq.safeBottomPadding);
    Widget child = FloatingNavBar(
      scrollController: PrimaryScrollController.of(context),
      events: widget.events,
      childHeight: AppBottomNavBar.getHeightWithMargin(safeBottomPadding),
      child: SafeArea(
        bottom: false,
        child: MediaQuery.removePadding(
          context: context,
          // `bottom` is computed beforehand and used in multiple places,
          // so we remove it from context to prevent additional padding
          removeBottom: true,
          child: AvesFloatingBar(
            margin: AppBottomNavBar.getMargin(safeBottomPadding),
            builder: (context, backgroundColor, child) {
              return Container(
                color: backgroundColor,
                height: AppBottomNavBar.barHeight,
                child: Material(
                  // for touch splash circles
                  type: MaterialType.transparency,
                  child: child,
                ),
              );
            },
            child: Row(
              children: items.mapIndexed((index, item) {
                final selected = index == currentIndex;
                return Expanded(
                  child: Tooltip(
                    message: item.getText(context),
                    preferBelow: false,
                    child: InkResponse(
                      onTap: () => _goTo(context, items, index),
                      child: AnimatedTheme(
                        data: Theme.of(context).copyWith(
                          iconTheme: selected ? selectedIconTheme : unselectedIconTheme,
                        ),
                        child: item.getIcon(context),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );

    final animate = context.select<Settings, bool>((v) => v.animate);
    if (animate) {
      child = Hero(
        tag: 'nav-bar',
        flightShuttleBuilder: (flightContext, animation, flightDirection, fromHeroContext, toHeroContext) {
          return MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            child: toHeroContext.widget,
          );
        },
        child: child,
      );
    }

    return child;
  }

  void _onCollectionFilterChanged() => setState(() {});

  int _getCurrentIndex(BuildContext context, List<AvesNavItem> items) {
    // current route may be null during navigation
    final currentRoute = context.currentRouteName ?? _lastRoute;
    _lastRoute = currentRoute;

    final currentItem = items.firstWhereOrNull((item) {
      final itemRoute = item.route;
      if (currentRoute != itemRoute) return false;

      switch (itemRoute) {
        case CollectionPage.routeName:
          final currentFilters = widget.currentCollection?.filters ?? {};
          return const SetEquality().equals(currentFilters, item.filters ?? {});
        default:
          return true;
      }
    });
    final currentIndex = currentItem != null ? items.indexOf(currentItem) : 0;
    return currentIndex;
  }

  void _goTo(BuildContext context, List<AvesNavItem> items, int index) {
    final item = items[index];
    item.goTo(context, topLevel: null);
  }
}

class const NavBarPaddingSliver<T>({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final safeBottomPadding = context.select<MediaQueryData, double>((mq) => mq.safeBottomPadding);

    final isSelecting = context.select<Selection<T>?, bool>((v) => v?.isSelecting ?? false);
    final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
    final enableBottomNavigationBar = context.select<Settings, bool>((v) => v.enableBottomNavigationBar);

    final showBottomSelectionBar = isSelecting;
    final showBottomNavigationBar = canNavigate && enableBottomNavigationBar;
    final showBottomBar = showBottomSelectionBar || showBottomNavigationBar;

    return SliverToBoxAdapter(
      child: SizedBox(
        height: showBottomBar ? AppBottomNavBar.getHeightWithMargin(safeBottomPadding) : safeBottomPadding,
      ),
    );
  }
}
