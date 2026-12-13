import 'package:aves/model/settings/settings.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/widgets/common/bars/bottom_bar/common.dart';
import 'package:aves/widgets/common/bars/bottom_bar/floating.dart';
import 'package:aves/widgets/common/basic/draggable_scrollbar/notifications.dart';
import 'package:aves/widgets/common/basic/multi_cross_fader.dart';
import 'package:aves/widgets/common/extensions/media_query.dart';
import 'package:aves/widgets/common/identity/aves_page_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const AppBottomBar._private({
  // bar is floating when `scrollEvents` are provided, pinned otherwise
  final Stream<DraggableScrollbarEvent>? scrollEvents,
  final Widget? content,
}) extends StatelessWidget {
  static const AppBottomBar empty = AppBottomBar._private();

  factory floating({
    required Stream<DraggableScrollbarEvent> scrollEvents,
    required Widget content,
  }) {
    return AppBottomBar._private(
      scrollEvents: scrollEvents,
      content: content,
    );
  }

  factory pinned({
    AlignmentGeometry? alignment,
    required Widget content,
  }) {
    return AppBottomBar._private(
      content: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget? bar;

    const alignment = AlignmentGeometry.bottomEnd;
    final duration = context.select<DurationsData, Duration>((v) => v.barContentAnimation);

    if (content != null) {
      final safeBottomPadding = context.select<MediaQueryData, double>((mq) => mq.safeBottomPadding);
      const barHeight = BottomBarCommon.barHeight;
      final barMargin = BottomBarCommon.getMargin(safeBottomPadding);
      final barHeightWithMargin = barHeight + barMargin.vertical;

      Widget child = SafeArea(
        bottom: false,
        child: MediaQuery.removePadding(
          context: context,
          // `bottom` is computed beforehand and used in multiple places,
          // so we remove it from context to prevent additional padding
          removeBottom: true,
          child: AvesPageBar(
            margin: barMargin,
            builder: (context, child) {
              child = SizedBox(
                height: barHeight,
                child: Material(
                  // for touch splash circles
                  type: MaterialType.transparency,
                  child: child,
                ),
              );

              child = MultiCrossFader(
                duration: duration,
                fadeCurve: Curves.linear,
                sizeCurve: Curves.easeOutBack,
                alignment: alignment,
                shouldCross: (oldWidget, newWidget) => oldWidget.runtimeType == newWidget.runtimeType,
                child: child,
              );

              return child;
            },
            child: content,
          ),
        ),
      );

      // floating / pinned
      child = FloatingBottomBar(
        scrollController: PrimaryScrollController.of(context),
        scrollEvents: scrollEvents,
        childHeight: barHeightWithMargin,
        child: child,
      );

      child = Container(
        height: barHeightWithMargin,
        alignment: alignment,
        child: child,
      );

      final animate = context.select<Settings, bool>((v) => v.animate);
      if (animate) {
        child = Hero(
          tag: 'bottom-bar',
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

      bar = child;
    }

    // dummy widget so that `AnimatedSwitcher` takes no space,
    // and FAB is displayed at the bottom as expected
    bar ??= const SizedBox();

    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeInOutCubic,
      switchOutCurve: Curves.easeInOutCubic,
      child: bar,
    );
  }
}
