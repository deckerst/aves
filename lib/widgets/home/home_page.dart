import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:aves/app_mode.dart';
import 'package:aves/geo/uri.dart';
import 'package:aves/locale/intl.dart';
import 'package:aves/model/app/intent.dart';
import 'package:aves/model/app/permissions.dart';
import 'package:aves/model/app_inventory.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/catalog.dart';
import 'package:aves/model/filters/covered/location.dart';
import 'package:aves/model/filters/covered/stored_album.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_lens.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/ref/mime_types.dart';
import 'package:aves/services/analysis_service.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/services/global_search.dart';
import 'package:aves/services/intent_service.dart';
import 'package:aves/services/widget_service.dart';
import 'package:aves/utils/android_file_utils.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/action_mixins/feedback.dart';
import 'package:aves/widgets/common/basic/scaffold.dart';
import 'package:aves/widgets/common/behaviour/routes.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/common/search/page.dart';
import 'package:aves/widgets/editor/entry_editor_page.dart';
import 'package:aves/widgets/explorer/page.dart';
import 'package:aves/widgets/filter_grids/albums_page.dart';
import 'package:aves/widgets/filter_grids/tags_page.dart';
import 'package:aves/widgets/home/home_error.dart';
import 'package:aves/widgets/map/map_page.dart';
import 'package:aves/widgets/search/collection_search_page_route.dart';
import 'package:aves/widgets/settings/home_widget_settings_page.dart';
import 'package:aves/widgets/settings/screen_saver_settings_page.dart';
import 'package:aves/widgets/settings/settings_page.dart';
import 'package:aves/widgets/viewer/entry_viewer_page.dart';
import 'package:aves/widgets/viewer/screen_saver_page.dart';
import 'package:aves/widgets/wallpaper_page.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

class const HomePage({
  super.key,
  final Map<String, Object?>? intentData,
}) extends StatefulWidget {
  static const routeName = '/';

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with FeedbackMixin {
  AvesEntry? _viewerEntry;
  int? _widgetId;
  String? _initialRouteName, _initialSearchQuery;
  Set<CollectionFilter>? _initialFilters;
  String? _initialExplorerPath;
  (LatLng, double?)? _initialLocationZoom;
  List<String>? _secureUris;
  (Object, StackTrace)? _setupError;

  static const allowedShortcutRoutes = [
    AlbumListPage.routeName,
    CollectionPage.routeName,
    ExplorerPage.routeName,
    MapPage.routeName,
    SearchPage.routeName,
    SettingsPage.routeName,
  ];

  @override
  void initState() {
    super.initState();
    imageCache.maximumSize = 1000;
    imageCache.maximumSizeBytes = 100 * (1 << 20); // MiB
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setup(context);
  }

  @override
  Widget build(BuildContext context) => AvesScaffold(
    body: _setupError != null
        ? HomeError(
            error: _setupError!.$1,
            stack: _setupError!.$2,
          )
        : null,
  );

  Future<void> _setup(BuildContext context) async {
    try {
      final stopwatch = Stopwatch()..start();
      if (await windowService.isActivity()) {
        // do not check whether permission was granted, because some app stores
        // hide in some countries apps that force quit on permission denial
        await Permissions.mediaAccess.request();
      }

      AppMode appMode = .main;
      var error = false;
      final Map<String, Object?> intentData = widget.intentData ?? await IntentService.getIntentData();
      final debug = intentData[IntentDataKeys.debug] as bool? ?? false;
      final intentAction = intentData[IntentDataKeys.action] as String?;
      _initialFilters = null;
      _initialExplorerPath = null;
      _secureUris = null;

      if (debug) {
        await localMediaDb.init();
        final logs = await localMediaDb.loadAllDebugLog();

        final date = DateFormat('yyyyMMdd_HHmmss', IntlUtils.rootLocaleName).format(DateTime.now());
        final success = await storageService.createFile(
          basename: 'aves_debug_logs-$date',
          mimeType: MimeTypes.plainText,
          bytes: Uint8List.fromList(utf8.encode(logs.join('\n'))),
        );
        if (success != null) {
          final l10n = context.l10n;
          if (success) {
            showFeedback(context, FeedbackType.info, l10n.genericSuccessFeedback);
          } else {
            showFeedback(context, FeedbackType.warn, l10n.genericFailureFeedback);
          }
        }
        unawaited(
          Navigator.maybeOf(context)?.pushAndRemoveUntil(
            await _getRedirectRoute(context, appMode),
            (route) => false,
          ),
        );
        return;
      }

      await availability.onNewIntent();
      await androidFileUtils.init();
      if (!{
            IntentActions.edit,
            IntentActions.screenSaver,
            IntentActions.setWallpaper,
          }.contains(intentAction) &&
          settings.isInstalledAppAccessAllowed) {
        unawaited(appInventory.initAppNames());
      }

      if (intentData.values.nonNulls.isNotEmpty) {
        await reportService.log('Intent data=$intentData');
        var intentUri = intentData[IntentDataKeys.uri] as String?;
        final intentMimeType = intentData[IntentDataKeys.mimeType] as String?;

        switch (intentAction) {
          case IntentActions.appSettings:
            _initialRouteName = SettingsPage.routeName;
          case IntentActions.view:
            appMode = .view;
            _secureUris = (intentData[IntentDataKeys.secureUris] as List?)?.cast<String>();
          case IntentActions.viewGeo:
            error = true;
            if (intentUri != null) {
              final locationZoom = parseGeoUri(intentUri);
              if (locationZoom != null) {
                _initialRouteName = MapPage.routeName;
                _initialLocationZoom = locationZoom;
                error = false;
              }
            }
            break;
          case IntentActions.edit:
            appMode = .edit;
          case IntentActions.setWallpaper:
            appMode = .setWallpaper;
          case IntentActions.pickItems:
            // TODO TLAD apply pick mimetype(s)
            // some apps define multiple types, separated by a space (maybe other signs too, like `,` `;`?)
            final multiple = (intentData[IntentDataKeys.allowMultiple] as bool?) ?? false;
            debugPrint('pick mimeType=$intentMimeType multiple=$multiple');
            appMode = multiple ? .pickMultipleMediaExternal : .pickSingleMediaExternal;
          case IntentActions.pickCollectionFilters:
            appMode = .pickCollectionFiltersExternal;
          case IntentActions.screenSaver:
            appMode = .screenSaver;
            _initialRouteName = ScreenSaverPage.routeName;
          case IntentActions.screenSaverSettings:
            _initialRouteName = ScreenSaverSettingsPage.routeName;
          case IntentActions.search:
            _initialRouteName = SearchPage.routeName;
            _initialSearchQuery = intentData[IntentDataKeys.query] as String?;
          case IntentActions.widgetSettings:
            _initialRouteName = HomeWidgetSettingsPage.routeName;
            _widgetId = (intentData[IntentDataKeys.widgetId] as int?) ?? 0;
          case IntentActions.widgetOpen:
            final widgetId = intentData[IntentDataKeys.widgetId] as int?;
            if (widgetId == null) {
              error = true;
            } else {
              // widget settings may be modified in a different process after channel setup
              await settings.reload();
              final page = settings.getWidgetOpenPage(widgetId);
              switch (page) {
                case .collection:
                  _initialFilters = settings.getWidgetCollectionFilters(widgetId);
                case .viewer:
                  appMode = .view;
                  intentUri = settings.getWidgetUri(widgetId);
                case .home:
                case .updateWidget:
                  break;
              }
              unawaited(WidgetService.update(widgetId));
            }
          default:
            // do not use 'route' as extra key, as the Flutter framework acts on it
            final extraRoute = intentData[IntentDataKeys.page] as String?;
            if (allowedShortcutRoutes.contains(extraRoute)) {
              _initialRouteName = extraRoute;
            }
        }
        if (_initialFilters == null) {
          final serializedFilters = (intentData[IntentDataKeys.filters] as List?)?.cast<String>();
          _initialFilters = serializedFilters?.map(CollectionFilter.fromJson).nonNulls.toSet();
        }
        _initialExplorerPath = intentData[IntentDataKeys.explorerPath] as String?;

        switch (appMode) {
          case .view:
          case .edit:
          case .setWallpaper:
            await _initViewerEssentials();
            if (intentUri != null) {
              _viewerEntry = await _initViewerEntry(
                uri: intentUri,
                mimeType: intentMimeType,
              );
            }
            error = _viewerEntry == null;
          default:
            break;
        }
      }

      if (error) {
        debugPrint('Failed to init app mode=$appMode for intent data=$intentData. Fallback to main mode.');
        appMode = .main;
      }

      context.read<ValueNotifier<AppMode>>().value = appMode;
      unawaited(reportService.setCustomKey('app_mode', appMode.toString()));

      switch (appMode) {
        case .main:
        case .pickCollectionFiltersExternal:
        case .pickSingleMediaExternal:
        case .pickMultipleMediaExternal:
          unawaited(GlobalSearch.registerCallback());
          unawaited(AnalysisService.registerCallback());
          final source = context.read<CollectionSource>();
          if (source.loadedScope != CollectionSource.fullScope) {
            await reportService.log('Initialize source to start app with mode=$appMode, loaded scope=${source.loadedScope}');
            final loadTopEntriesFirst = settings.homeNavItem.routeName == CollectionPage.routeName && settings.homeCustomCollection.isEmpty;
            source.canAnalyze = true;
            await source.init(scope: CollectionSource.fullScope, loadTopEntriesFirst: loadTopEntriesFirst);
          }
        case .screenSaver:
          await reportService.log('Initialize source to start screen saver');
          final source = context.read<CollectionSource>();
          source.canAnalyze = false;
          await source.init(scope: settings.screenSaverCollectionFilters);
        case .view:
          if (_isViewerSourceable(_viewerEntry) && _secureUris == null) {
            final directory = _viewerEntry?.directory;
            if (directory != null) {
              unawaited(AnalysisService.registerCallback());
              await reportService.log('Initialize source to view item in directory $directory');
              final source = context.read<CollectionSource>();
              // analysis is necessary to display neighbour items when the initial item is a new one
              source.canAnalyze = true;
              await source.init(scope: {StoredAlbumFilter(directory, null)});
            }
          }
        default:
          break;
      }

      debugPrint('Home setup complete in ${stopwatch.elapsed.inMilliseconds}ms');

      // `pushReplacement` is not enough in some edge cases
      // e.g. when opening the viewer in `view` mode should replace a viewer in `main` mode
      unawaited(
        Navigator.maybeOf(context)?.pushAndRemoveUntil(
          await _getRedirectRoute(context, appMode),
          (route) => false,
        ),
      );
    } catch (error, stack) {
      debugPrint('failed to setup app with error=$error\n$stack');
      setState(() => _setupError = (error, stack));
    }
  }

  Future<void> _initViewerEssentials() async {
    // for video playback storage, debug log
    await localMediaDb.init();
  }

  bool _isViewerSourceable(AvesEntry? viewerEntry) {
    return viewerEntry != null && viewerEntry.directory != null && !settings.hiddenFilters.any((filter) => filter.test(viewerEntry));
  }

  Future<AvesEntry?> _initViewerEntry({required String uri, required String? mimeType}) async {
    if (uri.startsWith('/')) {
      // convert this file path to a proper URI
      uri = Uri.file(uri).toString();
    }
    final entry = await mediaFetchService.getEntry(uri, mimeType);
    if (entry != null) {
      // cataloguing is essential for coordinates and video rotation
      await entry.catalog(background: false, force: false, persistSourceFields: false);
    }
    return entry;
  }

  Future<Route> _getRedirectRoute(BuildContext context, AppMode appMode) async {
    String routeName;
    Set<CollectionFilter?>? filters;
    switch (appMode) {
      case .setWallpaper:
        return DirectMaterialPageRoute(
          settings: const RouteSettings(name: WallpaperPage.routeName),
          builder: (_) {
            return WallpaperPage(
              entry: _viewerEntry,
            );
          },
        );
      case .view:
        AvesEntry viewerEntry = _viewerEntry!;
        CollectionLens? collection;

        final source = context.read<CollectionSource>();
        final album = viewerEntry.directory;
        if (album != null) {
          // wait for collection to pass the `loading` state
          final loadingCompleter = Completer();
          final stateNotifier = source.stateNotifier;
          void _onSourceStateChanged() {
            if (stateNotifier.value != SourceState.loading) {
              stateNotifier.removeListener(_onSourceStateChanged);
              loadingCompleter.complete();
            }
          }

          stateNotifier.addListener(_onSourceStateChanged);
          _onSourceStateChanged();
          await loadingCompleter.future;

          collection = CollectionLens(
            source: source,
            filters: {StoredAlbumFilter(album, source.getStoredAlbumDisplayName(context, album))},
            listenToSource: true,
            // if we group bursts/RAWs, opening a sub-entry should:
            // - identify and select the containing main entry,
            // - select the sub-entry in the Viewer page.
            allowStacks: false,
          );
          // useful when opening transient images from camera apps
          await source.checkForChanges();

          final viewerEntryUri = viewerEntry.uri;
          final viewerEntryPath = viewerEntry.path;
          final collectionEntry = collection.sortedEntries.firstWhereOrNull((entry) {
            return entry.uri == viewerEntryUri || entry.path == viewerEntryPath;
          });
          if (collectionEntry != null) {
            viewerEntry = collectionEntry;
          } else {
            debugPrint('collection does not contain viewerEntry=$viewerEntry');
            collection = null;
          }
        }

        return DirectMaterialPageRoute(
          settings: const RouteSettings(name: EntryViewerPage.routeName),
          builder: (_) {
            return EntryViewerPage(
              collection: collection,
              initialEntry: viewerEntry,
            );
          },
        );
      case .edit:
        return DirectMaterialPageRoute(
          settings: const RouteSettings(name: EntryViewerPage.routeName),
          builder: (_) {
            return ImageEditorPage(
              entry: _viewerEntry!,
            );
          },
        );
      case .initialization:
      case .main:
      case .pickCollectionFiltersExternal:
      case .pickSingleMediaExternal:
      case .pickMultipleMediaExternal:
      case .pickFilteredMediaInternal:
      case .pickUnfilteredMediaInternal:
      case .pickFilterInternal:
      case .previewMap:
      case .screenSaver:
      case .slideshow:
        routeName = _initialRouteName ?? settings.homeNavItem.routeName;
        filters = _initialFilters ?? (settings.homeNavItem.routeName == CollectionPage.routeName ? settings.homeCustomCollection : {});
    }
    Route buildRoute(WidgetBuilder builder) => DirectMaterialPageRoute(
      settings: RouteSettings(name: routeName),
      builder: builder,
    );

    final source = context.read<CollectionSource>();
    switch (routeName) {
      case AlbumListPage.routeName:
        return buildRoute((context) => const AlbumListPage(initialGroup: null));
      case TagListPage.routeName:
        return buildRoute((context) => const TagListPage(initialGroup: null));
      case MapPage.routeName:
        return buildRoute((context) {
          final mapCollection = CollectionLens(
            source: source,
            filters: {
              LocationFilter.located,
              ...?filters,
            },
          );
          return MapPage(
            collection: mapCollection,
            initialLocation: _initialLocationZoom?.$1,
            initialZoom: _initialLocationZoom?.$2,
          );
        });
      case ExplorerPage.routeName:
        final path = _initialExplorerPath ?? settings.homeCustomExplorerPath;
        return buildRoute((context) => ExplorerPage(path: path));
      case HomeWidgetSettingsPage.routeName:
        return buildRoute((context) => HomeWidgetSettingsPage(widgetId: _widgetId!));
      case ScreenSaverPage.routeName:
        return buildRoute((context) => ScreenSaverPage(source: source));
      case ScreenSaverSettingsPage.routeName:
        return buildRoute((context) => const ScreenSaverSettingsPage());
      case SearchPage.routeName:
        return CollectionSearchPageRoute(
          context: context,
          canPop: false,
          initialQuery: _initialSearchQuery,
        );
      case SettingsPage.routeName:
        return buildRoute((context) => const SettingsPage());
      case CollectionPage.routeName:
      default:
        final routeFilters = filters.nonNulls.toSet();
        return DirectMaterialPageRoute(
          settings: CollectionRouteSettings(filters: routeFilters),
          builder: (context) => CollectionPage(source: source, filters: routeFilters),
        );
    }
  }
}
