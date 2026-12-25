package music.serene.serene_music

import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream

/**
 * Saves what Android wrote down about a native crash or a freeze into the logs folder as
 * `native-crash-<time>.txt`. Without it the log only says "crash (native code)".
 *
 * Native crashes come as a protobuf (AOSP debuggerd/proto/tombstone.proto, Android 12+);
 * only the few fields that name the culprit are read. Freezes come as plain text.
 */
object CrashTrace {
    const val PREFIX = "native-crash-"
    private const val MAX_TEXT = 200 * 1024
    private const val MAX_RAW = 32 * 1024 * 1024
    private const val KEEP = 10
    private const val LOG_LINES = 80

    /** The file's name, or null when Android has no trace for [info]. Slow: not on the main thread. */
    fun save(context: Context, info: ApplicationExitInfo): String? {
        if (Build.VERSION.SDK_INT < 30) return null
        val native = info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE
        if (!native && info.reason != ApplicationExitInfo.REASON_ANR) return null
        return try {
            val dir = File(context.getExternalFilesDir(null) ?: context.filesDir, "logs")
            val file = File(dir, "$PREFIX${info.timestamp}.txt")
            if (file.exists()) return file.name
            val raw = info.traceInputStream?.use { readUpTo(it, if (native) MAX_RAW else MAX_TEXT) } ?: return null
            if (raw.isEmpty()) return null
            val text = if (native) tombstone(raw) else String(raw, Charsets.UTF_8)
            dir.mkdirs()
            file.writeText(text.take(MAX_TEXT))
            dir.listFiles { f -> f.name.startsWith(PREFIX) }?.sortedByDescending { it.name }?.drop(KEEP)?.forEach { it.delete() }
            file.name
        } catch (_: Exception) {
            null
        }
    }

    private fun readUpTo(input: InputStream, max: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        while (out.size() < max) {
            val n = input.read(buf, 0, minOf(buf.size, max - out.size()))
            if (n < 0) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    /** A tombstone as text: the signal, the reason, the crashed thread, then the others. */
    fun tombstone(raw: ByteArray): String {
        var tid = 0L
        var time = ""
        var signal = ""
        var abort = ""
        val causes = ArrayList<String>()
        val threads = LinkedHashMap<Long, ByteArray>()
        var uptime = -1L
        val said = ArrayList<String>()
        fields(raw) { no, num, bytes ->
            when (no) {
                4 -> time = text(bytes)
                6 -> tid = num
                10 -> signal = signal(bytes)
                14 -> abort = text(bytes)
                15 -> fields(bytes) { n, _, b -> if (n == 1) causes += text(b) }
                16 -> {
                    var id = 0L
                    var thread = ByteArray(0)
                    fields(bytes) { n, v, b -> if (n == 1) id = v else if (n == 2) thread = b }
                    threads[id] = thread
                }
                // What the app wrote to Android's log just before (the reason often stands there).
                18 -> fields(bytes) { n, _, b -> if (n == 2) said += logLine(b) }
                20 -> uptime = num
            }
        }
        val out = StringBuilder()
        out.append("time: $time\nsignal: $signal\n")
        if (uptime >= 0) out.append("the process had run for $uptime s\n")
        if (abort.isNotEmpty()) out.append("abort message: $abort\n")
        causes.forEach { out.append("cause: $it\n") }
        if (said.isNotEmpty()) {
            out.append("\nlast lines in Android's log:\n")
            said.takeLast(LOG_LINES).forEach { out.append("  $it\n") }
        }
        threads[tid]?.let { out.append("\ncrashed ").append(thread(tid, it, 64)) }
        for ((id, t) in threads) {
            if (id != tid) out.append('\n').append(thread(id, t, 12))
        }
        return out.toString()
    }

    private fun logLine(raw: ByteArray): String {
        var time = ""
        var thread = 0L
        var tag = ""
        var message = ""
        fields(raw) { no, num, bytes ->
            when (no) {
                1 -> time = text(bytes)
                3 -> thread = num
                5 -> tag = text(bytes)
                6 -> message = text(bytes)
            }
        }
        return "$time $thread $tag: ${message.trim().take(500)}"
    }

    private fun signal(raw: ByteArray): String {
        var number = 0L
        var name = ""
        var code = ""
        var hasAddress = false
        var address = 0L
        fields(raw) { no, num, bytes ->
            when (no) {
                1 -> number = num
                2 -> name = text(bytes)
                4 -> code = text(bytes)
                8 -> hasAddress = num != 0L
                9 -> address = num
            }
        }
        return "$number ($name), code $code" + if (hasAddress) ", address 0x${java.lang.Long.toHexString(address)}" else ""
    }

    private fun thread(id: Long, raw: ByteArray, most: Int): String {
        var name = ""
        val frames = ArrayList<String>()
        fields(raw) { no, _, bytes ->
            when (no) {
                2 -> name = text(bytes)
                4 -> if (frames.size < most) frames += frame(frames.size, bytes)
            }
        }
        return "thread $id \"$name\"\n" + frames.joinToString("") { "  $it\n" }
    }

    private fun frame(at: Int, raw: ByteArray): String {
        var pc = 0L
        var function = ""
        var offset = 0L
        var file = ""
        var build = ""
        fields(raw) { no, num, bytes ->
            when (no) {
                1 -> pc = num
                4 -> function = text(bytes)
                5 -> offset = num
                6 -> file = text(bytes)
                8 -> build = text(bytes)
            }
        }
        val where = file.substringAfterLast('/')
        val what = if (function.isEmpty()) "" else " ($function+$offset)"
        // The full build id would look like a secret to the log's own blanking.
        val id = if (build.isEmpty()) "" else " (build ${build.take(12)})"
        return "#${at.toString().padStart(2, '0')} pc ${java.lang.Long.toHexString(pc)} $where$what$id"
    }

    private fun text(b: ByteArray) = String(b, Charsets.UTF_8)

    /** Walks one protobuf message: field number, its number value, its bytes. Stops at damage. */
    private inline fun fields(raw: ByteArray, each: (Int, Long, ByteArray) -> Unit) {
        val none = ByteArray(0)
        var at = 0
        while (at < raw.size) {
            var key = 0L
            var shift = 0
            while (true) {
                if (at >= raw.size || shift > 63) return
                val b = raw[at++].toInt()
                key = key or ((b and 0x7f).toLong() shl shift)
                shift += 7
                if (b and 0x80 == 0) break
            }
            val no = (key ushr 3).toInt()
            when ((key and 7).toInt()) {
                0, 2 -> {
                    var v = 0L
                    shift = 0
                    while (true) {
                        if (at >= raw.size || shift > 63) return
                        val b = raw[at++].toInt()
                        v = v or ((b and 0x7f).toLong() shl shift)
                        shift += 7
                        if (b and 0x80 == 0) break
                    }
                    if ((key and 7) == 0L) {
                        each(no, v, none)
                    } else {
                        if (v < 0 || v > raw.size - at) return
                        each(no, 0L, raw.copyOfRange(at, at + v.toInt()))
                        at += v.toInt()
                    }
                }
                1 -> at += 8
                5 -> at += 4
                else -> return
            }
        }
    }
}
