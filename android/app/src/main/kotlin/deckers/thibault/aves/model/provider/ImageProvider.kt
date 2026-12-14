package deckers.thibault.aves.model.provider

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.BaseColumns
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.net.toUri
import com.bumptech.glide.Glide
import com.bumptech.glide.request.FutureTarget
import com.commonsware.cwac.document.DocumentFileCompat
import deckers.thibault.aves.MainActivity
import deckers.thibault.aves.MainActivity.Companion.SCOPED_STORAGE_PERMISSION_REQUEST
import deckers.thibault.aves.glide.AvesAppGlideModule
import deckers.thibault.aves.metadata.ExifInterfaceHelper
import deckers.thibault.aves.metadata.ExifInterfaceHelper.getSafeDateMillis
import deckers.thibault.aves.metadata.MediaMetadataRetrieverHelper.getSafeInt
import deckers.thibault.aves.metadata.Metadata
import deckers.thibault.aves.metadata.Metadata.TYPE_EXIF
import deckers.thibault.aves.metadata.Metadata.TYPE_IPTC
import deckers.thibault.aves.metadata.Metadata.TYPE_MP4
import deckers.thibault.aves.metadata.Metadata.TYPE_XMP
import deckers.thibault.aves.metadata.Mp4ParserHelper
import deckers.thibault.aves.metadata.Mp4ParserHelper.updateLocation
import deckers.thibault.aves.metadata.Mp4ParserHelper.updateRotation
import deckers.thibault.aves.metadata.Mp4ParserHelper.updateXmp
import deckers.thibault.aves.metadata.MultiPage
import deckers.thibault.aves.metadata.PixyMetaHelper
import deckers.thibault.aves.metadata.PixyMetaHelper.extendedXmpDocString
import deckers.thibault.aves.metadata.PixyMetaHelper.xmpDocString
import deckers.thibault.aves.metadata.c2pa.C2paReading
import deckers.thibault.aves.metadata.c2pa.C2paSigning
import deckers.thibault.aves.metadata.c2pa.C2paValidity
import deckers.thibault.aves.metadata.metadataextractor.MetadataExtractorHelper
import deckers.thibault.aves.metadata.metadataextractor.SafeXmpReader
import deckers.thibault.aves.metadata.xmp.GoogleXMP
import deckers.thibault.aves.model.AvesEntry
import deckers.thibault.aves.model.ContentAddress
import deckers.thibault.aves.model.ContentProviderCrash
import deckers.thibault.aves.model.EntryFields
import deckers.thibault.aves.model.ExifInterfaceException
import deckers.thibault.aves.model.ExifOrientationOp
import deckers.thibault.aves.model.FieldMap
import deckers.thibault.aves.model.FileDescriptorException
import deckers.thibault.aves.model.NameConflictResolution
import deckers.thibault.aves.model.NameConflictStrategy
import deckers.thibault.aves.model.SourceEntry
import deckers.thibault.aves.model.UndecodableContentException
import deckers.thibault.aves.model.UndecodableCopyException
import deckers.thibault.aves.storage.MediaStoreUriHelper
import deckers.thibault.aves.storage.PermissionManager
import deckers.thibault.aves.storage.StorageUtils
import deckers.thibault.aves.storage.StorageUtils.ensureTrailingSeparator
import deckers.thibault.aves.storage.StorageUtils.getVolumePath
import deckers.thibault.aves.storage.apis.MediaStorePermissions
import deckers.thibault.aves.storage.apis.StorageApi
import deckers.thibault.aves.utils.ContextUtils.queryContentPropValue
import deckers.thibault.aves.utils.FileUtils
import deckers.thibault.aves.utils.FileUtils.copyTo
import deckers.thibault.aves.utils.FileUtils.getFileSize
import deckers.thibault.aves.utils.LogUtils
import deckers.thibault.aves.utils.MimeTypes
import deckers.thibault.aves.utils.MimeTypes.canEditExif
import deckers.thibault.aves.utils.MimeTypes.canEditIptc
import deckers.thibault.aves.utils.MimeTypes.canEditXmp
import deckers.thibault.aves.utils.MimeTypes.canReadWithExifInterface
import deckers.thibault.aves.utils.MimeTypes.canReadWithMetadataExtractor
import deckers.thibault.aves.utils.MimeTypes.canRemoveMetadata
import deckers.thibault.aves.utils.MimeTypes.extensionFor
import deckers.thibault.aves.utils.MimeTypes.isVideo
import deckers.thibault.aves.utils.TimeZones
import deckers.thibault.aves.utils.UriUtils.isContentScheme
import deckers.thibault.aves.utils.UriUtils.isFileScheme
import deckers.thibault.aves.utils.image.BitmapUtils
import deckers.thibault.aves.utils.image.BmpWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.io.SyncFailedException
import java.nio.channels.Channels
import java.util.Date
import java.util.TimeZone
import java.util.concurrent.CompletableFuture
import kotlin.math.roundToInt
import kotlin.time.Clock
import androidx.exifinterface.media.ExifInterfaceFork as ExifInterface

abstract class ImageProvider {
    open fun fetchSingle(
        context: Context,
        mimeTypeHint: String?,
        uri: Uri,
        allowUnsized: Boolean,
        callback: ImageOpCallback,
    ) {
        callback.onFailure(UnsupportedOperationException("`fetchSingle` is not supported by this image provider"))
    }

    suspend fun scanNewPath(context: Context, path: String, mimeType: String): FieldMap {
        return if (StorageUtils.isInVault(context, path)) {
            val uri = Uri.fromFile(File(path))
            hashMapOf(
                EntryFields.ORIGIN to SourceEntry.ORIGIN_VAULT,
                EntryFields.URI to uri.toString(),
                EntryFields.CONTENT_ID to null,
                EntryFields.PATH to path,
            )
        } else {
            MediaStoreImageProvider.scanNewPathByMediaStore(context, path, mimeType)
        }
    }

    open fun scanPostMetadataEdit(context: Context, contentAddress: ContentAddress, newFields: FieldMap, callback: ImageOpCallback) {
        throw UnsupportedOperationException("`scanPostMetadataEdit` is not supported by this image provider")
    }

    fun createSingle(
        context: Context,
        mimeType: String,
        targetDir: String,
        targetNameWithoutExtension: String,
        defaultExtension: String?,
        write: (OutputStream) -> Unit,
    ): String {
        val editionApi = PermissionManager.getStorageEditionApis(
            context = context,
            dirPaths = listOf(ensureTrailingSeparator(targetDir)),
            insertion = true,
        ).values.firstOrNull()?.firstOrNull()
            ?: throw Exception("failed to find API for insertion in dir=$targetDir")

        when (editionApi) {
            StorageApi.FILE -> {
                return FileImageProvider.insert(
                    targetDirPath = targetDir,
                    targetFileName = "$targetNameWithoutExtension${extensionFor(mimeType, defaultExtension)}",
                    write = write,
                )
            }

            StorageApi.MEDIA_STORE -> {
                return MediaStoreImageProvider.insert(
                    context = context,
                    mimeType = mimeType,
                    targetDir = targetDir,
                    targetFileName = "$targetNameWithoutExtension${extensionFor(mimeType, defaultExtension)}",
                    write = write,
                )
            }

            StorageApi.SAF -> {
                return insertByTreeDoc(
                    context = context,
                    mimeType = mimeType,
                    targetDir = targetDir,
                    targetNameWithoutExtension = targetNameWithoutExtension,
                    defaultExtension = defaultExtension,
                    write = write,
                )
            }
        }
    }

    private fun insertByTreeDoc(
        context: Context,
        mimeType: String,
        targetDir: String,
        targetNameWithoutExtension: String,
        defaultExtension: String?,
        write: (OutputStream) -> Unit,
    ): String {
        val targetDirDocFile = StorageUtils.createDirectoryDocIfAbsent(context, targetDir)
        if (!File(targetDir).exists()) {
            throw Exception("failed to create directory at path=$targetDir")
        }
        targetDirDocFile ?: throw Exception("failed to get tree doc for directory at path=$targetDir")

        // the file created from a `TreeDocumentFile` is also a `TreeDocumentFile`
        // but in order to open an output stream to it, we need to use a `SingleDocumentFile`
        // through a document URI, not a tree URI
        // note that `DocumentFile.getParentFile()` returns null if we did not pick a tree first
        var targetTreeFile = targetDirDocFile.createFile(mimeType, targetNameWithoutExtension)
        var targetDocFile = DocumentFileCompat.fromSingleUri(context, targetTreeFile.uri)

        // providing a display name and a MIME type does not guarantee
        // that the created document will be backed by a file with a valid media extension,
        // but having an extension is essential for media detection by Android,
        // so we retry with a display name that includes the extension
        if ((targetDocFile.extension == null || targetDocFile.extension.isEmpty() || targetDocFile.extension == "bin") && defaultExtension != null) {
            if (targetDocFile.exists()) {
                targetDocFile.delete()
            }

            val extension = if (defaultExtension.startsWith(".")) defaultExtension else ".$defaultExtension"
            targetTreeFile = targetDirDocFile.createFile(mimeType, "$targetNameWithoutExtension$extension")
            targetDocFile = DocumentFileCompat.fromSingleUri(context, targetTreeFile.uri)
        }

        try {
            targetDocFile.openOutputStream().use(write)
        } catch (ex: Exception) {
            // remove empty file
            if (targetDocFile.exists()) {
                targetDocFile.delete()
            }
            throw ex
        }

        // the source file name and the created document file name can be different when:
        // - a file with the same name already exists, some implementations give a suffix like ` (1)`, some *do not*
        // - the original extension does not match the extension added by the underlying provider
        val fileName = targetDocFile.name
        return targetDir + fileName
    }

    private fun deletePath(context: Context, path: String, mimeType: String) {
        if (StorageUtils.isInVault(context, path)) {
            FileImageProvider().apply {
                val uri = Uri.fromFile(File(path))
                deleteSingle(context, ContentAddress(mimeType = mimeType, uri = uri, path = path, pageId = null))
            }
        } else {
            MediaStoreImageProvider().apply {
                val uri = getContentUriForPath(context, path) ?: throw Exception("failed to find content URI for path=$path")
                deleteSingle(context, ContentAddress(mimeType = mimeType, uri = uri, path = path, pageId = null))
            }
        }
    }

    // the following situations are possible:
    // - there is a content row in the Media Store and there is a file on storage
    // - there is a content row in the Media Store, but there is no longer a file on storage
    // - there is no content row in the Media Store, but there is a file on storage
    fun deleteSingle(context: Context, contentAddress: ContentAddress) {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri
        val path = contentAddress.path ?: throw Exception("failed to delete file because path is null")

        val file = File(path)

        val initialContentExists = contentExists(context, uri)
        val initialFileExists = file.exists()
        Log.d(LOG_TAG, "delete content at uri=$uri (exists=$initialContentExists), file at path=$file (exists=$initialFileExists)")

        if (initialContentExists) {
            // the delete request may yield a `RecoverableSecurityException` when using scoped storage,
            // even if we have permissions on the tree document via SAF
            val scopedStorage = Build.VERSION.SDK_INT > Build.VERSION_CODES.Q
            if (MediaStorePermissions.canEdit(context, contentAddress) || !scopedStorage) {
                val safeUri = StorageUtils.getSafeOutputUri(context, contentAddress)
                Log.d(LOG_TAG, "delete via content resolver at safeUri=$safeUri")
                try {
                    val rowDeleted = context.contentResolver.delete(safeUri, null, null) > 0
                    if (!rowDeleted && contentExists(context, safeUri)) {
                        throw Exception("failed to delete row from content resolver")
                    }
                } catch (ex: SecurityException) {
                    Log.w(LOG_TAG, "caught a security exception when attempting to delete content at safeUri=$safeUri for $contentAddress", ex)
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || context !is Activity) {
                        throw ex
                    }

                    // even if the app has access permission granted on the containing directory,
                    // the delete request may yield a `RecoverableSecurityException` on API >=29
                    // when the underlying file no longer exists and this is an orphaned entry in the Media Store
                    val rse = ex as? RecoverableSecurityException ?: throw ex
                    val intentSender = rse.userAction.actionIntent.intentSender

                    // request user permission for this item
                    MainActivity.pendingPermissionCompleter = CompletableFuture<Boolean>()
                    context.startIntentSenderForResult(intentSender, SCOPED_STORAGE_PERMISSION_REQUEST, null, 0, 0, 0, null)
                    val granted = MainActivity.pendingPermissionCompleter!!.join()

                    MainActivity.pendingPermissionCompleter = null
                    if (!granted) {
                        throw Exception("failed to get permission from recoverable security exception", ex)
                    }

                    return deleteSingle(context, contentAddress)
                }
            }
        }

        // in theory, deleting via content resolver should remove the file on storage
        // in practice, the file may still be there afterward
        if (file.exists()) {
            Log.d(LOG_TAG, "delete file at path=$file")
            FileUtils.delete(file)
        } else if (uri.isFileScheme) {
            val uriFilePath = File(uri.path!!).path
            // URI and path both point to the same non-existent path
            if (uriFilePath == path) return
        }

        if (file.exists()) {
            Log.d(LOG_TAG, "delete document at path=$path")
            val df = StorageUtils.getDocumentFileForExistingFile(context, filePath = path, mediaUri = uri)
            if (df == null || !df.delete()) {
                throw Exception("failed to delete document with df=$df")
            }
        }

        if (contentExists(context, uri) && MediaStoreUriHelper.isMediaStoreContentUri(uri)) {
            // in theory, scanning an obsolete path should remove the entry from the Media Store
            // in practice, the entry may still be there afterward
            MediaStoreImageProvider.scanObsoletePath(context, uri, path, mimeType)
        }
    }

    suspend fun moveMultiple(
        context: Context,
        copy: Boolean,
        nameConflictStrategy: NameConflictStrategy,
        entriesByTargetDir: Map<String, List<AvesEntry>>,
        isCancelledOp: CancelCheck,
        callback: ImageOpCallback,
    ) {
        entriesByTargetDir.forEach { kv ->
            val targetDir = kv.key
            val entries = kv.value

            for (entry in entries) {
                val mimeType = entry.mimeType
                val trashed = entry.trashed

                val sourceUri = entry.uri
                val sourcePath = entry.storagePath

                var desiredName: String? = null
                if (trashed) {
                    entry.path?.let { desiredName = File(it).name }
                }

                val result: FieldMap = hashMapOf(
                    "uri" to sourceUri.toString(),
                    "success" to false,
                )

                try {
                    val newFields = if (isCancelledOp()) {
                        skippedFieldMap
                    } else {
                        val toBin = targetDir == StorageUtils.TRASH_PATH_PLACEHOLDER

                        val sourceFile = if (sourcePath != null) File(sourcePath) else null
                        if (sourceFile != null && !sourceFile.exists() && toBin) {
                            deleteSingle(context, ContentAddress(mimeType = mimeType, uri = sourceUri, path = sourcePath, pageId = null))
                            deletedFieldMap
                        } else {
                            var effectiveTargetDirPath = targetDir
                            if (toBin) {
                                // trash directory should be on the same storage volume as the entry
                                val trashDir = StorageUtils.trashDirFor(context, sourcePath ?: StorageUtils.getPrimaryVolumePath(context))
                                if (trashDir == null) {
                                    callback.onFailure(Exception("failed to find trash dir for path=$sourcePath"))
                                    return
                                }
                                effectiveTargetDirPath = trashDir.path
                            }
                            effectiveTargetDirPath = ensureTrailingSeparator(effectiveTargetDirPath)

                            val movedFieldMap = moveSingle(
                                context = context,
                                sourceFile = sourceFile,
                                sourceUri = sourceUri,
                                targetDirPath = effectiveTargetDirPath,
                                desiredName = desiredName ?: sourceFile?.name ?: sourceUri.lastPathSegment ?: createTimeStampFileName(),
                                nameConflictStrategy = nameConflictStrategy,
                                mimeType = mimeType,
                                copy = copy,
                                toBin = toBin,
                            )
                            movedFieldMap
                        }
                    }
                    result["newFields"] = newFields
                    result["success"] = true
                } catch (ex: Exception) {
                    Log.w(LOG_TAG, "failed to move to targetDir=$targetDir entry with sourcePath=$sourcePath", ex)
                }
                callback.onSuccess(result)
            }
        }
    }

    // on API 30 we cannot get SAF access granted directly to a volume root from its document tree,
    // but it is still less constraining to use tree document files than to rely on the Media Store
    //
    // Relying on `DocumentFile`, we can create an item via `DocumentFile.createFile()`, but:
    // - we need to scan the file to get the Media Store content URI
    // - the underlying document provider controls the new file name
    //
    // Relying on the Media Store, we can create an item via `ContentResolver.insert()`
    // with a path, and retrieve its content URI, but:
    // - the Media Store isolates content by storage volume (e.g. `MediaStore.Images.Media.getContentUri(volumeName)`)
    // - the Media Store volume name is not the same as the `StorageVolume` UUID (cf `StorageVolume.getMediaStoreVolumeName()`)
    // - inserting on a removable volume works on API 29, but not on older ones
    // - there is no documentation regarding support for usage with removable storage
    // - the Media Store only allows inserting in specific primary directories ("DCIM", "Pictures") when using scoped storage
    private suspend fun moveSingle(
        context: Context,
        sourceFile: File?,
        sourceUri: Uri,
        targetDirPath: String,
        desiredName: String,
        nameConflictStrategy: NameConflictStrategy,
        mimeType: String,
        copy: Boolean,
        toBin: Boolean,
    ): FieldMap {
        val sourcePath = sourceFile?.path
        val sourceExtension = sourceFile?.extension
        val sourceDirPath = sourceFile?.parent?.let { ensureTrailingSeparator(it) }
        if (sourceDirPath == targetDirPath && !(copy && nameConflictStrategy == NameConflictStrategy.RENAME)) {
            // nothing to do unless it is a renamed copy
            return skippedFieldMap
        }

        if (sourceFile != null && !sourceFile.exists()) {
            throw Exception("failed to move file because it is missing at path=$sourcePath")
        }

        val desiredNameWithoutExtension = desiredName.substringBeforeLast(".")
        val resolution = resolveTargetFileNameWithoutExtension(
            context = context,
            dir = targetDirPath,
            desiredNameWithoutExtension = desiredNameWithoutExtension,
            mimeType = mimeType,
            defaultExtension = sourceExtension,
            conflictStrategy = nameConflictStrategy,
        )
        val targetNameWithoutExtension = resolution.nameWithoutExtension ?: return skippedFieldMap
        val targetFile = File(targetDirPath, "$targetNameWithoutExtension.$sourceExtension")

        var moveApi: StorageApi? = null

        if (sourceDirPath != null) {
            val sourceEditionApi = PermissionManager.getStorageEditionApis(
                context = context,
                dirPaths = listOf(ensureTrailingSeparator(sourceDirPath)),
                insertion = false,
            ).values.firstOrNull()?.firstOrNull()
                ?: throw Exception("failed to find API for edition in dir=$targetDirPath")

            val targetEditionApi = PermissionManager.getStorageEditionApis(
                context = context,
                dirPaths = listOf(ensureTrailingSeparator(targetDirPath)),
                insertion = true,
            ).values.firstOrNull()?.firstOrNull()
                ?: throw Exception("failed to find API for insertion in dir=$targetDirPath")

            if (sourceEditionApi == targetEditionApi && sourceEditionApi == StorageApi.MEDIA_STORE) {
                // Media Store tables are segregated by storage volume,
                // so the API does not allow moving a file to a different volume
                if (!copy && getVolumePath(context, sourceFile.path) == getVolumePath(context, targetFile.path)) {
                    // when moving via the Media Store API, the primary directory of the target is constrained according to the content URI:
                    // - for `content://media/XXXX/images/media/`, allowed directories are [DCIM, Pictures]
                    // - for `content://media/XXXX/video/media/`, allowed directories are [DCIM, Movies, Pictures]
                    if (MediaStorePermissions.canMoveToPath(context = context, mimeType = mimeType, targetDirPath = targetDirPath)) {
                        moveApi = StorageApi.MEDIA_STORE
                    }
                }
            }

            if (sourceEditionApi == targetEditionApi && sourceEditionApi == StorageApi.FILE) {
                moveApi = StorageApi.FILE
            }

            // according to https://developer.android.com/training/data-storage/shared/media#direct-file-paths
            // direct file access is possible on Android 11 if Media Store permissions are granted
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                if (setOf(StorageApi.FILE, StorageApi.MEDIA_STORE).containsAll(setOf(sourceEditionApi, targetEditionApi))) {
                    // in practice moving files sometimes fail (e.g. from SD Pictures dir to SD app bin dir),
                    // so we only use this direct access for file copy
                    if (copy) {
                        moveApi = StorageApi.FILE
                    }
                }
            }
        }

        val beforeMove = System.nanoTime()
        val effectiveTargetPath = when (moveApi) {
            StorageApi.FILE -> {
                FileImageProvider.move(
                    sourceFile = sourceFile!!,
                    targetFile = targetFile,
                    copy = copy,
                )
            }

            StorageApi.MEDIA_STORE -> {
                MediaStoreImageProvider.move(
                    context = context,
                    mimeType = mimeType,
                    mediaUri = sourceUri,
                    sourceFile = sourceFile!!,
                    targetFile = targetFile,
                )
            }

            // TODO TLAD review `DocumentsContract.moveDocument` viability
            // Regarding SAF move/copy:
            // - `DocumentsContract.moveDocument()` needs `sourceParentDocumentUri`, which could be different for each entry
            // - `DocumentsContract.copyDocument()` yields "Unsupported call: android:copyDocument"
            // when used with entry URI as `sourceDocumentUri`, and targetDirDocFile URI as `targetParentDocumentUri`

            else -> {
                Log.d(LOG_TAG, "move doc at uri=$sourceUri")
                // always copy, even for move, then delete if necessary
                val targetPath = createSingle(
                    context = context,
                    mimeType = mimeType,
                    targetDir = targetDirPath,
                    targetNameWithoutExtension = targetNameWithoutExtension,
                    defaultExtension = sourceExtension,
                ) { output: OutputStream ->
                    try {
                        StorageUtils.openInputStream(context, sourceUri)?.use { input ->
                            input.copyTo(output)
                        }
                    } catch (ex: SyncFailedException) {
                        // The copied file is synced after writing, but it consistently fails in some cases
                        // (e.g. copying to SD card on Xiaomi 2201117PG with Android 11).
                        // It seems this failure can be safely ignored, as the new file is complete.
                        Log.w(LOG_TAG, "sync failure after copying from uri=$sourceUri, path=$sourcePath to targetDir=$targetDirPath", ex)
                    }
                }

                if (!copy) {
                    // delete original entry
                    try {
                        deleteSingle(context, ContentAddress(mimeType = mimeType, uri = sourceUri, path = sourcePath, pageId = null))
                    } catch (ex: Exception) {
                        Log.w(LOG_TAG, "failed to delete entry with path=$sourcePath", ex)
                    }
                }

                targetPath
            }
        } ?: throw Exception("failed to get target path")

        val afterMove = System.nanoTime()
        var targetSizeBytes = 0L
        try {
            targetSizeBytes = getFileSize(effectiveTargetPath)
        } catch (ex: Exception) {
            Log.w(LOG_TAG, "failed to get file size for path=$effectiveTargetPath", ex)
        }
        val durationMillis = (afterMove - beforeMove) / 1_000_000
        Log.d(LOG_TAG, "moved via $moveApi API ${targetSizeBytes}B in ${durationMillis}ms at ${if (durationMillis > 0) targetSizeBytes / durationMillis else Double.POSITIVE_INFINITY}KB/s")

        return if (toBin) {
            hashMapOf(
                EntryFields.TRASHED to true,
                EntryFields.TRASH_PATH to effectiveTargetPath,
            )
        } else {
            val fields = scanNewPath(context, effectiveTargetPath, mimeType)
            fields
        }
    }

    suspend fun renameMultiple(
        context: Context,
        entriesToNewName: Map<AvesEntry, String>,
        isCancelledOp: CancelCheck,
        callback: ImageOpCallback,
    ) {
        for ([entry, desiredName] in entriesToNewName) {
            val sourceUri = entry.uri
            val sourcePath = entry.path
            val mimeType = entry.mimeType

            val result: FieldMap = hashMapOf(
                "uri" to sourceUri.toString(),
                "success" to false,
            )

            if (sourcePath != null) {
                try {
                    var newFields: FieldMap = skippedFieldMap
                    if (!isCancelledOp()) {
                        val desiredNameWithoutExtension = desiredName.substringBeforeLast(".")

                        val oldFile = File(sourcePath)
                        if (oldFile.nameWithoutExtension != desiredNameWithoutExtension) {
                            val defaultExtension = oldFile.extension
                            oldFile.parent?.let { dir ->
                                val resolution = resolveTargetFileNameWithoutExtension(
                                    context = context,
                                    dir = dir,
                                    desiredNameWithoutExtension = desiredNameWithoutExtension,
                                    mimeType = mimeType,
                                    defaultExtension = defaultExtension,
                                    conflictStrategy = NameConflictStrategy.RENAME,
                                )
                                resolution.nameWithoutExtension?.let { targetNameWithoutExtension ->
                                    val targetFileName = "$targetNameWithoutExtension${extensionFor(mimeType, defaultExtension)}"
                                    val newFile = File(dir, targetFileName)
                                    if (oldFile != newFile) {
                                        newFields = renameSingle(
                                            context = context,
                                            mimeType = mimeType,
                                            oldMediaUri = sourceUri,
                                            oldPath = sourcePath,
                                            newFile = newFile,
                                        )
                                    }
                                }
                            }
                        }
                    }
                    result["newFields"] = newFields
                    result["success"] = true
                } catch (ex: Exception) {
                    Log.w(LOG_TAG, "failed to rename to newFileName=$desiredName entry with sourcePath=$sourcePath", ex)
                }
            }
            callback.onSuccess(result)
        }
    }

    open suspend fun renameSingle(
        context: Context,
        mimeType: String,
        oldMediaUri: Uri,
        oldPath: String,
        newFile: File,
    ): FieldMap {
        throw UnsupportedOperationException("`renameSingle` is not supported by this image provider")
    }

    suspend fun convertMultiple(
        context: Context,
        exportMimeType: String,
        targetDir: String,
        entries: List<AvesEntry>,
        targetDimension: String,
        lengthUnit: String,
        width: Int?,
        height: Int?,
        quality: Int,
        writeMetadata: Boolean,
        nameConflictStrategy: NameConflictStrategy,
        callback: ImageOpCallback,
    ) {
        if (!supportedExportMimeTypes.contains(exportMimeType)) {
            callback.onFailure(Exception("unsupported export MIME type=$exportMimeType"))
            return
        }

        for (entry in entries) {
            val sourceMimeType = entry.mimeType
            val sourceUri = entry.uri
            val sourcePath = entry.path
            val pageId = entry.pageId

            val result: FieldMap = hashMapOf(
                "uri" to sourceUri.toString(),
                "pageId" to pageId,
                "success" to false,
            )

            val targetWidth: Int
            val targetHeight: Int
            when (targetDimension) {
                "width" -> {
                    targetWidth = width!!
                    targetHeight = (targetWidth / entry.displayAspectRatio).roundToInt()
                }

                "height" -> {
                    targetHeight = height!!
                    targetWidth = (targetHeight * entry.displayAspectRatio).roundToInt()
                }

                else -> {
                    targetWidth = width!!
                    targetHeight = height!!
                }
            }

            try {
                val newFields = convertSingle(
                    context = context,
                    sourceEntry = entry,
                    targetDir = targetDir,
                    quality = quality,
                    lengthUnit = lengthUnit,
                    width = targetWidth,
                    height = targetHeight,
                    writeMetadata = writeMetadata,
                    nameConflictStrategy = nameConflictStrategy,
                    exportMimeType = if (isVideo(sourceMimeType)) sourceMimeType else exportMimeType,
                )
                result["newFields"] = newFields
                result["success"] = true
            } catch (ex: Exception) {
                Log.w(LOG_TAG, "failed to convert to targetDir=$targetDir entry with sourcePath=$sourcePath pageId=$pageId", ex)
            }
            callback.onSuccess(result)
        }
    }

    private suspend fun convertSingle(
        context: Context,
        sourceEntry: AvesEntry,
        targetDir: String,
        quality: Int,
        lengthUnit: String,
        width: Int,
        height: Int,
        writeMetadata: Boolean,
        nameConflictStrategy: NameConflictStrategy,
        exportMimeType: String,
    ): FieldMap {
        val sourceMimeType = sourceEntry.mimeType
        var sourceUri = sourceEntry.uri
        val sourcePath = sourceEntry.path
        val pageId = sourceEntry.pageId

        var desiredNameWithoutExtension = if (sourcePath != null) {
            val sourceFileName = File(sourcePath).name
            sourceFileName.substringBeforeLast(".")
        } else {
            sourceUri.lastPathSegment!!
        }
        if (pageId != null) {
            val page = if (sourceMimeType == MimeTypes.TIFF) pageId + 1 else pageId
            desiredNameWithoutExtension += "_${page.toString().padStart(3, '0')}"
        }

        // there is no benefit providing input extension
        // for known output MIME type
        val defaultExtension = null

        val resolution = resolveTargetFileNameWithoutExtension(
            context = context,
            dir = targetDir,
            desiredNameWithoutExtension = desiredNameWithoutExtension,
            mimeType = exportMimeType,
            defaultExtension = defaultExtension,
            conflictStrategy = nameConflictStrategy,
        )
        val targetNameWithoutExtension = resolution.nameWithoutExtension ?: return skippedFieldMap
        resolution.replacedFileCopy?.let { file ->
            // TODO TLAD only do this when the source is the file being replaced
            sourceUri = Uri.fromFile(file)
        }

        val targetMimeType: String
        val write: (OutputStream) -> Unit
        var target: FutureTarget<Bitmap>? = null
        try {
            if (isVideo(sourceMimeType)) {
                targetMimeType = sourceMimeType
                write = { output ->
                    StorageUtils.openInputStream(context, sourceUri)?.use { input ->
                        input.copyTo(output)
                    }
                }
            } else {
                var targetWidthPx: Int
                var targetHeightPx: Int
                when (lengthUnit) {
                    LENGTH_UNIT_PERCENT -> {
                        targetWidthPx = sourceEntry.displayWidth * width / 100
                        targetHeightPx = sourceEntry.displayHeight * height / 100
                    }

                    else -> {
                        targetWidthPx = width
                        targetHeightPx = height
                    }
                }

                val rotationDegrees = sourceEntry.rotationDegrees
                val needRotationAfterGlide = MimeTypes.needRotationAfterGlide(sourceMimeType, pageId)
                if (rotationDegrees != 0 && needRotationAfterGlide) {
                    targetWidthPx = targetHeightPx.also { targetHeightPx = targetWidthPx }
                }

                val sourceContentAddress = ContentAddress(mimeType = sourceMimeType, uri = sourceUri, path = sourcePath, pageId = pageId)

                target = Glide.with(context.applicationContext)
                    .asBitmap()
                    .apply(AvesAppGlideModule.uncachedFullImageOptions)
                    .load(AvesAppGlideModule.getModel(context, sourceContentAddress, sourceEntry.sizeBytes))
                    .submit(targetWidthPx, targetHeightPx)

                var bitmap = withContext(Dispatchers.IO) { target.get() }
                if (needRotationAfterGlide) {
                    bitmap = BitmapUtils.applyExifOrientation(context, bitmap, rotationDegrees, sourceEntry.isFlipped)
                }
                bitmap ?: throw Exception("failed to get image for $sourceContentAddress")

                targetMimeType = exportMimeType
                write = { output ->
                    if (exportMimeType == MimeTypes.BMP) {
                        BmpWriter.writeRGB24(bitmap, output)
                    } else {
                        val format = when (exportMimeType) {
                            MimeTypes.JPEG -> Bitmap.CompressFormat.JPEG
                            MimeTypes.PNG -> Bitmap.CompressFormat.PNG
                            MimeTypes.WEBP -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                if (quality == 100) {
                                    Bitmap.CompressFormat.WEBP_LOSSLESS
                                } else {
                                    Bitmap.CompressFormat.WEBP_LOSSY
                                }
                            } else {
                                @Suppress("DEPRECATION")
                                Bitmap.CompressFormat.WEBP
                            }

                            else -> throw Exception("unsupported export MIME type=$exportMimeType")
                        }
                        bitmap.compress(format, quality, output)
                    }
                }
            }

            val targetPath = createSingle(
                context = context,
                mimeType = targetMimeType,
                targetDir = targetDir,
                targetNameWithoutExtension = targetNameWithoutExtension,
                defaultExtension = defaultExtension,
                write = write,
            )

            val newFields = scanNewPath(context, targetPath, exportMimeType)
            val targetUri = (newFields[EntryFields.URI] as String).toUri()
            if (writeMetadata) {
                val targetContentAddress = ContentAddress(mimeType = targetMimeType, uri = targetUri, path = targetPath, pageId = null)
                copyMetadata(
                    context = context,
                    sourceMimeType = sourceMimeType,
                    sourceUri = sourceUri,
                    targetContentAddress = targetContentAddress,
                )

                // rescan, so that the Media Store has the updated size, etc.
                val completer = CompletableFuture<FieldMap>()
                val callback = object : ImageOpCallback {
                    override fun onSuccess(fields: FieldMap) {
                        completer.complete(fields)
                    }

                    override fun onFailure(throwable: Throwable) {
                        completer.completeExceptionally(throwable)
                    }
                }
                try {
                    scanPostMetadataEdit(context, targetContentAddress, newFields, callback)
                    completer.join()
                } catch (ex: Exception) {
                    Log.d(LOG_TAG, "failed to scan content after metadata copy", ex)
                }
            }

            return newFields
        } finally {
            // clearing Glide target should happen after effectively writing the bitmap
            Glide.with(context.applicationContext).clear(target)

            resolution.replacedFileCopy?.delete()
        }
    }

    private fun copyMetadata(
        context: Context,
        sourceMimeType: String,
        sourceUri: Uri,
        targetContentAddress: ContentAddress,
    ) {
        val targetMimeType = targetContentAddress.mimeType
        val targetUri = targetContentAddress.uri
        val targetPath = targetContentAddress.path ?: throw IllegalArgumentException("null path for $targetContentAddress")

        // copy original file to a temporary file for editing
        val editableFile = StorageUtils.createTempFile(context, targetUri, getFileSize(targetPath))

        // copy IPTC / XMP via PixyMeta
        PixyMetaHelper.copyIptcXmp(context, sourceMimeType, sourceUri, targetMimeType, targetUri, editableFile)

        // copy Exif via `ExifInterface`
        val exifData = HashMap<String, String?>()
        val skippedTags = listOf(
            ExifInterface.TAG_IMAGE_LENGTH,
            ExifInterface.TAG_IMAGE_WIDTH,
            ExifInterface.TAG_ORIENTATION,
            // Thumbnail Offset / Length
            ExifInterface.TAG_JPEG_INTERCHANGE_FORMAT,
            ExifInterface.TAG_JPEG_INTERCHANGE_FORMAT_LENGTH,
            // Exif Image Width / Height
            ExifInterface.TAG_PIXEL_X_DIMENSION,
            ExifInterface.TAG_PIXEL_Y_DIMENSION,
        )
        if (canReadWithExifInterface(sourceMimeType) && canEditExif(targetMimeType)) {
            StorageUtils.openInputStream(context, sourceUri)?.use { input ->
                ExifInterface(input).apply {
                    ExifInterfaceHelper.allTags.keys.filterNot { skippedTags.contains(it) }.filter { hasAttribute(it) }.forEach { tag ->
                        exifData[tag] = getAttribute(tag)
                    }
                }
            }
        }
        if (exifData.isNotEmpty()) {
            val exifInterface = ExifInterface(editableFile)
            exifData.entries.forEach { [tag, value] ->
                exifInterface.setAttribute(tag, value)
            }

            try {
                exifInterface.saveAttributes()
            } catch (ex: IOException) {
                throw ExifInterfaceException(ex)
            }
        }

        // copy the edited temporary file back to the original
        editableFile.copyTo(outputStream(context, targetContentAddress))
        editableFile.delete()
    }

    suspend fun captureFrame(
        context: Context,
        desiredNameWithoutExtension: String,
        exifFields: FieldMap,
        bytes: ByteArray,
        targetDir: String,
        nameConflictStrategy: NameConflictStrategy,
        callback: ImageOpCallback,
    ) {
        val captureMimeType = MimeTypes.JPEG

        // there is no benefit providing input extension
        // for known output MIME type
        val defaultExtension = null

        val resolution = try {
            resolveTargetFileNameWithoutExtension(
                context = context,
                dir = targetDir,
                desiredNameWithoutExtension = desiredNameWithoutExtension,
                mimeType = captureMimeType,
                defaultExtension = defaultExtension,
                conflictStrategy = nameConflictStrategy,
            )
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return
        }

        val targetNameWithoutExtension = resolution.nameWithoutExtension
        if (targetNameWithoutExtension == null) {
            // skip it
            callback.onSuccess(skippedFieldMap)
            return
        }

        val write: (OutputStream) -> Unit = { output ->
            if (exifFields.isEmpty()) {
                output.write(bytes)
            } else {
                val editableFile = StorageUtils.createTempFile(context, bytes)

                val exifInterface = ExifInterface(editableFile)

                val rotationDegrees = exifFields[Metadata.FIELD_ROTATION_DEGREES] as Int?
                if (rotationDegrees != null) {
                    // when the orientation is not defined, it returns `undefined (0)` instead of the orientation default value `normal (1)`
                    // in that case we explicitly set it to `normal` first
                    // because `ExifInterface` fails to rotate an image with undefined orientation
                    // as of androidx.exifinterface:exifinterface:1.3.0
                    val currentOrientation = exifInterface.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                    if (currentOrientation == ExifInterface.ORIENTATION_UNDEFINED) {
                        exifInterface.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
                    }
                    exifInterface.rotate(rotationDegrees)
                }

                val dateMillis = (exifFields["dateTimeMillis"] as Number?)?.toLong()
                val timeZoneOffsetMinutes = exifFields["timeZoneOffsetMinutes"] as Int?
                if (dateMillis != null) {
                    val dateString = ExifInterfaceHelper.formatDateTime(dateMillis, isUtc = timeZoneOffsetMinutes != null)
                    exifInterface.setAttribute(ExifInterface.TAG_DATETIME, dateString)
                    exifInterface.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, dateString)

                    val timeZoneString = if (timeZoneOffsetMinutes != null) {
                        TimeZones.format(timeZoneOffsetMinutes)
                    } else {
                        TimeZones.format(TimeZone.getDefault(), dateMillis)
                    }
                    exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME, timeZoneString)
                    exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL, timeZoneString)

                    val sub = dateMillis % 1000
                    if (sub > 0) {
                        val subString = sub.toString()
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME, subString)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME_ORIGINAL, subString)
                    }
                }

                val latitude = (exifFields["latitude"] as Number?)?.toDouble()
                val longitude = (exifFields["longitude"] as Number?)?.toDouble()
                if (latitude != null && longitude != null) {
                    exifInterface.setLatLong(latitude, longitude)
                }

                try {
                    exifInterface.saveAttributes()
                } catch (ex: IOException) {
                    throw ExifInterfaceException(ex)
                }

                // copy the edited temporary file back to the original
                editableFile.copyTo(output)
                editableFile.delete()
            }
        }

        try {
            val targetPath = createSingle(
                context = context,
                mimeType = captureMimeType,
                targetDir = targetDir,
                targetNameWithoutExtension = targetNameWithoutExtension,
                defaultExtension = defaultExtension,
                write = write,
            )
            val newFields = scanNewPath(context, targetPath, captureMimeType)
            callback.onSuccess(newFields)
        } catch (ex: Exception) {
            callback.onFailure(ex)
        }
    }

    fun createTimeStampFileName() = Date().time.toString()

    private fun sanitizeDesiredFileName(desiredName: String): String {
        var name = desiredName
        // prevent creating hidden files
        while (name.isNotEmpty() && name.startsWith(".")) {
            name = name.substring(1)
        }
        if (name.isEmpty()) {
            name = createTimeStampFileName()
        }
        return name
    }

    // returns available name to use, or `null` to skip it
    fun resolveTargetFileNameWithoutExtension(
        context: Context,
        dir: String,
        desiredNameWithoutExtension: String,
        mimeType: String,
        defaultExtension: String?,
        conflictStrategy: NameConflictStrategy,
    ): NameConflictResolution {
        val sanitizedNameWithoutExtension = sanitizeDesiredFileName(desiredNameWithoutExtension)
        var resolvedName: String? = sanitizedNameWithoutExtension
        var replacedFileCopy: File? = null

        val extension = extensionFor(mimeType, defaultExtension)
        val targetFile = File(dir, "$sanitizedNameWithoutExtension$extension")
        when (conflictStrategy) {
            NameConflictStrategy.RENAME -> {
                var nameWithoutExtension = sanitizedNameWithoutExtension
                var i = 0
                while (File(dir, "$nameWithoutExtension$extension").exists()) {
                    i++
                    nameWithoutExtension = "$sanitizedNameWithoutExtension ($i)"
                }
                resolvedName = nameWithoutExtension
            }

            NameConflictStrategy.REPLACE -> {
                if (targetFile.exists()) {
                    // move replaced file to temp storage
                    // so that it can be used as a source for conversion or metadata copy
                    replacedFileCopy = StorageUtils.createTempFile(context).apply {
                        targetFile.copyTo(outputStream())
                    }
                    deletePath(context, targetFile.path, mimeType)
                }
            }

            NameConflictStrategy.SKIP -> {
                if (targetFile.exists()) {
                    resolvedName = null
                }
            }
        }

        return NameConflictResolution(resolvedName, replacedFileCopy)
    }

    // editing may corrupt the file for various reasons,
    // making them undecodable by some decoders (including Android's and Chrome's)
    // even though `BitmapFactory` successfully decodes their bounds,
    // so we check whether decoding it with `ImageDecoder` throws an exception
    private fun ensureDecodable(mimeType: String, file: File) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && isMimeTypeSupported(mimeType)) {
            // `ImageDecoder` auto closes the source
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(file))
        } else if (getFileSize(file.path) == 0L) {
            throw Exception("empty file")
        }
    }

    private fun ensureDecodable(mimeType: String, context: Context, uri: Uri) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && isMimeTypeSupported(mimeType)) {
            // `ImageDecoder` auto closes the source
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri))
        }
    }

    private fun isMimeTypeSupported(mimeType: String): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || ImageDecoder.isMimeTypeSupported(mimeType)
    }

    private fun editExif(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        callback: ImageOpCallback,
        autoCorrectTrailerOffset: Boolean = true,
        trailerDiff: Int = 0,
        editImage: (exifInterface: ExifInterface) -> Unit,
        editTrailerVideo: (trailerVideoBytes: ByteArray?) -> ByteArray?,
    ): Boolean {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri

        if (!canEditExif(mimeType)) {
            callback.onFailure(UnsupportedOperationException("unsupported mimeType=$mimeType"))
            return false
        }

        try {
            // ensure content is decodable before editing
            ensureDecodable(mimeType, context, uri)
        } catch (ex: Exception) {
            val fileExists = contentAddress.path?.let { File(it).exists() } ?: false
            callback.onFailure(UndecodableContentException("failed to decode content before editing (exists at uri=${contentExists(context, uri)}, at path=$fileExists)", ex))
            return false
        }

        // prefer provided `sizeBytes` over file attribute, because the file size
        // may be temporary incorrect and not match results from `MediaScannerConnection`
        val originalFileSize = sizeBytes

        val trailerVideoSize: Long = MultiPage.getTrailerVideoSize(context, contentAddress, originalFileSize)?.let { it + trailerDiff } ?: 0
        val isTrailerVideoValid = trailerVideoSize > 0 && MultiPage.getTrailerVideoInfo(context, contentAddress, originalFileSize, trailerVideoSize) != null
        var trailerVideoBytes: ByteArray? = null
        val editableFile = try {
            if (isTrailerVideoValid) {
                // handle motion photo and embedded video separately
                val imageSize = (originalFileSize - trailerVideoSize).toInt()
                val videoByteSize = trailerVideoSize.toInt()
                trailerVideoBytes = ByteArray(videoByteSize)

                val input = StorageUtils.openInputStream(context, uri)
                input ?: throw Exception("failed to open input stream from $contentAddress")

                val imageBytes = ByteArray(imageSize)
                input.read(imageBytes, 0, imageSize)
                input.read(trailerVideoBytes, 0, videoByteSize)

                // copy only the image to a temporary file for editing
                // video will be appended after metadata modification
                StorageUtils.createTempFile(context, imageBytes)
            } else {
                // copy original file to a temporary file for editing
                StorageUtils.createTempFile(context, uri, originalFileSize)
            }
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return false
        }

        try {
            // ensure file is decodable before editing
            ensureDecodable(mimeType, editableFile)
        } catch (ex: Exception) {
            val sourceContentSize = context.queryContentPropValue(contentAddress.uri, contentAddress.mimeType, OpenableColumns.SIZE)
            val sourceFileSize = contentAddress.path?.let { File(it) }?.let { if (it.exists()) it.length() else null }
            val editableFileSize = editableFile.let { if (it.exists()) it.length() else null }
            callback.onFailure(UndecodableCopyException("failed to decode editable file before editing (sourceContentSize=$sourceContentSize, sourceFileSize=$sourceFileSize, editableFileSize=$editableFileSize, trailerVideoSize=$trailerVideoSize)", ex))
            return false
        }

        try {
            editImage(ExifInterface(editableFile))

            val editableFilePath = editableFile.path
            val editableFileSizeBytes = getFileSize(editableFilePath)
            if (editableFileSizeBytes == 0L) {
                callback.onFailure(Exception("editing Exif yielded an empty file"))
                return false
            }

            val editedMimeType = MetadataExtractorHelper.readMimeType(
                context = context,
                mimeType = mimeType,
                uri = Uri.fromFile(editableFile),
                path = editableFilePath,
                sizeBytes = editableFileSizeBytes,
            )
            if (editedMimeType != mimeType) {
                throw Exception("editing Exif changes mimeType=$mimeType -> $editedMimeType for $contentAddress")
            }

            // ensure file is decodable after editing
            ensureDecodable(mimeType, editableFile)

            trailerVideoBytes = editTrailerVideo(trailerVideoBytes)
            if (trailerVideoBytes != null) {
                // append trailer video, if any
                editableFile.appendBytes(trailerVideoBytes)
            }

            // copy the edited temporary file back to the original
            editableFile.copyTo(outputStream(context, contentAddress))

            if (autoCorrectTrailerOffset && !checkTrailerOffset(
                    context = context,
                    contentAddress = contentAddress,
                    sizeBytes = sizeBytes,
                    originalTrailerOffset = trailerVideoSize,
                    editedTrailerOffset = trailerVideoBytes?.size?.toLong(),
                    editedFile = editableFile,
                    callback = callback,
                )
            ) {
                return false
            }
            editableFile.delete()
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return false
        }

        return true
    }

    private fun editIptc(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        callback: ImageOpCallback,
        autoCorrectTrailerOffset: Boolean = true,
        trailerDiff: Int = 0,
        iptc: List<FieldMap>?,
    ): Boolean {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri

        if (!canEditIptc(mimeType)) {
            callback.onFailure(UnsupportedOperationException("unsupported mimeType=$mimeType"))
            return false
        }

        // prefer provided `sizeBytes` over file attribute, because the file size
        // may be temporary incorrect and not match results from `MediaScannerConnection`
        val originalFileSize = sizeBytes

        val trailerVideoSize: Long = MultiPage.getTrailerVideoSize(context, contentAddress, originalFileSize)?.let { it + trailerDiff } ?: 0
        val isTrailerVideoValid = trailerVideoSize > 0 && MultiPage.getTrailerVideoInfo(context, contentAddress, originalFileSize, trailerVideoSize) != null
        var trailerVideoBytes: ByteArray? = null
        val editableFile = try {
            if (isTrailerVideoValid) {
                // handle motion photo and embedded video separately
                val imageSize = (originalFileSize - trailerVideoSize).toInt()
                val videoByteSize = trailerVideoSize.toInt()
                trailerVideoBytes = ByteArray(videoByteSize)

                val input = StorageUtils.openInputStream(context, uri)
                input ?: throw Exception("failed to open input stream from $contentAddress")

                val imageBytes = ByteArray(imageSize)
                input.read(imageBytes, 0, imageSize)
                input.read(trailerVideoBytes, 0, videoByteSize)

                // copy only the image to a temporary file for editing
                // video will be appended after metadata modification
                StorageUtils.createTempFile(context, imageBytes)
            } else {
                // copy original file to a temporary file for editing
                StorageUtils.createTempFile(context, uri, originalFileSize)
            }
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return false
        }

        try {
            editableFile.outputStream().use { output ->
                // reopen input to read from start
                StorageUtils.openInputStream(context, uri)?.use { input ->
                    when {
                        iptc != null ->
                            PixyMetaHelper.setIptc(input, output, iptc)

                        canRemoveMetadata(mimeType) ->
                            PixyMetaHelper.removeMetadata(input, output, setOf(TYPE_IPTC))

                        else -> {
                            Log.w(LOG_TAG, "setting empty IPTC for mimeType=$mimeType")
                            PixyMetaHelper.setIptc(input, output, null)
                        }
                    }
                }
            }

            if (getFileSize(editableFile.path) == 0L) {
                callback.onFailure(Exception("editing IPTC yielded an empty file"))
                return false
            }

            if (trailerVideoBytes != null) {
                // append trailer video, if any
                editableFile.appendBytes(trailerVideoBytes)
            }

            // copy the edited temporary file back to the original
            editableFile.copyTo(outputStream(context, contentAddress))

            if (autoCorrectTrailerOffset && !checkTrailerOffset(
                    context = context,
                    contentAddress = contentAddress,
                    sizeBytes = sizeBytes,
                    originalTrailerOffset = trailerVideoSize,
                    editedTrailerOffset = trailerVideoBytes?.size?.toLong(),
                    editedFile = editableFile,
                    callback = callback,
                )
            ) {
                return false
            }
            editableFile.delete()
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return false
        }

        return true
    }

    private fun editMp4Metadata(
        context: Context,
        contentAddress: ContentAddress,
        callback: ImageOpCallback,
        fieldsToEdit: Map<String, String?>,
        newFields: FieldMap,
    ): Boolean {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri

        if (mimeType != MimeTypes.MP4) {
            callback.onFailure(UnsupportedOperationException("unsupported mimeType=$mimeType"))
            return false
        }

        try {
            val edits = Mp4ParserHelper.computeEdits(context, uri) { isoFile ->
                fieldsToEdit.forEach { kv ->
                    val tag = kv.key
                    val value = kv.value
                    when (tag) {
                        Metadata.FIELD_GPS_COORDINATES -> isoFile.updateLocation(value)
                        Metadata.FIELD_ROTATION_DEGREES -> {
                            val degrees = value?.toIntOrNull() ?: throw Exception("failed because of invalid rotation=$value")
                            if (isoFile.updateRotation(degrees)) {
                                newFields["rotationDegrees"] = degrees
                            }
                        }

                        Metadata.FIELD_XMP -> isoFile.updateXmp(value)
                    }
                }
            }

            val pfd = StorageUtils.openOutputFileDescriptor(
                context = context,
                contentAddress = contentAddress,
                // do not truncate with "t"
                // "w" is enough on API 29+, but it will yield an empty file on API <29
                // so "r" is necessary for backward compatibility
                mode = "rw",
            ) ?: throw FileDescriptorException("failed to open output file descriptor for $contentAddress")
            pfd.use {
                FileOutputStream(it.fileDescriptor).use { outputStream ->
                    outputStream.channel.use { outputChannel ->
                        edits.forEach { [offset, bytes] ->
                            bytes.inputStream().use { inputStream ->
                                Channels.newChannel(inputStream).use { inputChannel ->
                                    outputChannel.transferFrom(inputChannel, offset, bytes.size.toLong())
                                }
                            }
                        }
                    }
                }
            }
        } catch (ex: NoClassDefFoundError) {
            callback.onFailure(ex)
            return false
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return false
        }

        return true
    }

    // provide `editCoreXmp` to modify existing core XMP,
    // or provide `coreXmp` and `extendedXmp` to set them
    private fun editXmp(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        callback: ImageOpCallback,
        autoCorrectTrailerOffset: Boolean = true,
        trailerDiff: Long = 0L,
        coreXmp: String? = null,
        extendedXmp: String? = null,
        editCoreXmp: ((xmp: String) -> String)? = null,
    ): Boolean {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri

        if (!canEditXmp(mimeType)) {
            callback.onFailure(UnsupportedOperationException("unsupported mimeType=$mimeType"))
            return false
        }

        try {
            // ensure content is decodable before editing
            ensureDecodable(mimeType, context, uri)
        } catch (ex: Exception) {
            val fileExists = contentAddress.path?.let { File(it).exists() } ?: false
            callback.onFailure(UndecodableContentException("failed to decode content before editing (exists at uri=${contentExists(context, uri)}, at path=$fileExists)", ex))
            return false
        }

        if (mimeType == MimeTypes.MP4) {
            return editMp4Metadata(
                context = context,
                contentAddress = contentAddress,
                callback = callback,
                fieldsToEdit = mapOf(Metadata.FIELD_XMP to coreXmp),
                newFields = hashMapOf(),
            )
        }

        // prefer provided `sizeBytes` over file attribute, because the file size
        // may be temporary incorrect and not match results from `MediaScannerConnection`
        val originalFileSize = sizeBytes

        val trailerVideoSize = MultiPage.getTrailerVideoSize(context, contentAddress, originalFileSize)?.let { it.toInt() + trailerDiff } ?: 0
        val editableFile = StorageUtils.createTempFile(context).apply {
            try {
                editXmpWithPixy(
                    context = context,
                    contentAddress = contentAddress,
                    coreXmp = coreXmp,
                    extendedXmp = extendedXmp,
                    editCoreXmp = editCoreXmp,
                    editableFile = this
                )
            } catch (ex: Exception) {
                callback.onFailure(ex)
                return false
            }
        }
        val editedContentAddress = ContentAddress(mimeType = mimeType, uri = Uri.fromFile(editableFile), path = editableFile.path, pageId = null)

        // ensure file is decodable after editing
        ensureDecodable(mimeType, editableFile)

        val editedFileSize = getFileSize(editableFile.path)
        val sourceMetadataErrors = getMetadataErrors(context, contentAddress, sizeBytes = editedFileSize)
        val editedMetadataErrors = getMetadataErrors(context, editedContentAddress, sizeBytes = editedFileSize)
        if (editedMetadataErrors.subtract(sourceMetadataErrors).isNotEmpty()) {
            callback.onFailure(Exception("editing XMP yielded new metadata errors"))
            return false
        }

        try {
            // copy the edited temporary file back to the original
            editableFile.copyTo(outputStream(context, contentAddress))

            if (autoCorrectTrailerOffset && !checkTrailerOffset(
                    context = context,
                    contentAddress = contentAddress,
                    sizeBytes = sizeBytes,
                    originalTrailerOffset = trailerVideoSize,
                    editedTrailerOffset = trailerVideoSize,
                    editedFile = editableFile,
                    callback = callback,
                )
            ) {
                return false
            }
            editableFile.delete()
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return false
        }

        return true
    }

    private fun editXmpWithPixy(
        context: Context,
        contentAddress: ContentAddress,
        coreXmp: String?,
        extendedXmp: String?,
        editCoreXmp: ((xmp: String) -> String)?,
        editableFile: File
    ) {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri

        var editedXmpString = coreXmp
        var editedExtendedXmp = extendedXmp
        if (editCoreXmp != null) {
            val pixyXmp = StorageUtils.openInputStream(context, uri)?.use { input -> PixyMetaHelper.getXmp(input) }
            if (pixyXmp != null) {
                editedXmpString = editCoreXmp(pixyXmp.xmpDocString())
                if (pixyXmp.hasExtendedXmp()) {
                    editedExtendedXmp = pixyXmp.extendedXmpDocString()
                }
            }
        }

        editableFile.outputStream().use { output ->
            // reopen input to read from start
            StorageUtils.openInputStream(context, uri)?.use { input ->
                if (editedXmpString != null) {
                    if (editedExtendedXmp != null && mimeType != MimeTypes.JPEG) {
                        Log.w(LOG_TAG, "extended XMP is not supported by mimeType=$mimeType")
                        PixyMetaHelper.setXmp(input, output, editedXmpString, null)
                    } else {
                        PixyMetaHelper.setXmp(input, output, editedXmpString, editedExtendedXmp)
                    }
                } else if (canRemoveMetadata(mimeType)) {
                    PixyMetaHelper.removeMetadata(input, output, setOf(TYPE_XMP))
                } else {
                    Log.w(LOG_TAG, "setting empty XMP for mimeType=$mimeType")
                    PixyMetaHelper.setXmp(input, output, null, null)
                }
            }
        }
    }

    fun getMetadataErrors(context: Context, contentAddress: ContentAddress, sizeBytes: Long): Set<String> {
        if (canReadWithMetadataExtractor(contentAddress.mimeType)) {
            try {
                Metadata.openSafeInputStream(context, contentAddress, sizeBytes)?.use { input ->
                    val metadata = MetadataExtractorHelper.safeRead(input, sizeBytes, contentAddress.path, SafeXmpReader.MINIMAL_PARSE_OPTIONS)
                    return metadata.directories.filter { it.hasErrors() }.map { "${it.name}-${it.errors}" }.toSet()
                }
            } catch (ex: Exception) {
                Log.w(LOG_TAG, "failed to check whether metadata has errors", ex)
            } catch (ex: NoClassDefFoundError) {
                Log.w(LOG_TAG, "failed to check whether metadata has errors", ex)
            } catch (ex: AssertionError) {
                Log.w(LOG_TAG, "failed to check whether metadata has errors", ex)
            }
        }
        return HashSet()
    }

    // A few bytes are sometimes appended when writing to a document output stream.
    // In that case, we need to adjust the trailer video offset accordingly and rewrite the file.
    // returns whether the file at `path` is fine
    private fun checkTrailerOffset(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        originalTrailerOffset: Long,
        editedTrailerOffset: Long?,
        editedFile: File,
        callback: ImageOpCallback,
    ): Boolean {
        if (originalTrailerOffset == 0L) return true

        val path = contentAddress.path ?: throw IllegalArgumentException("null path for $contentAddress")

        val expectedLength = getFileSize(editedFile.path)
        val actualLength = getFileSize(path)
        val fileSizeDiff = (actualLength - expectedLength).toInt()
        if (fileSizeDiff != 0) {
            Log.w(
                LOG_TAG, "Edited file length=$expectedLength does not match final document file length=$actualLength. " +
                        "We need to edit XMP to adjust trailer video offset by $fileSizeDiff bytes."
            )
        }

        val trailerOffset = editedTrailerOffset ?: originalTrailerOffset
        val trailerSizeDiff = trailerOffset - originalTrailerOffset
        if (trailerSizeDiff != 0L) {
            Log.w(
                LOG_TAG, "Edited trailer size changed from=$originalTrailerOffset to=$editedTrailerOffset " +
                        "We need to edit XMP to adjust trailer video offset by $trailerSizeDiff bytes."
            )
        }

        val diff = fileSizeDiff + trailerSizeDiff
        if (diff == 0L) return true

        val newTrailerOffset = trailerOffset + fileSizeDiff
        return editXmp(
            context = context,
            contentAddress = contentAddress,
            sizeBytes = sizeBytes,
            callback = callback,
            trailerDiff = diff,
            editCoreXmp = { xmp ->
                GoogleXMP.updateTrailingVideoOffset(xmp, originalTrailerOffset, newTrailerOffset)
            },
        )
    }

    fun editTrailerVideo(
        context: Context,
        trailerVideoBytes: ByteArray,
        edit: (contentAddress: ContentAddress, callback: ImageOpCallback) -> Unit,
    ): ByteArray? {
        val editableFile = try {
            StorageUtils.createTempFile(context, trailerVideoBytes)
        } catch (ex: Exception) {
            Log.d(LOG_TAG, "failed to copy trailer video", ex)
            // skip
            return trailerVideoBytes
        }

        val trailerContentAddress = ContentAddress(mimeType = MimeTypes.MP4, uri = Uri.fromFile(editableFile), path = editableFile.path, pageId = null)
        val completer = CompletableFuture<FieldMap>()
        val trailerCallback = object : ImageOpCallback {
            override fun onSuccess(fields: FieldMap) {
                completer.complete(fields)
            }

            override fun onFailure(throwable: Throwable) {
                completer.completeExceptionally(throwable)
            }
        }
        try {
            edit(trailerContentAddress, trailerCallback)
            completer.join()
        } catch (ex: Exception) {
            Log.d(LOG_TAG, "failed to edit trailer video", ex)
            // skip
            return trailerVideoBytes
        }

        val baos = ByteArrayOutputStream()
        editableFile.copyTo(baos)
        return baos.toByteArray()
    }

    private fun addC2paManifest(
        context: Context,
        contentAddress: ContentAddress,
        c2paActions: List<String>,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return
        if (c2paActions.isEmpty()) return
        val path = contentAddress.path ?: return

        val signedFile: File?
        try {
            signedFile = C2paSigning.sign(
                context = context,
                contentAddress = contentAddress,
                title = File(path).name,
                actions = c2paActions
            )
        } catch (ex: Exception) {
            Log.w(LOG_TAG, "failed to sign $contentAddress", ex)
            return
        }

        if (signedFile == null) {
            Log.w(LOG_TAG, "failed to sign $contentAddress")
            return
        }

        val signedContentAddress = ContentAddress(mimeType = contentAddress.mimeType, uri = Uri.fromFile(signedFile), path = signedFile.path, pageId = null)
        val signedValidity = C2paReading.getValidity(context, signedContentAddress)
        // would be useless to add an invalid manifest
        if (!listOf(C2paValidity.VALID, C2paValidity.TRUSTED).contains(signedValidity)) return

        // copy the edited temporary file back to the original
        signedFile.copyTo(outputStream(context, contentAddress))
        signedFile.delete()
    }

    fun editOrientation(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        c2paActions: List<String>,
        op: ExifOrientationOp,
        callback: ImageOpCallback,
    ) {
        val newFields: FieldMap = hashMapOf()

        val success = if (contentAddress.mimeType == MimeTypes.MP4) {
            // a motion photo image part and video part may have different orientations,
            // so we should not get it from the entry, but fetch it from the part instead
            val retriever = StorageUtils.openMetadataRetriever(context, contentAddress) ?: return

            var currentRotationDegrees: Int? = null
            try {
                retriever.getSafeInt(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) { currentRotationDegrees = it }
            } catch (ex: Exception) {
                Log.w(LOG_TAG, "failed to get video rotation by MediaMetadataRetriever for $contentAddress", ex)
            } finally {
                // cannot rely on `MediaMetadataRetriever` being `AutoCloseable` on older APIs
                retriever.release()
            }
            currentRotationDegrees ?: return

            val rotationDegrees = (currentRotationDegrees + when (op) {
                ExifOrientationOp.ROTATE_CW -> 90
                ExifOrientationOp.ROTATE_CCW -> -90
                ExifOrientationOp.FLIP -> throw IllegalArgumentException()
            } + 360) % 360
            val fieldsToEdit = mapOf(
                Metadata.FIELD_ROTATION_DEGREES to rotationDegrees.toString(),
            )
            editMp4Metadata(context, contentAddress, callback, fieldsToEdit, newFields)
        } else {
            fun editImage(exifInterface: ExifInterface) {
                // when the orientation is not defined, it returns `undefined (0)` instead of the orientation default value `normal (1)`
                // in that case we explicitly set it to `normal` first
                // because `ExifInterface` fails to rotate an image with undefined orientation
                // as of androidx.exifinterface:exifinterface:1.3.0
                val currentOrientation = exifInterface.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                if (currentOrientation == ExifInterface.ORIENTATION_UNDEFINED) {
                    exifInterface.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
                }
                when (op) {
                    ExifOrientationOp.ROTATE_CW -> exifInterface.rotate(90)
                    ExifOrientationOp.ROTATE_CCW -> exifInterface.rotate(-90)
                    ExifOrientationOp.FLIP -> exifInterface.flipHorizontally()
                }

                try {
                    exifInterface.saveAttributes()
                } catch (ex: IOException) {
                    throw ExifInterfaceException(ex)
                }

                newFields["rotationDegrees"] = exifInterface.rotationDegrees
                newFields["isFlipped"] = exifInterface.isFlipped
            }

            fun editTrailerVideo(trailerVideoBytes: ByteArray?): ByteArray? {
                if (trailerVideoBytes == null) return null

                return editTrailerVideo(context, trailerVideoBytes) { contentAddress, callback ->
                    val sizeBytes = trailerVideoBytes.size.toLong()
                    editOrientation(
                        context = context,
                        contentAddress = contentAddress,
                        sizeBytes = sizeBytes,
                        c2paActions = c2paActions,
                        op = op,
                        callback = callback,
                    )
                }
            }

            editExif(context, contentAddress, sizeBytes, callback, editImage = ::editImage, editTrailerVideo = ::editTrailerVideo)
        }

        if (success) {
            addC2paManifest(context, contentAddress, c2paActions)
            scanPostMetadataEdit(context, contentAddress, newFields, callback)
        }
    }

    fun editExifDate(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        c2paActions: List<String>,
        dateMillis: Long?,
        timeZoneOffsetMinutes: Int?,
        shiftSeconds: Long?,
        fields: List<String>,
        callback: ImageOpCallback,
    ) {
        fun editImage(exifInterface: ExifInterface) {
            when {
                dateMillis != null -> {
                    // set
                    val dateString = ExifInterfaceHelper.formatDateTime(dateMillis, isUtc = timeZoneOffsetMinutes != null)
                    val subSec = dateMillis % 1000
                    val subSecString = if (subSec > 0) subSec.toString().padStart(3, '0') else null
                    val timeZoneString = if (timeZoneOffsetMinutes != null) {
                        TimeZones.format(timeZoneOffsetMinutes)
                    } else {
                        TimeZones.format(TimeZone.getDefault(), dateMillis)
                    }

                    if (fields.contains(ExifInterface.TAG_DATETIME)) {
                        exifInterface.setAttribute(ExifInterface.TAG_DATETIME, dateString)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME, subSecString)
                        exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME, timeZoneString)
                    }
                    if (fields.contains(ExifInterface.TAG_DATETIME_ORIGINAL)) {
                        exifInterface.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, dateString)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME_ORIGINAL, subSecString)
                        exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL, timeZoneString)
                    }
                    if (fields.contains(ExifInterface.TAG_DATETIME_DIGITIZED)) {
                        exifInterface.setAttribute(ExifInterface.TAG_DATETIME_DIGITIZED, dateString)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME_DIGITIZED, subSecString)
                        exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME_DIGITIZED, timeZoneString)
                    }
                    if (fields.contains(ExifInterface.TAG_GPS_DATESTAMP)) {
                        val date = Date(dateMillis)
                        exifInterface.setAttribute(ExifInterface.TAG_GPS_DATESTAMP, ExifInterfaceHelper.GPS_DATE_FORMAT.format(date))
                        exifInterface.setAttribute(ExifInterface.TAG_GPS_TIMESTAMP, ExifInterfaceHelper.GPS_TIME_FORMAT.format(date))
                    }
                }

                shiftSeconds != null -> {
                    // shift
                    val shiftMillis = shiftSeconds * 1000
                    listOf(
                        ExifInterface.TAG_DATETIME,
                        ExifInterface.TAG_DATETIME_ORIGINAL,
                        ExifInterface.TAG_DATETIME_DIGITIZED,
                    ).forEach { field ->
                        if (fields.contains(field)) {
                            val subSecTag = when (field) {
                                ExifInterface.TAG_DATETIME -> ExifInterface.TAG_SUBSEC_TIME
                                ExifInterface.TAG_DATETIME_DIGITIZED -> ExifInterface.TAG_SUBSEC_TIME_DIGITIZED
                                ExifInterface.TAG_DATETIME_ORIGINAL -> ExifInterface.TAG_SUBSEC_TIME_ORIGINAL
                                else -> null
                            }
                            val timeZoneTag = when (field) {
                                ExifInterface.TAG_DATETIME -> ExifInterface.TAG_OFFSET_TIME
                                ExifInterface.TAG_DATETIME_DIGITIZED -> ExifInterface.TAG_OFFSET_TIME_DIGITIZED
                                ExifInterface.TAG_DATETIME_ORIGINAL -> ExifInterface.TAG_OFFSET_TIME_ORIGINAL
                                else -> null
                            }
                            exifInterface.getSafeDateMillis(field, subSecTag, timeZoneTag) { date, offset ->
                                exifInterface.setAttribute(field, ExifInterfaceHelper.formatDateTime(date + shiftMillis, isUtc = offset != null))
                            }
                        }
                    }
                    if (fields.contains(ExifInterface.TAG_GPS_DATESTAMP)) {
                        exifInterface.gpsDateTime?.let { date ->
                            val shifted = date + shiftMillis - TimeZone.getDefault().rawOffset
                            exifInterface.setAttribute(ExifInterface.TAG_GPS_DATESTAMP, ExifInterfaceHelper.GPS_DATE_FORMAT.format(shifted))
                            exifInterface.setAttribute(ExifInterface.TAG_GPS_TIMESTAMP, ExifInterfaceHelper.GPS_TIME_FORMAT.format(shifted))
                        }
                    }
                }

                else -> {
                    // clear
                    if (fields.contains(ExifInterface.TAG_DATETIME)) {
                        exifInterface.setAttribute(ExifInterface.TAG_DATETIME, null)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME, null)
                        exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME, null)
                    }
                    if (fields.contains(ExifInterface.TAG_DATETIME_ORIGINAL)) {
                        exifInterface.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, null)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME_ORIGINAL, null)
                        exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL, null)
                    }
                    if (fields.contains(ExifInterface.TAG_DATETIME_DIGITIZED)) {
                        exifInterface.setAttribute(ExifInterface.TAG_DATETIME_DIGITIZED, null)
                        exifInterface.setAttribute(ExifInterface.TAG_SUBSEC_TIME_DIGITIZED, null)
                        exifInterface.setAttribute(ExifInterface.TAG_OFFSET_TIME_DIGITIZED, null)
                    }
                    if (fields.contains(ExifInterface.TAG_GPS_DATESTAMP)) {
                        exifInterface.setAttribute(ExifInterface.TAG_GPS_DATESTAMP, null)
                        exifInterface.setAttribute(ExifInterface.TAG_GPS_TIMESTAMP, null)
                    }
                }
            }

            try {
                exifInterface.saveAttributes()
            } catch (ex: IOException) {
                throw ExifInterfaceException(ex)
            }
        }

        fun editTrailerVideo(trailerVideoBytes: ByteArray?): ByteArray? {
            // do not edit trailer video
            return trailerVideoBytes
        }

        val success = editExif(context, contentAddress, sizeBytes, callback, editImage = ::editImage, editTrailerVideo = ::editTrailerVideo)

        if (success) {
            addC2paManifest(context, contentAddress, c2paActions)
            scanPostMetadataEdit(context, contentAddress, HashMap(), callback)
        }
    }

    fun editMetadata(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        c2paActions: List<String>,
        modifier: FieldMap,
        autoCorrectTrailerOffset: Boolean,
        callback: ImageOpCallback,
    ) {
        val newFields: FieldMap = hashMapOf()
        if (modifier.containsKey(TYPE_EXIF)) {
            val fieldsToEdit = HashMap<String, Any?>()
            (modifier[TYPE_EXIF] as Map<*, *>?)?.forEach {
                val tag = it.key as String?
                if (tag != null) {
                    fieldsToEdit[tag] = it.value
                }
            }
            if (fieldsToEdit.isNotEmpty()) {
                val modifiedDateTag = ExifInterface.TAG_DATETIME
                if (!fieldsToEdit.containsKey(modifiedDateTag)) {
                    val nowMillis = Clock.System.now().toEpochMilliseconds()
                    fieldsToEdit[modifiedDateTag] = ExifInterfaceHelper.formatDateTime(nowMillis, isUtc = true)
                    fieldsToEdit[ExifInterface.TAG_OFFSET_TIME] = TimeZones.format(TimeZones.currentOffsetMinutes)
                }
                fun editImage(exifInterface: ExifInterface) {
                    var setLocation = false
                    fieldsToEdit.forEach { kv ->
                        val tag = kv.key as String?
                        if (tag != null) {
                            val value = kv.value
                            if (value == null) {
                                // remove attribute
                                exifInterface.setAttribute(tag, null)
                            } else {
                                when (tag) {
                                    ExifInterface.TAG_GPS_LATITUDE,
                                    ExifInterface.TAG_GPS_LATITUDE_REF,
                                    ExifInterface.TAG_GPS_LONGITUDE,
                                    ExifInterface.TAG_GPS_LONGITUDE_REF -> {
                                        setLocation = true
                                    }

                                    else -> {
                                        if (value is String) {
                                            exifInterface.setAttribute(tag, value)
                                        } else {
                                            Log.w(LOG_TAG, "failed to set Exif attribute $tag because value=$value is not a string")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if (setLocation) {
                        val latAbs = (fieldsToEdit[ExifInterface.TAG_GPS_LATITUDE] as Number?)?.toDouble()
                        val latRef = fieldsToEdit[ExifInterface.TAG_GPS_LATITUDE_REF] as String?
                        val lngAbs = (fieldsToEdit[ExifInterface.TAG_GPS_LONGITUDE] as Number?)?.toDouble()
                        val lngRef = fieldsToEdit[ExifInterface.TAG_GPS_LONGITUDE_REF] as String?
                        if (latAbs != null && latRef != null && lngAbs != null && lngRef != null) {
                            val latitude = if (latRef == ExifInterface.LATITUDE_SOUTH) -latAbs else latAbs
                            val longitude = if (lngRef == ExifInterface.LONGITUDE_WEST) -lngAbs else lngAbs
                            exifInterface.setLatLong(latitude, longitude)
                        } else {
                            Log.w(LOG_TAG, "failed to set Exif location with latAbs=$latAbs, latRef=$latRef, lngAbs=$lngAbs, lngRef=$lngRef")
                        }
                    }

                    try {
                        exifInterface.saveAttributes()
                    } catch (ex: IOException) {
                        throw ExifInterfaceException(ex)
                    }
                }

                fun editTrailerVideo(trailerVideoBytes: ByteArray?): ByteArray? {
                    // do not edit trailer video
                    return trailerVideoBytes
                }

                if (!editExif(
                        context = context,
                        contentAddress = contentAddress,
                        sizeBytes = sizeBytes,
                        callback = callback,
                        autoCorrectTrailerOffset = autoCorrectTrailerOffset,
                        editImage = ::editImage,
                        editTrailerVideo = ::editTrailerVideo
                    )
                ) return
            }
        }

        if (modifier.containsKey(TYPE_IPTC)) {
            val iptc = (modifier[TYPE_IPTC] as List<*>?)?.filterIsInstance<FieldMap>()
            if (!editIptc(
                    context = context,
                    contentAddress = contentAddress,
                    sizeBytes = sizeBytes,
                    callback = callback,
                    autoCorrectTrailerOffset = autoCorrectTrailerOffset,
                    iptc = iptc,
                )
            ) return
        }

        if (modifier.containsKey(TYPE_MP4)) {
            @Suppress("unchecked_cast")
            val fieldsToEdit = modifier[TYPE_MP4] as Map<String, String?>?
            if (!fieldsToEdit.isNullOrEmpty()) {
                if (!editMp4Metadata(
                        context = context,
                        contentAddress = contentAddress,
                        callback = callback,
                        fieldsToEdit = fieldsToEdit,
                        newFields = newFields,
                    )
                ) return
            }
        }

        if (modifier.containsKey(TYPE_XMP)) {
            @Suppress("unchecked_cast")
            val xmp = modifier[TYPE_XMP] as Map<String, String?>?
            if (xmp != null) {
                val coreXmp = xmp["xmp"]
                val extendedXmp = xmp["extendedXmp"]
                if (!editXmp(
                        context = context,
                        contentAddress = contentAddress,
                        sizeBytes = sizeBytes,
                        callback = callback,
                        autoCorrectTrailerOffset = autoCorrectTrailerOffset,
                        coreXmp = coreXmp,
                        extendedXmp = extendedXmp,
                    )
                ) return
            }
        }

        addC2paManifest(context, contentAddress, c2paActions)
        scanPostMetadataEdit(context, contentAddress, newFields, callback)
    }

    fun removeTrailerVideo(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        c2paActions: List<String>,
        callback: ImageOpCallback,
    ) {
        val uri = contentAddress.uri

        // prefer provided `sizeBytes` over file attribute, because the file size
        // may be temporary incorrect and not match results from `MediaScannerConnection`
        val originalFileSize = sizeBytes

        val trailerVideoSize = MultiPage.getTrailerVideoSize(context, contentAddress, originalFileSize)
        if (trailerVideoSize == null) {
            callback.onFailure(Exception("failed to get trailer video size"))
            return
        }

        val isTrailerVideoValid = MultiPage.getTrailerVideoInfo(context, contentAddress, fileSize = originalFileSize, videoSize = trailerVideoSize) != null
        if (!isTrailerVideoValid) {
            callback.onFailure(Exception("failed to open trailer video with size=$trailerVideoSize"))
            return
        }

        val editableFile = try {
            // partial copy
            StorageUtils.createTempFile(context, uri, originalFileSize - trailerVideoSize)
        } catch (ex: Exception) {
            Log.d(LOG_TAG, "failed to remove trailer video", ex)
            callback.onFailure(ex)
            return
        }

        try {
            // copy the edited temporary file back to the original
            editableFile.copyTo(outputStream(context, contentAddress))
            editableFile.delete()
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return
        }

        addC2paManifest(context, contentAddress, c2paActions)
        scanPostMetadataEdit(context, contentAddress, HashMap(), callback)
    }

    fun removeMetadataTypes(
        context: Context,
        contentAddress: ContentAddress,
        sizeBytes: Long,
        c2paActions: List<String>,
        types: Set<String>,
        callback: ImageOpCallback,
    ) {
        val mimeType = contentAddress.mimeType
        val uri = contentAddress.uri

        if (!canRemoveMetadata(mimeType)) {
            callback.onFailure(UnsupportedOperationException("unsupported mimeType=$mimeType"))
            return
        }

        // prefer provided `sizeBytes` over file attribute, because the file size
        // may be temporary incorrect and not match results from `MediaScannerConnection`
        val originalFileSize = sizeBytes

        val trailerVideoSize = MultiPage.getTrailerVideoSize(context, contentAddress, originalFileSize) ?: 0
        val isTrailerVideoValid = trailerVideoSize > 0 && MultiPage.getTrailerVideoInfo(context, contentAddress, originalFileSize, trailerVideoSize) != null
        val editableFile = StorageUtils.createTempFile(context).apply {
            try {
                outputStream().use { output ->
                    // reopen input to read from start
                    StorageUtils.openInputStream(context, uri)?.use { input ->
                        PixyMetaHelper.removeMetadata(input, output, types)
                    }
                }
            } catch (ex: Exception) {
                Log.d(LOG_TAG, "failed to remove metadata", ex)
                callback.onFailure(ex)
                return
            }
        }

        if (getFileSize(editableFile.path) == 0L) {
            callback.onFailure(Exception("removing metadata yielded an empty file"))
            return
        }

        try {
            // copy the edited temporary file back to the original
            editableFile.copyTo(outputStream(context, contentAddress))

            if (!types.contains(TYPE_XMP) && isTrailerVideoValid && !checkTrailerOffset(
                    context = context,
                    contentAddress = contentAddress,
                    sizeBytes = sizeBytes,
                    originalTrailerOffset = trailerVideoSize,
                    editedTrailerOffset = trailerVideoSize,
                    editedFile = editableFile,
                    callback = callback,
                )
            ) {
                return
            }
            editableFile.delete()
        } catch (ex: Exception) {
            callback.onFailure(ex)
            return
        }

        addC2paManifest(context, contentAddress, c2paActions)
        scanPostMetadataEdit(context, contentAddress, HashMap(), callback)
    }

    private fun outputStream(context: Context, contentAddress: ContentAddress): OutputStream {
        // truncate is necessary when overwriting a longer file
        val mode = "wt"
        return if (MediaStorePermissions.canEdit(context, contentAddress)) {
            StorageUtils.openOutputStream(context, contentAddress, mode)
        } else {
            val path = contentAddress.path ?: throw IllegalArgumentException("null path for $contentAddress")

            val df = StorageUtils.getDocumentFileForExistingFile(context, filePath = path, mediaUri = contentAddress.uri)
            df ?: throw Exception("failed to get document file for $contentAddress")

            val documentUri = df.uri
            context.contentResolver.openOutputStream(documentUri, mode) ?: throw ContentProviderCrash(
                "failed to open output stream because provider recently crashed" +
                        ", from mode=$mode documentUri=$documentUri for $contentAddress"
            )
        }
    }

    interface ImageOpCallback {
        fun onSuccess(fields: FieldMap)
        fun onFailure(throwable: Throwable)
    }

    companion object {
        private val LOG_TAG = LogUtils.createTag<ImageProvider>()

        private const val LENGTH_UNIT_PERCENT = "percent"

        private val VALIDITY_CHECK_PROJECTION = arrayOf(BaseColumns._ID)

        val supportedExportMimeTypes = listOf(MimeTypes.BMP, MimeTypes.JPEG, MimeTypes.PNG, MimeTypes.WEBP)

        // used when skipping a move/creation op because the target file already exists
        val skippedFieldMap: HashMap<String, Any?> = hashMapOf("skipped" to true)

        // used when deleting instead of moving to bin because the target file no longer exists
        val deletedFieldMap: HashMap<String, Any?> = hashMapOf("deleted" to true)

        fun contentExists(context: Context, uri: Uri): Boolean {
            if (uri.isFileScheme) {
                return File(uri.path!!).exists()
            } else if (uri.isContentScheme) {
                var found = false
                try {
                    val cursor = context.contentResolver.query(uri, VALIDITY_CHECK_PROJECTION, null, null, null)
                    // make sure there is a single row and that it is readable
                    found = cursor != null && cursor.count == 1 && cursor.moveToFirst()
                    cursor?.close()
                } catch (ex: Exception) {
                    Log.e(LOG_TAG, "failed to query content at uri=$uri", ex)
                }
                return found
            } else {
                return false
            }
        }
    }
}

typealias CancelCheck = () -> Boolean
