import 'package:aves/services/storage_service.dart';
import 'package:aves_model/aves_model.dart';
import 'package:flutter/foundation.dart';
import 'package:test/fake.dart';

class FakeStorageService extends Fake implements StorageService {
  static const primaryRootAlbum = '/storage/emulated/0';
  static const primaryPath = '$primaryRootAlbum/';
  static const primaryDescription = 'Internal Storage';
  static const removableUuid = '1234-cafe';
  static const removablePath = '/storage/$removableUuid/';
  static const removableDescription = 'SD Card';

  @override
  Future<Set<StorageVolume>> getStorageVolumes() => SynchronousFuture({
    const StorageVolume(
      description: primaryDescription,
      isEmulated: true,
      isPrimary: true,
      isRemovable: false,
      mediaStoreVolumeName: 'external_primary',
      owner: '0',
      path: primaryPath,
      state: 'mounted',
      storageUuid: '12345678-cafebabe',
      uuid: null,
    ),
    const StorageVolume(
      description: removableDescription,
      isEmulated: false,
      isPrimary: false,
      isRemovable: true,
      mediaStoreVolumeName: 'removable',
      owner: '0',
      path: removablePath,
      state: 'mounted',
      storageUuid: null,
      uuid: removableUuid,
    ),
  });

  @override
  Future<Set<String>> getUntrackedTrashPaths(Iterable<String> knownPaths) => SynchronousFuture({});

  @override
  Future<String> getVaultRoot() => SynchronousFuture('/vault/');
}
