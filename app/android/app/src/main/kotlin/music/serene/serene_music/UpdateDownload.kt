package music.serene.serene_music

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import java.io.File
import java.io.IOException

/**
 * The app's own update, downloaded by Android's DownloadManager: it carries on
 * when Serene is hidden or closed, and picks up where it was after the signal
 * drops or the phone changes network. One download at a time; its id is kept
 * so opening Serene again finds it. Call off the main thread.
 */
object UpdateDownload {
    private const val PREFS = "serene_update_download"
    private const val FOLDER = "updates"

    private fun manager(c: Context) = c.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Joins the download of [url] when it is running or finished, else starts it. */
    @Synchronized
    fun start(c: Context, url: String, name: String, title: String): Boolean {
        val now = status(c)
        if (prefs(c).getString("url", null) == url && now["state"] != "failed" && now["state"] != "gone") return true
        cancel(c)
        val folder = c.getExternalFilesDir(FOLDER) ?: throw IOException("no storage")
        // An old file with this name would make the new one fail or get another name.
        folder.listFiles()?.forEach { it.delete() }
        val request = DownloadManager.Request(Uri.parse(url))
            .setTitle(title)
            .setMimeType("application/vnd.android.package-archive")
            .addRequestHeader("Accept", "application/octet-stream")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setAllowedOverMetered(true)
            .setDestinationInExternalFilesDir(c, FOLDER, File(name).name)
        val id = manager(c).enqueue(request)
        prefs(c).edit().putLong("id", id).putString("url", url).commit()
        return true
    }

    /** state: running, waiting, done, failed or gone; plus the url, the bytes and Android's reason. */
    @Synchronized
    fun status(c: Context): Map<String, Any?> {
        val id = prefs(c).getLong("id", -1L)
        val url = prefs(c).getString("url", null)
        if (id < 0) return mapOf("state" to "gone")
        manager(c).query(DownloadManager.Query().setFilterById(id))?.use { q ->
            if (q.moveToFirst()) {
                val state = when (q.getInt(q.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                    DownloadManager.STATUS_SUCCESSFUL -> "done"
                    DownloadManager.STATUS_FAILED -> "failed"
                    DownloadManager.STATUS_PAUSED -> "waiting"
                    else -> "running"
                }
                val reason = when (q.getInt(q.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON))) {
                    DownloadManager.PAUSED_QUEUED_FOR_WIFI -> "wifi"
                    DownloadManager.PAUSED_WAITING_FOR_NETWORK -> "network"
                    DownloadManager.PAUSED_WAITING_TO_RETRY -> "retry"
                    DownloadManager.ERROR_INSUFFICIENT_SPACE -> "space"
                    else -> ""
                }
                return mapOf(
                    "state" to state,
                    "reason" to reason,
                    "url" to url,
                    "got" to q.getLong(q.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                    "total" to q.getLong(q.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                )
            }
        }
        // Cancelled from the notification, or cleared by Android.
        return mapOf("state" to "gone", "url" to url)
    }

    /** Copies the finished file to [dest] (cache/updates, the only folder the installer may read). */
    @Synchronized
    fun finish(c: Context, dest: String): Boolean {
        val id = prefs(c).getLong("id", -1L)
        val allowed = File(c.cacheDir, FOLDER).canonicalFile
        val out = File(dest).canonicalFile
        if (id < 0 || out.parentFile != allowed) return false
        allowed.mkdirs()
        manager(c).openDownloadedFile(id).use { fd ->
            java.io.FileInputStream(fd.fileDescriptor).use { input ->
                out.outputStream().use { input.copyTo(it) }
            }
        }
        cancel(c) // the copy is all that is needed now
        return true
    }

    @Synchronized
    fun cancel(c: Context) {
        val id = prefs(c).getLong("id", -1L)
        if (id >= 0) manager(c).remove(id) // stops it and deletes its file
        prefs(c).edit().clear().commit()
    }
}
