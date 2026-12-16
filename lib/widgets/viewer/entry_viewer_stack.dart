import 'dart:async';
import 'dart:math';

import 'package:aves/app_mode.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/multipage.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/filters/covered/stored_album.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/filters/trash.dart';
import 'package:aves/model/highlight.dart';
import 'package:aves/model/settings/enums/accessibility_timeout.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/model/vaults/vaults.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/theme/durations.dart';
import 'package:aves/widgets/aves_app.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/action_mixins/feedback.dart';
import 'package:aves/widgets/common/basic/insets.dart';
import 'package:aves/widgets/common/behaviour/routes.dart';
import 'package:aves/widgets/common/providers/viewer_entry_provider.dart';
import 'package:aves/widgets/home/home_page.dart';
import 'package:aves/widgets/viewer/action/video_action_delegate.dart';
import 'package:aves/widgets/viewer/controls/controller.dart';
import 'package:aves/widgets/viewer/controls/notifications.dart';
import 'package:aves/widgets/viewer/entry_vertical_pager.dart';
import 'package:aves/widgets/viewer/hero.dart';
import 'package:aves/widgets/viewer/multipage/conductor.dart';
import 'package:aves/widgets/viewer/overlay/bottom/bottom.dart';
import 'package:aves/widgets/viewer/overlay/bottom/locked.dart';
import 'package:aves/widgets/viewer/overlay/bottom/panorama.dart';
import 'package:aves/widgets/viewer/overlay/bottom/slideshow_buttons.dart';
import 'package:aves/widgets/viewer/overlay/bottom/video/video.dart';
import 'package:aves/widgets/viewer/overlay/top/top.dart';
import 'package:aves/widgets/viewer/page_entry_builder.dart';
import 'package:aves/widgets/viewer/video/conductor.dart';
import 'package:aves/widgets/viewer/view/conductor.dart';
import 'package:aves/widgets/viewer/visual/controller_mixin.dart';
import 'package:aves_model/aves_model.dart';
import 'package:aves_utils/aves_utils.dart';
import 'package:aves_video/aves_video.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const EntryViewerStack({
  super.key,
  final CollectionLens? collection,
  required final AvesEntry initialEntry,
  required final ViewerController viewerController,
}) extends StatefulWidget {
  @override
  State<EntryViewerStack> createState() => _EntryViewerStackState();
}

class _EntryViewerStackState extends State<EntryViewerStack> with EntryViewControllerMixin, FeedbackMixin, TickerProviderStateMixin, RouteAware {
  late int _currentEntryIndex;
  late ValueNotifier<int> _currentVerticalPage;
  late PageController _horizontalPager, _verticalPager;
  final AChangeNotifier _verticalScrollNotifier = .new();
  bool _overlayInitialized = false;
  final ValueNotifier<bool> _overlayVisible = ValueNotifier(true);
  final ValueNotifier<bool> _viewLocked = ValueNotifier(false);
  final ValueNotifier<bool> _overlayExpandedNotifier = ValueNotifier(false);
  late AnimationController _verticalPageAnimationController, _overlayAnimationController;
  late CurvedAnimation _overlayButtonScaleAnimation, _overlayVideoControlScaleAnimation, _overlayOpacityAnimation, _overlayTopOffsetAnimation;
  late Animation<Offset> _overlayTopOffsetTween;
  EdgeInsets? _frozenViewInsets, _frozenViewPadding;
  late VideoActionDelegate _videoActionDelegate;
  final ValueNotifier<EntryHeroInfo?> _heroInfoNotifier = ValueNotifier(null);
  bool _isEntryTracked = true;
  Timer? _overlayHidingTimer;
  late ValueNotifier<AvesVideoController?> _playingVideoControllerNotifier;

  @override
  bool get isViewingImage => _currentVerticalPage.value == imagePage;

  @override
  late final ValueNotifier<AvesEntry?> entryNotifier;

  ViewerController get viewerController => widget.viewerController;

  CollectionLens? get collection => widget.collection;

  bool get hasCollection => collection != null;

  List<AvesEntry> get entries => hasCollection ? collection!.sortedEntries : [widget.initialEntry];

  static const int transitionPage = 0;

  static const int imagePage = 1;

  static const int infoPage = 2;

  @override
  void initState() {
    super.initState();
    if (settings.maxBrightness == MaxBrightness.viewerOnly) {
      AvesApp.screenBrightness?.setApplicationScreenBrightness(1);
    }
    if (settings.keepScreenOn == .viewerOnly) {
      windowService.keepScreenOn(true);
    }

    // make sure initial entry is actually among the filtered collection entries
    // `initialEntry` may be a dynamic burst entry from another collection lens
    // so it is, strictly speaking, not contained in the lens used by the viewer,
    // but it can be found by content ID
    final initialEntry = widget.initialEntry;
    final entry = entries.firstWhereOrNull((entry) => entry.id == initialEntry.id) ?? entries.firstOrNull;
    // opening hero, with viewer as target
    _heroInfoNotifier.value = EntryHeroInfo(collection, entry);
    entryNotifier = viewerController.entryNotifier;
    entryNotifier.value = entry;
    entryNotifier.addListener(_onEntryChanged);
    _currentEntryIndex = max(0, entry != null ? entries.indexOf(entry) : -1);
    _currentVerticalPage = ValueNotifier(imagePage);
    _horizontalPager = PageController(initialPage: _currentEntryIndex);
    _verticalPager = PageController(initialPage: _currentVerticalPage.value)..addListener(_onVerticalPageControllerChanged);
    _overlayVisible.value = settings.showOverlayOnOpening && !viewerController.autopilot;
    _overlayVisible.addListener(_onOverlayVisibleChanged);
    _viewLocked.addListener(_onViewLockedChanged);
    _videoActionDelegate = VideoActionDelegate(collection: collection);
    _playingVideoControllerNotifier = context.read<VideoConductor>().playingVideoControllerNotifier..addListener(_onPlayingVideoControllerChanged);
    vaults.lockStateChangeNotifier.addListener(_onVaultsChanged);

    _initAnimations();
    initEntryControllers(entry);
    _registerWidget(widget);
    AvesApp.lifecycleStateNotifier.addListener(_onAppLifecycleStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initOverlay());
  }

  @override
  void didUpdateWidget(covariant EntryViewerStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregisterWidget(oldWidget);
    _registerWidget(widget);
  }

  @override
  void dispose() {
    AvesApp.pageRouteObserver.unsubscribe(this);
    entryNotifier.removeListener(_onEntryChanged);
    cleanEntryControllers(entryNotifier.value);
    _disposeAnimations();

    _playingVideoControllerNotifier.removeListener(_onPlayingVideoControllerChanged);
    vaults.lockStateChangeNotifier.removeListener(_onVaultsChanged);
    updatePictureInPicture(context);
    _videoActionDelegate.dispose();
    _overlayVisible.dispose();
    _viewLocked.dispose();
    _overlayExpandedNotifier.dispose();
    _currentVerticalPage.dispose();
    _horizontalPager.dispose();
    _verticalPager.dispose();
    _verticalScrollNotifier.dispose();
    _heroInfoNotifier.dispose();
    _stopOverlayHidingTimer();
    AvesApp.lifecycleStateNotifier.removeListener(_onAppLifecycleStateChanged);
    _unregisterWidget(widget);
    super.dispose();
  }

  void _initAnimations() {
    _verticalPageAnimationController = AnimationController.unbounded(vsync: this);
    _verticalPageAnimationController.addListener(() {
      final offset = _verticalPageAnimationController.value;
      final delta = (offset - _verticalPager.offset).abs();
      if (delta > precisionErrorTolerance) {
        // snap instead of animating below pixel dimension so that the vertical drag gesture recognizer
        // can handle a new gesture as soon as the animation appears to be complete to the user
        if (delta >= 1) {
          _verticalPager.jumpTo(offset);
        } else {
          _verticalPageAnimationController.stop();
          _verticalPager.jumpToPage(_verticalPager.page!.round());
        }
      }
    });
    _overlayAnimationController = AnimationController(
      duration: context.read<DurationsData>().viewerOverlayAnimation,
      vsync: this,
    );
    _overlayButtonScaleAnimation = CurvedAnimation(
      parent: _overlayAnimationController,
      // a little bounce at the top
      curve: Curves.easeOutBack,
    );
    _overlayVideoControlScaleAnimation = CurvedAnimation(
      parent: _overlayAnimationController,
      // no bounce at the bottom, to avoid video controller displacement
      curve: Curves.easeOutQuad,
    );
    _overlayOpacityAnimation = CurvedAnimation(
      parent: _overlayAnimationController,
      curve: Curves.easeOutQuad,
    );
    _overlayTopOffsetAnimation = CurvedAnimation(
      parent: _overlayAnimationController,
      curve: Curves.easeOutQuad,
    );
    _overlayTopOffsetTween = Tween(begin: const Offset(0, -1), end: const Offset(0, 0)).animate(_overlayTopOffsetAnimation);
  }

  void _disposeAnimations() {
    _verticalPageAnimationController.dispose();
    _overlayButtonScaleAnimation.dispose();
    _overlayVideoControlScaleAnimation.dispose();
    _overlayOpacityAnimation.dispose();
    _overlayTopOffsetAnimation.dispose();
    _overlayAnimationController.dispose();
  }

  void _registerWidget(EntryViewerStack widget) {
    widget.collection?.addListener(_onCollectionChanged);
  }

  void _unregisterWidget(EntryViewerStack widget) {
    widget.collection?.removeListener(_onCollectionChanged);
  }

  @override
  Widget build(BuildContext context) {
    final viewStateConductor = context.read<ViewStateConductor>();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        _onPopInvoked();
      },
      child: ValueListenableProvider<EntryHeroInfo?>.value(
        value: _heroInfoNotifier,
        child: NotificationListener(
          onNotification: _handleNotification,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final availableSize = Size(constraints.maxWidth, constraints.maxHeight);
              final viewer = ViewerVerticalPageView(
                collection: collection,
                entryNotifier: entryNotifier,
                viewerController: viewerController,
                overlayOpacity: _overlayInitialized
                    ? _overlayOpacityAnimation
                    : settings.showOverlayOnOpening
                    ? kAlwaysCompleteAnimation
                    : kAlwaysDismissedAnimation,
                verticalPager: _verticalPager,
                horizontalPager: _horizontalPager,
                onVerticalPageChanged: _onVerticalPageChanged,
                onHorizontalPageChanged: _onHorizontalPageChanged,
                onImagePageRequested: () => _goToVerticalPage(imagePage),
                onViewDisposed: (mainEntry, pageEntry) => viewStateConductor.reset(pageEntry ?? mainEntry),
              );
              return ValueListenableBuilder<bool>(
                // as of floating v6.0.0, `Floating().pipStatusStream` is CPU intensive as it loops to query the platform,
                // so we monitor the change on the platform and only notify changes
                valueListenable: AvesApp.isInPictureInPictureModeNotifier,
                builder: (context, pipEnabled, child) {
                  return ValueListenableBuilder<bool>(
                    valueListenable: _viewLocked,
                    builder: (context, locked, child) {
                      final children = [child!];
                      if (!pipEnabled) {
                        if (locked) {
                          children.addAll([
                            const Positioned.fill(
                              child: AbsorbPointer(),
                            ),
                            Positioned.fill(
                              child: GestureDetector(
                                onTap: () => _overlayVisible.value = !_overlayVisible.value,
                              ),
                            ),
                            _buildViewerLockedBottomOverlay(),
                          ]);
                        } else {
                          // regular overlay
                          children.addAll(_buildOverlays(availableSize).map(_decorateOverlay));
                        }

                        children.addAll([
                          const TopGestureAreaProtector(),
                          const SideGestureAreaProtector(),
                          const BottomGestureAreaProtector(),
                        ]);
                      }

                      return BackdropGroup(
                        child: Stack(
                          children: children,
                        ),
                      );
                    },
                    child: viewer,
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  // route aware

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      AvesApp.pageRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() => _updateSnackBarMargin();

  @override
  void didPush() => _updateSnackBarMargin();

  @override
  void didPop() => _resetSnackBarMargin();

  @override
  void didPushNext() => _resetSnackBarMargin();

  void _updateSnackBarMargin() {
    MarginComputer marginComputer;
    if (isViewingImage) {
      marginComputer = (context) {
        final entry = entryNotifier.value;
        return EdgeInsets.only(
          bottom: ViewerBottomOverlay.actionSafeHeight(context, entry),
        );
      };
    } else {
      marginComputer = FeedbackMixin.snackBarMarginDefault;
    }
    FeedbackMixin.snackBarMarginOverrideNotifier.value = marginComputer;
  }

  void _resetSnackBarMargin() => FeedbackMixin.snackBarMarginOverrideNotifier.value = null;

  // lifecycle

  // app lifecycle states:
  // * rotating screen: resumed -> inactive -> resumed
  // * going home: resumed -> inactive -> hidden -> paused
  // * back from home: paused -> hidden -> inactive -> resumed
  // * app switch / settings / etc: resumed -> inactive
  void _onAppLifecycleStateChanged() {
    switch (AvesApp.lifecycleStateNotifier.value) {
      case .inactive:
        // inactive: when losing focus
        // also triggered when app is rotated on Android API >=33
        break;
      case .hidden:
      case .paused:
      case .detached:
        // hidden: transient state between `inactive` and `paused`
        // paused: when using another app
        // detached: when app is without a view
        viewerController.autopilot = false;
        pauseVideoControllers();
      case .resumed:
        break;
    }
  }

  void _onPlayingVideoControllerChanged() => updatePictureInPicture(context);

  Widget _decorateOverlay(Widget overlay) {
    return ValueListenableBuilder<double>(
      valueListenable: _overlayAnimationController,
      builder: (context, animation, child) {
        return Visibility(
          visible: !_overlayAnimationController.isDismissed,
          child: child!,
        );
      },
      child: overlay,
    );
  }

  List<Widget> _buildOverlays(Size availableSize) {
    final appMode = context.read<ValueNotifier<AppMode>>().value;
    switch (appMode) {
      case .screenSaver:
        return [];
      case .slideshow:
        return [
          _buildViewerTopOverlay(availableSize),
          _buildSlideshowBottomOverlay(availableSize),
        ];
      default:
        return [
          _buildViewerTopOverlay(availableSize),
          _buildViewerBottomOverlay(availableSize),
        ];
    }
  }

  Widget _buildViewerLockedBottomOverlay() {
    return TooltipTheme(
      data: TooltipTheme.of(context).copyWith(
        preferBelow: false,
      ),
      child: ViewerLockedOverlay(
        animationController: _overlayAnimationController,
      ),
    );
  }

  Widget _buildSlideshowBottomOverlay(Size availableSize) {
    return TooltipTheme(
      data: TooltipTheme.of(context).copyWith(
        preferBelow: false,
      ),
      child: Align(
        alignment: .bottomEnd,
        child: SlideshowBottomOverlay(
          animationController: _overlayAnimationController,
          availableSize: availableSize,
          viewInsets: _frozenViewInsets,
          viewPadding: _frozenViewPadding,
        ),
      ),
    );
  }

  Widget _buildViewerTopOverlay(Size availableSize) {
    Widget child = ValueListenableBuilder<AvesEntry?>(
      valueListenable: entryNotifier,
      builder: (context, mainEntry, child) {
        if (mainEntry == null) return const SizedBox();

        return SlideTransition(
          position: _overlayTopOffsetTween,
          child: ViewerTopOverlay(
            entries: entries,
            index: _currentEntryIndex,
            mainEntry: mainEntry,
            scale: _overlayButtonScaleAnimation,
            hasCollection: hasCollection,
            expandedNotifier: _overlayExpandedNotifier,
            availableSize: availableSize,
            viewInsets: _frozenViewInsets,
            viewPadding: _frozenViewPadding,
          ),
        );
      },
    );

    child = ValueListenableBuilder<int>(
      valueListenable: _currentVerticalPage,
      builder: (context, page, child) {
        return Visibility(
          visible: page == imagePage,
          child: child!,
        );
      },
      child: child,
    );

    return child;
  }

  Widget _buildViewerBottomOverlay(Size availableSize) {
    Widget child = ValueListenableBuilder<AvesEntry?>(
      valueListenable: entryNotifier,
      builder: (context, mainEntry, child) {
        if (mainEntry == null) return const SizedBox();

        final multiPageController = mainEntry.isMultiPage ? context.read<MultiPageConductor>().getController(mainEntry) : null;

        Widget? _buildExtraBottomOverlay({AvesEntry? pageEntry}) {
          final targetEntry = pageEntry ?? mainEntry;
          Widget? child;
          // a 360 video is both a video and a panorama but only the video controls are displayed
          if (targetEntry.isPureVideo) {
            child = Selector<VideoConductor, AvesVideoController?>(
              selector: (context, vc) => vc.getController(targetEntry),
              builder: (context, videoController, child) => VideoControlOverlay(
                entry: targetEntry,
                controller: videoController,
                scale: _overlayVideoControlScaleAnimation,
                onActionSelected: (action) {
                  if (videoController != null) {
                    _onVideoAction(
                      context: context,
                      entry: targetEntry,
                      controller: videoController,
                      action: action,
                    );
                  }
                },
              ),
            );
          } else if (targetEntry.is360) {
            child = PanoramaOverlay(
              entry: targetEntry,
              scale: _overlayButtonScaleAnimation,
            );
          }
          return child != null
              ? ExtraBottomOverlay(
                  viewInsets: _frozenViewInsets,
                  viewPadding: _frozenViewPadding,
                  child: child,
                )
              : null;
        }

        final extraBottomOverlay = mainEntry.isMultiPage
            ? PageEntryBuilder(
                multiPageController: multiPageController,
                builder: (pageEntry) => _buildExtraBottomOverlay(pageEntry: pageEntry) ?? const SizedBox(),
              )
            : _buildExtraBottomOverlay();

        return TooltipTheme(
          data: TooltipTheme.of(context).copyWith(
            preferBelow: false,
          ),
          child: Column(
            children: [
              ?extraBottomOverlay,
              ViewerBottomOverlay(
                entries: entries,
                index: _currentEntryIndex,
                collection: collection,
                animationController: _overlayAnimationController,
                availableSize: availableSize,
                viewInsets: _frozenViewInsets,
                viewPadding: _frozenViewPadding,
                multiPageController: multiPageController,
              ),
            ],
          ),
        );
      },
    );

    child = Selector<MediaQueryData, double>(
      selector: (context, mq) => mq.size.height,
      builder: (context, mqHeight, child) {
        // when orientation change, the `PageController` offset is not updated right away
        // and it does not trigger its listeners when it does, so we force a refresh in the next frame
        WidgetsBinding.instance.addPostFrameCallback((_) => _onVerticalPageControllerChanged());
        return ListenableBuilder(
          listenable: _verticalScrollNotifier,
          builder: (context, child) => Positioned(
            bottom: (_verticalPager.hasClients && _verticalPager.position.hasPixels ? _verticalPager.offset : 0) - availableSize.height,
            child: child!,
          ),
          child: child,
        );
      },
      child: child,
    );

    return child;
  }

  bool _handleNotification(Notification notification) {
    if (notification is SelectFilterNotification) {
      _goToCollection(notification.filter);
    } else if (notification is CastNotification) {
      _cast(notification.enabled);
    } else if (notification is FullImageLoadedNotification) {
      // microtask so that listeners do not trigger during build
      scheduleMicrotask(() {
        if (!mounted) return;
        final viewStateController = context.read<ViewStateConductor>().getController(notification.entry);
        viewStateController?.fullImageNotifier.value = notification.image;
      });
    } else if (notification is EntryDeletedNotification) {
      _onEntryRemoved(context, notification.entries);
    } else if (notification is EntryMovedNotification) {
      // only add or remove entries following user actions,
      // instead of applying all collection source changes
      final isBin = collection?.filters.contains(TrashFilter.instance) ?? false;
      final entries = notification.entries;
      switch (notification.moveType) {
        case .move:
          _onEntryRemoved(context, entries);
        case .toBin:
          if (!isBin) {
            _onEntryRemoved(context, entries);
          }
        case .fromBin:
          if (isBin) {
            _onEntryRemoved(context, entries);
          } else {
            _onEntryRestored(entries);
          }
        case .copy:
        case .export:
          break;
      }
    } else if (notification is PopupMenuOpenedNotification) {
      // if the menu is opened while overlay is hiding,
      // the popup menu button is disposed and menu items are ineffective,
      // so we make sure overlay stays visible
      _overlayVisible.value = true;
      dismissFeedback(context);
    } else if (notification is ToggleOverlayNotification) {
      _overlayVisible.value = notification.visible ?? !_overlayVisible.value;
    } else if (notification is LockViewNotification) {
      _viewLocked.value = notification.locked;
    } else if (notification is VideoActionNotification) {
      _onVideoAction(
        context: context,
        entry: notification.entry,
        controller: notification.controller,
        action: notification.action,
      );
    } else if (notification is TvShowLessInfoNotification) {
      if (_overlayVisible.value) {
        _overlayVisible.value = false;
      } else {
        _onPopInvoked();
      }
    } else if (notification is TvShowMoreInfoNotification) {
      if (!_overlayVisible.value) {
        _overlayVisible.value = true;
      }
    } else if (notification is PopVisualNotification) {
      _popVisual();
    } else if (notification is ShowInfoPageNotification) {
      _goToVerticalPage(infoPage);
    } else if (notification is ShowPreviousEntryNotification) {
      _goToHorizontalPageByDelta(delta: -1, animate: notification.animate);
    } else if (notification is ShowNextEntryNotification) {
      _goToHorizontalPageByDelta(delta: 1, animate: notification.animate);
    } else if (notification is ShowEntryNotification) {
      _goToHorizontalPageByIndex(page: notification.index, animate: notification.animate);
    } else {
      return false;
    }
    return true;
  }

  Future<void> _cast(bool enabled) async {
    if (enabled) {
      final entries = collection?.sortedEntries;
      if (entries != null) {
        await viewerController.initCast(context, entries);
        final entry = entryNotifier.value;
        if (entry != null) {
          await viewerController.castEntry(entry);
        }
      }
    } else {
      await viewerController.stopCast();
    }
  }

  Future<void> _onVideoAction({
    required BuildContext context,
    required AvesEntry entry,
    required AvesVideoController controller,
    required EntryAction action,
  }) async {
    if (action == EntryAction.videoToggleMute) {
      final override = !controller.isMuted;
      videoMutedOverride = override;
      await context.read<VideoConductor>().muteAll(override);
    } else {
      await _videoActionDelegate.onActionSelected(context, entry, controller, action);
    }
  }

  void _onVerticalPageControllerChanged() {
    if (!_isEntryTracked && _verticalPager.hasClients && _verticalPager.page?.floor() == transitionPage) {
      _trackEntry();
    }
    _verticalScrollNotifier.notify();
  }

  Future<void> _goToCollection(CollectionFilter filter) async {
    final isMainMode = context.read<ValueNotifier<AppMode>>().value == .main;
    if (!isMainMode) return;

    final baseCollection = collection;
    if (baseCollection == null) return;

    await _onLeave();
    final uri = entryNotifier.value?.uri;
    CollectionPage.goToTopLevel(
      context: context,
      source: baseCollection.source,
      filters: {...baseCollection.filters, filter},
      highlightTest: uri != null ? (entry) => entry.uri == uri : null,
    );
  }

  Future<void> _goToVerticalPage(int page) async {
    if (settings.animate) {
      final start = _verticalPager.offset;
      final end = _verticalPager.position.viewportDimension * page;
      final simulation = ScrollSpringSimulation(ViewerVerticalPageView.spring, start, end, 0);
      unawaited(_verticalPageAnimationController.animateWith(simulation));
    } else {
      _verticalPager.jumpToPage(page);
    }
  }

  void _onVerticalPageChanged(int page) {
    _currentVerticalPage.value = page;
    _updateSnackBarMargin();
    final animate = context.read<Settings>().animate;
    switch (page) {
      case transitionPage:
        dismissFeedback(context);
        _popVisual();
        if (!animate) {
          _verticalPager.jumpToPage(page);
        }
      case imagePage:
        reportService.log('Nav move to Image page');
      case infoPage:
        reportService.log('Nav move to Info page');
        // prevent hero when viewer is offscreen
        _heroInfoNotifier.value = null;
        if (!animate) {
          _verticalPager.jumpToPage(page);
        }
    }
  }

  void _goToHorizontalPageByDelta({required int delta, required bool animate}) {
    if (_horizontalPager.positions.isEmpty) return;

    final page = _horizontalPager.page?.round();
    if (page != null) {
      _goToHorizontalPageByIndex(page: page + delta, animate: animate);
    }
  }

  Future<void> _goToHorizontalPageByIndex({required int page, required bool animate}) async {
    final _collection = collection;
    if (_collection != null) {
      if (!widget.viewerController.repeat) {
        page = page.clamp(0, _collection.entryCount - 1);
      }
      if (_currentEntryIndex != page) {
        final animationDuration = animate ? context.read<DurationsData>().viewerHorizontalPageScrollAnimation : Duration.zero;
        if (animationDuration > Duration.zero) {
          // duration & curve should feel similar to changing page by fling
          await _horizontalPager.animateToPage(
            page,
            duration: animationDuration,
            curve: Curves.easeOutCubic,
          );
        } else {
          _horizontalPager.jumpToPage(page);
        }
      }
    }
  }

  void _onHorizontalPageChanged(int page) {
    _currentEntryIndex = page;
    if (viewerController.repeat) {
      _currentEntryIndex %= entries.length;
    }
    _updateEntry();
  }

  void _onCollectionChanged() {
    _updateEntry();
  }

  void _onEntryRestored(Set<AvesEntry> restoredEntries) {
    if (restoredEntries.isEmpty) return;

    final _collection = collection;
    if (_collection != null) {
      _collection.refresh();
      final index = _collection.sortedEntries.indexOf(restoredEntries.first);
      if (index != -1) {
        _onHorizontalPageChanged(index);
      }
      _onCollectionChanged();
    }
  }

  // deleted or moved to another album
  void _onEntryRemoved(BuildContext context, Set<AvesEntry> removedEntries) {
    if (removedEntries.isEmpty) return;

    if (hasCollection) {
      final collectionEntries = collection!.sortedEntries;
      removedEntries.forEach((removedEntry) {
        // remove from collection
        // TODO TLAD local collection removal w/o modifying `sortedEntries` so it can be `List.unmodifiable(...)`
        if (collectionEntries.remove(removedEntry)) return;

        // remove from burst
        final mainEntry = collectionEntries.firstWhereOrNull((entry) => entry.stackedEntries?.contains(removedEntry) == true);
        if (mainEntry != null) {
          final multiPageController = context.read<MultiPageConductor>().getController(mainEntry);
          if (multiPageController != null) {
            mainEntry.stackedEntries!.remove(removedEntry);
            multiPageController.reset();
          }
        }
      });
      if (collectionEntries.isNotEmpty) {
        _onCollectionChanged();
        return;
      }
    }

    if (Navigator.canPop(context)) {
      Navigator.maybeOf(context)?.pop();
    } else {
      _leaveViewer();
    }
  }

  Future<void> _updateEntry() async {
    if (entries.isNotEmpty && _currentEntryIndex >= entries.length) {
      // as of Flutter v1.22.2, `PageView` does not call `onPageChanged` when the last page is deleted
      // so we manually track the page change, and let the entry update follow
      _onHorizontalPageChanged(entries.length - 1);
      return;
    }

    final oldEntry = entryNotifier.value;
    final newEntry = _currentEntryIndex < entries.length ? entries[_currentEntryIndex] : null;
    if (oldEntry == newEntry) return;

    assert(newEntry == null || !newEntry.isDisposed, 'viewer shows entry after being disposed, entry=$newEntry');

    cleanEntryControllers(oldEntry);
    entryNotifier.value = newEntry;
    _isEntryTracked = false;
    await pauseVideoControllers();
    await initEntryControllers(newEntry);

    if (viewerController.isCasting && newEntry != null) {
      await viewerController.castEntry(newEntry);
    }
  }

  void _onEntryChanged() {
    _updateSnackBarMargin();
  }

  void _onPopInvoked() {
    if (_currentVerticalPage.value == infoPage) {
      // back from info to image
      _goToVerticalPage(imagePage);
    } else {
      if (!_isEntryTracked) _trackEntry();
      _popVisual();
    }
  }

  void _popVisual() {
    if (Navigator.canPop(context)) {
      Future<void> pop() async {
        await _onLeave();
        Navigator.maybeOf(context)?.pop();
      }

      // closing hero, with viewer as source
      final heroInfo = EntryHeroInfo(collection, entryNotifier.value);
      if (_heroInfoNotifier.value != heroInfo) {
        _heroInfoNotifier.value = heroInfo;
        // we post closing the viewer page so that hero animation source is ready
        WidgetsBinding.instance.addPostFrameCallback((_) => pop());
      } else {
        // viewer already has correct hero info, no need to rebuild
        pop();
      }
    } else {
      // exit app when trying to pop a viewer page
      _leaveViewer();
    }
  }

  Future<void> _leaveViewer() async {
    // widgets do not get disposed normally when popping the `SystemNavigator`
    // so we manually clean video controllers and save playback state
    await context.read<VideoConductor>().dispose();
    await SystemNavigator.pop();
  }

  // track item when returning to collection,
  // if they are not fully visible already
  void _trackEntry() {
    _isEntryTracked = true;
    final entry = entryNotifier.value;
    if (entry != null && hasCollection) {
      context.read<HighlightInfo>().trackItem(
        entry,
        predicate: (v) => v < 1,
        animate: false,
      );
      context.read<ViewerEntryNotifier>().value = entry;
    }
  }

  Future<void> _onLeave() async {
    final systemUIReadyCompleter = Completer<bool>();
    final isStatusBarVisibleNotifier = AvesApp.isAndroidStatusBarVisibleNotifier;
    void onStatusBarVisibleChanged() async {
      // cf below for explanation on transition delay
      await Future.pause(const Duration(milliseconds: 50));
      systemUIReadyCompleter.complete(isStatusBarVisibleNotifier.value);
    }

    final bool requestSystemUIChange;
    if (isStatusBarVisibleNotifier.value) {
      requestSystemUIChange = false;
      systemUIReadyCompleter.complete(true);
    } else {
      requestSystemUIChange = true;
      isStatusBarVisibleNotifier.addListener(onStatusBarVisibleChanged);
    }

    await viewerController.stopCast();

    try {
      switch (settings.maxBrightness) {
        case .never:
        case .viewerOnly:
          await AvesApp.screenBrightness?.resetApplicationScreenBrightness();
        case .always:
          await AvesApp.screenBrightness?.setApplicationScreenBrightness(1);
      }
    } on PlatformException catch (e, stack) {
      // `screen_brightness` plugin may fail
      unawaited(reportService.recordError(e, stack));
    }
    if (settings.keepScreenOn == .viewerOnly) {
      await windowService.keepScreenOn(false);
    }
    await mediaSessionService.release();
    if (requestSystemUIChange) {
      await AvesApp.showSystemUI(true);
    }
    if (!settings.useTvLayout) {
      await windowService.requestOrientation();
    }
    unawaited(mediaFetchService.clearDecoders());
    unawaited(deviceService.requestGarbageCollection());

    // as of Flutter v3.47.5, a white/black flash appears on page transition
    // from a viewer with a transparent background and no system UI
    // to a regular page with system UI (tested on Android 15)
    // so we wait until the system UI is ready
    await systemUIReadyCompleter.future;
    isStatusBarVisibleNotifier.removeListener(onStatusBarVisibleChanged);
  }

  // overlay

  Future<void> _initOverlay() async {
    final appMode = context.read<ValueNotifier<AppMode>>().value;
    if (appMode == .screenSaver) {
      _overlayVisible.value = false;
      await _onOverlayVisibleChanged(animate: false);
    } else {
      // wait for MaterialPageRoute.transitionDuration
      // to show overlay after hero animation is complete
      await Future.pause(ModalRoute.of(context)!.transitionDuration * timeDilation);
      await _onOverlayVisibleChanged();
    }
    _overlayInitialized = true;
  }

  Future<void> _onOverlayVisibleChanged({bool animate = true}) async {
    if (!mounted) return;
    if (_overlayVisible.value) {
      if (_viewLocked.value) {
        await _startOverlayHidingTimer();
      } else {
        await AvesApp.showSystemUI(true);
      }
      if (animate) {
        await _overlayAnimationController.forward();
      } else {
        _overlayAnimationController.value = _overlayAnimationController.upperBound;
      }
      viewerController.autopilot = false;
    } else {
      final mediaQuery = context.read<MediaQueryData>();
      setState(() {
        _frozenViewInsets = mediaQuery.viewInsets;
        _frozenViewPadding = mediaQuery.viewPadding;
      });
      await AvesApp.showSystemUI(false);
      if (animate) {
        await _overlayAnimationController.reverse();
      } else {
        _overlayAnimationController.reset();
      }
      setState(() {
        _frozenViewInsets = null;
        _frozenViewPadding = null;
      });
    }
  }

  Future<void> _onViewLockedChanged() async {
    if (_viewLocked.value) {
      await AvesApp.showSystemUI(false);
      await _startOverlayHidingTimer();
    } else {
      await AvesApp.showSystemUI(true);
      _stopOverlayHidingTimer();
      _overlayVisible.value = true;
    }
  }

  Future<void> _startOverlayHidingTimer() async {
    _stopOverlayHidingTimer();
    final duration = await settings.timeToTakeAction.getSnackBarDuration(true);
    _overlayHidingTimer = Timer(duration, () => _overlayVisible.value = false);
  }

  void _stopOverlayHidingTimer() => _overlayHidingTimer?.cancel();

  Future<void> _onVaultsChanged() async {
    final collection = widget.collection;
    if (collection == null) return;

    if (collection.filters.whereType<StoredAlbumFilter>().map((v) => v.album).any(vaults.isLocked)) {
      // do not wait, as the priority here is privacy rather than smooth transition
      unawaited(_onLeave());
      Navigator.maybeOf(context)?.pushAndRemoveUntil(
        DirectMaterialPageRoute(
          settings: const RouteSettings(name: HomePage.routeName),
          builder: (context) => const HomePage(),
        ),
        (route) => false,
      );
    }
  }
}
