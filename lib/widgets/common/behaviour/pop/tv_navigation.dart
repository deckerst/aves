import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/behaviour/pop/scope.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

final TvNavigationPopHandler tvNavigationPopHandler = TvNavigationPopHandler._private();

// address `TV-DB` requirement from https://developer.android.com/docs/quality-guidelines/tv-app-quality
class TvNavigationPopHandler implements PopHandler {
  new _private();

  @override
  bool canPop(BuildContext context) {
    if (context.select<Settings, bool>((v) => !v.useTvLayout)) return true;
    if (_isHome(context)) return true;
    return false;
  }

  @override
  void onPopBlocked(BuildContext context) {
    Navigator.maybeOf(context)?.pushAndRemoveUntil(
      settings.homeNavItem.routeBuilder(context, topLevel: true),
      (route) => false,
    );
  }

  static bool _isHome(BuildContext context) {
    final home = settings.homeNavItem;
    final currentRoute = context.currentRouteName;

    if (currentRoute != home.routeName) return false;

    switch (home.routeName) {
      case CollectionPage.routeName:
        return context.read<CollectionLens>().filters.isEmpty;
      default:
        return true;
    }
  }
}
