import 'package:aves/app_mode.dart';
import 'package:aves/model/filters/container/tag_group.dart';
import 'package:aves/model/filters/covered/tag.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/grouping/common.dart';
import 'package:aves/model/selection.dart';
import 'package:aves/model/settings/enums/accessibility_animations.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/source/tag.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/view/view.dart';
import 'package:aves/widgets/common/action_mixins/feedback.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/identity/aves_filter_chip.dart';
import 'package:aves/widgets/common/identity/buttons/captioned_button.dart';
import 'package:aves/widgets/common/identity/empty.dart';
import 'package:aves/widgets/common/providers/filter_group_provider.dart';
import 'package:aves/widgets/common/providers/query_provider.dart';
import 'package:aves/widgets/common/providers/selection_provider.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:aves/widgets/dialogs/filter_editors/create_group_dialog.dart';
import 'package:aves/widgets/filter_grids/common/action_delegates/tag_set.dart';
import 'package:aves/widgets/filter_grids/common/app_bar.dart';
import 'package:aves/widgets/filter_grids/common/enums.dart';
import 'package:aves/widgets/filter_grids/common/filter_grid_page.dart';
import 'package:aves/widgets/filter_grids/tags_page.dart';
import 'package:aves_model/aves_model.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<TagBaseFilter?> pickTag({
  required BuildContext context,
  required Set<ChipType> chipTypes,
  required Uri? initialGroup,
  GroupUriPredicate? isValidGroupPick,
}) async {
  final source = context.read<CollectionSource>();
  if (source.targetScope != CollectionSource.fullScope) {
    await reportService.log('Complete source initialization to pick tag');
    // source may not be fully initialized in view mode
    source.canAnalyze = true;
    await source.init(scope: CollectionSource.fullScope);
  }
  return await Navigator.maybeOf(context)?.push<TagBaseFilter>(
    MaterialPageRoute(
      settings: const RouteSettings(name: _TagPickPage.routeName),
      builder: (context) => _TagPickPage(
        source: source,
        chipTypes: chipTypes,
        initialGroup: initialGroup,
        isValidGroupPick: isValidGroupPick,
      ),
    ),
  );
}

class _TagPickPage extends StatefulWidget {
  static const routeName = '/tag_pick';

  final CollectionSource source;
  final Set<ChipType> chipTypes;
  final Uri? initialGroup;
  final GroupUriPredicate? isValidGroupPick;

  const new({
    required this.source,
    required this.chipTypes,
    required this.initialGroup,
    required this.isValidGroupPick,
  });

  @override
  State<_TagPickPage> createState() => _TagPickPageState();
}

class _TagPickPageState extends State<_TagPickPage> with FeedbackMixin {
  final ValueNotifier<double> _appBarHeightNotifier = ValueNotifier(0);
  final ValueNotifier<AppMode> _appModeNotifier = ValueNotifier(.pickFilterInternal);

  CollectionSource get source => widget.source;

  Set<ChipType> get chipTypes => widget.chipTypes;

  bool get isPickingGroup => chipTypes.length == 1 && chipTypes.contains(ChipType.group);

  bool get canPickGroupFromCrumbLine => chipTypes.length == ChipType.values.length;

  String get title {
    final l10n = context.l10n;
    if (isPickingGroup) {
      return l10n.groupPickerTitle;
    } else {
      return l10n.tagPickPageTitle;
    }
  }

  @override
  void dispose() {
    _appBarHeightNotifier.dispose();
    _appModeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableProvider<ValueNotifier<AppMode>>.value(
      value: _appModeNotifier,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<FilterGrouping>.value(value: tagGrouping),
          FilterGroupProvider(initialValue: widget.initialGroup),
        ],
        child: Builder(
          // to access filter group provider from subtree context
          builder: (context) {
            return Selector<Settings, (ChipSectionFactor, SortFactor)>(
              selector: (context, s) => (s.tagSectionFactor, s.tagSortFactor),
              builder: (context, _, child) {
                return StreamBuilder<TagsChangedEvent>(
                  stream: source.eventBus.on<TagsChangedEvent>(),
                  builder: (context, _) {
                    final groupUri = context.watch<FilterGroupNotifier>().value;
                    final gridItems = TagListPage.getGridItems(source, chipTypes, groupUri);
                    final scrollController = PrimaryScrollController.of(context);
                    final actionDelegate = TagChipSetActionDelegate(gridItems);
                    return SelectionProvider<FilterGridItem<TagBaseFilter>>(
                      child: QueryProvider(
                        startEnabled: settings.getShowTitleQuery(context.currentRouteName!),
                        child: FilterGridPage<TagBaseFilter, TagChipSetActionDelegate>(
                          settingsRouteKey: TagListPage.routeName,
                          actionDelegate: actionDelegate,
                          appBar: FilterGridAppBar(
                            source: source,
                            title: title,
                            actionDelegate: actionDelegate,
                            actionsBuilder: _buildActions,
                            appBarHeightNotifier: _appBarHeightNotifier,
                            scrollController: scrollController,
                            onGroupCrumbTap: canPickGroupFromCrumbLine ? _pickFilter : null,
                          ),
                          appBarHeightNotifier: _appBarHeightNotifier,
                          scrollController: scrollController,
                          sections: TagListPage.groupToSections(context, gridItems),
                          newFilters: const {},
                          sortFactor: settings.tagSortFactor,
                          showHeaders: settings.tagSectionFactor != ChipSectionFactor.none,
                          selectable: false,
                          emptyBuilder: () => isPickingGroup
                              ? EmptyContent(
                                  icon: AIcons.group,
                                  text: context.l10n.groupEmpty,
                                )
                              : EmptyContent(
                                  icon: AIcons.tag,
                                  text: context.l10n.tagEmpty,
                                ),
                          heroType: HeroType.never,
                          floatingActionButton: _buildFab(context),
                          onTileTap: (gridItem, _) async {
                            final filter = gridItem.filter;
                            switch (filter) {
                              case TagGroupFilter _:
                                context.read<FilterGroupNotifier>().value = filter.uri;
                              case TagFilter _:
                                _pickFilter(context, filter);
                            }
                          },
                        ),
                      ),
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget? _buildFab(BuildContext context) {
    return isPickingGroup
        ? Selector<FilterGroupNotifier, Uri?>(
            selector: (context, v) => v.value,
            builder: (context, groupUri, child) {
              final isValid = widget.isValidGroupPick?.call(groupUri) ?? true;
              return FloatingActionButton.extended(
                onPressed: isValid
                    ? () {
                        final filter = groupUri != null ? tagGrouping.uriToFilter(groupUri) : TagGroupFilter.root;
                        if (filter is TagBaseFilter) {
                          _pickFilter(context, filter);
                        }
                      }
                    : null,
                backgroundColor: isValid ? null : Theme.of(context).disabledColor,
                icon: const Icon(AIcons.apply),
                label: Text(context.l10n.groupPickerUseThisGroupButton),
              );
            },
          )
        : null;
  }

  List<Widget> _buildActions(
    BuildContext context,
    AppMode appMode,
    Selection<FilterGridItem<TagBaseFilter>> selection,
    TagChipSetActionDelegate actionDelegate,
  ) {
    final isSelecting = selection.isSelecting;
    final selectedFilters = selection.selectedItems.map((v) => v.filter).toSet();

    bool isVisible(ChipSetAction action) => actionDelegate.isVisible(
      action,
      appMode: appMode,
      isSelecting: isSelecting,
      selectedFilters: selectedFilters,
    );

    void onActionSelected(ChipSetAction action) {
      switch (action) {
        case .createGroup:
          final parentGroupUri = context.read<FilterGroupNotifier>().value;
          _createGroup(parentGroupUri);
        default:
          actionDelegate.onActionSelected(context, action);
      }
    }

    return settings.useTvLayout
        ? _buildTelevisionActions(
            context: context,
            isVisible: isVisible,
            onActionSelected: onActionSelected,
          )
        : _buildMobileActions(
            context: context,
            selectableItemCount: actionDelegate.allItems.length,
            isVisible: isVisible,
            onActionSelected: onActionSelected,
          );
  }

  List<Widget> _buildTelevisionActions({
    required BuildContext context,
    required bool Function(ChipSetAction action) isVisible,
    required void Function(ChipSetAction action) onActionSelected,
  }) {
    return [
      ...ChipSetActions.appBarGeneral,
    ].where(isVisible).map((action) {
      return CaptionedButton(
        icon: action.getIcon(),
        caption: action.getText(context),
        onPressed: () => onActionSelected(action),
      );
    }).toList();
  }

  List<Widget> _buildMobileActions({
    required BuildContext context,
    required int selectableItemCount,
    required bool Function(ChipSetAction action) isVisible,
    required void Function(ChipSetAction action) onActionSelected,
  }) {
    final animations = context.select<Settings, AccessibilityAnimations>((v) => v.accessibilityAnimations);

    final quickActions = <ChipSetAction>[
      if (isPickingGroup) .createGroup,
    ];

    // `null` items are converted to dividers
    final menuActions = <ChipSetAction?>[
      ...ChipSetActions.appBarGeneral,
      null,
      .toggleTitleSearch,
    ];

    return [
      ...quickActions
          .where(isVisible)
          .map(
            (action) => IconButton(
              icon: action.getIcon(),
              onPressed: () => onActionSelected(action),
              tooltip: action.getText(context),
            ),
          ),
      PopupMenuButton<ChipSetAction>(
        itemBuilder: (context) {
          return menuActions.where((v) => v == null || isVisible(v)).map((action) {
            if (action == null) return const PopupMenuDivider();
            return FilterGridAppBar.toMenuItem<TagBaseFilter>(
              context,
              action,
              enabled: true,
              selectableItemCount: selectableItemCount,
            );
          }).toList();
        },
        onSelected: (action) async {
          // remove focus, if any, to prevent the keyboard from showing up
          // after the user is done with the popup menu
          FocusManager.instance.primaryFocus?.unfocus();

          // wait for the popup menu to hide before proceeding with the action
          await Future.pause(animations.popUpAnimationDelay * timeDilation);
          onActionSelected(action);
        },
        popUpAnimationStyle: animations.popUpAnimationStyle,
      ),
    ];
  }

  Future<void> _createGroup(Uri? parentGroupUri) async {
    final uri = await showAvesDialog<Uri>(
      context: context,
      builder: (context) => CreateGroupDialog(grouping: tagGrouping, parentGroupUri: parentGroupUri),
      routeSettings: const RouteSettings(name: CreateGroupDialog.routeName),
    );
    if (uri == null) return;

    // wait for the dialog to hide
    await Future.pause(ADurations.dialogTransitionLoose * timeDilation);

    _pickFilter(context, TagGroupFilter.empty(uri));
  }

  void _pickFilter(BuildContext context, TagBaseFilter filter) async {
    Navigator.maybeOf(context)?.pop<TagBaseFilter>(filter);
  }
}
