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

class _NavBarContentState extends State<NavBarContent> with TickerProviderStateMixin {
  final Map<AvesNavItem, CurvedAnimation> _itemAnimations = {};
  final Set<AnimationController> _animationControllers = {};

  @override
  void initState() {
    super.initState();
    _registerWidget(widget);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initItemAnimations(context);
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
    _disposeItemAnimations();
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

    final routingInfo = context.watch<PageRoutingInfo>();

    return Row(
      children: items.map((navItem) {
        final animation = _itemAnimations[navItem]!;
        final state = routingInfo.getItemState(navItem);
        final previousIconTheme = _toIconTheme(state?.previousState ?? .none);
        final currentIconTheme = _toIconTheme(state?.currentState ?? .none);
        return Expanded(
          child: Tooltip(
            message: navItem.getText(context),
            preferBelow: false,
            child: InkResponse(
              onTap: () {
                routingInfo.userTargetItem = navItem;
                navItem.goTo(context);
              },
              child: SizedBox(
                height: kMinInteractiveDimension,
                child: AnimatedBuilder(
                  animation: animation,
                  builder: (context, child) {
                    return IconTheme.merge(
                      data: IconThemeData.lerp(previousIconTheme, currentIconTheme, animation.value),
                      child: navItem.getIcon(context),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  void _initItemAnimations(BuildContext context) {
    final items = context.read<Settings>().bottomNavigationActions;
    final duration = context.read<DurationsData>().barContentAnimation;
    final routingInfo = context.read<PageRoutingInfo>();
    final now = DateTime.now();

    _disposeItemAnimations();
    _itemAnimations.addEntries(
      items.map((navItem) {
        final state = routingInfo.getItemState(navItem);
        final durationMillis = duration.inMilliseconds;
        final double t = durationMillis > 0 ? ((now.millisecondsSinceEpoch - (state?.time.millisecondsSinceEpoch ?? 0)) / durationMillis).clamp(0, 1) : 1;

        final animationController = AnimationController(
          duration: duration,
          vsync: this,
        )..forward(from: t);
        _animationControllers.add(animationController);

        final animation = CurvedAnimation(
          parent: animationController,
          curve: Curves.easeInOutCubic,
        );
        return MapEntry(navItem, animation);
      }),
    );
  }

  void _disposeItemAnimations() {
    _itemAnimations.values.forEach((v) => v.dispose());
    _itemAnimations.clear();
    _animationControllers.forEach((v) => v.dispose());
    _animationControllers.clear();
  }

  IconThemeData _toIconTheme(NavItemState itemState) {
    final bottomTheme = BottomNavigationBarTheme.of(context);
    final selectedIconTheme = bottomTheme.selectedIconTheme!;
    final unselectedIconTheme = bottomTheme.unselectedIconTheme!;

    switch (itemState) {
      case NavItemState.none:
        return unselectedIconTheme;
      case NavItemState.partial:
        return unselectedIconTheme.copyWith(
          color: selectedIconTheme.color,
        );
      case NavItemState.full:
        return selectedIconTheme;
    }
  }

  void _onCollectionFilterChanged() => setState(() {});
}
