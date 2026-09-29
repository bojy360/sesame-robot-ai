package com.example.flutter_sesame

import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * `sesame/backup`: memory backups in a public folder (Documents/小蛛机器人,
 * or Download/小蛛机器人 via MediaStore) that survives uninstalling, and
 * handing a backup file to the Baidu Netdisk app. Same approach as
 * flutter_fit.
 */
class BackupChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "sesame/backup")

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getDirectory" -> result.success(directory().absolutePath)
                    "write" -> {
                        val fileName = call.argument<String>("fileName")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (fileName.isNullOrBlank() || bytes == null) {
                            result.error("invalid_backup", "备份内容无效", null)
                        } else {
                            result.success(write(fileName, bytes))
                        }
                    }
                    "list" -> result.success(list())
                    "read" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("invalid_path", "备份路径无效", null)
                        } else {
                            result.success(read(path))
                        }
                    }
                    "delete" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("invalid_path", "备份路径无效", null)
                        } else {
                            delete(path)
                            result.success(null)
                        }
                    }
                    "shareToBaidu" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("invalid_path", "备份文件路径无效", null)
                        } else {
                            result.success(shareToBaidu(path))
                        }
                    }
                    "openBaiduStore" -> {
                        openBaiduStore()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                Log.e(TAG, "Backup failed", error)
                result.error("backup_failed", error.localizedMessage ?: "备份失败", null)
            }
        }
    }

    fun dispose() = channel.setMethodCallHandler(null)

    private fun directory(): File {
        val documents = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
            FOLDER_NAME,
        )
        if (documents.exists() || documents.mkdirs()) return documents
        val downloads = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            FOLDER_NAME,
        )
        downloads.mkdirs()
        return downloads
    }

    private fun write(fileName: String, bytes: ByteArray): String {
        val name = uniqueFileName(fileName)
        val file = File(directory(), name)
        return try {
            file.parentFile?.mkdirs()
            file.writeBytes(bytes)
            file.absolutePath
        } catch (error: Exception) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) writeViaMediaStore(name, bytes) else throw error
        }
    }

    private fun list(): List<Map<String, Any?>> {
        val files = directory().listFiles { f -> f.isFile && f.name.endsWith(".json", true) }
            ?: emptyArray()
        if (files.isNotEmpty()) {
            return files.sortedByDescending { it.lastModified() }.map {
                mapOf(
                    "path" to it.absolutePath,
                    "fileName" to it.name,
                    "modifiedAtMs" to it.lastModified(),
                    "sizeBytes" to it.length(),
                )
            }
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) listViaMediaStore() else emptyList()
    }

    private fun read(path: String): ByteArray =
        if (path.startsWith("content:")) {
            activity.contentResolver.openInputStream(Uri.parse(path))?.use { it.readBytes() }
                ?: throw IllegalStateException("无法读取备份文件")
        } else {
            checkInFolder(File(path)).readBytes()
        }

    private fun delete(path: String) {
        if (path.startsWith("content:")) {
            activity.contentResolver.delete(Uri.parse(path), null, null)
            return
        }
        val file = checkInFolder(File(path))
        if (file.exists()) file.delete()
    }

    private fun checkInFolder(file: File): File {
        val canonical = file.canonicalFile
        val prefix = directory().canonicalFile.path + File.separator
        require(canonical.path.startsWith(prefix) && canonical.name.endsWith(".json", true)) {
            "只能访问${FOLDER_NAME}文件夹中的备份"
        }
        return canonical
    }

    private fun uniqueFileName(fileName: String): String {
        var candidate = fileName
        var index = 1
        while (File(directory(), candidate).exists()) {
            candidate = "${fileName.removeSuffix(".json")}_$index.json"
            index += 1
        }
        return candidate
    }

    private fun writeViaMediaStore(fileName: String, bytes: ByteArray): String {
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, "application/json")
            put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER_NAME")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val resolver = activity.contentResolver
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("无法创建备份文件")
        resolver.openOutputStream(uri).use { stream ->
            stream?.write(bytes) ?: throw IllegalStateException("无法写入备份文件")
        }
        values.clear()
        values.put(MediaStore.Downloads.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        return uri.toString()
    }

    private fun listViaMediaStore(): List<Map<String, Any?>> {
        val items = mutableListOf<Map<String, Any?>>()
        val projection = arrayOf(
            MediaStore.Downloads._ID,
            MediaStore.Downloads.DISPLAY_NAME,
            MediaStore.Downloads.SIZE,
            MediaStore.Downloads.DATE_MODIFIED,
        )
        activity.contentResolver.query(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            projection,
            "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?",
            arrayOf("%$FOLDER_NAME%"),
            "${MediaStore.Downloads.DATE_MODIFIED} DESC",
        )?.use { cursor ->
            val id = cursor.getColumnIndexOrThrow(MediaStore.Downloads._ID)
            val name = cursor.getColumnIndexOrThrow(MediaStore.Downloads.DISPLAY_NAME)
            val size = cursor.getColumnIndexOrThrow(MediaStore.Downloads.SIZE)
            val modified = cursor.getColumnIndexOrThrow(MediaStore.Downloads.DATE_MODIFIED)
            while (cursor.moveToNext()) {
                val fileName = cursor.getString(name) ?: continue
                if (!fileName.endsWith(".json", true)) continue
                items.add(
                    mapOf(
                        "path" to ContentUris.withAppendedId(
                            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                            cursor.getLong(id),
                        ).toString(),
                        "fileName" to fileName,
                        "modifiedAtMs" to cursor.getLong(modified) * 1000L,
                        "sizeBytes" to cursor.getLong(size),
                    ),
                )
            }
        }
        return items
    }

    /** Returns "opened" or "not_installed". */
    private fun shareToBaidu(path: String): String {
        val installed = try {
            activity.packageManager.getPackageInfo(BAIDU_PACKAGE, 0)
            true
        } catch (_: Exception) {
            false
        }
        if (!installed) return "not_installed"
        val file = File(path)
        require(file.exists()) { "备份文件不存在" }
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "*/*"
            setPackage(BAIDU_PACKAGE)
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, "小蛛机器人记忆备份")
            clipData = ClipData.newRawUri("小蛛机器人记忆备份", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.grantUriPermission(BAIDU_PACKAGE, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        activity.startActivity(intent)
        return "opened"
    }

    private fun openBaiduStore() {
        val market = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$BAIDU_PACKAGE"))
        try {
            activity.startActivity(market)
        } catch (_: Exception) {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://pan.baidu.com/download")))
        }
    }

    companion object {
        private const val TAG = "SesameBackup"
        const val FOLDER_NAME = "小蛛机器人"
        private const val BAIDU_PACKAGE = "com.baidu.netdisk"
    }
}
