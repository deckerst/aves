import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

@immutable
class const StorageVolume({
  required final String? description,
  required final bool isEmulated,
  required final bool isPrimary,
  required final bool isRemovable,
  required final String? mediaStoreVolumeName,
  required final String? owner,
  required final String path,
  required final String state,
  required final String? storageUuid,
  required final String? uuid,
}) extends Equatable {
  @override
  List<Object?> get props => [description, isEmulated, isPrimary, isRemovable, mediaStoreVolumeName, owner, path, state, storageUuid, uuid];

  factory fromMap(Map map) {
    return StorageVolume(
      description: map['description'],
      isEmulated: map['isEmulated'] ?? false,
      isPrimary: map['isPrimary'] ?? false,
      isRemovable: map['isRemovable'] ?? false,
      mediaStoreVolumeName: map['mediaStoreVolumeName'],
      owner: map['owner'],
      path: map['path'] ?? '',
      state: map['state'] ?? '',
      storageUuid: map['storageUuid'],
      uuid: map['uuid'],
    );
  }
}
