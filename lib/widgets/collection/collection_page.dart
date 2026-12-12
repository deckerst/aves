import 'dart:async';

import 'package:aves/app_mode.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/filters/query.dart';
import 'package:aves/model/filters/trash.dart';
import 'package:aves/model/highlight.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/view/view.dart';
import 'package:aves/widgets/collection/collection_grid.dart';
import 'package:aves/widgets/collection/entry_set_action_delegate.dart';
import 'package:aves/widgets/collection/selection_bar.dart';
import 'package:aves/widgets/common/bars/bottom_bar/bottom_bar.dart';
import 'package:aves/widgets/common/bars/bottom_bar/common.dart';
import 'package:aves/widgets/common/basic/draggable_scrollbar/notifications.dart';
import 'package:aves/widgets/common/basic/insets.dart';
import 'package:aves/widgets/common/basic/scaffold.dart';
import 'package:aves/widgets/common/behaviour/pop/double_back.dart';
import 'package:aves/widgets/common/behaviour/pop/scope.dart';
import 'package:aves/widgets/common/behaviour/pop/tv_navigation.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/identity/aves_fab.dart';
import 'package:aves/widgets/common/providers/query_provider.dart';
import 'package:aves/widgets/common/providers/selection_provider.dart';
import 'package:aves/widgets/navigation/drawer/app_drawer.dart';
import 'package:aves/widgets/navigation/nav_bar.dart';
import 'package:aves/widgets/navigation/nav_item_state.dart';
import 'package:aves/widgets/navigation/tv_rail.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const CollectionRouteSettings({final Set<CollectionFilter>? filters}) extends RouteSettings {
  this : super(name: CollectionPage.routeName);
}

class const CollectionPage({
  super.key,
  required final CollectionSource source,
  required final Set<CollectionFilter?>? filters,
  final EntryPredicate? highlightTest,
}) extends StatefulWidget {
  static const routeName = '/collection';

  @override
  State<CollectionPage> createState() => _CollectionPageState();

  static MaterialPageRoute<dynamic> buildMaterialPageRoute({
    required CollectionSource source,
    required Set<CollectionFilter?>? filters,
    EntryPredicate? highlightTest,
  }) {
    final routeFilters = filters?.nonNulls.toSet();
    return MaterialPageRoute(
      settings: CollectionRouteSettings(filters: routeFilters),
      builder: (context) => CollectionPage(
        source: source,
        filters: routeFilters,
        highlightTest: highlightTest,
      ),
    );
  }

  static void goToTopLevel({
    required BuildContext context,
    required CollectionSource source,
    required Set<CollectionFilter?>? filters,
    EntryPredicate? highlightTest,
  }) {
    Navigator.maybeOf(context)?.pushAndRemoveUntil(
      buildMaterialPageRoute(
        source: source,
        filters: filters,
        highlightTest: highlightTest,
      ),
      (route) => false,
    );
  }
}

class _CollectionPageState extends State<CollectionPage> {
  final Set<StreamSubscription> _subscriptions = {};
  late CollectionLens _collection;
  final StreamController<DraggableScrollbarEvent> _draggableScrollBarEventStreamController = StreamController.broadcast();

  @override
  void initState() {
    super.initState();
    // do not seed this widget with the collection, but control its lifecycle here instead,
    // as the collection properties may change and they should not be reset by a widget update (e.g. with theme change)
    _collection = CollectionLens(
      source: widget.source,
      filters: widget.filters,
    );
    _subscriptions.add(
      settings.updateStream.where((event) => event.key == SettingKeys.enableBinKey).listen((_) {
        if (!settings.enableBin) {
          _collection.removeFilter(TrashFilter.instance);
        }
      }),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<PageRoutingInfo>().setCurrentCollection(_collection);
      _checkInitHighlight();
    });
  }

  @override
  void dispose() {
    _subscriptions
      ..forEach((sub) => sub.cancel())
      ..clear();
    _collection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SelectionProvider<AvesEntry>(
      toSelectableItems: (entry) => entry.toSelectableItems(),
      child: ChangeNotifierProvider<CollectionLens>.value(
        // this provider should be above `TvRail`
        value: _collection,
        child: Builder(
          builder: (context) => settings.useTvLayout ? _buildTelevisionPage(context) : _buildMobilePage(context),
        ),
      ),
    );
  }

  Widget _buildTelevisionPage(BuildContext context) {
    return AvesScaffold(
      body: Row(
        children: [
          TvRail(
            controller: context.read<TvRailController>(),
            collection: _collection,
          ),
          Expanded(child: _buildBody(context)),
        ],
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
        floatingActionButton: _buildFab(context),
        drawer: _buildDrawer(context),
        bottomNavigationBar: _buildBottomBar(context),
        resizeToAvoidBottomInset: false,
        extendBody: true,
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final liveFilter = _collection.filters.firstWhereOrNull((v) => v is QueryFilter && v.live) as QueryFilter?;

    final body = QueryProvider(
      startEnabled: settings.getShowTitleQuery(context.currentRouteName!),
      initialQuery: liveFilter?.query,
      child: Builder(
        builder: (context) {
          return AvesPopScope(
            handlers: [
              APopHandler(
                canPop: (context) => context.select<Selection<AvesEntry>, bool>((v) => !v.isSelecting),
                onPopBlocked: (context) => context.read<Selection<AvesEntry>>().browse(),
              ),
              tvNavigationPopHandler,
              doubleBackPopHandler,
            ],
            child: GestureAreaProtectorStack(
              child: DirectionalSafeArea(
                start: !settings.useTvLayout,
                top: false,
                bottom: false,
                child: const CollectionGrid(
                  // key is expected by test driver
                  key: Key('collection-grid'),
                  settingsRouteKey: CollectionPage.routeName,
                ),
              ),
            ),
          );
        },
      ),
    );
    return body;
  }

  Widget? _buildDrawer(BuildContext context) {
    final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
    return canNavigate ? AppDrawer(currentCollection: _collection) : null;
  }

  Widget? _buildFab(BuildContext context) {
    final (isSelecting, selectedItemCount) = context.select<Selection<AvesEntry>, (bool, int)>((v) => (v.isSelecting, v.selectedItemCount));

    final actionDelegate = EntrySetActionDelegate();
    final action = EntrySetActions.fab.firstWhereOrNull((action) {
      return actionDelegate.isVisible(
        action,
        appMode: context.watch<ValueNotifier<AppMode>>().value,
        isSelecting: isSelecting,
        isTrash: _collection.filters.contains(TrashFilter.instance),
      );
    });

    if (action != null) {
      final canApply = actionDelegate.canApply(
        action,
        isSelecting: isSelecting,
        collection: _collection,
        selectableItemCount: _collection.selectableEntryCount,
        selectedItemCount: selectedItemCount,
      );

      return AvesFab(
        tooltip: action.getText(context),
        icon: action.getIcon(),
        onPressed: canApply ? () => actionDelegate.onActionSelected(context, action) : null,
      );
    }

    return null;
  }

  Widget _buildBottomBar(BuildContext context) {
    if (BottomBarCommon.showBottomSelectionBar<AvesEntry>(context)) {
      return AppBottomBar.pinned(
        content: CollectionSelectionBarContent(
          collection: _collection,
        ),
      );
    }

    if (BottomBarCommon.showBottomNavigationBar(context)) {
      return AppBottomBar.floating(
        scrollEvents: _draggableScrollBarEventStreamController.stream,
        content: NavBarContent(
          collection: _collection,
        ),
      );
    }

    return AppBottomBar.empty;
  }

  Future<void> _checkInitHighlight() async {
    final highlightTest = widget.highlightTest;
    if (highlightTest == null) return;

    final item = _collection.sortedEntries.firstWhereOrNull(highlightTest);
    if (item == null) return;

    final delayDuration = context.read<DurationsData>().staggeredAnimationPageTarget;
    await Future.pause(delayDuration + ADurations.highlightScrollInitDelay);

    if (!mounted) return;
    final animate = context.read<Settings>().animate;
    context.read<HighlightInfo>().trackItem(item, animate: animate, highlightItem: item);
  }
}
