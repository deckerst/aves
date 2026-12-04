package deckers.thibault.aves.channel.calls

import android.content.ContentUris
import android.content.Context
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import androidx.core.net.toUri
import com.drew.metadata.file.FileTypeDirectory
import deckers.thibault.aves.channel.calls.Coresult.Companion.safe
import deckers.thibault.aves.channel.calls.Coresult.Companion.safeSuspend
import deckers.thibault.aves.channel.streams.darttoplatform.ByteSink
import deckers.thibault.aves.decoding.ThumbnailFetcher
import deckers.thibault.aves.glide.TiffFetcher
import deckers.thibault.aves.metadata.ExifInterfaceHelper
import deckers.thibault.aves.metadata.MediaMetadataRetrieverHelper
import deckers.thibault.aves.metadata.Metadata
import deckers.thibault.aves.metadata.Mp4ParserHelper
import deckers.thibault.aves.metadata.Mp4ParserHelper.dumpBoxes
import deckers.thibault.aves.metadata.PixyMetaHelper
import deckers.thibault.aves.metadata.metadataextractor.MetadataExtractorHelper
import deckers.thibault.aves.metadata.metadataextractor.SafeXmpReader
import deckers.thibault.aves.model.ContentAddress
import deckers.thibault.aves.model.EntryFields
import deckers.thibault.aves.model.FieldMap
import deckers.thibault.aves.model.VideoThumbnailMethod
import deckers.thibault.aves.storage.MediaStoreUriHelper
import deckers.thibault.aves.storage.StorageUtils
import deckers.thibault.aves.utils.LogUtils
import deckers.thibault.aves.utils.MimeTypes
import deckers.thibault.aves.utils.MimeTypes.canReadWithExifInterface
import deckers.thibault.aves.utils.MimeTypes.canReadWithMetadataExtractor
import deckers.thibault.aves.utils.MimeTypes.canReadWithPixyMeta
import deckers.thibault.aves.utils.MimeTypes.isImage
import deckers.thibault.aves.utils.MimeTypes.isVideo
import deckers.thibault.aves.utils.image.BitmapUtils
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.util.PathUtils
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import org.beyka.tiffbitmapfactory.TiffBitmapFactory
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.Date
import androidx.exifinterface.media.ExifInterfaceFork as ExifInterface

class DebugHandler(private val context: Context) : MethodCallHandler {
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getContextDirs" -> ioScope.launch { safe(call, result, ::getContextDirs) }
            "getCodecs" -> safe(call, result, ::getCodecs)
            "getEnv" -> safe(call, result, ::getEnv)

            "getBitmapFactoryInfo" -> ioScope.launch { safe(call, result, ::getBitmapFactoryInfo) }
            "getContentResolverMetadata" -> ioScope.launch { safe(call, result, ::getContentResolverMetadata) }
            "getExifInterfaceMetadata" -> ioScope.launch { safe(call, result, ::getExifInterfaceMetadata) }
            "getFileProperties" -> ioScope.launch { safe(call, result, ::getFileProperties) }
            "getMediaMetadataRetrieverMetadata" -> ioScope.launch { safe(call, result, ::getMediaMetadataRetrieverMetadata) }
            "getMetadataExtractorSummary" -> ioScope.launch { safe(call, result, ::getMetadataExtractorSummary) }
            "getMp4ParserDump" -> ioScope.launch { safe(call, result, ::getMp4ParserDump) }
            "getPixyMetadata" -> ioScope.launch { safe(call, result, ::getPixyMetadata) }
            "getTiffStructure" -> ioScope.launch { safe(call, result, ::getTiffStructure) }
            "getThumbnail" -> ioScope.launch { safeSuspend(call, result, ::getThumbnail) }
            else -> result.notImplemented()
        }
    }

    private fun getContextDirs(@Suppress("unused_parameter") call: MethodCall, result: MethodChannel.Result) {
        val dirs = hashMapOf(
            "cacheDir" to context.cacheDir,
            "dataDir" to context.dataDir,
            "filesDir" to context.filesDir,
            "obbDir" to context.obbDir,
            "externalCacheDir" to context.externalCacheDir,
            "externalFilesDir" to context.getExternalFilesDir(null),
            "codeCacheDir" to context.codeCacheDir,
            "noBackupFilesDir" to context.noBackupFilesDir,
        ).mapValues { it.value?.path }.toMutableMap()
        dirs["externalCacheDirs"] = context.externalCacheDirs.filterNotNull().joinToString { it.path }
        dirs["externalFilesDirs"] = context.getExternalFilesDirs(null).filterNotNull().joinToString { it.path }
        @Suppress("DEPRECATION")
        dirs["externalMediaDirs"] = context.externalMediaDirs.filterNotNull().joinToString { it.path }

        // used by flutter plugin `path_provider`
        dirs.putAll(
            hashMapOf(
                "flutter / cacheDir" to PathUtils.getCacheDirectory(context),
                "flutter / dataDir" to PathUtils.getDataDirectory(context),
                "flutter / filesDir" to PathUtils.getFilesDir(context),
            )
        )

        result.success(dirs)
    }

    private fun getCodecs(@Suppress("unused_parameter") call: MethodCall, result: MethodChannel.Result) {
        fun displayNum(n: Int): String {
            var s = "$n"
            if (s.endsWith("000")) s = "${n / 1000}K"
            if (s.endsWith("000K")) s = "${n / 1000000}M"
            return s
        }

        fun getFields(info: MediaCodecInfo): FieldMap {
            val fields: FieldMap = hashMapOf(
                "name" to info.name,
                "isEncoder" to info.isEncoder,
            )
            for (mimeType in info.supportedTypes) {
                var desc: String? = null
                val cap = info.getCapabilitiesForType(mimeType)
                cap.audioCapabilities?.let { cap ->
                    desc = listOf(
                        Pair("BitrateRange", cap.bitrateRange),
                    ).filter { it.second != null }.joinToString(", ") { "${it.first}=${it.second}" }
                }
                cap.videoCapabilities?.let { cap ->
                    desc = arrayListOf<Pair<String, Any?>>(
                        Pair("BitrateMax", displayNum(cap.bitrateRange.upper)),
                    ).apply {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            add(Pair("PerformancePoints", cap.supportedPerformancePoints?.let { points ->
                                "[${points.joinToString(", ") { it.toString().removePrefix("PerformancePoint") }}]"
                            }))
                        }
                    }.filter { it.second != null }.joinToString(", ") { "${it.first}=${it.second}" }
                }
                fields[mimeType] = desc
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                if (info.canonicalName != info.name) fields["canonicalName"] = info.canonicalName

                val flags = ArrayList<String>()
                if (info.isAlias) flags.add("alias")
                if (info.isHardwareAccelerated) flags.add("hardware accelerated")
                if (info.isSoftwareOnly) flags.add("software only")
                if (info.isVendor) flags.add("vendor")
                if (flags.isNotEmpty()) fields["flags"] = flags.joinToString(", ")
            }
            return fields
        }

        val regularCodecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        val codecs = ArrayList<FieldMap>()
        codecs.addAll(regularCodecs.mapIndexed { index, info ->
            getFields(info).apply { put("rank", index) }
        })
        val otherCodecs = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.filterNot(regularCodecs::contains).toTypedArray()
        codecs.addAll(otherCodecs.mapIndexed { index, info ->
            getFields(info).apply { put("rank", "non-regular $index") }
        })
        result.success(codecs)
    }

    private fun getEnv(@Suppress("unused_parameter") call: MethodCall, result: MethodChannel.Result) {
        result.success(System.getenv())
    }

    private fun getBitmapFactoryInfo(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.toUri()
        if (uri == null) {
            result.error("getBitmapDecoderInfo-args", "missing arguments", null)
            return
        }

        val metadataMap = HashMap<String, String>()
        try {
            StorageUtils.openInputStream(context, uri)?.use { input ->
                val options = BitmapFactory.Options().apply {
                    inJustDecodeBounds = true
                }
                BitmapFactory.decodeStream(input, null, options)
                options.outMimeType?.let { metadataMap["MimeType"] = it }
                options.outWidth.takeIf { it >= 0 }?.let { metadataMap["Width"] = it.toString() }
                options.outHeight.takeIf { it >= 0 }?.let { metadataMap["Height"] = it.toString() }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    options.outColorSpace?.let { metadataMap["ColorSpace"] = it.toString() }
                    options.outConfig?.let { metadataMap["Config"] = it.toString() }
                }
            }
        } catch (_: IOException) {
            // ignore
        }
        result.success(metadataMap)
    }

    private fun getContentResolverMetadata(call: MethodCall, result: MethodChannel.Result) {
        val mimeType = call.argument<String>("mimeType")
        val uri = call.argument<String>("uri")?.toUri()
        if (mimeType == null || uri == null) {
            result.error("getContentResolverMetadata-args", "missing arguments", null)
            return
        }

        var contentUri: Uri = uri
        if (MediaStoreUriHelper.isMediaStoreContentUri(uri)) {
            MediaStoreUriHelper.tryParseId(uri)?.let { id ->
                contentUri = when {
                    isImage(mimeType) -> ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                    isVideo(mimeType) -> ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
                    else -> uri
                }
                contentUri = StorageUtils.getSafeInputUri(context, contentUri)
            }
        }

        // prefer image/video content URI, fallback to original URI (possibly a file content URI)
        val metadataMap = getContentResolverMetadataForUri(contentUri) ?: getContentResolverMetadataForUri(uri)
        if (metadataMap != null) {
            result.success(metadataMap)
        } else {
            result.error("getContentResolverMetadata-null", "failed to get cursor for contentUri=$contentUri", null)
        }
    }

    private fun getContentResolverMetadataForUri(contentUri: Uri): FieldMap? {
        val cursor = context.contentResolver.query(contentUri, null, null, null, null)
        if (cursor != null && cursor.moveToFirst()) {
            val metadataMap = HashMap<String, Any?>()
            val columnCount = cursor.columnCount
            val columnNames = cursor.columnNames
            for (i in 0..<columnCount) {
                val key = columnNames[i]
                try {
                    metadataMap[key] = when (cursor.getType(i)) {
                        Cursor.FIELD_TYPE_NULL -> null
                        Cursor.FIELD_TYPE_INTEGER -> cursor.getLong(i)
                        Cursor.FIELD_TYPE_FLOAT -> cursor.getFloat(i)
                        Cursor.FIELD_TYPE_STRING -> cursor.getString(i)
                        Cursor.FIELD_TYPE_BLOB -> cursor.getBlob(i)
                        else -> null
                    }
                } catch (e: Exception) {
                    Log.w(LOG_TAG, "failed to get value for key=$key", e)
                }
            }
            cursor.close()
            return metadataMap
        }
        return null
    }

    private fun getExifInterfaceMetadata(call: MethodCall, result: MethodChannel.Result) {
        val contentAddress = ContentAddress.fromMethodCall(call)
        val sizeBytes = call.argument<Number>("sizeBytes")?.toLong()
        if (contentAddress == null) {
            result.error("getExifInterfaceMetadata-args", "missing arguments", null)
            return
        }

        val metadataMap = HashMap<String, String?>()
        if (canReadWithExifInterface(contentAddress.mimeType, strict = false)) {
            try {
                Metadata.openSafeInputStream(context, contentAddress, sizeBytes)?.use { input ->
                    val exifInterface = ExifInterface(input)
                    for (tag in ExifInterfaceHelper.allTags.keys.filter { exifInterface.hasAttribute(it) }) {
                        metadataMap[tag] = exifInterface.getAttribute(tag)
                    }
                }
            } catch (e: Exception) {
                // `ExifInterface` initialization can fail with a RuntimeException
                // caused by an internal MediaMetadataRetriever failure
                result.error("getExifInterfaceMetadata-failure", "failed to get exif for $contentAddress", e.message)
                return
            }
        }
        result.success(metadataMap)
    }

    private fun getFileProperties(call: MethodCall, result: MethodChannel.Result) {
        val contentAddress = ContentAddress.fromMethodCall(call)
        if (contentAddress == null) {
            result.error("getFileProperties-args", "missing arguments", null)
            return
        }

        val metadataMap = HashMap<String, String>()
        val path = contentAddress.path
        val file = if (path != null) File(path) else null
        val exists = file != null && file.exists()
        metadataMap["exists"] = "$exists"
        if (exists) {
            metadataMap["lastModified"] = "${file.lastModified()}"
            metadataMap["sizeBytes"] = "${file.length()}"
        }
        result.success(metadataMap)
    }

    private fun getMediaMetadataRetrieverMetadata(call: MethodCall, result: MethodChannel.Result) {
        val contentAddress = ContentAddress.fromMethodCall(call)
        if (contentAddress == null) {
            result.error("getMediaMetadataRetrieverMetadata-args", "missing arguments", null)
            return
        }

        val metadataMap = HashMap<String, String>()
        val retriever = StorageUtils.openMetadataRetriever(context, contentAddress)
        if (retriever != null) {
            try {
                for ((code, name) in MediaMetadataRetrieverHelper.allKeys) {
                    retriever.extractMetadata(code)?.let { metadataMap[name] = it }
                }
            } catch (_: Exception) {
                // ignore
            } finally {
                // cannot rely on `MediaMetadataRetriever` being `AutoCloseable` on older APIs
                retriever.release()
            }
        }
        result.success(metadataMap)
    }

    private fun getMetadataExtractorSummary(call: MethodCall, result: MethodChannel.Result) {
        val contentAddress = ContentAddress.fromMethodCall(call)
        val sizeBytes = call.argument<Number>("sizeBytes")?.toLong()
        if (contentAddress == null) {
            result.error("getMetadataExtractorSummary-args", "missing arguments", null)
            return
        }

        val metadataMap = HashMap<String, String>()
        if (canReadWithMetadataExtractor(contentAddress.mimeType)) {
            try {
                Metadata.openSafeInputStream(context, contentAddress, sizeBytes)?.use { input ->
                    val metadata = MetadataExtractorHelper.safeRead(input, sizeBytes, contentAddress.path, SafeXmpReader.MINIMAL_PARSE_OPTIONS)
                    metadataMap["mimeType"] = metadata.getDirectoriesOfType(FileTypeDirectory::class.java).joinToString { dir ->
                        if (dir.containsTag(FileTypeDirectory.TAG_DETECTED_FILE_MIME_TYPE)) {
                            dir.getString(FileTypeDirectory.TAG_DETECTED_FILE_MIME_TYPE)
                        } else ""
                    }
                    metadataMap["typeName"] = metadata.getDirectoriesOfType(FileTypeDirectory::class.java).joinToString { dir ->
                        if (dir.containsTag(FileTypeDirectory.TAG_DETECTED_FILE_TYPE_NAME)) {
                            dir.getString(FileTypeDirectory.TAG_DETECTED_FILE_TYPE_NAME)
                        } else ""
                    }
                    for (dir in metadata.directories) {
                        val dirName = dir.name ?: ""
                        var index = 0
                        while (metadataMap.containsKey("$dirName ($index)")) index++
                        var value = "${dir.tagCount} tags"
                        dir.parent?.let { value += ", parent: ${it.name}" }
                        metadataMap["$dirName ($index)"] = value
                    }
                }
            } catch (e: Exception) {
                Log.w(LOG_TAG, "failed to get metadata by metadata-extractor for $contentAddress", e)
            } catch (e: NoClassDefFoundError) {
                Log.w(LOG_TAG, "failed to get metadata by metadata-extractor for $contentAddress", e)
            } catch (e: AssertionError) {
                Log.w(LOG_TAG, "failed to get metadata by metadata-extractor for $contentAddress", e)
            }
        }
        result.success(metadataMap)
    }

    private fun getMp4ParserDump(call: MethodCall, result: MethodChannel.Result) {
        val mimeType = call.argument<String>("mimeType")
        val uri = call.argument<String>("uri")?.toUri()
        if (mimeType == null || uri == null) {
            result.error("getMp4ParserDump-args", "missing arguments", null)
            return
        }

        val sb = StringBuilder()
        if (mimeType == MimeTypes.MP4 || MimeTypes.isIsoBMFFImage(mimeType)) {
            try {
                Mp4ParserHelper.consumeIso(context, uri, Mp4ParserHelper.metadataBoxParser()) { isoFile ->
                    isoFile.dumpBoxes(sb)
                }
            } catch (e: Exception) {
                result.error("getMp4ParserDump-exception", e.message, e.stackTraceToString())
                return
            }
        }
        result.success(sb.toString())
    }

    private fun getPixyMetadata(call: MethodCall, result: MethodChannel.Result) {
        val mimeType = call.argument<String>("mimeType")
        val uri = call.argument<String>("uri")?.toUri()
        if (mimeType == null || uri == null) {
            result.error("getPixyMetadata-args", "missing arguments", null)
            return
        }

        val metadataMap = HashMap<String, String>()
        if (canReadWithPixyMeta(mimeType)) {
            try {
                StorageUtils.openInputStream(context, uri)?.use { input ->
                    metadataMap.putAll(PixyMetaHelper.describe(input))
                }
            } catch (e: Exception) {
                result.error("getPixyMetadata-exception", e.message, e.stackTraceToString())
                return
            }
        }
        result.success(metadataMap)
    }

    private fun getTiffStructure(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.toUri()
        if (uri == null) {
            result.error("getTiffStructure-args", "missing arguments", null)
            return
        }

        try {
            val metadataMap = HashMap<String, FieldMap>()
            var fd = context.contentResolver.openFileDescriptor(uri, "r")?.detachFd()
            if (fd == null) {
                result.error("getTiffStructure-fd", "failed to get file descriptor", null)
                return
            }
            var options = TiffFetcher.buildOptions().apply {
                inJustDecodeBounds = true
            }
            TiffBitmapFactory.decodeFileDescriptor(fd, options)
            metadataMap["0"] = tiffOptionsToMap(options)
            val dirCount = options.outDirectoryCount
            for (page in 1..<dirCount) {
                fd = context.contentResolver.openFileDescriptor(uri, "r")?.detachFd()
                if (fd == null) {
                    result.error("getTiffStructure-fd", "failed to get file descriptor", null)
                    return
                }
                options = TiffFetcher.buildOptions().apply {
                    inJustDecodeBounds = true
                    inDirectoryNumber = page
                }
                TiffBitmapFactory.decodeFileDescriptor(fd, options)
                metadataMap["$page"] = tiffOptionsToMap(options)
            }
            result.success(metadataMap)
        } catch (e: Exception) {
            result.error("getTiffStructure-read", "failed to read tiff", e.message)
        }
    }

    private fun tiffOptionsToMap(options: TiffBitmapFactory.Options): FieldMap = hashMapOf(
        "Author" to options.outAuthor,
        "BitsPerSample" to options.outBitsPerSample.toString(),
        "CompressionScheme" to options.outCompressionScheme?.toString(),
        "Copyright" to options.outCopyright,
        "CurDirectoryNumber" to options.outCurDirectoryNumber.toString(),
        "Datetime" to options.outDatetime,
        "DirectoryCount" to options.outDirectoryCount.toString(),
        "FillOrder" to options.outFillOrder?.toString(),
        "Height" to options.outHeight.toString(),
        "HostComputer" to options.outHostComputer,
        "ImageDescription" to options.outImageDescription,
        "ImageOrientation" to options.outImageOrientation?.toString(),
        "NumberOfStrips" to options.outNumberOfStrips.toString(),
        "Photometric" to options.outPhotometric?.toString(),
        "PlanarConfig" to options.outPlanarConfig?.toString(),
        "ResolutionUnit" to options.outResolutionUnit?.toString(),
        "RowPerStrip" to options.outRowPerStrip.toString(),
        "SamplePerPixel" to options.outSamplePerPixel.toString(),
        "Software" to options.outSoftware,
        "StripSize" to options.outStripSize.toString(),
        "TileHeight" to options.outTileHeight.toString(),
        "TileWidth" to options.outTileWidth.toString(),
        "Width" to options.outWidth.toString(),
        "XResolution" to options.outXResolution.toString(),
        "YResolution" to options.outYResolution.toString(),
    )

    private suspend fun getThumbnail(call: MethodCall, result: MethodChannel.Result) {
        val contentAddress = ContentAddress.fromMethodCall(call)
        val method = call.argument<String>("method")
        val dateModifiedMillis = call.argument<Number>(EntryFields.DATE_MODIFIED_MILLIS)?.toLong()
        val rotationDegrees = call.argument<Int>(EntryFields.ROTATION_DEGREES)
        val isFlipped = call.argument<Boolean>(EntryFields.IS_FLIPPED)
        val widthDip = call.argument<Number>("widthDip")?.toDouble()
        val heightDip = call.argument<Number>("heightDip")?.toDouble()
        val videoMethods = call.argument<List<String>>("videoMethods")?.mapNotNull { VideoThumbnailMethod.fromKey(it) }

        if (contentAddress == null || method == null || rotationDegrees == null || isFlipped == null || widthDip == null || heightDip == null) {
            result.error("getThumbnail-args", "missing arguments", null)
            return
        }

        val decoded = false

        // convert DIP to physical pixels here, instead of using `devicePixelRatio` in Flutter
        val fetcher = ThumbnailFetcher(
            context = context,
            contentAddress = contentAddress,
            decoded = decoded,
            dateModifiedMillis = dateModifiedMillis ?: (Date().time),
            rotationDegrees = rotationDegrees,
            isFlipped = isFlipped,
            widthDip = widthDip,
            heightDip = heightDip,
            videoMethods = videoMethods,
            result = object : ByteSink {
                override fun streamBytes(inputStream: InputStream): Boolean {
                    Log.w(LOG_TAG, "this fetcher should not return bytes via stream")
                    return false
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    result.error(errorCode, errorMessage, errorDetails)
                }
            },
        )

        var bitmap: Bitmap? = null
        var exception: Exception? = null

        try {
            bitmap = when (method) {
                "resolver" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        fetcher.getByResolver()
                    } else {
                        null
                    }
                }

                "mediaStore" -> fetcher.getByMediaStore()
                "glide" -> fetcher.getByGlide()
                else -> null
            }
        } catch (e: Exception) {
            exception = e
        }

        // do not recycle bitmaps fetched from `ContentResolver` or Glide as their lifecycle is unknown
        val bytes = BitmapUtils.getBytes(bitmap, recycle = false, decoded = decoded, applyGainmap = false, mimeType = contentAddress.mimeType)

        if (bytes == null) {
            var errorDetails: String? = exception?.message
            if (errorDetails?.isNotEmpty() == true) {
                errorDetails = errorDetails.split(Regex("\n"), 2).first()
            }
            result.error("getThumbnail-null", "failed to get thumbnail for $contentAddress", errorDetails)
        } else {
            result.success(bytes)
        }
    }

    companion object {
        private val LOG_TAG = LogUtils.createTag<DebugHandler>()
        const val CHANNEL = "deckers.thibault/aves/debug"
    }
}