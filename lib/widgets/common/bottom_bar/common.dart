import 'dart:math';

import 'package:aves/app_mode.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/widgets/common/extensions/media_query.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class BottomBarCommon {
  static const barHeight = kBottomNavigationBarHeight;

  static double getHeightWithMargin(double safeBottomPadding) {
    return barHeight + getMargin(safeBottomPadding).vertical;
  }

  static EdgeInsets getMargin(double safeBottomPadding) {
    return EdgeInsets.only(left: 8, top: 8, right: 8, bottom: max(8, safeBottomPadding + 4));
  }

  static double getBottomPadding<T>(BuildContext context) {
    final safeBottomPadding = context.select<MediaQueryData, double>((mq) => mq.safeBottomPadding);
    if (BottomBarCommon.showBottomBar<T>(context)) {
      return BottomBarCommon.getHeightWithMargin(safeBottomPadding);
    } else {
      return safeBottomPadding;
    }
  }

  static bool showBottomBar<T>(BuildContext context) {
    return showBottomSelectionBar(context) || showBottomNavigationBar(context);
  }

  static bool showBottomNavigationBar(BuildContext context) {
    final canNavigate = context.select<ValueNotifier<AppMode>, bool>((v) => v.value.canNavigate);
    final enableBottomNavigationBar = context.select<Settings, bool>((s) => s.enableBottomNavigationBar);
    return canNavigate && enableBottomNavigationBar;
  }

  static bool showBottomSelectionBar<T>(BuildContext context) {
    final isSelecting = context.select<Selection<T>?, bool>((v) => v?.isSelecting ?? false);
    final useTvLayout = context.select<Settings, bool>((s) => s.useTvLayout);
    return isSelecting && !useTvLayout;
  }
}
