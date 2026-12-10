import 'dart:async';
import 'dart:math';

import 'package:aves/app_mode.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/filters/container/dynamic_album.dart';
import 'package:aves/model/filters/container/set_and.dart';
import 'package:aves/model/filters/trash.dart';
import 'package:aves/model/query.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/enums/accessibility_animations.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/view/view.dart';
import 'package:aves/widgets/aves_app.dart';
import 'package:aves/widgets/collection/entry_set_action_delegate.dart';
import 'package:aves/widgets/collection/filter_bar.dart';
import 'package:aves/widgets/collection/layout_bar.dart';
import 'package:aves/widgets/collection/query_bar.dart';
import 'package:aves/widgets/common/action_controls/quick_choosers/move_button.dart';
import 'package:aves/widgets/common/action_controls/quick_choosers/rate_button.dart';
import 'package:aves/widgets/common/action_controls/quick_choosers/tag_button.dart';
import 'package:aves/widgets/common/action_controls/togglers/favourite.dart';
import 'package:aves/widgets/common/action_controls/togglers/layout_bar.dart';
import 'package:aves/widgets/common/action_controls/togglers/select_all_none.dart';
import 'package:aves/widgets/common/action_controls/togglers/title_search.dart';
import 'package:aves/widgets/common/bars/app_bar/app_bar.dart';
import 'package:aves/widgets/common/bars/app_bar/subtitle.dart';
import 'package:aves/widgets/common/bars/app_bar/title.dart';
import 'package:aves/widgets/common/basic/popup/menu_row.dart';
import 'package:aves/widgets/common/basic/text/fading_line.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/identity/buttons/captioned_button.dart';
import 'package:aves/widgets/common/tile_extent_controller.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:aves/widgets/dialogs/change_layout_dialog.dart';
import 'package:aves/widgets/search/collection_search_page_route.dart';
import 'package:aves/widgets/viewer/controls/notifications.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const CollectionAppBar({
  super.key,
  required final ValueNotifier<double> appBarHeightNotifier,
  required final ScrollController scrollController,
  required final CollectionLens collection,
}) extends StatefulWidget {
  static const layoutOptions = <TileLayout>[
    .mosaic,
    .grid,
    .list,
    .calendar,
  ];

  static const sortOptions = <SortFactor>[
    .date,
    .albumItemName,
    .path,
    .size,
    .rating,
    .duration,
    .random,
  ];

  static const sectionOptions = <EntrySectionFactor>[
    .album,
    .month,
    .day,
    .none,
  ];

  static const trashSelectionQuickActions = <EntrySetAction>[
    .delete,
    .restore,
  ];

  static double iconButtonWidth(BuildContext context) {
    const defaultPadding = EdgeInsets.all(8);
    const defaultIconSize = 24.0;
    return max(kMinInteractiveDimension, defaultPadding.horizontal + MediaQuery.textScalerOf(context).scale(defaultIconSize));
  }

  @override
  State<CollectionAppBar> createState() => _CollectionAppBarState();
}

class _CollectionAppBarState extends State<CollectionAppBar> with RouteAware, SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _selectableItemCount = 0;
  final Set<StreamSubscription> _subscriptions = {};
  final EntrySetActionDelegate _actionDelegate = EntrySetActionDelegate();
  late AnimationController _browseToSelectAnimation;
  final ValueNotifier<bool> _isSelectingNotifier = ValueNotifier(false);
  final ValueNotifier<String?> _actionPopupExpandedNotifier = ValueNotifier(null);
  final FocusNode _queryBarFocusNode = FocusNode();
  late final Listenable _queryFocusRequestNotifier;
  double _statusBarHeight = 0;

  CollectionLens get collection => widget.collection;

  bool get isTrash => collection.filters.contains(TrashFilter.instance);

  CollectionSource get source => collection.source;

  bool get showFilterBar => collection.visibleFilters.isNotEmpty;

  static const double _mobileActionRowPadding = 4;

  @override
  void initState() {
    super.initState();
    final query = context.read<Query>();
    _subscriptions.add(settings.updateStream.where((event) => event.key == SettingKeys.showCollectionLayoutBarKey).listen((_) => _updateAppBarHeight()));
    _subscriptions.add(query.enabledStream.listen((e) => _updateAppBarHeight()));
    _queryFocusRequestNotifier = query.focusRequestNotifier;
    _queryFocusRequestNotifier.addListener(_onQueryFocusRequest);
    _queryBarFocusNode.addListener(_onQueryBarFocusChanged);
    _browseToSelectAnimation = AnimationController(
      duration: context.read<DurationsData>().iconAnimation,
      vsync: this,
    );
    _isSelectingNotifier.addListener(_onActivityChanged);
    _registerWidget(widget);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateStatusBarHeight();
      _onCollectionChanged();
      _onFilterChanged();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      AvesApp.pageRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didUpdateWidget(covariant CollectionAppBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregisterWidget(oldWidget);
    _registerWidget(widget);
  }

  @override
  void dispose() {
    _unregisterWidget(widget);
    _queryBarFocusNode.dispose();
    _queryFocusRequestNotifier.removeListener(_onQueryFocusRequest);
    _queryBarFocusNode.removeListener(_onQueryBarFocusChanged);
    _isSelectingNotifier.dispose();
    _actionPopupExpandedNotifier.dispose();
    _browseToSelectAnimation.dispose();
    _subscriptions
      ..forEach((sub) => sub.cancel())
      ..clear();
    WidgetsBinding.instance.removeObserver(this);
    AvesApp.pageRouteObserver.unsubscribe(this);
    super.dispose();
  }

  void _registerWidget(CollectionAppBar widget) {
    widget.collection.addListener(_onCollectionChanged);
    widget.collection.filterChangeNotifier.addListener(_onFilterChanged);
  }

  void _unregisterWidget(CollectionAppBar widget) {
    widget.collection.removeListener(_onCollectionChanged);
    widget.collection.filterChangeNotifier.removeListener(_onFilterChanged);
  }

  @override
  void didPushNext() {
    // unfocus when navigating away, so that when navigating back,
    // the query bar does not get back focus and bring the keyboard
    _queryBarFocusNode.unfocus();
  }

  @override
  void didChangeMetrics() {
    // when top padding or text scale factor change
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateStatusBarHeight());
  }

  @override
  Widget build(BuildContext context) {
    final appMode = context.watch<ValueNotifier<AppMode>>().value;
    final selection = context.watch<Selection<AvesEntry>>();
    final isSelecting = selection.isSelecting;
    _isSelectingNotifier.value = isSelecting;
    return NotificationListener<ScrollNotification>(
      // cancel notification bubbling so that the draggable scroll bar
      // does not misinterpret filter bar scrolling for collection scrolling
      onNotification: (notification) => true,
      child: ListenableBuilder(
        listenable: collection.filterChangeNotifier,
        builder: (context, child) {
          final canRemoveFilters = appMode != .pickFilteredMediaInternal;
          return Selector<Query, bool>(
            selector: (context, query) => query.enabled,
            builder: (context, queryEnabled, child) {
              return Selector<Settings, bool>(
                selector: (context, s) => s.showCollectionLayoutBar,
                builder: (context, layoutBarEnabled, child) {
                  return Selector<Settings, List<EntrySetAction>>(
                    selector: (context, s) => s.collectionBrowsingQuickActions,
                    builder: (context, _, child) {
                      final useTvLayout = settings.useTvLayout;
                      final onFilterTap = canRemoveFilters ? collection.removeFilter : null;
                      return AvesAppBar(
                        contentHeight: _getAppBarContentHeight(context),
                        pinned: context.select<Selection<AvesEntry>, bool>((selection) => selection.isSelecting),
                        leading: _buildAppBarLeading(
                          hasDrawer: appMode.canNavigate,
                          isSelecting: isSelecting,
                        ),
                        title: _buildAppBarTitle(isSelecting),
                        actions: (context, maxWidth) => useTvLayout ? [] : _buildActions(context, selection, maxWidth),
                        bottom: Column(
                          children: [
                            if (useTvLayout)
                              SizedBox(
                                height: CaptionedButton.getTelevisionButtonHeight(context),
                                child: ListView(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  scrollDirection: Axis.horizontal,
                                  children: _buildActions(context, selection, double.infinity),
                                ),
                              ),
                            if (showFilterBar)
                              NotificationListener(
                                onNotification: (notification) {
                                  if (notification is SelectFilterNotification) {
                                    collection.addFilters({notification.filter});
                                    return true;
                                  } else if (notification is DecomposeFilterNotification) {
                                    final filter = notification.filter;
                                    if (filter is DynamicAlbumFilter) {
                                      final innerFilter = filter.filter;
                                      final newFilters = innerFilter is SetAndFilter ? innerFilter.innerFilters : {innerFilter};
                                      collection.addFilters(newFilters);
                                      collection.removeFilter(filter);
                                      return true;
                                    }
                                  }
                                  return false;
                                },
                                child: FilterBar(
                                  filters: collection.visibleFilters,
                                  interactive: true,
                                  onTap: onFilterTap,
                                  onRemove: onFilterTap,
                                ),
                              ),
                            if (layoutBarEnabled) const LayoutBar(),
                            if (queryEnabled)
                              EntryQueryBar(
                                queryNotifier: context.select<Query, ValueNotifier<String>>((query) => query.queryNotifier),
                                focusNode: _queryBarFocusNode,
                              ),
                          ],
                        ),
                        transitionKey: isSelecting,
                      );
                    },
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  // `read` context because it can be called outside of Widget `build`
  static bool _showLayoutBar(BuildContext context) => context.read<Settings>().showCollectionLayoutBar;

  // `read` context because it can be called outside of Widget `build`
  static bool _showQueryLine(BuildContext context) => context.read<Query?>()?.enabled ?? false;

  double _getAppBarContentHeight(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    double height = textScaler.scale(kToolbarHeight);
    if (settings.useTvLayout) {
      height += CaptionedButton.getTelevisionButtonHeight(context);
    }
    if (showFilterBar) {
      height += FilterBar.preferredHeight;
    }
    if (_showLayoutBar(context)) {
      height += LayoutBar.preferredHeight;
    }
    if (_showQueryLine(context)) {
      height += EntryQueryBar.getPreferredHeight(textScaler);
    }
    return height;
  }

  Widget? _buildAppBarLeading({required bool hasDrawer, required bool isSelecting}) {
    if (settings.useTvLayout) return null;

    if (!hasDrawer) {
      return const CloseButton();
    }

    VoidCallback? onPressed;
    String? tooltip;
    if (isSelecting) {
      onPressed = () => context.read<Selection<AvesEntry>>().browse();
      tooltip = MaterialLocalizations.of(context).backButtonTooltip;
    } else {
      onPressed = Scaffold.of(context).openDrawer;
      tooltip = MaterialLocalizations.of(context).openAppDrawerTooltip;
    }
    return IconButton(
      // key is expected by test driver
      key: const Key('appbar-leading-button'),
      icon: AnimatedIcon(
        icon: AnimatedIcons.menu_arrow,
        progress: _browseToSelectAnimation,
      ),
      onPressed: onPressed,
      tooltip: tooltip,
    );
  }

  Widget _buildAppBarTitle(bool isSelecting) {
    final l10n = context.l10n;
    final appMode = context.watch<ValueNotifier<AppMode>>().value;

    if (isSelecting) {
      // `Selection` may not be available during hero
      return Selector<Selection<AvesEntry>?, int>(
        selector: (context, selection) => selection?.selectedItemCount ?? 0,
        builder: (context, count, child) {
          Widget title = FadingLine(count == 0 ? l10n.collectionSelectPageTitle : l10n.itemCount(count));
          if (appMode == .main) {
            title = SourceStateAwareAppBarTitle(
              title: title,
              source: source,
            );
          }
          return title;
        },
      );
    } else {
      String titleText;
      if (appMode.isPickingMedia) {
        titleText = l10n.collectionPickPageTitle;
      } else if (isTrash) {
        titleText = l10n.binPageTitle;
      } else {
        titleText = l10n.collectionPageTitle;
      }
      Widget title = FadingLine(titleText);
      if (appMode == .main) {
        title = SourceStateAwareAppBarTitle(
          title: title,
          source: source,
        );
      }
      return InteractiveAppBarTitle(
        onTap: appMode.canNavigate ? _goToSearch : null,
        child: title,
      );
    }
  }

  List<Widget> _buildActions(BuildContext context, Selection<AvesEntry> selection, double maxWidth) {
    final appMode = context.watch<ValueNotifier<AppMode>>().value;
    final isSelecting = selection.isSelecting;
    final selectedItemCount = selection.selectedItemCount;

    bool isVisible(EntrySetAction action) => _actionDelegate.isVisible(
      action,
      appMode: appMode,
      isSelecting: isSelecting,
      isTrash: isTrash,
    );
    bool canApply(EntrySetAction action) => _actionDelegate.canApply(
      action,
      isSelecting: isSelecting,
      collection: collection,
      selectableItemCount: _selectableItemCount,
      selectedItemCount: selectedItemCount,
    );

    return settings.useTvLayout
        ? _buildTelevisionActions(
            context: context,
            appMode: appMode,
            selection: selection,
            isVisible: isVisible,
            canApply: canApply,
          )
        : _buildMobileActions(
            context: context,
            appMode: appMode,
            selection: selection,
            maxWidth: maxWidth,
            isVisible: isVisible,
            canApply: canApply,
          );
  }

  List<Widget> _buildTelevisionActions({
    required BuildContext context,
    required AppMode appMode,
    required Selection<AvesEntry> selection,
    required bool Function(EntrySetAction action) isVisible,
    required bool Function(EntrySetAction action) canApply,
  }) {
    Widget toCaptionedButton(action) {
      final enabled = canApply(action);
      return CaptionedButton(
        iconButtonBuilder: (context, focusNode) => _buildButtonIcon(
          context,
          action,
          enabled: enabled,
          selection: selection,
          focusNode: focusNode,
        ),
        captionText: _buildButtonCaption(context, action, enabled: enabled),
        onPressed: enabled ? () => _onActionSelected(action) : null,
      );
    }

    final fabAction = EntrySetActions.fab.firstWhereOrNull(isVisible);

    final isSelecting = selection.isSelecting;
    final regularActions = [
      ...EntrySetActions.appBarGeneral,
      ...isSelecting ? EntrySetActions.appBarTvItemSelecting : EntrySetActions.appBarItemBrowsing,
    ].nonNulls.where(isVisible).map(toCaptionedButton).toList();

    return [
      if (fabAction != null) ...[
        toCaptionedButton(fabAction),
        const Align(
          alignment: .topCenter,
          child: SizedBox(
            width: 16,
            height: kMinInteractiveDimension,
            child: Divider(
              thickness: 4,
              radius: BorderRadius.all(Radius.circular(123)),
            ),
          ),
        ),
      ],
      ...regularActions,
    ];
  }

  List<Widget> _buildMobileActions({
    required BuildContext context,
    required AppMode appMode,
    required Selection<AvesEntry> selection,
    required double maxWidth,
    required bool Function(EntrySetAction action) isVisible,
    required bool Function(EntrySetAction action) canApply,
  }) {
    final availableCount = ((maxWidth - _mobileActionRowPadding * 2) / CollectionAppBar.iconButtonWidth(context)).floor();
    final quickActionMaxCount = availableCount - 1;

    final preferredQuickActions = settings.collectionBrowsingQuickActions;
    final displayedQuickActions = preferredQuickActions.where(isVisible).take(max(0, quickActionMaxCount)).toList();

    bool showInMenu(EntrySetAction? v) => v == null || (isVisible(v) && !displayedQuickActions.contains(v));
    PopupMenuItem<EntrySetAction> toMenuItem(EntrySetAction action) => _toMenuItem(action, enabled: canApply(action), selection: selection);

    final animations = context.select<Settings, AccessibilityAnimations>((v) => v.accessibilityAnimations);
    final overflowButton = PopupMenuButton<EntrySetAction>(
      // key is expected by test driver
      key: const Key('appbar-menu-button'),
      itemBuilder: (context) {
        final generalMenuItems = EntrySetActions.appBarGeneral.where(showInMenu).map(toMenuItem);

        final contextualMenuActions = EntrySetActions.appBarItemBrowsing.where(showInMenu).fold(<EntrySetAction?>[], (prev, v) {
          if (v == null && (prev.isEmpty || prev.last == null)) return prev;
          return [...prev, v];
        });
        if (contextualMenuActions.isNotEmpty && contextualMenuActions.last == null) {
          contextualMenuActions.removeLast();
        }

        return [
          ...generalMenuItems,
          if (contextualMenuActions.isNotEmpty) ...[
            const PopupMenuDivider(),
            ...contextualMenuActions.map(
              (action) {
                if (action == null) return const PopupMenuDivider();
                return _toMenuItem(action, enabled: canApply(action), selection: selection);
              },
            ),
          ],
        ];
      },
      onSelected: (action) async {
        _actionPopupExpandedNotifier.value = null;
        // wait for the popup menu to hide before proceeding with the action
        await Future.pause(animations.popUpAnimationDelay * timeDilation);
        await _onActionSelected(action);
      },
      onCanceled: () {
        _actionPopupExpandedNotifier.value = null;
      },
      popUpAnimationStyle: animations.popUpAnimationStyle,
    );

    final buttons = [
      ...displayedQuickActions.map(
        (action) => _buildButtonIcon(
          context,
          action,
          enabled: canApply(action),
          selection: selection,
        ),
      ),
      overflowButton,
    ];

    return [
      const SizedBox(width: _mobileActionRowPadding),
      ...buttons,
      const SizedBox(width: _mobileActionRowPadding),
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
      case .selectAllNone:
        return SelectAllNoneToggler(
          selectableItemCount: _selectableItemCount,
          selectedItemCount: context.read<Selection<AvesEntry>?>()?.selectedItemCount ?? 0,
          focusNode: focusNode,
          onPressed: onPressed,
        );
      case .toggleLayoutBar:
        return LayoutBarToggler(
          focusNode: focusNode,
          onPressed: onPressed,
        );
      case .toggleTitleSearch:
        // `Query` may not be available during hero
        return Selector<Query?, bool>(
          selector: (context, query) => query?.enabled ?? false,
          builder: (context, queryEnabled, child) {
            return TitleSearchToggler(
              queryEnabled: queryEnabled,
              focusNode: focusNode,
              onPressed: onPressed,
            );
          },
        );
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

  Widget _buildButtonCaption(
    BuildContext context,
    EntrySetAction action, {
    required bool enabled,
  }) {
    switch (action) {
      case .selectAllNone:
        return SelectAllNoneTogglerCaption(
          selectableItemCount: _selectableItemCount,
          selectedItemCount: context.read<Selection<AvesEntry>?>()?.selectedItemCount ?? 0,
          enabled: enabled,
        );
      case .toggleLayoutBar:
        return LayoutBarTogglerCaption(
          enabled: enabled,
        );
      case .toggleTitleSearch:
        return TitleSearchTogglerCaption(
          enabled: enabled,
        );
      default:
        return CaptionedButtonText(
          text: action.getText(context),
          enabled: enabled,
        );
    }
  }

  PopupMenuItem<EntrySetAction> _toMenuItem(EntrySetAction action, {required bool enabled, required Selection<AvesEntry> selection}) {
    final Widget child;
    switch (action) {
      case .selectAllNone:
        child = SelectAllNoneToggler(
          selectableItemCount: _selectableItemCount,
          selectedItemCount: context.read<Selection<AvesEntry>?>()?.selectedItemCount ?? 0,
          isMenuItem: true,
        );
      case .toggleLayoutBar:
        child = const LayoutBarToggler(
          isMenuItem: true,
        );
      case .toggleTitleSearch:
        child = TitleSearchToggler(
          queryEnabled: context.read<Query>().enabled,
          isMenuItem: true,
        );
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

  void _onActivityChanged() {
    if (context.read<Selection<AvesEntry>>().isSelecting) {
      _browseToSelectAnimation.forward();
    } else {
      _browseToSelectAnimation.reverse();
    }
  }

  void _onCollectionChanged() {
    _selectableItemCount = collection.selectableEntryCount;
  }

  void _onFilterChanged() {
    _updateAppBarHeight();

    final filters = collection.filters;
    if (filters.isNotEmpty) {
      final selection = context.read<Selection<AvesEntry>>();
      if (selection.isSelecting) {
        selection.removeFromSelection(selection.selectedItems.whereNot((entry) => filters.every((f) => f.test(entry))));
      }
    }
  }

  void _onQueryFocusRequest() => _queryBarFocusNode.requestFocus();

  void _onQueryBarFocusChanged() {
    if (_queryBarFocusNode.hasFocus) {
      // the query bar is in the top sliver of the page scrollable,
      // so when the bar text field gets focus and requests to be on screen,
      // it will scroll to show it by default, but it may not end at the very top,
      // so we do it manually for a more predicable end position
      _scrollToTop();
    }
  }

  void _scrollToTop() => widget.scrollController.jumpTo(0);

  void _updateStatusBarHeight() {
    if (!mounted) return;
    _statusBarHeight = MediaQuery.paddingOf(context).top;
    _updateAppBarHeight();
  }

  void _updateAppBarHeight() {
    if (!mounted) return;
    final appBarHeight = AvesAppBar.appBarHeightForContentHeight(_getAppBarContentHeight(context));
    widget.appBarHeightNotifier.value = _statusBarHeight + appBarHeight;
  }

  Future<void> _onActionSelected(EntrySetAction action) async {
    switch (action) {
      // general
      case .changeLayout:
        await _changeLayout();
      case .select:
        context.read<Selection<AvesEntry>>().select();
      case .selectAllNone:
        _selectAllNone();
      // browsing
      case .searchCollection:
      case .toggleLayoutBar:
      case .toggleTitleSearch:
      case .addDynamicAlbum:
      case .addShortcut:
      case .setHome:
      // browsing or selecting
      case .map:
      case .slideshow:
      case .stats:
      case .rescan:
      case .emptyBin:
      // selecting
      case .share:
      case .delete:
      case .restore:
      case .copy:
      case .move:
      case .rename:
      case .convert:
      case .copyToClipboard:
      case .exportGpx:
      case .toggleFavourite:
      case .rotateCCW:
      case .rotateCW:
      case .flip:
      case .editDate:
      case .editLocation:
      case .editTitleDescription:
      case .editRating:
      case .editTags:
      case .removeMetadata:
      // fab
      case .pickCollectionFilters:
      case .pickMultipleMedia:
        _actionDelegate.onActionSelected(context, action);
    }
  }

  Future<void> _changeLayout() async {
    final filters = collection.visibleFilters;
    final initialValue = (
      settings.getStoredCollectionTileLayout(filters),
      settings.getStoredCollectionSortFactor(filters),
      settings.getStoredCollectionSectionFactor(filters),
      settings.getStoredCollectionSortReverse(filters),
    );
    final extentController = context.read<TileExtentController>();
    final value = await showAvesDialog<(TileLayout, SortFactor, EntrySectionFactor, bool)>(
      context: context,
      builder: (context) {
        return ChangeLayoutDialog<EntrySectionFactor>(
          initialValue: initialValue,
          layoutOptions: CollectionAppBar.layoutOptions.map((v) => ChangeLayoutDialogOption(value: v, title: v.getName(context), icon: v.icon)).toList(),
          sortOptions: CollectionAppBar.sortOptions.map((v) => ChangeLayoutDialogOption(value: v, title: v.getName(context), icon: v.icon)).toList(),
          sectionOptions: CollectionAppBar.sectionOptions.map((v) => ChangeLayoutDialogOption(value: v, title: v.getName(context), icon: v.icon)).toList(),
          sortOrder: (factor, reverse) => factor.getOrderName(context, reverse),
          canSection: (l, s, g) => l != .calendar && s == .date,
          tileExtentController: extentController,
        );
      },
      routeSettings: const RouteSettings(name: ChangeLayoutDialog.routeName),
    );
    // wait for the dialog to hide
    await Future.pause(ADurations.dialogTransitionLoose * timeDilation);
    if (value != null && initialValue != value) {
      settings.setStoredCollectionTileLayout(filters, value.$1);
      settings.setStoredCollectionSortFactor(filters, value.$2);
      settings.setStoredCollectionSectionFactor(filters, value.$3);
      settings.setStoredCollectionSortReverse(filters, value.$4);
    }
  }

  void _selectAllNone() {
    final selection = context.read<Selection<AvesEntry>>();
    if (_selectableItemCount == 0 || selection.selectedItemCount < _selectableItemCount) {
      selection.addToSelection(collection.sortedEntries);
    } else {
      selection.clearSelection();
    }
  }

  void _goToSearch() {
    Navigator.maybeOf(context)?.push(
      CollectionSearchPageRoute(
        context: context,
        parentCollection: collection,
      ),
    );
  }
}
