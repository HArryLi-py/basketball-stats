package com.example.basketball_stats

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

internal class VideoReviewBridge(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val REQUEST = 4204
        private const val SAMPLE_MS = 100L
        private const val JERSEY_MS = 600L
    }

    private val channel = MethodChannel(messenger, "basketball/video_review")
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var picker: MethodChannel.Result? = null
    private var retriever: VideoFrames? = null
    private var duration = 0L
    private var balls: BallReader? = null
    private var jerseys: JerseyReader? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(result)
                "preview" -> execute(result) { thumbnail(number(call, "timeMs")) }
                "scan" -> execute(result) { scan(call) }
                "release" -> execute(result) { releaseResources(); null }
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (picker != null) {
            result.error("BUSY", "正在选择录像。", null)
            return
        }
        picker = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                type = "video/*"
                addCategory(Intent.CATEGORY_OPENABLE)
            }
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            picker = null
            result.error("PICK", "无法打开录像选择器。", null)
        }
    }

    fun handlePicker(request: Int, resultCode: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val pending = picker ?: return true
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
        } else {
            execute(pending) { openVideo(uri) }
        }
        return true
    }

    private fun openVideo(uri: Uri): Map<String, Any> {
        releaseResources()
        val source = VideoFrames()
        try {
            duration = source.open(activity.applicationContext, uri)
            require(duration > 0) { "无法读取录像时长。" }
            retriever = source
            val firstFrame = thumbnail(0)
            val name = runCatching {
                activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) c.getString(0) else null
                }
            }.getOrNull()?.take(160) ?: "本地录像"
            val id = MessageDigest.getInstance("SHA-256").digest("$uri|$duration|$name".toByteArray())
                .joinToString("") { "%02x".format(it.toInt() and 255) }
            return mapOf("thumbnail" to firstFrame, "durationMs" to duration, "name" to name, "id" to id)
        } catch (error: Exception) {
            retriever = null
            source.close()
            throw error
        }
    }

    private fun frameAt(ms: Long): Bitmap? =
        requireNotNull(retriever) { "请先选择录像。" }.frameAt(ms)

    private fun thumbnail(ms: Long): ByteArray {
        val frame = requireNotNull(frameAt(ms.coerceIn(0, (duration - 1).coerceAtLeast(0)))) {
            "无法读取这一帧，请尝试其他录像。"
        }
        try {
            return ByteArrayOutputStream().use { out ->
                frame.compress(Bitmap.CompressFormat.JPEG, 80, out)
                out.toByteArray()
            }
        } finally {
            if (!frame.isRecycled) frame.recycle()
        }
    }

    private fun number(call: MethodCall, key: String): Long = requireNotNull(call.argument<Number>(key)).toLong()

    private fun scan(call: MethodCall): List<Map<String, Any>> {
        require(retriever != null) { "请先选择录像。" }
        val start = number(call, "startMs")
        val end = number(call, "endMs")
        require(start in 0 until duration && end > start && end <= duration && end - start <= 1200)
        val rimX = call.argument<Double>("rimX")
        val rimY = call.argument<Double>("rimY")
        val rimWidth = call.argument<Double>("rimWidth")
        val detectShots = rimX != null && rimY != null && rimWidth != null
        if (detectShots) require(rimX in 0.0..1.0 && rimY in 0.0..1.0 && rimWidth in .025..0.9)
        val reader = jerseys ?: JerseyReader(activity.applicationContext).also { jerseys = it }
        val ballReader = if (detectShots) balls ?: BallReader(activity.applicationContext).also { balls = it } else null
        val frames = mutableListOf<Map<String, Any>>()
        val step = if (detectShots) SAMPLE_MS else JERSEY_MS
        var t = ((start + step - 1) / step) * step
        while (t < end) {
            val frame = frameAt(t)
            if (frame != null) {
                try {
                    val result = mutableMapOf<String, Any>("timeMs" to (retriever!!.timeUs / 1000))
                    if (ballReader != null) {
                        val crop = RimCrop.around(frame.width, frame.height, rimX!!, rimY!!, rimWidth!!)
                        if (call.argument<Boolean>("motion") == true) {
                            result["patch"] = rimPatch(frame, rimX, rimY, rimWidth)
                        }
                        result["balls"] = ballReader.inFrame(frame, crop)
                    }
                    if (t % JERSEY_MS == 0L) result["jerseys"] = reader.read(frame)
                    frames.add(result)
                } finally {
                    if (!frame.isRecycled) frame.recycle()
                }
            }
            t += step
        }
        return frames
    }

    private fun execute(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (error: Exception) {
                Log.w("BasketballVideo", "Video analysis step failed", error)
                val message = if (error is IllegalArgumentException && error.message?.any { it in '\u4e00'..'\u9fff' } == true)
                    error.message else "无法分析此录像片段，请检查文件或重试。"
                main.post { result.error("VIDEO", message, null) }
            } catch (error: LinkageError) {
                Log.w("BasketballVideo", "Video runtime unavailable", error)
                main.post { result.error("VIDEO_MODEL", "此设备无法加载本地视频模型。", null) }
            }
        }
    }

    private fun releaseResources() {
        retriever?.close()
        retriever = null
        balls?.close()
        balls = null
        jerseys?.close()
        jerseys = null
    }

    fun close() {
        channel.setMethodCallHandler(null)
        picker = null
        executor.execute { releaseResources() }
        executor.shutdown()
    }
}
