import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:aves/locale/aves_locale.dart';
import 'package:aves/locale/calendar/calendar_utils.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/multipage.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/entry/sort.dart';
import 'package:aves/model/favourites.dart';
import 'package:aves/model/filters/covered/location.dart';
import 'package:aves/model/filters/covered/stored_album.dart';
import 'package:aves/model/filters/favourite.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/filters/query.dart';
import 'package:aves/model/filters/rating.dart';
import 'package:aves/model/filters/trash.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/source/events.dart';
import 'package:aves/model/source/location/location.dart';
import 'package:aves/model/source/section_keys.dart';
import 'package:aves/model/source/tag.dart';
import 'package:aves/ref/mime_types.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves_model/aves_model.dart';
import 'package:aves_utils/aves_utils.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

class CollectionLens with ChangeNotifier {
  final CollectionSource source;
  final Set<CollectionFilter> filters;
  late Set<String> burstPatterns;
  late TileLayout tileLayout;
  late SortFactor sortFactor;
  late bool sortReverse;
  late int sortRandomSeed;
  late EntrySectionFactor sectionFactor;
  late ACalendar calendar;
  final AChangeNotifier filterChangeNotifier = .new();
  final AChangeNotifier layoutChangeNotifier = .new();
  final Set<StreamSubscription> _subscriptions = {};
  int? id;
  bool listenToSource, allowStacks, fixedSort;
  List<AvesEntry>? fixedSelection;

  // temporary entries created for stacks of original entries
  final Set<AvesEntry> _syntheticEntries = {};

  // entries and synthetic stacks sorted without sections
  List<AvesEntry> _filteredSortedEntries = [];

  // entries as displayed to the user (i.e. as ordered by sections, not an absolute order on all entries)
  List<AvesEntry>? _sectionedEntries;

  Map<SectionKey, List<AvesEntry>> sections = Map.unmodifiable({});

  Set<CollectionFilter> get visibleFilters => filters.where((v) => !(v is QueryFilter && v.live) && v is! TrashFilter).toSet();

  new({
    required this.source,
    Set<CollectionFilter?>? filters,
    this.id,
    this.listenToSource = true,
    this.allowStacks = true,
    this.fixedSort = false,
    this.fixedSelection,
  }) : filters = (filters ?? {}).nonNulls.toSet() {
    if (kFlutterMemoryAllocationsEnabled) ChangeNotifier.maybeDispatchObjectCreation(this);
    _updateLayoutFactors();
    id ??= hashCode;

    final sourceEvents = source.eventBus;
    if (listenToSource) {
      _subscriptions.add(sourceEvents.on<EntryAddedEvent>().listen((e) => refresh()));
      _subscriptions.add(sourceEvents.on<EntryRemovedEvent>().listen((e) => _onEntryRemoved(e.entries)));
      _subscriptions.add(sourceEvents.on<EntryMovedEvent>().listen((e) => _onEntryMoved(e.type, e.entries)));
      _subscriptions.add(sourceEvents.on<EntryRefreshedEvent>().listen((e) => refresh()));
      _subscriptions.add(sourceEvents.on<FilterVisibilityChangedEvent>().listen((e) => refresh()));
      _subscriptions.add(sourceEvents.on<CatalogMetadataChangedEvent>().listen((e) => refresh()));
      _subscriptions.add(sourceEvents.on<AddressMetadataChangedEvent>().listen((e) => _onAddressMetadataChanged()));
      favourites.addListener(_onFavouritesChanged);
    }
    // always process disposed entries
    _subscriptions.add(sourceEvents.on<EntryDisposedEvent>().listen((e) => _onEntryDisposed(e.entries)));

    _subscriptions.add(settings.updateStream.where(_isLayoutFactorEvent).listen((_) => _onLayoutFactorChanged()));
    refresh();
  }

  @override
  void dispose() {
    _subscriptions
      ..forEach((sub) => sub.cancel())
      ..clear();
    favourites.removeListener(_onFavouritesChanged);
    filterChangeNotifier.dispose();
    layoutChangeNotifier.dispose();
    _disposeSyntheticEntries();
    super.dispose();
  }

  CollectionLens copyWith({
    CollectionSource? source,
    Set<CollectionFilter>? filters,
    bool? listenToSource,
    List<AvesEntry>? fixedSelection,
  }) => CollectionLens(
    source: source ?? this.source,
    filters: filters ?? this.filters,
    id: id,
    listenToSource: listenToSource ?? this.listenToSource,
    fixedSelection: fixedSelection ?? this.fixedSelection,
  );

  void _disposeSyntheticEntries() {
    _syntheticEntries.forEach((v) => v.dispose());
    _syntheticEntries.clear();
  }

  bool get isEmpty => _filteredSortedEntries.isEmpty;

  int get entryCount => _filteredSortedEntries.length;

  int get selectableEntryCount => _filteredSortedEntries.map((entry) => entry.stackedEntries?.length ?? 1).sum;

  List<AvesEntry> get sortedEntries {
    _sectionedEntries ??= List.of(sections.entries.expand((kv) => kv.value));
    return _sectionedEntries!;
  }

  bool get showHeaders {
    bool showAlbumHeaders() => !filters.any((v) => v is StoredAlbumFilter && !v.reversed);

    switch (sortFactor) {
      case .date:
        switch (sectionFactor) {
          case .none:
            return false;
          case .album:
            return showAlbumHeaders();
          case .month:
            return true;
          case .day:
            return true;
          case .name:
          case .rating:
            throw UnimplementedError();
        }
      case .albumItemName:
      case .path:
        return showAlbumHeaders();
      case .rating:
        return !filters.any((f) => f is RatingFilter);
      case .size:
      case .duration:
      case .random:
        return false;
      case .chipName:
      case .count:
        throw UnimplementedError();
    }
  }

  void addFilters(Set<CollectionFilter> newFilters) {
    if (filters.containsAll(newFilters)) return;
    for (final filter in newFilters) {
      filters.removeWhere((other) => !filter.isCompatible(other));
    }
    filters.addAll(newFilters);
    _onFilterChanged();
  }

  void removeFilter(CollectionFilter filter) {
    if (!filters.contains(filter)) return;
    filters.remove(filter);
    _onFilterChanged();
  }

  void setLiveQuery(String query) {
    filters.removeWhere((v) => v is QueryFilter && v.live);
    if (query.isNotEmpty) {
      filters.add(QueryFilter(query, calendar, live: true));
    }
    _onFilterChanged();
  }

  void _onFilterChanged() {
    refresh();
    filterChangeNotifier.notify();
  }

  void _applyFilters() {
    final entries = fixedSelection ?? (filters.contains(TrashFilter.instance) ? source.trashedEntries : source.visibleEntries);
    _disposeSyntheticEntries();
    _filteredSortedEntries = List.of(filters.isEmpty ? entries : entries.where((entry) => filters.every((filter) => filter.test(entry))));

    if (allowStacks) {
      if (tileLayout == .calendar) {
        _stackByDate();
      } else {
        _stackBursts();
        _stackDevelopedRaws();
      }
    }
  }

  void _stackByDate() {
    final calOps = calendar.ops;
    final byDate = groupBy<AvesEntry, DateTime?>(_filteredSortedEntries, (entry) {
      final date = entry.bestDate;
      return date != null ? calOps.dateOnly(date) : null;
    }).whereNotNullKey();

    // it is more efficient to rebuild the whole list of items,
    // rather than removing and replacing items from it,
    // because we process the whole collection
    _filteredSortedEntries.clear();

    byDate.forEach((date, stackedEntries) {
      // follow collection sort order to use the oldest or newest item as the main one
      stackedEntries.sort(AvesEntrySort.compareByDate);
      if (sortReverse) {
        stackedEntries = stackedEntries.reversed.toList();
      }

      final mainEntry = stackedEntries.first;
      if (stackedEntries.length > 1) {
        final stackEntry = mainEntry.copyWith(stackedEntries: stackedEntries);
        _syntheticEntries.add(stackEntry);
        _filteredSortedEntries.add(stackEntry);
      } else {
        _filteredSortedEntries.add(mainEntry);
      }
    });
  }

  void _stackBursts() {
    final byBurstKey = groupBy<AvesEntry, String?>(_filteredSortedEntries, (entry) => entry.getBurstKey(burstPatterns)).whereNotNullKey();
    byBurstKey.forEach((burstKey, stackedEntries) {
      if (stackedEntries.length > 1) {
        stackedEntries.sort(AvesEntrySort.compareByName);
        final mainEntry = stackedEntries.first;
        final subEntries = stackedEntries.skip(1).toList();

        final stackEntry = mainEntry.copyWith(stackedEntries: stackedEntries);
        _syntheticEntries.add(stackEntry);

        subEntries.forEach(_filteredSortedEntries.remove);
        _filteredSortedEntries.replace(mainEntry, stackEntry);
      }
    });
  }

  void _stackDevelopedRaws() {
    final allRawEntries = _filteredSortedEntries.where((entry) => entry.isRaw).toSet();
    if (allRawEntries.isNotEmpty) {
      final allDevelopedEntries = _filteredSortedEntries.where((entry) => MimeTypes.developedRawImages.contains(entry.mimeType)).toSet();
      final rawEntriesByDir = groupBy<AvesEntry, String?>(allRawEntries, (entry) => entry.directory).whereNotNullKey();
      rawEntriesByDir.forEach((dir, dirRawEntries) {
        final dirDevelopedEntries = allDevelopedEntries.where((entry) => entry.directory == dir).toSet();
        for (final rawEntry in dirRawEntries) {
          final rawFileName = rawEntry.fileNameWithoutExtension;
          final developedEntry = dirDevelopedEntries.firstWhereOrNull((entry) => entry.fileNameWithoutExtension == rawFileName);
          if (developedEntry != null) {
            final mainEntry = developedEntry;
            final subEntry = rawEntry;

            final stackedEntries = [mainEntry, subEntry];
            final stackEntry = mainEntry.copyWith(stackedEntries: stackedEntries);
            _syntheticEntries.add(stackEntry);

            _filteredSortedEntries.remove(subEntry);
            _filteredSortedEntries.replace(mainEntry, stackEntry);
          }
        }
      });
    }
  }

  void _applySort() {
    if (fixedSort) return;

    switch (sortFactor) {
      case .date:
        _filteredSortedEntries.sort(AvesEntrySort.compareByDate);
      case .albumItemName:
        _filteredSortedEntries.sort(AvesEntrySort.compareByName);
      case .rating:
        _filteredSortedEntries.sort(AvesEntrySort.compareByRating);
      case .size:
        _filteredSortedEntries.sort(AvesEntrySort.compareBySize);
      case .duration:
        _filteredSortedEntries.sort(AvesEntrySort.compareByDuration);
      case .path:
        _filteredSortedEntries.sort(AvesEntrySort.compareByPath);
      case .random:
        // sort before shuffle, so that the random order is repeatable for a specific set of items
        _filteredSortedEntries.sort(AvesEntrySort.compareByDate);
        _filteredSortedEntries.shuffle(Random(sortRandomSeed));
      case .chipName:
      case .count:
        throw UnimplementedError();
    }
    if (sortReverse) {
      _filteredSortedEntries = _filteredSortedEntries.reversed.toList();
    }
  }

  void _applySection() {
    if (fixedSort) {
      sections = Map.fromEntries([
        MapEntry(const SectionKey(), _filteredSortedEntries),
      ]);
    } else {
      switch (sortFactor) {
        case .date:
          switch (sectionFactor) {
            case .album:
              sections = groupBy<AvesEntry, EntryAlbumSectionKey>(_filteredSortedEntries, (entry) => EntryAlbumSectionKey(entry.directory));
            case .month:
              final calOps = calendar.ops;
              sections = groupBy<AvesEntry, EntryDateSectionKey>(_filteredSortedEntries, (entry) {
                final d = entry.bestDate;
                if (d == null) return EntryDateSectionKey.unknown;
                final (year, month) = calOps.getYearMonth(d);
                return EntryDateSectionKey(year: year, month: month);
              });
            case .day:
              final calOps = calendar.ops;
              sections = groupBy<AvesEntry, EntryDateSectionKey>(_filteredSortedEntries, (entry) {
                final d = entry.bestDate;
                if (d == null) return EntryDateSectionKey.unknown;
                final (year, month, day) = calOps.getYearMonthDay(d);
                return EntryDateSectionKey(year: year, month: month, day: day);
              });
            case .none:
              sections = Map.fromEntries([
                MapEntry(const SectionKey(), _filteredSortedEntries),
              ]);
            case .name:
            case .rating:
              throw UnimplementedError();
          }
        case .albumItemName:
          final byAlbum = groupBy<AvesEntry, EntryAlbumSectionKey>(_filteredSortedEntries, (entry) => EntryAlbumSectionKey(entry.directory));
          final int Function(EntryAlbumSectionKey, EntryAlbumSectionKey) compare = sortReverse ? (a, b) => source.compareAlbumsByName(b.directory, a.directory) : (a, b) => source.compareAlbumsByName(a.directory, b.directory);
          sections = SplayTreeMap<EntryAlbumSectionKey, List<AvesEntry>>.of(byAlbum, compare);
        case .rating:
          sections = groupBy<AvesEntry, EntryRatingSectionKey>(_filteredSortedEntries, (entry) => EntryRatingSectionKey(entry.rating));
        case .size:
        case .duration:
        case .random:
          sections = Map.fromEntries([
            MapEntry(const SectionKey(), _filteredSortedEntries),
          ]);
        case .path:
          final byAlbum = groupBy<AvesEntry, EntryAlbumSectionKey>(_filteredSortedEntries, (entry) => EntryAlbumSectionKey(entry.directory));
          final int Function(EntryAlbumSectionKey, EntryAlbumSectionKey) compare = sortReverse ? (a, b) => source.compareAlbumsByPath(b.directory, a.directory) : (a, b) => source.compareAlbumsByPath(a.directory, b.directory);
          sections = SplayTreeMap<EntryAlbumSectionKey, List<AvesEntry>>.of(byAlbum, compare);
        case .chipName:
        case .count:
          throw UnimplementedError();
      }
    }
    sections = Map.unmodifiable(sections);
    _sectionedEntries = null;
    notifyListeners();
  }

  // metadata change should also trigger a full refresh
  // as dates impact sorting and sectioning
  void refresh() {
    _applyFilters();
    _applySort();
    _applySection();
  }

  void _onFavouritesChanged() {
    if (filters.any((filter) => filter is FavouriteFilter)) {
      refresh();
    }
  }

  void _onAddressMetadataChanged() {
    if (filters.any((filter) => filter is LocationFilter)) {
      refresh();
    }
  }

  bool _isLayoutFactorEvent(SettingsChangedEvent event) {
    return [
      SettingKeys.collectionBurstPatternsKey,
      SettingKeys.tileLayoutPrefixKey + CollectionPage.routeName,
      SettingKeys.collectionSortFactorKey,
      SettingKeys.collectionSortReverseKey,
      SettingKeys.collectionSortRandomSeedKey,
      SettingKeys.collectionSectionFactorKey,
      SettingKeys.calendarKey,
    ].contains(event.key);
  }

  void _updateLayoutFactors() {
    burstPatterns = settings.collectionBurstPatterns;
    final _filters = visibleFilters;
    tileLayout = settings.getEffectiveCollectionTileLayout(_filters);
    sortFactor = settings.getEffectiveCollectionSortFactor(_filters);
    sortReverse = settings.getEffectiveCollectionSortReverse(_filters);
    sortRandomSeed = settings.collectionSortRandomSeed;
    sectionFactor = settings.getEffectiveCollectionSectionFactor(_filters);
    calendar = settings.calendar;
  }

  void _onLayoutFactorChanged() {
    final oldBurstPatterns = burstPatterns;
    final oldTileLayout = tileLayout;
    final oldSortFactor = sortFactor;
    final oldSortReverse = sortReverse;
    final oldSortRandomSeed = sortRandomSeed;
    final oldSectionFactor = sectionFactor;
    final oldCalendar = calendar;

    _updateLayoutFactors();

    final sortFactorChanged = oldSortFactor != sortFactor;
    final sortOrderChanged = switch (sortFactor) {
      .random => oldSortRandomSeed != sortRandomSeed,
      _ => oldSortReverse != sortReverse,
    };
    final sectionFactorChanged = oldSectionFactor != sectionFactor;

    final isCalendarLayout = tileLayout == .calendar;
    final isCalendarLayoutChanged = (oldTileLayout == .calendar) != (isCalendarLayout);
    final dateStackChanged = isCalendarLayoutChanged || (isCalendarLayout && sortOrderChanged);
    final burstStackChanged = !const DeepCollectionEquality.unordered().equals(oldBurstPatterns, burstPatterns);

    final needFilter = burstStackChanged || dateStackChanged;
    final needSort = needFilter || sortFactorChanged || sortOrderChanged;
    final needSection = needSort || sectionFactorChanged || oldCalendar != calendar;

    if (needFilter) {
      _applyFilters();
    }
    if (needSort) {
      _applySort();
    }
    if (needSection) {
      _applySection();
    }

    if (needFilter) {
      filterChangeNotifier.notify();
    }
    if (needSort || needSection) {
      layoutChangeNotifier.notify();
    }
  }

  void _onEntryRemoved(Set<AvesEntry> entries) {
    if (_syntheticEntries.isNotEmpty) {
      // find impacted stacks
      final obsoleteStacks = <AvesEntry>{};

      void _replaceStack(AvesEntry stackEntry, AvesEntry entry) {
        obsoleteStacks.add(stackEntry);
        fixedSelection?.replace(stackEntry, entry);
        _filteredSortedEntries.replace(stackEntry, entry);
        _sectionedEntries?.replace(stackEntry, entry);
        sections.forEach((key, sectionEntries) => sectionEntries.replace(stackEntry, entry));
      }

      final stacks = _filteredSortedEntries.where((entry) => entry.isStack).toSet();
      stacks.forEach((stackEntry) {
        final subEntries = stackEntry.stackedEntries!;
        if (subEntries.any(entries.contains)) {
          final mainEntry = subEntries.first;

          // remove the deleted sub-entries
          subEntries.removeWhere(entries.contains);

          switch (subEntries.length) {
            case 0:
              // remove the stack itself
              obsoleteStacks.add(stackEntry);
              break;
            case 1:
              // replace the stack by the last remaining sub-entry
              _replaceStack(stackEntry, subEntries.first);
              break;
            default:
              // keep the stack with the remaining sub-entries
              if (!subEntries.contains(mainEntry)) {
                // recreate the stack with the correct main entry
                _replaceStack(stackEntry, subEntries.first.copyWith(stackedEntries: subEntries));
              }
              break;
          }
        }
      });

      obsoleteStacks.forEach((stackEntry) {
        _syntheticEntries.remove(stackEntry);
        stackEntry.dispose();
      });
      entries.addAll(obsoleteStacks);
    }

    // we should remove obsolete entries and sections
    // but do not apply sort/section
    // as section order change would surprise the user while browsing
    fixedSelection?.removeWhere(entries.contains);
    _filteredSortedEntries.removeWhere(entries.contains);
    _sectionedEntries?.removeWhere(entries.contains);
    sections.forEach((key, sectionEntries) => sectionEntries.removeWhere(entries.contains));
    sections = Map.unmodifiable(Map.fromEntries(sections.entries.where((kv) => kv.value.isNotEmpty)));
    notifyListeners();
  }

  void _onEntryMoved(MoveType type, Set<AvesEntry> entries) {
    switch (type) {
      case .copy:
      case .export:
        // refreshing new items is already handled via `EntryAddedEvent`s
        break;
      case .move:
      case .fromBin:
        refresh();
      case .toBin:
        _onEntryRemoved(entries);
    }
  }

  void _onEntryDisposed(Set<AvesEntry> obsoleteEntries) {
    _resourceEntries(obsoleteEntries, fixedSelection);
    refresh();
  }

  // replace obsolete entries in the `candidates` list by sourced ones
  void _resourceEntries(Set<AvesEntry> obsoleteEntries, List<AvesEntry>? candidates) {
    if (candidates == null) return;

    final unsourcedIndices = <int>[];

    // replace obsolete entries by sourced ones
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      if (obsoleteEntries.contains(candidate)) {
        final replacement = source.getEntryById(candidate.id);
        if (replacement != null) {
          candidates[i] = replacement;
        } else {
          // larger index first
          unsourcedIndices.insert(0, i);
        }
      }
    }

    // remove unsourced entries
    for (final index in unsourcedIndices) {
      candidates.removeAt(index);
    }
  }

  @override
  String toString() => '$runtimeType#${shortHash(this)}{id=$id, source=$source, filters=$filters, entryCount=$entryCount}';
}
