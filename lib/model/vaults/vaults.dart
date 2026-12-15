import 'dart:async';
import 'dart:io';

import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/origins.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/vaults/details.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves_screen_state/aves_screen_state.dart';
import 'package:aves_utils/aves_utils.dart';
import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

final Vaults vaults = Vaults._private();

class Vaults {
  final Set<StreamSubscription> _subscriptions = {};
  Set<VaultDetails> _rows = {};
  final Set<String> _unlockedDirPaths = {};

  final AChangeNotifier contentChangeNotifier = .new();
  final AChangeNotifier lockStateChangeNotifier = .new();

  static const _fileScheme = 'file';

  new _private();

  Future<void> init() async {
    _rows = await localMediaDb.loadAllVaults();
    _vaultDirPaths = null;
    // platform check necessary for unit tests
    final screenStateStream = Platform.isAndroid ? AvesScreenState().screenStateStream : null;
    if (screenStateStream != null) {
      _subscriptions.add(screenStateStream.where((event) => event == ScreenStateEvent.off).listen((event) => _onScreenOff()));
    }
    _onContentChanged();
  }

  void dispose() {
    contentChangeNotifier.dispose();
    lockStateChangeNotifier.dispose();
    _subscriptions
      ..forEach((sub) => sub.cancel())
      ..clear();
  }

  Set<VaultDetails> get all => Set.unmodifiable(_rows);

  VaultDetails? detailsForPath(String dirPath) => _rows.firstWhereOrNull((v) => v.path == dirPath);

  Future<void> create(VaultDetails details) async {
    await localMediaDb.addVaults({details});

    _rows.add(details);
    _vaultDirPaths = null;
    _unlockedDirPaths.add(details.path);

    _onContentChanged();
    _onLockStateChanged();
  }

  Future<void> remove(Set<String> dirPaths) async {
    final details = dirPaths.map(detailsForPath).nonNulls.toSet();
    if (details.isEmpty) return;

    await localMediaDb.removeVaults(details);

    await Future.forEach(details, (v) => securityService.writeValue(v.passKey, null));

    _rows.removeAll(details);
    _vaultDirPaths = null;
    _unlockedDirPaths.removeAll(dirPaths);

    _onContentChanged();
    _onLockStateChanged();
  }

  Future<void> rename(String oldDirPath, String newDirPath) async {
    final oldDetails = detailsForPath(oldDirPath);
    if (oldDetails == null) return;

    final newName = VaultDetails.nameFromPath(newDirPath);
    if (newName == null) return;

    final newDetails = oldDetails.copyWith(name: newName);
    await localMediaDb.updateVault(oldDetails.name, newDetails);

    final pass = await securityService.readValue(oldDetails.passKey);
    if (pass != null) {
      await securityService.writeValue(newDetails.passKey, pass);
    }

    _rows
      ..remove(oldDetails)
      ..add(newDetails);
    _vaultDirPaths = null;
    _unlockedDirPaths
      ..remove(oldDirPath)
      ..add(newDirPath);

    _onContentChanged();
    _onLockStateChanged();
  }

  // update details, except name
  Future<void> update(VaultDetails newDetails) async {
    final oldDetails = detailsForPath(newDetails.path);
    if (oldDetails == null) return;

    await localMediaDb.updateVault(newDetails.name, newDetails);

    _rows
      ..remove(oldDetails)
      ..add(newDetails);

    _onContentChanged();
  }

  Future<void> clear() async {
    await localMediaDb.clearVaults();
    _rows.clear();
    _vaultDirPaths = null;

    _onContentChanged();
  }

  Set<String>? _vaultDirPaths;

  Set<String> get vaultDirectories {
    _vaultDirPaths ??= _rows.map((v) => v.path).toSet();
    return _vaultDirPaths!;
  }

  VaultDetails? getVault(String? dirPath) => all.firstWhereOrNull((v) => v.path == dirPath);

  bool isVault(String dirPath) => vaultDirectories.contains(dirPath);

  bool isLocked(String dirPath) => isVault(dirPath) && !_unlockedDirPaths.contains(dirPath);

  bool isVaultEntryUri(String uriString) {
    final uri = Uri.parse(uriString);
    if (uri.scheme != _fileScheme) return false;

    final path = uri.pathSegments.fold('', (prev, v) => '$prev${pContext.separator}$v');
    return vaultDirectories.any(path.startsWith);
  }

  void lock(Set<String> dirPaths) {
    final unlocked = dirPaths.where((v) => isVault(v) && !isLocked(v)).toSet();
    if (unlocked.isEmpty) return;

    _unlockedDirPaths.removeAll(unlocked);
    _onLockStateChanged();
  }

  Future<void> unlock(BuildContext context, String dirPath) async {
    if (!vaults.isVault(dirPath) || !vaults.isLocked(dirPath)) return;

    // recover untracked vault items
    final source = context.read<CollectionSource>();
    final newEntries = await recoverUntrackedItems(source, dirPath);
    if (newEntries.isNotEmpty) {
      source.addEntries(newEntries);
      await localMediaDb.insertEntries(newEntries);
      unawaited(source.analyze(null, entries: newEntries));
    }

    _unlockedDirPaths.add(dirPath);
    _onLockStateChanged();
  }

  Future<Set<AvesEntry>> recoverUntrackedItems(CollectionSource source, String dirPath) async {
    final newEntries = <AvesEntry>{};

    final vaultName = detailsForPath(dirPath)?.name;
    if (vaultName == null) return newEntries;

    final knownPaths = source.allEntries.where((v) => v.origin == EntryOrigins.vault && v.directory == dirPath).map((v) => v.path).nonNulls.toSet();
    final untrackedPaths = await storageService.getUntrackedVaultPaths(vaultName, knownPaths);
    if (untrackedPaths.isNotEmpty) {
      debugPrint('Recovering ${untrackedPaths.length} untracked vault items');
      await Future.forEach(untrackedPaths, (untrackedPath) async {
        debugPrint('Recovering vault item at path=$untrackedPath');
        final isDirectory = await FileSystemEntity.isDirectory(untrackedPath);
        if (isDirectory) {
          await reportService.recordError('Untracked vault item at path=$untrackedPath is a directory. Deleting...');
          try {
            await Directory(untrackedPath).delete(recursive: true);
          } catch (error, stack) {
            await reportService.recordError('Failed to remove invalid untracked vault item at path=$untrackedPath with error=$error\n$stack');
          }
        } else {
          final uri = Uri.file(untrackedPath).toString();
          final sourceEntry = await mediaFetchService.getEntry(uri, null, allowUnsized: true);
          debugPrint('Recovering vault item at uri=$uri yielded new entry=$sourceEntry');
          if (sourceEntry != null) {
            sourceEntry.id = localMediaDb.nextId;
            sourceEntry.origin = EntryOrigins.vault;
            newEntries.add(sourceEntry);
          } else {
            await reportService.recordError('Untracked vault item at uri=$uri is not a valid media file. Deleting...');
            try {
              await File(untrackedPath).delete();
            } catch (error, stack) {
              await reportService.recordError('Failed to remove invalid untracked vault item at path=$untrackedPath with error=$error\n$stack');
            }
          }
        }
      });
    }
    return newEntries;
  }

  void _onScreenOff() => lock(all.where((v) => v.autoLockScreenOff).map((v) => v.path).toSet());

  bool get needProtection => _unlockedDirPaths.isNotEmpty;

  void _onContentChanged() {
    contentChangeNotifier.notify();
  }

  void _onLockStateChanged() {
    windowService.secureScreen(needProtection);
    lockStateChangeNotifier.notify();
  }
}
