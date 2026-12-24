import 'dart:async';
import 'dart:io';

import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/entry/origins.dart';
import 'package:aves/model/metadata/trash.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/vaults/vaults.dart';
import 'package:aves/services/common/image_op_events.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/utils/android_file_utils.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

mixin TrashMixin on SourceBase {
  static const Duration binKeepDuration = Duration(days: 30);

  Future<void> loadTrashDetails() async {
    final saved = await localMediaDb.loadAllTrashDetails();
    saved.forEach((details) => getEntryById(details.id)?.trashDetails = details);
  }

  // trashed vault items used to be moved to external storage, so we bring them back to internal storage
  Future<void> secureVaultTrash() async {
    final vaultRoot = androidFileUtils.vaultRoot;
    final vaultTrashRoot = androidFileUtils.vaultTrashRoot;
    final entries = allEntries.where((entry) => entry.trashed && (entry.path?.startsWith(vaultRoot) ?? false)).toSet();
    await Future.forEach(entries, (entry) async {
      final sourcePath = entry.storagePath;
      if (sourcePath == null || sourcePath.startsWith(vaultTrashRoot)) return;

      try {
        final sourceFile = File(sourcePath);
        if (!await sourceFile.exists()) return;

        final vaultName = pContext.split(entry.path!.substring(vaultRoot.length)).first;
        final targetDir = await Directory(pContext.join(vaultTrashRoot, vaultName)).create(recursive: true);
        var targetPath = pContext.join(targetDir.path, pContext.basename(sourcePath));
        if (await File(targetPath).exists()) {
          targetPath = pContext.join(targetDir.path, '${entry.id}_${pContext.basename(sourcePath)}');
        }
        // `rename` fails across file systems, so we copy then delete
        try {
          await sourceFile.copy(targetPath);
        } catch (_) {
          // do not leave a partial copy, which would be recovered as a separate item
          final partialFile = File(targetPath);
          if (await partialFile.exists()) await partialFile.delete();
          rethrow;
        }

        final id = entry.id;
        entry.uri = Uri.file(targetPath).toString();
        entry.trashDetails = TrashDetails(
          id: id,
          path: targetPath,
          dateMillis: entry.trashDetails?.dateMillis ?? DateTime.now().millisecondsSinceEpoch,
        );
        await localMediaDb.updateEntry(id, entry);
        await localMediaDb.updateTrash(id, entry.trashDetails);
        await sourceFile.delete();
      } catch (error, stack) {
        await reportService.recordError('Failed to secure trashed vault item at path=$sourcePath with error=$error\n$stack');
      }
    });
  }

  Future<Set<String>> deleteExpiredTrash() async {
    final expiredEntries = trashedEntries.where((entry) => entry.isExpiredTrash).toSet();
    if (expiredEntries.isEmpty) return {};

    final processed = <ImageOpEvent>{};
    final opCompleter = Completer<Set<String>>();
    mediaEditService
        .delete(entries: expiredEntries)
        .listen(
          processed.add,
          onError: opCompleter.completeError,
          onDone: () async {
            final successOps = processed.where((e) => e.success).toSet();
            final deletedOps = successOps.where((e) => !e.skipped).toSet();
            final deletedUris = deletedOps.map((event) => event.uri).toSet();
            opCompleter.complete(deletedUris);
          },
        );
    return await opCompleter.future;
  }

  Future<Set<AvesEntry>> recoverUntrackedTrashItems() async {
    final newEntries = <AvesEntry>{};

    final knownPaths = allEntries.map((v) => v.trashDetails?.path).nonNulls.toSet();
    final untrackedPaths = await storageService.getUntrackedTrashPaths(knownPaths);
    if (untrackedPaths.isNotEmpty) {
      debugPrint('Recovering ${untrackedPaths.length} untracked bin items');
      final recoveryPath = pContext.join(androidFileUtils.picturesPath, AndroidFileUtils.recoveryDir);
      final vaultTrashRoot = androidFileUtils.vaultTrashRoot;
      await Future.forEach(untrackedPaths, (untrackedPath) async {
        debugPrint('Recovering bin item at path=$untrackedPath');
        // vault items must be restored to their vault, not to a public directory
        String? vaultDirPath;
        if (untrackedPath.startsWith(vaultTrashRoot)) {
          final vaultName = pContext.split(untrackedPath.substring(vaultTrashRoot.length)).first;
          vaultDirPath = '${androidFileUtils.vaultRoot}$vaultName';
          // leave the file in internal storage if the vault is unknown,
          // as we could not protect it
          if (!vaults.isVault(vaultDirPath)) return;
        }
        final isDirectory = await FileSystemEntity.isDirectory(untrackedPath);
        if (isDirectory) {
          await reportService.recordError('Untracked bin item at path=$untrackedPath is a directory. Deleting...');
          try {
            await Directory(untrackedPath).delete(recursive: true);
          } catch (error, stack) {
            await reportService.recordError('Failed to remove invalid untracked bin item at path=$untrackedPath with error=$error\n$stack');
          }
        } else {
          TrashDetails _buildTrashDetails(int id) => TrashDetails(
            id: id,
            path: untrackedPath,
            dateMillis: DateTime.now().millisecondsSinceEpoch,
          );

          final uri = Uri.file(untrackedPath).toString();
          final entry = allEntries.firstWhereOrNull((v) => v.uri == uri);
          if (entry != null) {
            // there is already a matching entry
            // but missing trash details, and possibly not marked as trash
            debugPrint('Recovering bin item at uri=$uri yielded known entry=$entry');
            final id = entry.id;
            entry.contentId = null;
            entry.trashed = true;
            entry.trashDetails = _buildTrashDetails(id);
            // persist
            await localMediaDb.updateEntry(id, entry);
            await localMediaDb.updateTrash(id, entry.trashDetails);
          } else {
            // there is no matching entry
            final sourceEntry = await mediaFetchService.getEntry(uri, null, allowUnsized: true);
            debugPrint('Recovering bin item at uri=$uri yielded new entry=$sourceEntry');
            if (sourceEntry != null) {
              final id = localMediaDb.nextId;
              sourceEntry.id = id;
              sourceEntry.path = pContext.join(vaultDirPath ?? recoveryPath, pContext.basename(untrackedPath));
              // set media store as origin of recovered items outside vaults, because they would be managed by it if restored
              sourceEntry.origin = vaultDirPath != null ? EntryOrigins.vault : EntryOrigins.mediaStoreContent;
              sourceEntry.trashed = true;
              sourceEntry.trashDetails = _buildTrashDetails(id);
              newEntries.add(sourceEntry);
            } else {
              await reportService.recordError('Untracked bin item at uri=$uri is not a valid media file. Deleting...');
              try {
                await File(untrackedPath).delete();
              } catch (error, stack) {
                await reportService.recordError('Failed to remove invalid untracked bin item at path=$untrackedPath with error=$error\n$stack');
              }
            }
          }
        }
      });
    }
    return newEntries;
  }
}
