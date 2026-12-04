import 'dart:async';
import 'dart:collection';

import 'package:aves/model/device.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/multipage.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/media/video/metadata.dart';
import 'package:aves/ref/mime_types.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/services/metadata/svg_metadata_service.dart';
import 'package:aves/theme/colors.dart';
import 'package:aves/theme/format.dart';
import 'package:aves/theme/text.dart';
import 'package:aves/widgets/viewer/info/metadata/model/metadata_dir.dart';
import 'package:aves_model/aves_model.dart';
import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

extension ExtraAvesEntryInfo on AvesEntry {
  // directory names may contain the name of their parent directory (as prefix + '/')
  // directory names may contain an index (as suffix in '[]')
  static final directoryNamePattern = RegExp(r'^((?<parent>.*?)/)?(?<name>.*?)(\[(?<index>\d+)\])?$');

  Future<List<MapEntry<String, MetadataDirectory>>> getMetadataDirectories(BuildContext context) async {
    final rawMetadata = await (isSvg ? SvgMetadataService.getAllMetadata(this) : metadataFetchService.getAllMetadata(this));

    if (device.supportC2pa) {
      final c2pa = await metadataFetchService.getContentCredentials(this);
      if (c2pa['json'] is String) {
        rawMetadata[MetadataDirectory.c2paDirectory] = c2pa;
      }
    }

    final directories = rawMetadata.entries.map((dirKV) {
      var directoryName = dirKV.key as String;

      String? parent;
      int? index;
      final match = directoryNamePattern.firstMatch(directoryName);
      if (match != null) {
        parent = match.namedGroup('parent');
        final nameMatch = match.namedGroup('name');
        if (nameMatch != null) {
          directoryName = nameMatch;
        }
        final indexMatch = match.namedGroup('index');
        if (indexMatch != null) {
          index = int.tryParse(indexMatch);
        }
      }

      final rawTags = dirKV.value as Map;
      return MetadataDirectory(
        directoryName,
        _toSortedTags(rawTags),
        parent: parent,
        index: index,
      );
    }).toList();

    if (isVideo || (MimeTypes.isHeic(mimeType) && isMultiPage) || mimeType == MimeTypes.avif) {
      directories.addAll(await _getStreamDirectories(context));
    }

    final titledDirectories = directories.map((dir) {
      var title = dir.name;
      if (directories.where((dir) => dir.name == title).length > 1 && dir.parent?.isNotEmpty == true) {
        title = '${dir.parent}/$title';
      }
      if (dir.index != null) {
        title += ' ${dir.index}';
      }
      return MapEntry(title, dir);
    }).toList()..sort((a, b) => compareAsciiUpperCase(a.key, b.key));

    return titledDirectories;
  }

  Future<List<MetadataDirectory>> _getStreamDirectories(BuildContext context) async {
    final directories = <MetadataDirectory>[];
    final mediaInfo = await videoMetadataFetcher.getMetadata(uri: uri, mimeType: mimeType);
    if (!context.mounted) {
      return directories;
    }

    final formattedMediaTags = VideoMetadataFormatter.formatInfo(mediaInfo);
    if (formattedMediaTags.isNotEmpty) {
      // overwrite generic directory found from the platform side
      directories.add(MetadataDirectory(MetadataDirectory.mediaDirectory, _toSortedTags(formattedMediaTags)));
    }

    if (mediaInfo.containsKey(Keys.chapters)) {
      final allChapters = (mediaInfo.remove(Keys.chapters) as List).cast<Map>();
      if (allChapters.isNotEmpty) {
        allChapters.sortBy((v) => v[Keys.time] as num? ?? 0);

        final chapterTags = SplayTreeMap.of(
          Map.fromEntries(
            allChapters.mapIndexed((i, chapter) {
              final chapterNumber = i + 1;
              final time = Duration(seconds: (chapter[Keys.time] as num? ?? 0).round());
              final title = chapter[Keys.title] as String? ?? 'Chapter $chapterNumber';
              return MapEntry('$chapterNumber${AText.separator}${formatFriendlyDuration(time)}', title);
            }),
          ),
          compareNatural,
        );
        directories.add(MetadataDirectory('Chapters', chapterTags));
      }
    }

    if (mediaInfo.containsKey(Keys.streams)) {
      String getTypeText(Map stream) {
        final type = stream[Keys.streamType] ?? MediaStreamTypes.unknown;
        switch (type) {
          case MediaStreamTypes.attachment:
            return 'Attachment';
          case MediaStreamTypes.audio:
            return 'Audio';
          case MediaStreamTypes.metadata:
            return 'Metadata';
          case MediaStreamTypes.subtitle:
          case MediaStreamTypes.timedText:
            return 'Text';
          case MediaStreamTypes.video:
            return stream.containsKey(Keys.fpsDen) || stream.containsKey(Keys.fps) ? 'Video' : 'Image';
          case MediaStreamTypes.unknown:
          default:
            return 'Unknown';
        }
      }

      final allStreams = (mediaInfo[Keys.streams] as List).cast<Map<String, Object?>>();
      final attachmentStreams = allStreams.where((stream) => stream[Keys.streamType] == MediaStreamTypes.attachment).toList();
      final knownStreams = allStreams.whereNot(attachmentStreams.contains);

      // display known streams as separate directories (e.g. video, audio, subs)
      if (knownStreams.isNotEmpty) {
        final indexDigits = knownStreams.length.toString().length;

        final colors = context.read<AvesColorsData>();
        for (final stream in knownStreams) {
          final index = ((stream[Keys.index] as int?) ?? 0) + 1;
          final typeText = getTypeText(stream);
          final dirName = [
            'Stream ${index.toString().padLeft(indexDigits, '0')}',
            typeText,
          ].join(AText.separator);
          final formattedStreamTags = VideoMetadataFormatter.formatInfo(stream);
          if (formattedStreamTags.isNotEmpty) {
            final color = colors.fromString(typeText);
            directories.add(MetadataDirectory(dirName, _toSortedTags(formattedStreamTags), color: color));
          }
        }
      }

      // group attachments by format (e.g. TTF fonts)
      if (attachmentStreams.isNotEmpty) {
        final formatCount = <String, List<String?>>{};
        for (final stream in attachmentStreams) {
          final codec = (stream[Keys.codecName] as String? ?? 'unknown').toUpperCase();
          if (!formatCount.containsKey(codec)) {
            formatCount[codec] = [];
          }
          formatCount[codec]!.add(stream[Keys.fileName] as String?);
        }
        if (formatCount.isNotEmpty) {
          final rawTags = formatCount.map((key, value) {
            final count = value.length;
            // remove duplicate names, so number of displayed names may not match displayed count
            final names = value.nonNulls.toSet().toList()..sort(compareAsciiUpperCase);
            return MapEntry(key, '$count items: ${names.join(', ')}');
          });
          directories.add(MetadataDirectory('Attachments', _toSortedTags(rawTags)));
        }
      }
    }
    return directories;
  }

  SplayTreeMap<String, String> _toSortedTags(Map rawTags) {
    final tags = SplayTreeMap.of(
      Map.fromEntries(
        rawTags.entries.map((tagKV) {
          var value = (tagKV.value as String? ?? '').trim();
          if (value.isEmpty) return null;
          final tagName = tagKV.key as String;
          return MapEntry(tagName, value);
        }).nonNulls,
      ),
    );
    return tags;
  }
}
