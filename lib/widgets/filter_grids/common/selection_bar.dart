import 'dart:async';

import 'package:aves/app_mode.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/enums/accessibility_animations.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/view/view.dart';
import 'package:aves/widgets/common/bars/floating_bar.dart';
import 'package:aves/widgets/common/basic/font_size_icon_theme.dart';
import 'package:aves/widgets/common/basic/popup/menu_row.dart';
import 'package:aves/widgets/common/extensions/media_query.dart';
import 'package:aves/widgets/filter_grids/common/action_delegates/chip_set.dart';
import 'package:aves/widgets/navigation/nav_bar/nav_bar.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const FilterGridSelectionBar<T extends CollectionFilter, CSAD extends ChipSetActionDelegate<T>>({
  super.key,
  required final CSAD actionDelegate,
}) extends StatefulWidget {
  @override
  State<FilterGridSelectionBar<T, CSAD>> createState() => _FilterGridSelectionBarState<T, CSAD>();
}

class _FilterGridSelectionBarState<T extends CollectionFilter, CSAD extends ChipSetActionDelegate<T>> extends State<FilterGridSelectionBar<T, CSAD>> {
  static const double _mobileActionRowPadding = 4;
  static const double _mobileActionIntraPadding = 4;

  @override
  Widget build(BuildContext context) {
    final safeBottomPadding = context.select<MediaQueryData, double>((mq) => mq.safeBottomPadding);
    return Align(
      alignment: .bottomEnd,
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
        child: FontSizeIconTheme(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final selection = context.watch<Selection<FilterGridItem<T>>>();
              return Row(
                mainAxisSize: .min,
                children: [
                  ..._buildActions(context, selection, widget.actionDelegate),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _buildActions(
    BuildContext context,
    Selection<FilterGridItem<T>> selection,
    CSAD actionDelegate,
  ) {
    final itemCount = actionDelegate.allItems.length;
    final appMode = context.watch<ValueNotifier<AppMode>>().value;
    const isSelecting = true; // make it stable for visibility transition
    final selectedFilters = selection.selectedItems.map((v) => v.filter).toSet();

    bool isVisible(ChipSetAction action) => actionDelegate.isVisible(
      action,
      appMode: appMode,
      isSelecting: isSelecting,
      itemCount: itemCount,
      selectedFilters: selectedFilters,
    );
    bool canApply(ChipSetAction action) => actionDelegate.canApply(
      action,
      isSelecting: isSelecting,
      itemCount: itemCount,
      selectedFilters: selectedFilters,
    );

    return _buildMobileActions(
      context: context,
      selection: selection,
      isVisible: isVisible,
      canApply: canApply,
      actionDelegate: actionDelegate,
    );
  }

  List<Widget> _buildMobileActions({
    required BuildContext context,
    required Selection<FilterGridItem<T>> selection,
    required bool Function(ChipSetAction action) isVisible,
    required bool Function(ChipSetAction action) canApply,
    required CSAD actionDelegate,
  }) {
    const preferredQuickActions = ChipSetActions.selectionQuickActions;
    final displayedQuickActions = preferredQuickActions.where(isVisible).toList();

    bool showInMenu(ChipSetAction? v) => v == null || (isVisible(v) && !displayedQuickActions.contains(v));

    final animations = context.select<Settings, AccessibilityAnimations>((v) => v.accessibilityAnimations);
    final overflowButton = PopupMenuButton<ChipSetAction>(
      itemBuilder: (context) {
        final overflowMenuActions = ChipSetActions.bottomBarSelecting.where(showInMenu).where((v) => v == null || isVisible(v)).fold(<ChipSetAction?>[], (prev, v) {
          if (v == null && (prev.isEmpty || prev.last == null)) return prev;
          return [...prev, v];
        });
        if (overflowMenuActions.isNotEmpty && overflowMenuActions.last == null) {
          overflowMenuActions.removeLast();
        }

        final overflowMenuItems = <PopupMenuEntry<ChipSetAction>>[
          ...overflowMenuActions.map(
            (action) {
              if (action == null) return const PopupMenuDivider();
              return _toMenuItem(context, action, enabled: canApply(action));
            },
          ),
        ];

        return overflowMenuItems;
      },
      onSelected: (action) async {
        // remove focus, if any, to prevent the keyboard from showing up
        // after the user is done with the popup menu
        FocusManager.instance.primaryFocus?.unfocus();

        // wait for the popup menu to hide before proceeding with the action
        await Future.pause(animations.popUpAnimationDelay * timeDilation);
        actionDelegate.onActionSelected(context, action);
      },
      popUpAnimationStyle: animations.popUpAnimationStyle,
    );

    final buttons = [
      ...displayedQuickActions.map((action) {
        return IconButton(
          icon: action.getIcon(),
          onPressed: canApply(action) ? () => actionDelegate.onActionSelected(context, action) : null,
          tooltip: action.getText(context),
        );
      }),
      overflowButton,
    ];

    final durations = context.watch<DurationsData>();
    final buttonCount = buttons.length;
    return [
      const SizedBox(width: _mobileActionRowPadding),
      ...buttons.expandIndexed(
        (index, child) {
          return [
            if (index > 0) const SizedBox(width: _mobileActionIntraPadding),
            AnimationConfiguration.staggeredList(
              position: buttonCount - index,
              duration: durations.staggeredAnimation,
              delay: durations.staggeredAnimationDelay * timeDilation,
              child: SlideAnimation(
                verticalOffset: -50.0,
                child: FadeInAnimation(
                  child: child,
                ),
              ),
            ),
          ];
        },
      ),
      const SizedBox(width: _mobileActionRowPadding),
    ];
  }

  static PopupMenuEntry<ChipSetAction> _toMenuItem(BuildContext context, ChipSetAction action, {required bool enabled}) {
    return PopupMenuItem(
      value: action,
      enabled: enabled,
      child: MenuRow(text: action.getText(context), icon: action.getIcon()),
    );
  }
}
