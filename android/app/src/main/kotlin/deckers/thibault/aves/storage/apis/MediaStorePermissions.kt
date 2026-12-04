package deckers.thibault.aves.storage.apis

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Environment
import android.os.TransactionTooLargeException
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.net.toUri
import deckers.thibault.aves.MainActivity
import deckers.thibault.aves.model.ContentAddress
import deckers.thibault.aves.model.provider.ImageProvider.Companion.contentExists
import deckers.thibault.aves.storage.PathSegments
import deckers.thibault.aves.storage.PermissionManager
import deckers.thibault.aves.storage.StorageUtils
import deckers.thibault.aves.utils.ContextUtils.queryContentPropValue
import deckers.thibault.aves.utils.LogUtils
import deckers.thibault.aves.utils.MimeTypes
import java.util.Locale
import java.util.concurrent.CompletableFuture

object MediaStorePermissions : StoragePermissions {
    private val LOG_TAG = LogUtils.createTag<MediaStorePermissions>()
    private const val INVALID_URI_EXCEPTION_MESSAGE_PREFIX = "Invalid Uri: "
    private val INSERTION_PRIMARY_DIRS_LOWER = listOf(
        Environment.DIRECTORY_DCIM,
        Environment.DIRECTORY_DOWNLOADS,
        Environment.DIRECTORY_PICTURES,
    ).map { it.lowercase(Locale.ROOT) }.toList()

    private val IMAGES_PRIMARY_DIRS_LOWER = listOf(
        Environment.DIRECTORY_DCIM,
        Environment.DIRECTORY_PICTURES,
    ).map { it.lowercase(Locale.ROOT) }.toList()

    private val VIDEOS_PRIMARY_DIRS_LOWER = listOf(
        Environment.DIRECTORY_DCIM,
        Environment.DIRECTORY_MOVIES,
        Environment.DIRECTORY_PICTURES,
    ).map { it.lowercase(Locale.ROOT) }.toList()

    fun canRequestBulkAccess(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
    }

    fun canRequestMediaManagement(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    }

    fun isMediaManagementGranted(context: Context): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && MediaStore.canManageMedia(context)
    }

    @RequiresApi(Build.VERSION_CODES.R)
    fun requestWriteAccess(activity: Activity, contentAddresses: List<ContentAddress>): Boolean {
        val safeUris = contentAddresses.map { StorageUtils.getSafeOutputUri(activity, it) }

        val todoUris = ArrayList<Uri>()
        val pid = Binder.getCallingPid()
        val uid = Binder.getCallingUid()
        val flags = Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // checking permissions with too many URIs will trigger a "large outgoing transaction"
            activity.checkUriPermissions(safeUris, pid, uid, flags)
        } else {
            safeUris.map { activity.checkUriPermission(it, pid, uid, flags) }.toIntArray()
        }.forEachIndexed { index, permission ->
            if (permission != PackageManager.PERMISSION_GRANTED) {
                todoUris.add(safeUris[index])
            }
        }

        // if a URI refers to nothing in the Media Store, the whole request will fail,
        // so we trim these beforehands, make the request with the valid URIs only,
        // and let file operation handle the broken URIs later
        val invalidUris = todoUris.filterNot { contentExists(activity, it) }.toSet()
        Log.w(LOG_TAG, "rejected ${invalidUris.size} invalid URIs=${invalidUris}")
        todoUris.removeAll(invalidUris)

        if (todoUris.isEmpty()) return true

        Log.i(LOG_TAG, "request write access to ${todoUris.size} uris")
        try {
            // creating a request with too many URIs will trigger a "large outgoing transaction"
            val intentSender = MediaStore.createWriteRequest(activity.contentResolver, safeUris).intentSender
            MainActivity.pendingPermissionCompleter = CompletableFuture<Boolean>()
            activity.startIntentSenderForResult(intentSender, MainActivity.SCOPED_STORAGE_PERMISSION_REQUEST, null, 0, 0, 0, null)
        } catch (ex: IllegalArgumentException) {
            val message = ex.message
            if (message == "URI list restricted to 2000 per request") {
                // hard-coded limit in Android source code
                throw TransactionTooLargeException(message)
            } else if (message != null && message.startsWith(INVALID_URI_EXCEPTION_MESSAGE_PREFIX)) {
                val invalidUri = message.substring(INVALID_URI_EXCEPTION_MESSAGE_PREFIX.length).toUri()
                val invalidAddress = contentAddresses.firstOrNull { it.uri == invalidUri }
                if (contentAddresses.contains(invalidAddress)) {
                    val retryAddresses = contentAddresses as? ArrayList ?: arrayListOf<ContentAddress>().apply { addAll(contentAddresses) }
                    retryAddresses.remove(invalidAddress)
                    Log.w(LOG_TAG, "retry request without invalid URI=$invalidUri")
                    return requestWriteAccess(activity, retryAddresses)
                }
            }
            throw ex
        }

        val granted = MainActivity.pendingPermissionCompleter!!.join()
        MainActivity.pendingPermissionCompleter = null

        return granted
    }

    fun canEdit(context: Context, contentAddress: ContentAddress): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return false
        }

        // check explicit grant
        val safeUri = StorageUtils.getSafeOutputUri(context, contentAddress)

        val pid = Binder.getCallingPid()
        val uid = Binder.getCallingUid()
        val flags = Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        val granted = context.checkUriPermission(safeUri, pid, uid, flags) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            return true
        }

        // check owner prop
        try {
            val ownerPackageName = context.queryContentPropValue(safeUri, contentAddress.mimeType, MediaStore.MediaColumns.OWNER_PACKAGE_NAME)
            return ownerPackageName == context.packageName
        } catch (ex: Exception) {
            Log.w(LOG_TAG, "failed to get owner package name for safeUri=$safeUri", ex)
        }

        return false
    }

    fun canMoveToPath(context: Context, mimeType: String, targetDirPath: String): Boolean {
        val primaryDir = PathSegments(context, targetDirPath).getPrimaryDir()?.lowercase(Locale.ROOT)
        return if (MimeTypes.isImage(mimeType)) {
            IMAGES_PRIMARY_DIRS_LOWER.contains(primaryDir)
        } else if (MimeTypes.isVideo(mimeType)) {
            VIDEOS_PRIMARY_DIRS_LOWER.contains(primaryDir)
        } else {
            false
        }
    }

    override fun canEditWithUserInteraction(context: Context, dirPath: String, insertion: Boolean): Boolean {
        if (!canRequestBulkAccess()) return false
        if (StorageUtils.isInAvesAppStorage(context, dirPath)) return false

        // items in app media storage directories can be edited or deleted via MediaStore,
        // but moving them out yields an `IllegalArgumentException`:
        // `Changing ownership from /storage/emulated/0/Android/media/{...} to {target directory} not allowed`
        if (StorageUtils.isInAppMediaStorage(context, dirPath)) return false

        if (insertion) {
            val segments = PathSegments(context, dirPath)
            val volumePath = segments.volumePath
            if (volumePath != null) {
                val volumeUserId = PermissionManager.getVolumeUserId(volumePath)
                val appUserId = PermissionManager.getAppUserId(context)
                if (volumeUserId != null && appUserId != null && volumeUserId != appUserId) {
                    // can only insert if the directory is in the same user space as the app
                    return false
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                // can only insert if the directory is one of the standard ones
                val primaryDirLower = segments.getPrimaryDir()?.lowercase(Locale.ROOT)
                return INSERTION_PRIMARY_DIRS_LOWER.contains(primaryDirLower)
            }
        }
        return true
    }
}