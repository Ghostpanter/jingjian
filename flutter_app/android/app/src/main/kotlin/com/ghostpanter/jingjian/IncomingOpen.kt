package com.ghostpanter.jingjian

import android.app.Activity
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.util.Base64
import java.io.ByteArrayOutputStream

/**
 * Handles ACTION_VIEW / ACTION_EDIT / ACTION_SEND launched into 静笺.
 * Dart reads payloads over MethodChannel "jingjian/incoming".
 */
object IncomingOpen {
    data class Payload(
        val kind: String,
        val uri: String? = null,
        val name: String? = null,
        val mime: String? = null,
        val text: String? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "kind" to kind,
            "uri" to uri,
            "name" to name,
            "mime" to mime,
            "text" to text,
        )
    }

    fun describe(intent: Intent?): Payload? {
        if (intent == null) return null
        val action = intent.action ?: return null
        when (action) {
            Intent.ACTION_VIEW, Intent.ACTION_EDIT -> {
                val uri = intent.data ?: return null
                return describeUri(null, uri, intent.type)
            }
            Intent.ACTION_SEND -> {
                val stream = extraStream(intent)
                if (stream != null) return describeUri(null, stream, intent.type)
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim().orEmpty()
                if (text.isNotEmpty()) {
                    return Payload(kind = "text", text = text, name = "分享.txt", mime = "text/plain")
                }
            }
        }
        return null
    }

    fun consume(intent: Intent?) {
        if (intent == null) return
        intent.data = null
        intent.action = null
        intent.removeExtra(Intent.EXTRA_STREAM)
        intent.removeExtra(Intent.EXTRA_TEXT)
    }

    fun readBytes(activity: Activity, uriString: String, fallbackName: String?): Map<String, Any?> {
        val uri = Uri.parse(uriString)
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: SecurityException) {
            // One-shot VIEW/SEND grants are enough.
        }
        val name = queryDisplayName(activity, uri, fallbackName)
        val mime = queryMime(activity, uri, name)
        val bytes = readAll(activity, uri)
        val out = mutableMapOf<String, Any?>(
            "uri" to uri.toString(),
            "name" to name,
            "mime" to mime,
            "data" to Base64.encodeToString(bytes, Base64.NO_WRAP),
        )
        if (isTextName(name, mime)) {
            out["text"] = String(bytes, Charsets.UTF_8)
        }
        return out
    }

    private fun describeUri(activity: Activity?, uri: Uri, mime: String?): Payload {
        val name = if (activity != null) {
            queryDisplayName(activity, uri, uri.lastPathSegment)
        } else {
            uri.lastPathSegment ?: "未命名"
        }
        return Payload(
            kind = "uri",
            uri = uri.toString(),
            name = name,
            mime = mime ?: (activity?.let { queryMime(it, uri, name) }),
        )
    }

    private fun extraStream(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    private fun queryDisplayName(activity: Activity, uri: Uri, fallback: String?): String {
        var cursor: Cursor? = null
        try {
            cursor = activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )
            if (cursor != null && cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    val name = cursor.getString(index)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {
        } finally {
            cursor?.close()
        }
        val last = uri.lastPathSegment
        if (!last.isNullOrBlank()) return last.substringAfterLast('/')
        return fallback?.takeIf { it.isNotBlank() } ?: "未命名"
    }

    private fun queryMime(activity: Activity, uri: Uri, name: String): String? {
        return try {
            activity.contentResolver.getType(uri) ?: mimeFromName(name)
        } catch (_: Exception) {
            mimeFromName(name)
        }
    }

    private fun mimeFromName(name: String): String? {
        val lower = name.lowercase()
        return when {
            lower.endsWith(".md") || lower.endsWith(".markdown") -> "text/markdown"
            lower.endsWith(".txt") -> "text/plain"
            lower.endsWith(".log") -> "text/x-log"
            lower.endsWith(".epub") -> "application/epub+zip"
            lower.endsWith(".mobi") || lower.endsWith(".prc") -> "application/x-mobipocket-ebook"
            lower.endsWith(".azw") || lower.endsWith(".azw3") -> "application/vnd.amazon.mobi8-ebook"
            lower.endsWith(".fb2") || lower.endsWith(".fbz") -> "application/x-fictionbook+xml"
            lower.endsWith(".png") -> "image/png"
            lower.endsWith(".jpg") || lower.endsWith(".jpeg") -> "image/jpeg"
            lower.endsWith(".gif") -> "image/gif"
            lower.endsWith(".webp") -> "image/webp"
            else -> null
        }
    }

    private fun isTextName(name: String, mime: String?): Boolean {
        val lower = name.lowercase()
        if (lower.endsWith(".md") || lower.endsWith(".markdown") || lower.endsWith(".txt")) return true
        val m = (mime ?: "").lowercase()
        return m.startsWith("text/") || m == "application/markdown" || m == "text/markdown" || m == "text/x-markdown"
    }

    private const val LOG_MAX_BYTES = 100L * 1024L * 1024L

    fun isLogName(name: String, mime: String?): Boolean {
        val lower = name.lowercase()
        if (lower.endsWith(".log")) return true
        val m = (mime ?: "").lowercase()
        return m == "text/x-log" || m == "text/log"
    }

    /**
     * Stream a content Uri into the app cache without buffering the whole
     * file. Returns path/name/size/mime, or throws if over [LOG_MAX_BYTES].
     */
    fun stageToCache(activity: Activity, uriString: String, fallbackName: String?): Map<String, Any?> {
        val uri = Uri.parse(uriString)
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: SecurityException) {
        }
        val name = queryDisplayName(activity, uri, fallbackName)
        val mime = queryMime(activity, uri, name)
        // Prefer OpenableColumns.SIZE when available.
        var declared = -1L
        var cursor: Cursor? = null
        try {
            cursor = activity.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
            if (cursor != null && cursor.moveToFirst()) {
                val i = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (i >= 0 && !cursor.isNull(i)) declared = cursor.getLong(i)
            }
        } catch (_: Exception) {
        } finally {
            cursor?.close()
        }
        if (declared > LOG_MAX_BYTES) {
            throw IllegalArgumentException("日志文件过大（${declared} 字节），上限 100MB")
        }
        val dir = java.io.File(activity.cacheDir, "incoming-logs")
        if (!dir.exists()) dir.mkdirs()
        val dest = java.io.File(dir, "log-${System.currentTimeMillis()}-${name.replace(Regex("[^A-Za-z0-9._-]"), "_")}")
        var written = 0L
        activity.contentResolver.openInputStream(uri).use { input ->
            requireNotNull(input) { "无法打开文件" }
            dest.outputStream().use { out ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    written += n
                    if (written > LOG_MAX_BYTES) {
                        dest.delete()
                        throw IllegalArgumentException("日志文件过大，上限 100MB")
                    }
                    out.write(buf, 0, n)
                }
            }
        }
        return mapOf(
            "uri" to uri.toString(),
            "name" to name,
            "mime" to mime,
            "path" to dest.absolutePath,
            "size" to written,
        )
    }

    private fun readAll(activity: Activity, uri: Uri): ByteArray {
        activity.contentResolver.openInputStream(uri).use { input ->
            requireNotNull(input) { "无法打开文件" }
            val out = ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                out.write(buf, 0, n)
            }
            return out.toByteArray()
        }
    }
}
