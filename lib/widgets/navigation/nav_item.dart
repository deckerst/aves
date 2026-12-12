import 'dart:convert';

import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/widgets/about/about_page.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/search/page.dart';
import 'package:aves/widgets/debug/app_debug_page.dart';
import 'package:aves/widgets/explorer/page.dart';
import 'package:aves/widgets/filter_grids/albums_page.dart';
import 'package:aves/widgets/filter_grids/countries_page.dart';
import 'package:aves/widgets/filter_grids/places_page.dart';
import 'package:aves/widgets/filter_grids/tags_page.dart';
import 'package:aves/widgets/home/home_page.dart';
import 'package:aves/widgets/navigation/drawer/tile.dart';
import 'package:aves/widgets/navigation/nav_display.dart';
import 'package:aves/widgets/search/collection_search_page_route.dart';
import 'package:aves/widgets/settings/settings_page.dart';
import 'package:aves_model/aves_model.dart';
import 'package:equatable/equatable.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const AvesNavItem({
  required final String routeName,
  final Set<CollectionFilter>? filters,
  final String? path,
}) extends Equatable {
  @override
  List<Object?> get props => [routeName, filters, path];

  static bool isMobileTopLevelPage(String routeName) {
    switch (routeName) {
      case AboutPage.routeName:
      case AppDebugPage.routeName:
      case SearchPage.routeName:
      case SettingsPage.routeName:
        return false;
      default:
        return true;
    }
  }

  Widget getIcon(BuildContext context) {
    if (routeName == CollectionPage.routeName) {
      return DrawerFilterIcon(filter: filters?.firstOrNull);
    }

    final textScaler = MediaQuery.textScalerOf(context);
    final iconSize = textScaler.scale(24);
    return Icon(NavigationDisplay.getPageIcon(routeName), size: iconSize);
  }

  String getText(BuildContext context) {
    if (routeName == CollectionPage.routeName) {
      return NavigationDisplay.getFilterTitle(context, filters?.firstOrNull);
    }
    return NavigationDisplay.getPageTitle(context, routeName);
  }

  String getEffectiveItemRouteName() {
    if (routeName == HomePage.routeName) {
      switch (settings.homePage) {
        case HomePageSetting.collection:
          return CollectionPage.routeName;
        case HomePageSetting.albums:
          return AlbumListPage.routeName;
        case HomePageSetting.tags:
          return TagListPage.routeName;
        case HomePageSetting.explorer:
          return ExplorerPage.routeName;
      }
    }
    return routeName;
  }

  Future<void> goTo(BuildContext context, {bool? topLevel}) async {
    topLevel ??= isMobileTopLevelPage(routeName);
    final route = routeBuilder(context, topLevel: topLevel);
    if (topLevel) {
      await Navigator.maybeOf(context)?.pushAndRemoveUntil(
        route,
        (route) => false,
      );
    } else {
      await Navigator.maybeOf(context)?.push(route);
    }
  }

  Route routeBuilder(BuildContext context, {required bool topLevel}) {
    switch (routeName) {
      case HomePage.routeName:
        return settings.homeNavItem.routeBuilder(context, topLevel: topLevel);
      case SearchPage.routeName:
        final currentCollection = context.read<CollectionLens?>();
        return CollectionSearchPageRoute(
          context: context,
          parentCollection: topLevel ? currentCollection?.copyWith() : currentCollection,
        );
      case CollectionPage.routeName:
        return CollectionPage.buildMaterialPageRoute(
          source: context.read<CollectionSource>(),
          filters: filters,
        );
      default:
        return MaterialPageRoute(
          settings: RouteSettings(name: routeName),
          builder: _materialPageBuilder(routeName),
        );
    }
  }

  WidgetBuilder _materialPageBuilder(String route) {
    switch (route) {
      case AlbumListPage.routeName:
        return (_) => const AlbumListPage(initialGroup: null);
      case CountryListPage.routeName:
        return (_) => const CountryListPage();
      case PlaceListPage.routeName:
        return (_) => const PlaceListPage();
      case TagListPage.routeName:
        return (_) => const TagListPage(initialGroup: null);
      case AboutPage.routeName:
        return (_) => const AboutPage();
      case AppDebugPage.routeName:
        return (_) => const AppDebugPage();
      case ExplorerPage.routeName:
        return (_) => ExplorerPage(path: path);
      case SettingsPage.routeName:
        return (_) => const SettingsPage();
      default:
        throw Exception('unknown route=$route');
    }
  }

  // serialization

  static AvesNavItem _fromMap(Map<String, Object?> json) {
    return AvesNavItem(
      routeName: json['route'] as String,
      filters: (json['filters'] as List?)?.map(CollectionFilter.fromJson).nonNulls.toSet(),
      path: json['path'] as String?,
    );
  }

  Map<String, Object?> _toMap() => {
    'route': routeName,
    if (filters != null) 'filters': filters!.map((v) => v.toJsonMap()).toList(),
    'path': ?path,
  };

  String toJson() => jsonEncode(_toMap());

  static AvesNavItem? fromJson(String? jsonString) {
    if (jsonString == null || jsonString.isEmpty) return null;

    try {
      final jsonMap = jsonDecode(jsonString);
      if (jsonMap is Map<String, Object?>) {
        return _fromMap(jsonMap);
      }
      debugPrint('failed to parse navigation item from json=$jsonString');
    } catch (error) {
      // no need for stack
      debugPrint('failed to parse navigation item from json=$jsonString error=$error');
    }
    return null;
  }
}
