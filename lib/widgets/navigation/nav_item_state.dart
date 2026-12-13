import 'dart:async';

import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/filters/query.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/navigation/nav_item.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

enum NavItemState { none, partial, full }

class NavItemStateTransition {
  NavItemState previousState = .none;
  NavItemState currentState = .none;
  DateTime time = DateTime.fromMillisecondsSinceEpoch(0);
}

class PageRoutingInfo extends ChangeNotifier {
  final Set<StreamSubscription> _subscriptions = {};
  final _CurrentPageRouteObserver _routeObserver = _CurrentPageRouteObserver();
  Map<AvesNavItem, NavItemStateTransition> _navItemStateTimings = {};
  CollectionLens? _currentCollection;
  AvesNavItem? _userTargetItem;

  set userTargetItem(AvesNavItem targetItem) => _userTargetItem = targetItem;

  RouteObserver get routeObserver => _routeObserver;
  Route? get _currentRoute => _routeObserver.currentRouteNotifier.value;

  new() {
    if (kFlutterMemoryAllocationsEnabled) ChangeNotifier.maybeDispatchObjectCreation(this);
    _routeObserver.currentRouteNotifier.addListener(_onRouteChanged);
    _subscriptions.add(settings.updateStream.where((event) => event.key == SettingKeys.bottomNavigationActionsKey).listen((_) => _onNavigationItemsChanged()));
  }

  @override
  void dispose() {
    _subscriptions
      ..forEach((sub) => sub.cancel())
      ..clear();
    _currentCollection?.removeListener(_onCollectionChanged);
    super.dispose();
  }

  NavItemStateTransition? getItemStateTransition(AvesNavItem item) => _navItemStateTimings[item];

  void _onRouteChanged() {
    var routeName = _currentRoute?.settings.name;
    if (routeName == null || (AvesNavItem.isMobileTopLevelPage(routeName) && routeName != CollectionPage.routeName)) {
      // reset collection
      _currentCollection = null;
    }
    _updateStates();
  }

  void _onCollectionChanged() => _updateStates();

  void _onNavigationItemsChanged() => setNavigationItems(settings.bottomNavigationActions);

  void setNavigationItems(List<AvesNavItem> items) {
    _navItemStateTimings = Map.fromEntries(items.map((v) => MapEntry(v, NavItemStateTransition())));
    _updateStates();
  }

  void setCurrentCollection(CollectionLens? collection) {
    if (_currentCollection != collection) {
      _currentCollection?.removeListener(_onCollectionChanged);
      _currentCollection = collection;
      _currentCollection?.addListener(_onCollectionChanged);
      _updateStates();
    }
  }

  void _updateStates() {
    var routeSettings = _currentRoute?.settings;
    var routeName = routeSettings?.name;
    var collectionFilters = _currentCollection?.filters;
    if (collectionFilters == null && routeSettings is CollectionRouteSettings) {
      // fallback to initial filters for this collection
      collectionFilters = routeSettings.filters;
    }

    final userTargetItem = _userTargetItem;
    if (userTargetItem != null) {
      final userTargetRouteName = userTargetItem.getEffectiveItemRouteName();
      final userTargetFilters = userTargetItem.filters;
      if (routeName != userTargetRouteName || !(const SetEquality().equals(collectionFilters ?? {}, userTargetFilters ?? {}))) {
        routeName = userTargetRouteName;
        collectionFilters = userTargetFilters;
      }
      _userTargetItem = null;
    }

    var changes = false;
    final now = DateTime.now();
    _navItemStateTimings.forEach((item, stateTiming) {
      final state = _findItemState(item, routeName, collectionFilters);
      if (stateTiming.currentState != state) {
        stateTiming.previousState = stateTiming.currentState;
        stateTiming.currentState = state;
        stateTiming.time = now;
        changes = true;
      }
    });
    if (changes) {
      notifyListeners();
    }
  }

  static NavItemState _findItemState(AvesNavItem item, String? currentRouteName, Set<CollectionFilter>? currentCollectionFilters) {
    final itemRoute = item.getEffectiveItemRouteName();
    if (currentRouteName != itemRoute) return .none;

    Set<CollectionFilter> _normalize(Set<CollectionFilter>? filters) {
      return (filters ?? {}).whereNot((v) => v is QueryFilter && v.live).toSet();
    }

    switch (itemRoute) {
      case CollectionPage.routeName:
        final itemFilters = _normalize(item.filters);
        final currentFilters = _normalize(currentCollectionFilters);
        if (currentFilters.containsAll(itemFilters)) {
          if (currentFilters.length == itemFilters.length) {
            return .full;
          } else if (itemFilters.isEmpty) {
            return .none;
          } else {
            return .partial;
          }
        } else {
          return .none;
        }
      default:
        return .full;
    }
  }
}

class _CurrentPageRouteObserver() extends RouteObserver<PageRoute> {
  final ValueNotifier<Route?> currentRouteNotifier = ValueNotifier(null);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => currentRouteNotifier.value = route;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => currentRouteNotifier.value = previousRoute;
}
