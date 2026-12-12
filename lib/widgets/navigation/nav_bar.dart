import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/widgets/navigation/nav_item.dart';
import 'package:aves/widgets/navigation/nav_item_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const NavBarContent({
  super.key,
  // collection loaded in the `CollectionPage`, if any
  final CollectionLens? collection,
}) extends StatefulWidget {
  @override
  State<NavBarContent> createState() => _NavBarContentState();
}

class _NavBarContentState extends State<NavBarContent> {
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
    widget.collection?.filterChangeNotifier.addListener(_onCollectionFilterChanged);
  }

  void _unregisterWidget(NavBarContent widget) {
    widget.collection?.filterChangeNotifier.removeListener(_onCollectionFilterChanged);
  }

  @override
  Widget build(BuildContext context) {
    final items = context.select<Settings, List<AvesNavItem>>((v) => v.bottomNavigationActions);

    final duration = context.select<DurationsData, Duration>((v) => v.barContentAnimation);
    final bottomTheme = BottomNavigationBarTheme.of(context);
    final selectedIconTheme = bottomTheme.selectedIconTheme!;
    final unselectedIconTheme = bottomTheme.unselectedIconTheme!;
    final routingInfo = context.watch<PageRoutingInfo>();

    return Row(
      children: items.map((v) {
        final state = routingInfo.getItemState(v)?.state ?? .none;

        Color? color;
        double? fill;
        switch (state) {
          case NavItemState.none:
            color = unselectedIconTheme.color;
            fill = unselectedIconTheme.fill;
          case NavItemState.partial:
            color = selectedIconTheme.color;
            fill = unselectedIconTheme.fill;
          case NavItemState.full:
            color = selectedIconTheme.color;
            fill = selectedIconTheme.fill;
        }

        return Expanded(
          child: Tooltip(
            message: v.getText(context),
            preferBelow: false,
            child: InkResponse(
              onTap: () {
                routingInfo.startUserRouting(v);
                v.goTo(context);
              },
              child: SizedBox(
                height: kMinInteractiveDimension,
                child: AnimatedTheme(
                  data: Theme.of(context).copyWith(
                    iconTheme: unselectedIconTheme.copyWith(
                      color: color,
                      fill: fill,
                    ),
                  ),
                  duration: duration,
                  child: v.getIcon(context),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  void _onCollectionFilterChanged() => setState(() {});
}
