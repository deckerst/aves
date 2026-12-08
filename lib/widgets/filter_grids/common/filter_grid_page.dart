import 'dart:async';

import 'package:aves/app_mode.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/grouping/common.dart';
import 'package:aves/model/highlight.dart';
import 'package:aves/model/query.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/vaults/vaults.dart';
import 'package:aves/theme/colors.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/widgets/collection/loading.dart';
import 'package:aves/widgets/common/basic/draggable_scrollbar/notifications.dart';
import 'package:aves/widgets/common/basic/draggable_scrollbar/scrollbar.dart';
import 'package:aves/widgets/common/basic/insets.dart';
import 'package:aves/widgets/common/basic/scaffold.dart';
import 'package:aves/widgets/common/behaviour/pop/double_back.dart';
import 'package:aves/widgets/common/behaviour/pop/scope.dart';
import 'package:aves/widgets/common/behaviour/pop/tv_navigation.dart';
import 'package:aves/widgets/common/behaviour/sloppy_scroll_physics.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/extensions/media_query.dart';
import 'package:aves/widgets/common/grid/item_tracker.dart';
import 'package:aves/widgets/common/grid/scaling.dart';
import 'package:aves/widgets/common/grid/sections/fixed/scale_grid.dart';
import 'package:aves/widgets/common/grid/sections/list_layout.dart';
import 'package:aves/widgets/common/grid/selector.dart';
import 'package:aves/widgets/common/grid/sliver.dart';
import 'package:aves/widgets/common/grid/theme.dart';
import 'package:aves/widgets/common/identity/aves_filter_chip.dart';
import 'package:aves/widgets/common/identity/scroll_thumb.dart';
import 'package:aves/widgets/common/providers/filter_group_provider.dart';
import 'package:aves/widgets/common/providers/tile_extent_controller_provider.dart';
import 'package:aves/widgets/common/thumbnail/image.dart';
import 'package:aves/widgets/common/tile_extent_controller.dart';
import 'package:aves/widgets/filter_grids/common/action_delegates/chip_set.dart';
import 'package:aves/widgets/filter_grids/common/covered_filter_chip.dart';
import 'package:aves/widgets/filter_grids/common/draggable_thumb_label.dart';
import 'package:aves/widgets/filter_grids/common/filter_tile.dart';
import 'package:aves/widgets/filter_grids/common/list_details_theme.dart';
import 'package:aves/widgets/filter_grids/common/section_keys.dart';
import 'package:aves/widgets/filter_grids/common/section_layout.dart';
import 'package:aves/widgets/filter_grids/common/selection_bar.dart';
import 'package:aves/widgets/navigation/drawer/app_drawer.dart';
import 'package:aves/widgets/navigation/nav_bar/nav_bar.dart';
import 'package:aves/widgets/navigation/tv_rail.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

typedef QueryTest<T extends CollectionFilter> = List<FilterGridItem<T>> Function(BuildContext context, List<FilterGridItem<T>> filters, String query);

class FilterGridPage<T extends CollectionFilter, CSAD extends ChipSetActionDelegate<T>> extends StatelessWidget {
  final String? settingsRouteKey;
  final CSAD actionDelegate;
  final Widget appBar;
  final ValueNotifier<double> appBarHeightNotifier;
  final ScrollController scrollController;
  final Map<ChipSectionKey, List<FilterGridItem<T>>> sections;
  final Set<T> newFilters;
  final SortFactor sortFactor;
  final bool showHeaders, selectable;
  final Widget Function() emptyBuilder;
  final HeroType heroType;
  final Widget? floatingActionButton;
  final FilterTileTapCallback<T> onTileTap;
  final StreamController<DraggableScrollbarEvent> _draggableScrollBarEventStreamController = StreamController.broadcast();

  new({
    super.key,
    this.settingsRouteKey,
    required this.actionDelegate,
    required this.appBar,
    required this.appBarHeightNotifier,
    required this.scrollController,
    required this.sections,
    required this.newFilters,
    required this.sortFactor,
    required this.showHeaders,
    required this.selectable,
    required this.emptyBuilder,
    required this.heroType,
    this.floatingActionButton,
    required this.onTileTap,
  });

  @override
  Widget build(BuildContext context) {
    return settings.useTvLayout ? _buildTelevisionPage(context) : _buildMobilePage(context);
  }

  Widget _buildTelevisionPage(BuildContext context) {
    final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
    return AvesScaffold(
      body: canNavigate
          ? Row(
              children: [
                TvRail(
                  controller: context.read<TvRailController>(),
                ),
                Expanded(child: _buildBody(context)),
              ],
            )
          : DirectionalSafeArea(
              top: false,
              end: false,
              bottom: false,
              child: _buildBody(context),
            ),
      resizeToAvoidBottomInset: false,
      extendBody: true,
    );
  }

  Widget _buildMobilePage(BuildContext context) {
    return NotificationListener<DraggableScrollbarNotification>(
      onNotification: (notification) {
        _draggableScrollBarEventStreamController.add(notification.event);
        return false;
      },
      child: AvesScaffold(
        body: _buildBody(context),
        floatingActionButton: floatingActionButton,
        drawer: _buildDrawer(context),
        bottomNavigationBar: _buildBottomBar(context),
        resizeToAvoidBottomInset: false,
        extendBody: true,
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final body = GestureAreaProtectorStack(
      child: DirectionalSafeArea(
        start: !settings.useTvLayout,
        top: false,
        bottom: false,
        child: ValueListenableBuilder<double>(
          valueListenable: appBarHeightNotifier,
          builder: (context, appBarHeight, child) {
            return _FilterGrid<T>(
              // key is expected by test driver
              key: const Key('filter-grid'),
              settingsRouteKey: settingsRouteKey,
              appBar: appBar,
              appBarHeight: MediaQuery.paddingOf(context).top + appBarHeight,
              scrollController: scrollController,
              sections: sections,
              newFilters: newFilters,
              sortFactor: sortFactor,
              showHeaders: showHeaders,
              selectable: selectable,
              emptyBuilder: emptyBuilder,
              heroType: heroType,
              onTileTap: onTileTap,
            );
          },
        ),
      ),
    );
    return body;
  }

  Widget? _buildDrawer(BuildContext context) {
    final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
    return canNavigate ? const AppDrawer() : null;
  }

  Widget? _buildBottomBar(BuildContext context) {
    final isSelecting = context.select<Selection<FilterGridItem<T>>?, bool>((v) => v?.isSelecting ?? false);
    final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
    final enableBottomNavigationBar = context.select<Settings, bool>((s) => s.enableBottomNavigationBar);

    final showBottomSelectionBar = isSelecting && !settings.useTvLayout;
    final showBottomNavigationBar = canNavigate && enableBottomNavigationBar;

    Widget? bottomBar;
    if (showBottomSelectionBar) {
      bottomBar = FilterGridSelectionBar<T, CSAD>(
        actionDelegate: actionDelegate,
      );
    } else if (showBottomNavigationBar) {
      bottomBar = AppBottomNavBar(
        events: _draggableScrollBarEventStreamController.stream,
      );
    } else {
      // dummy widget so that `AnimatedSwitcher` takes no space,
      // and FAB is displayed at the bottom as expected
      bottomBar = const SizedBox();
    }

    return AnimatedSwitcher(
      duration: context.select<DurationsData, Duration>((v) => v.iconAnimation),
      switchInCurve: Curves.easeInOutCubic,
      switchOutCurve: Curves.easeInOutCubic,
      child: bottomBar,
    );
  }
}

class const _FilterGrid<T extends CollectionFilter>({
  super.key,
  required final String? settingsRouteKey,
  required final Widget appBar,
  required final double appBarHeight,
  required final ScrollController scrollController,
  required final Map<ChipSectionKey, List<FilterGridItem<T>>> sections,
  required final Set<T> newFilters,
  required final SortFactor sortFactor,
  required final bool showHeaders,
  required final bool selectable,
  required final Widget Function() emptyBuilder,
  required final HeroType heroType,
  required final FilterTileTapCallback<T> onTileTap,
}) extends StatefulWidget {
  @override
  State<_FilterGrid<T>> createState() => _FilterGridState<T>();
}

class _FilterGridState<T extends CollectionFilter> extends State<_FilterGrid<T>> {
  TileExtentController? _tileExtentController;

  @override
  void dispose() {
    _tileExtentController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _tileExtentController ??= TileExtentController(
      settingsRouteKey: widget.settingsRouteKey ?? context.currentRouteName!,
      columnCountDefault: settings.useTvLayout ? 4 : 3,
      extentMin: 60,
      extentMax: 300,
      spacing: 8,
      horizontalPadding: 2,
    );
    return AvesPopScope(
      handlers: [
        APopHandler(
          canPop: (context) => context.select<Selection<FilterGridItem<T>>, bool>((v) => !v.isSelecting),
          onPopBlocked: (context) => context.read<Selection<FilterGridItem<T>>>().browse(),
        ),
        APopHandler(
          canPop: (context) => context.read<FilterGroupNotifier?>()?.value == null,
          onPopBlocked: (context) {
            final filterGroupNotifier = context.read<FilterGroupNotifier>();
            filterGroupNotifier.value = FilterGrouping.getParentGroup(filterGroupNotifier.value);
          },
        ),
        tvNavigationPopHandler,
        doubleBackPopHandler,
      ],
      child: TileExtentControllerProvider(
        controller: _tileExtentController!,
        child: _FilterGridContent<T>(
          appBar: widget.appBar,
          appBarHeight: widget.appBarHeight,
          scrollController: widget.scrollController,
          sections: widget.sections,
          newFilters: widget.newFilters,
          sortFactor: widget.sortFactor,
          showHeaders: widget.showHeaders,
          selectable: widget.selectable,
          emptyBuilder: widget.emptyBuilder,
          heroType: widget.heroType,
          onTileTap: widget.onTileTap,
        ),
      ),
    );
  }
}

class const _FilterGridContent<T extends CollectionFilter>({
  super.key,
  required final Widget appBar,
  required final double appBarHeight,
  required final ScrollController scrollController,
  required final Map<ChipSectionKey, List<FilterGridItem<T>>> sections,
  required final Set<T> newFilters,
  required final SortFactor sortFactor,
  required final bool showHeaders,
  required final bool selectable,
  required final Widget Function() emptyBuilder,
  required final HeroType heroType,
  required final FilterTileTapCallback<T> onTileTap,
}) extends StatefulWidget {
  @override
  State<_FilterGridContent<T>> createState() => _FilterGridContentState<T>();
}

class _FilterGridContentState<T extends CollectionFilter> extends State<_FilterGridContent<T>> {
  final ValueNotifier<double> _appBarHeightNotifier = ValueNotifier(0);
  final ValueNotifier<FilterGridItem<T>?> _focusedItemNotifier = ValueNotifier(null);

  static final _regexRegex = RegExp('^/(.*)/\$');

  @override
  void didUpdateWidget(covariant _FilterGridContent<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _appBarHeightNotifier.value = widget.appBarHeight;
  }

  @override
  void dispose() {
    _appBarHeightNotifier.dispose();
    _focusedItemNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = context.read<CollectionSource>();
    final settingsRouteKey = context.read<TileExtentController>().settingsRouteKey!;
    final tileLayout = context.select<Settings, TileLayout>((v) => v.getTileLayout(settingsRouteKey));
    return Selector<Query, bool>(
      selector: (context, query) => query.enabled,
      builder: (context, queryEnabled, child) {
        return ValueListenableBuilder<String>(
          valueListenable: context.select<Query, ValueNotifier<String>>((query) => query.queryNotifier),
          builder: (context, query, child) {
            Map<ChipSectionKey, List<FilterGridItem<T>>> visibleSections;
            if (queryEnabled && query.isNotEmpty) {
              visibleSections = {};
              final test = _buildQueryPredicate(query, context);
              widget.sections.forEach((sectionKey, sectionFilters) {
                final visibleFilters = sectionFilters.where(test).toList();
                if (visibleFilters.isNotEmpty) {
                  visibleSections[sectionKey] = visibleFilters;
                }
              });
            } else {
              visibleSections = widget.sections;
            }

            final sectionedListLayoutProvider = ValueListenableBuilder<double>(
              valueListenable: context.select<TileExtentController, ValueNotifier<double>>((controller) => controller.extentNotifier),
              builder: (context, thumbnailExtent, child) {
                return Selector<TileExtentController, (double, int, double, double)>(
                  selector: (context, c) => (c.viewportSize.width, c.columnCount, c.spacing, c.horizontalPadding),
                  builder: (context, c, child) {
                    final (scrollableWidth, columnCount, tileSpacing, horizontalPadding) = c;
                    // do not listen for animation delay change
                    final target = context.read<DurationsData>().staggeredAnimationPageTarget;
                    final tileAnimationDelay = context.read<TileExtentController>().getTileAnimationDelay(target);

                    final textScaler = MediaQuery.textScalerOf(context);
                    final tileHeight = CoveredFilterChip.tileHeight(
                      extent: thumbnailExtent,
                      textScaler: textScaler,
                      showText: tileLayout != .list,
                    );
                    return GridTheme(
                      extent: thumbnailExtent,
                      child: FilterListDetailsTheme(
                        extent: thumbnailExtent,
                        child: ListenableBuilder(
                          listenable: vaults.lockStateChangeNotifier,
                          builder: (context, child) {
                            return SectionedFilterListLayoutProvider<T>(
                              sections: visibleSections,
                              showHeaders: widget.showHeaders,
                              selectable: widget.selectable,
                              tileLayout: tileLayout,
                              scrollableWidth: scrollableWidth,
                              columnCount: columnCount,
                              spacing: tileSpacing,
                              horizontalPadding: horizontalPadding,
                              tileWidth: thumbnailExtent,
                              tileHeight: tileHeight,
                              tileBuilder: (gridItem, tileSize) {
                                final extent = tileSize.shortestSide;
                                final tile = InteractiveFilterTile(
                                  gridItem: gridItem,
                                  chipExtent: extent,
                                  thumbnailExtent: extent,
                                  tileLayout: tileLayout,
                                  banner: _getFilterBanner(context, gridItem.filter),
                                  heroType: widget.heroType,
                                  onTap: widget.onTileTap,
                                );
                                if (!settings.useTvLayout) return tile;

                                return Focus(
                                  onFocusChange: (focused) {
                                    if (focused) {
                                      _focusedItemNotifier.value = gridItem;
                                    } else if (_focusedItemNotifier.value == gridItem) {
                                      _focusedItemNotifier.value = null;
                                    }
                                  },
                                  child: ValueListenableBuilder<FilterGridItem<T>?>(
                                    valueListenable: _focusedItemNotifier,
                                    builder: (context, focusedItem, child) {
                                      return AnimatedScale(
                                        scale: focusedItem == gridItem ? 1 : .9,
                                        curve: Curves.fastOutSlowIn,
                                        duration: context.select<DurationsData, Duration>((v) => v.tvImageFocusAnimation),
                                        child: child!,
                                      );
                                    },
                                    child: tile,
                                  ),
                                );
                              },
                              tileAnimationDelay: tileAnimationDelay,
                              coverRatioResolver: (item) {
                                final coverEntry = source.coverEntry(item.filter) ?? item.entry;
                                return coverEntry?.displayAspectRatio ?? 1;
                              },
                              child: child!,
                            );
                          },
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: child,
                );
              },
              child: _FilterSectionedContent<T>(
                appBar: widget.appBar,
                appBarHeightNotifier: _appBarHeightNotifier,
                visibleSections: visibleSections,
                sortFactor: widget.sortFactor,
                selectable: widget.selectable,
                emptyBuilder: widget.emptyBuilder,
                bannerBuilder: _getFilterBanner,
                scrollController: widget.scrollController,
                tileLayout: tileLayout,
              ),
            );
            return sectionedListLayoutProvider;
          },
        );
      },
    );
  }

  bool Function(FilterGridItem<T> item) _buildQueryPredicate(String query, BuildContext context) {
    // allow regex queries wrapped with `/.../`
    var matches = _regexRegex.allMatches(query);
    if (matches.length == 1) {
      try {
        final regex = RegExp(matches.first.group(1)!);
        return (item) => regex.hasMatch(item.filter.getLabel(context));
      } on FormatException catch (_) {
        // invalid regex
        return (item) => false;
      }
    }

    final queryUp = query.toUpperCase();
    return (item) => item.filter.matchLabel(context, queryUp);
  }

  String? _getFilterBanner(BuildContext context, T filter) {
    final isNew = widget.newFilters.contains(filter);
    return isNew ? context.l10n.newFilterBanner : null;
  }
}

class const _FilterSectionedContent<T extends CollectionFilter>({
  required final Widget appBar,
  required final ValueNotifier<double> appBarHeightNotifier,
  required final Map<ChipSectionKey, List<FilterGridItem<T>>> visibleSections,
  required final SortFactor sortFactor,
  required final bool selectable,
  required final Widget Function() emptyBuilder,
  required final String? Function(BuildContext context, T filter) bannerBuilder,
  required final ScrollController scrollController,
  required final TileLayout tileLayout,
}) extends StatefulWidget {
  @override
  State<_FilterSectionedContent<T>> createState() => _FilterSectionedContentState<T>();
}

class _FilterSectionedContentState<T extends CollectionFilter> extends State<_FilterSectionedContent<T>> {
  Widget get appBar => widget.appBar;

  ValueNotifier<double> get appBarHeightNotifier => widget.appBarHeightNotifier;

  TileLayout get tileLayout => widget.tileLayout;

  Map<ChipSectionKey, List<FilterGridItem<T>>> get visibleSections => widget.visibleSections;

  Widget Function() get emptyBuilder => widget.emptyBuilder;

  ScrollController get scrollController => widget.scrollController;

  final GlobalKey scrollableKey = GlobalKey(debugLabel: 'filter-grid-page-scrollable');

  FilterGroupNotifier? _groupNotifier;

  @override
  void initState() {
    super.initState();
    _registerWidget(widget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkInitHighlight());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unregisterDependencies();
    _groupNotifier = context.read<FilterGroupNotifier?>();
    _registerDependencies();
  }

  @override
  void didUpdateWidget(covariant _FilterSectionedContent<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregisterWidget(oldWidget);
    _registerWidget(widget);
  }

  @override
  void dispose() {
    _unregisterDependencies();
    _unregisterWidget(widget);
    super.dispose();
  }

  void _registerDependencies() {
    _groupNotifier?.addListener(_scrollToTop);
  }

  void _unregisterDependencies() {
    _groupNotifier?.removeListener(_scrollToTop);
  }

  void _registerWidget(_FilterSectionedContent<T> widget) {
    widget.appBarHeightNotifier.addListener(_onAppBarHeightChanged);
  }

  void _unregisterWidget(_FilterSectionedContent<T> widget) {
    widget.appBarHeightNotifier.removeListener(_onAppBarHeightChanged);
  }

  @override
  Widget build(BuildContext context) {
    final scrollView = _FilterScrollView<T>(
      scrollableKey: scrollableKey,
      appBar: appBar,
      appBarHeightNotifier: appBarHeightNotifier,
      sortFactor: widget.sortFactor,
      emptyBuilder: emptyBuilder,
      scrollController: scrollController,
    );

    final scaler = _FilterScaler<T>(
      scrollableKey: scrollableKey,
      appBarHeightNotifier: appBarHeightNotifier,
      tileLayout: tileLayout,
      bannerBuilder: widget.bannerBuilder,
      child: scrollView,
    );

    final selector = GridSelectionGestureDetector<FilterGridItem<T>>(
      scrollableKey: scrollableKey,
      selectable: context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canSelectFilter) && widget.selectable,
      items: visibleSections.values.expand((v) => v).toList(),
      scrollController: scrollController,
      appBarHeightNotifier: appBarHeightNotifier,
      child: scaler,
    );

    return GridItemTracker<FilterGridItem<T>>(
      scrollableKey: scrollableKey,
      tileLayout: tileLayout,
      appBarHeightNotifier: appBarHeightNotifier,
      scrollController: scrollController,
      child: selector,
    );
  }

  void _onAppBarHeightChanged() => setState(() {});

  Future<void> _checkInitHighlight() async {
    final highlightInfo = context.read<HighlightInfo>();
    final filter = highlightInfo.clear();
    if (filter is! T) return;

    final item = visibleSections.values.expand((list) => list).firstWhereOrNull((gridItem) => gridItem.filter == filter);
    if (item == null) return;

    await Future.pause(ADurations.highlightScrollInitDelay);

    final animate = context.read<Settings>().animate;
    highlightInfo.trackItem(item, animate: animate, highlightItem: filter);
  }

  void _scrollToTop() => widget.scrollController.jumpTo(0);
}

class const _FilterScaler<T extends CollectionFilter>({
  required final GlobalKey scrollableKey,
  required final ValueNotifier<double> appBarHeightNotifier,
  required final TileLayout tileLayout,
  required final String? Function(BuildContext context, T filter) bannerBuilder,
  required final Widget child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final (tileSpacing, horizontalPadding) = context.select<TileExtentController, (double, double)>((v) => (v.spacing, v.horizontalPadding));
    final brightness = Theme.of(context).brightness;
    return GridScaleGestureDetector<FilterGridItem<T>>(
      scrollableKey: scrollableKey,
      tileLayout: tileLayout,
      heightForWidth: (width) => CoveredFilterChip.tileHeight(extent: width, textScaler: textScaler, showText: true),
      gridBuilder: (center, tileSize, child) => CustomPaint(
        painter: FixedExtentGridPainter(
          tileLayout: tileLayout,
          tileCenter: center,
          tileSize: tileSize,
          spacing: tileSpacing,
          horizontalPadding: horizontalPadding,
          borderWidth: AvesFilterChip.outlineWidth,
          borderRadius: CoveredFilterChip.radius(tileSize.shortestSide),
          color: Colors.grey.shade700,
          textDirection: Directionality.of(context),
        ),
        child: child,
      ),
      scaledItemBuilder: (item, tileSize) => FilterListDetailsTheme(
        extent: tileSize.height,
        child: FilterTile(
          gridItem: item,
          chipExtent: tileLayout == .grid ? tileSize.width : tileSize.height,
          thumbnailExtent: context.read<TileExtentController>().effectiveExtentMax,
          tileLayout: tileLayout,
          banner: bannerBuilder(context, item.filter),
        ),
      ),
      mosaicItemBuilder: (index, targetExtent) => DecoratedBox(
        decoration: BoxDecoration(
          color: ThumbnailImage.computeLoadingBackgroundColor(index * 10, brightness).withValues(alpha: .9),
          border: Border.all(
            color: context.read<AvesColorsData>().neutral,
            width: AvesFilterChip.outlineWidth,
          ),
          borderRadius: BorderRadius.all(CoveredFilterChip.radius(targetExtent)),
        ),
      ),
      highlightItem: (item) => item.filter,
      child: child,
    );
  }
}

class const _FilterScrollView<T extends CollectionFilter>({
  required final GlobalKey scrollableKey,
  required final Widget appBar,
  required final ValueNotifier<double> appBarHeightNotifier,
  required final SortFactor sortFactor,
  required final Widget Function() emptyBuilder,
  required final ScrollController scrollController,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scrollView = _buildScrollView(context);
    return settings.useTvLayout ? scrollView : _buildDraggableScrollView(scrollView);
  }

  Widget _buildDraggableScrollView(Widget scrollView) {
    return ValueListenableBuilder<double>(
      valueListenable: appBarHeightNotifier,
      builder: (context, appBarHeight, child) {
        return Selector<MediaQueryData, double>(
          selector: (context, mq) => mq.safeBottomPadding,
          builder: (context, safeBottomPadding, child) {
            return Selector<Settings, bool>(
              selector: (context, s) => s.enableBottomNavigationBar,
              builder: (context, enableBottomNavBar, child) {
                final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
                final showBottomNavBar = canNavigate && enableBottomNavBar;
                return DraggableScrollbar(
                  scrollThumbSize: AvesScrollThumb.thumbSize,
                  scrollThumbBuilder: AvesScrollThumb.builder(
                    context: context,
                    height: AvesScrollThumb.thumbHeight,
                  ),
                  controller: scrollController,
                  padding: EdgeInsets.only(
                    // padding to keep scroll thumb between app bar above and nav bar below
                    top: appBarHeight,
                    bottom: showBottomNavBar ? AppBottomNavBar.getHeightWithMargin(safeBottomPadding) : safeBottomPadding,
                  ),
                  labelTextBuilder: (offsetY) => FilterDraggableThumbLabel<T>(
                    sortFactor: sortFactor,
                    offsetY: offsetY,
                  ),
                  crumbTextBuilder: (offsetY) => const SizedBox(),
                  child: scrollView,
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildScrollView(BuildContext context) {
    return Selector<SectionedListLayout<FilterGridItem<T>>, bool>(
      selector: (context, layout) => layout.sections.isEmpty,
      builder: (context, isEmpty, child) {
        return CustomScrollView(
          key: scrollableKey,
          controller: scrollController,
          // workaround to prevent scrolling the app bar away
          // when there is no content and we use `SliverFillRemaining`
          physics: isEmpty
              ? const NeverScrollableScrollPhysics()
              : SloppyScrollPhysics(
                  gestureSettings: MediaQuery.gestureSettingsOf(context),
                  parent: const AlwaysScrollableScrollPhysics(),
                ),
          slivers: [
            appBar,
            AnimationLimiter(
              key: ValueKey(context.select<FilterGroupNotifier?, Uri?>((v) => v?.value)),
              child: isEmpty
                  ? SliverFillRemaining(
                      hasScrollBody: false,
                      child: _buildEmptyContent(context),
                    )
                  : SectionedListSliver<FilterGridItem<T>>(),
            ),
            NavBarPaddingSliver<FilterGridItem<T>>(),
            const TvTileGridBottomPaddingSliver(),
          ],
        );
      },
    );
  }

  Widget _buildEmptyContent(BuildContext context) {
    final source = context.read<CollectionSource>();
    return ValueListenableBuilder<SourceState>(
      valueListenable: source.stateNotifier,
      builder: (context, sourceState, child) {
        if (sourceState == SourceState.loading) {
          return LoadingEmptyContent(source: source);
        }

        return emptyBuilder();
      },
    );
  }
}
