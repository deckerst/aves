import 'dart:math';

import 'package:aves/app_mode.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/filters/trash.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/enums/accessibility_animations.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/view/src/actions/entry_set.dart';
import 'package:aves/widgets/collection/app_bar.dart';
import 'package:aves/widgets/collection/entry_set_action_delegate.dart';
import 'package:aves/widgets/common/action_controls/quick_choosers/move_button.dart';
import 'package:aves/widgets/common/action_controls/quick_choosers/rate_button.dart';
import 'package:aves/widgets/common/action_controls/quick_choosers/tag_button.dart';
import 'package:aves/widgets/common/action_controls/togglers/favourite.dart';
import 'package:aves/widgets/common/bars/floating_bar.dart';
import 'package:aves/widgets/common/basic/font_size_icon_theme.dart';
import 'package:aves/widgets/common/basic/popup/container.dart';
import 'package:aves/widgets/common/basic/popup/expansion_panel.dart';
import 'package:aves/widgets/common/basic/popup/menu_row.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/extensions/media_query.dart';
import 'package:aves/widgets/navigation/nav_bar/nav_bar.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const CollectionSelectionBar({
  super.key,
  required final CollectionLens collection,
}) extends StatefulWidget {
  @override
  State<CollectionSelectionBar> createState() => _CollectionSelectionBarState();
}

class _CollectionSelectionBarState extends State<CollectionSelectionBar> {
  late final int _selectableItemCount;
  final EntrySetActionDelegate _actionDelegate = EntrySetActionDelegate();
  final ValueNotifier<String?> _actionPopupExpandedNotifier = ValueNotifier(null);

  CollectionLens get collection => widget.collection;

  bool get isTrash => collection.filters.contains(TrashFilter.instance);

  @override
  void initState() {
    super.initState();
    _selectableItemCount = collection.selectableEntryCount;
  }

  @override
  void dispose() {
    _actionPopupExpandedNotifier.dispose();
    super.dispose();
  }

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
              final selection = context.watch<Selection<AvesEntry>>();
              return Row(
                mainAxisSize: .min,
                children: [
                  ..._buildActions(context, selection, constraints.maxWidth),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _buildActions(BuildContext context, Selection<AvesEntry> selection, double maxWidth) {
    final appMode = context.watch<ValueNotifier<AppMode>>().value;
    const isSelecting = true; // make it stable for visibility transition
    final selectedItemCount = selection.selectedItemCount;

    bool isVisible(EntrySetAction action) => _actionDelegate.isVisible(
      action,
      appMode: appMode,
      isSelecting: isSelecting,
      selectableItemCount: _selectableItemCount,
      selectedItemCount: selectedItemCount,
      isTrash: isTrash,
    );
    bool canApply(EntrySetAction action) => _actionDelegate.canApply(
      action,
      isSelecting: isSelecting,
      collection: collection,
      selectableItemCount: _selectableItemCount,
      selectedItemCount: selectedItemCount,
    );

    return _buildMobileActions(
      context: context,
      appMode: appMode,
      selection: selection,
      maxWidth: maxWidth,
      isVisible: isVisible,
      canApply: canApply,
    );
  }

  List<Widget> _buildMobileActions({
    required BuildContext context,
    required AppMode appMode,
    required Selection<AvesEntry> selection,
    required double maxWidth,
    required bool Function(EntrySetAction action) isVisible,
    required bool Function(EntrySetAction action) canApply,
  }) {
    const double mobileActionRowPadding = 4;
    const double mobileActionIntraPadding = 4;
    final iconButtonWidth = CollectionAppBar.iconButtonWidth(context);
    final availableCount = ((maxWidth - mobileActionRowPadding * 2 + mobileActionIntraPadding) / (iconButtonWidth + mobileActionIntraPadding)).floor();
    final quickActionMaxCount = availableCount - 1;

    final selectionQuickActions = isTrash ? CollectionAppBar.trashSelectionQuickActions : settings.collectionSelectionQuickActions;
    final quickActions = selectionQuickActions.where(isVisible).take(max(0, quickActionMaxCount)).toList();

    final selectedItemCount = selection.selectedItemCount;
    final hasSelection = selectedItemCount > 0;

    bool showInMenu(EntrySetAction? v) => v == null || (isVisible(v) && !quickActions.contains(v));
    PopupMenuItem<EntrySetAction> toMenuItem(EntrySetAction action) => _toMenuItem(action, enabled: canApply(action), selection: selection);

    final l10n = context.l10n;
    final animations = context.select<Settings, AccessibilityAnimations>((v) => v.accessibilityAnimations);
    final overflowButton = PopupMenuButton<EntrySetAction>(
      // key is expected by test driver
      key: const Key('appbar-menu-button'),
      itemBuilder: (context) {
        final overflowMenuActions = EntrySetActions.bottomBarSelecting.where(showInMenu).fold(<EntrySetAction?>[], (prev, v) {
          if (v == null && (prev.isEmpty || prev.last == null)) return prev;
          return [...prev, v];
        });
        if (overflowMenuActions.isNotEmpty && overflowMenuActions.last == null) {
          overflowMenuActions.removeLast();
        }

        final exportMenuActionItems = EntrySetActions.mediaExport.where(showInMenu).map(toMenuItem).toList();
        final editMenuActionItems = [
          _buildRotateAndFlipMenuItems(context, canApply: canApply),
          ...EntrySetActions.metadataEdition.where(showInMenu).map(toMenuItem),
        ];
        final overflowMenuItems = <PopupMenuEntry<EntrySetAction>>[
          ...overflowMenuActions.map(
            (action) {
              if (action == null) return const PopupMenuDivider();
              return _toMenuItem(action, enabled: canApply(action), selection: selection);
            },
          ),
          if (!settings.isReadOnly && appMode == .main) ...[
            if (exportMenuActionItems.isNotEmpty)
              PopupMenuExpansionPanel<EntrySetAction>(
                enabled: hasSelection,
                value: 'export',
                expandedNotifier: _actionPopupExpandedNotifier,
                icon: AIcons.export,
                title: l10n.entryActionExport,
                items: exportMenuActionItems,
              ),
            if (editMenuActionItems.isNotEmpty)
              PopupMenuExpansionPanel<EntrySetAction>(
                enabled: hasSelection,
                value: 'edit',
                expandedNotifier: _actionPopupExpandedNotifier,
                icon: AIcons.edit,
                title: l10n.collectionActionEdit,
                items: editMenuActionItems,
              ),
          ],
        ];

        return overflowMenuItems;
      },
      onSelected: (action) async {
        _actionPopupExpandedNotifier.value = null;
        // wait for the popup menu to hide before proceeding with the action
        await Future.pause(animations.popUpAnimationDelay * timeDilation);
        _onActionSelected(action);
      },
      onCanceled: () {
        _actionPopupExpandedNotifier.value = null;
      },
      popUpAnimationStyle: animations.popUpAnimationStyle,
    );

    final buttons = [
      ...quickActions.map((action) {
        return _buildButtonIcon(
          context,
          action,
          enabled: canApply(action),
          selection: selection,
        );
      }),
      if (!isTrash) overflowButton,
    ];

    final durations = context.watch<DurationsData>();
    final buttonCount = buttons.length;
    return [
      const SizedBox(width: mobileActionRowPadding),
      ...buttons.expandIndexed(
        (index, child) {
          return [
            if (index > 0) const SizedBox(width: mobileActionIntraPadding),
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
      const SizedBox(width: mobileActionRowPadding),
    ];
  }

  static Set<AvesEntry> _getExpandedSelectedItems(Selection<AvesEntry> selection) {
    return selection.selectedItems.expand((entry) => entry.stackedEntries ?? {entry}).toSet();
  }

  // key is expected by test driver
  static Key _getActionKey(EntrySetAction action) => Key('menu-${action.name}');

  Widget _buildButtonIcon(
    BuildContext context,
    EntrySetAction action, {
    required bool enabled,
    FocusNode? focusNode,
    required Selection<AvesEntry> selection,
  }) {
    final blurred = settings.enableBlurEffect;
    final onPressed = enabled ? () => _onActionSelected(action) : null;
    switch (action) {
      case .copy:
        return MoveButton(
          copy: true,
          blurred: blurred,
          onChooserValues: (v) => _actionDelegate.quickMove(context, v.first, copy: true),
          onPressed: onPressed,
        );
      case .move:
        return MoveButton(
          copy: false,
          blurred: blurred,
          onChooserValues: (v) => _actionDelegate.quickMove(context, v.first, copy: false),
          onPressed: onPressed,
        );
      case .editRating:
        return RateButton(
          blurred: blurred,
          onChooserValues: (v) => _actionDelegate.quickRate(context, v.first),
          focusNode: focusNode,
          onPressed: onPressed,
        );
      case .editTags:
        return TagButton(
          blurred: blurred,
          onChooserValues: (v) => _actionDelegate.quickTag(context, v),
          focusNode: focusNode,
          onPressed: onPressed,
        );
      case .toggleFavourite:
        return FavouriteToggler(
          entries: _getExpandedSelectedItems(selection),
          focusNode: focusNode,
          onPressed: onPressed,
        );
      default:
        return IconButton(
          key: _getActionKey(action),
          icon: action.getIcon(),
          onPressed: onPressed,
          focusNode: focusNode,
          tooltip: action.getText(context),
        );
    }
  }

  PopupMenuItem<EntrySetAction> _toMenuItem(EntrySetAction action, {required bool enabled, required Selection<AvesEntry> selection}) {
    final Widget child;
    switch (action) {
      case .toggleFavourite:
        child = FavouriteToggler(
          entries: _getExpandedSelectedItems(selection),
          isMenuItem: true,
        );
      default:
        child = MenuRow(text: action.getText(context), icon: action.getIcon());
    }
    return PopupMenuItem(
      key: _getActionKey(action),
      value: action,
      enabled: enabled,
      child: child,
    );
  }

  PopupMenuEntry<EntrySetAction> _buildRotateAndFlipMenuItems(
    BuildContext context, {
    required bool Function(EntrySetAction action) canApply,
  }) {
    Widget buildDivider() => const SizedBox(
      height: 16,
      child: VerticalDivider(
        width: 1,
        thickness: 1,
      ),
    );

    Widget buildItem(EntrySetAction action) => Expanded(
      child: Material(
        color: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        clipBehavior: Clip.antiAlias,
        child: PopupMenuItem(
          value: action,
          enabled: canApply(action),
          child: Tooltip(
            message: action.getText(context),
            child: Center(child: action.getIcon()),
          ),
        ),
      ),
    );

    return PopupMenuItemContainer(
      child: Row(
        children: [
          buildDivider(),
          buildItem(.rotateCCW),
          buildDivider(),
          buildItem(.rotateCW),
          buildDivider(),
          buildItem(.flip),
          buildDivider(),
        ],
      ),
    );
  }

  void _onActionSelected(EntrySetAction action) => _actionDelegate.onActionSelected(context, action);
}
