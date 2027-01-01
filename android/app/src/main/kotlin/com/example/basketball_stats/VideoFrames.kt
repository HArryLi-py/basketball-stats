package com.example.basketball_stats

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * One decoder per opened document, accessed from the owning worker only.
 * Some Android devices return the previous keyframe even with OPTION_CLOSEST.
 * Decode forward across scan chunks, sampling by presentation timestamp.
 */
internal class VideoFrames : AutoCloseable {
    private val source = MediaExtractor()
    private lateinit var format: MediaFormat
    private var codec: MediaCodec? = null
    private val info = MediaCodec.BufferInfo()
    private var rotation = 0
    private var halfFrameUs = 16667L
    private var inputEnded = false
    private var outputEnded = false
    private var pixels = IntArray(0)
    var timeUs = -1L
        private set

    fun open(context: Context, uri: Uri): Long {
        source.setDataSource(context, uri, null)
        val track = (0 until source.trackCount).firstOrNull {
            source.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
        } ?: throw IllegalArgumentException("录像缺少视频轨道。")
        source.selectTrack(track)
        format = source.getTrackFormat(track)
        rotation = runCatching { format.getInteger(MediaFormat.KEY_ROTATION) }.getOrDefault(0)
        val fps = runCatching { format.getInteger(MediaFormat.KEY_FRAME_RATE) }.getOrDefault(30)
        if (fps in 1..240) halfFrameUs = 500000L / fps
        format.setInteger(MediaFormat.KEY_ROTATION, 0)
        format.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
        require(format.containsKey(MediaFormat.KEY_DURATION)) { "无法读取录像时长。" }
        return (format.getLong(MediaFormat.KEY_DURATION) + 999) / 1000
    }

    private fun restart(targetUs: Long): MediaCodec {
        codec?.release()
        codec = null
        source.seekTo(targetUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        inputEnded = false
        outputEnded = false
        timeUs = -1
        val reader = MediaCodec.createDecoderByType(requireNotNull(format.getString(MediaFormat.KEY_MIME)))
        codec = reader
        reader.configure(format, null, null, 0)
        reader.start()
        return reader
    }

    private fun feed(reader: MediaCodec): Boolean {
        if (inputEnded) return false
        val id = reader.dequeueInputBuffer(0)
        if (id < 0) return false
        val bytes = requireNotNull(reader.getInputBuffer(id))
        val size = source.readSampleData(bytes, 0)
        if (size < 0) {
            reader.queueInputBuffer(id, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            inputEnded = true
        } else {
            reader.queueInputBuffer(id, 0, size, source.sampleTime, 0)
            source.advance()
        }
        return true
    }

    fun frameAt(ms: Long): Bitmap? {
        val target = ms * 1000
        val reader = if (target <= timeUs || target - timeUs > 1500000L || outputEnded) {
            restart(target)
        } else codec ?: restart(target)
        val deadline = SystemClock.elapsedRealtime() + 10000
        while (!outputEnded) {
            require(SystemClock.elapsedRealtime() < deadline) { "录像解码超时，请截取较短的视频或转为 H.264。" }
            val fed = feed(reader)
            val id = reader.dequeueOutputBuffer(info, if (fed) 0L else 10000L)
            if (id < 0) continue
            try {
                outputEnded = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size <= 0 || info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) continue
                timeUs = info.presentationTimeUs
                if (timeUs < target - halfFrameUs) continue
                val image = requireNotNull(reader.getOutputImage(id)) { "无法读取视频帧，请转为 H.264 视频后重试。" }
                try {
                    return bitmap(image)
                } finally {
                    image.close()
                }
            } finally {
                reader.releaseOutputBuffer(id, false)
            }
        }
        return null
    }

    // Read each plane independently. Hardware decoders can return padded rows
    // and interleaved chroma. Avoid one JNI call per pixel or a full 4K bitmap.
    private class Row(plane: Image.Plane) {
        private val buffer = plane.buffer.duplicate()
        private val offset = buffer.position()
        private val stride = plane.rowStride
        private val step = plane.pixelStride
        private val data = ByteArray(stride)
        private var loaded = -1
        fun load(y: Int) {
            if (y == loaded) return
            buffer.position(offset + y * stride)
            buffer.get(data, 0, minOf(stride, buffer.remaining()))
            loaded = y
        }
        operator fun get(x: Int) = data[x * step].toInt() and 255
    }

    private fun bitmap(image: Image): Bitmap {
        require(image.format == ImageFormat.YUV_420_888) { "不支持此视频格式，请转为 8 位 H.264 后重试。" }
        val rect = image.cropRect
        val scale = minOf(1.0, 1280.0 / max(rect.width(), rect.height()))
        val w = (rect.width() * scale).roundToInt()
        val h = (rect.height() * scale).roundToInt()
        if (pixels.size != w * h) pixels = IntArray(w * h)
        val xs = IntArray(w) { rect.left + ((it + .5) * rect.width() / w).toInt() }
        val (y, u, v) = image.planes.map { Row(it) }
        for (i in 0 until h) {
            val sy = rect.top + ((i + .5) * rect.height() / h).toInt()
            y.load(sy)
            u.load(sy / 2)
            v.load(sy / 2)
            for (j in 0 until w) {
                val x = xs[j]
                val luminance = 298 * (y[x] - 16).coerceAtLeast(0) + 128
                val blue = u[x / 2] - 128
                val red = v[x / 2] - 128
                val r = ((luminance + 409 * red) shr 8).coerceIn(0, 255)
                val g = ((luminance - 100 * blue - 208 * red) shr 8).coerceIn(0, 255)
                val b = ((luminance + 516 * blue) shr 8).coerceIn(0, 255)
                pixels[i * w + j] = -16777216 or (r shl 16) or (g shl 8) or b
            }
        }
        val frame = Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
        if (rotation == 0) return frame
        val transform = Matrix().apply { setRotate(rotation.toFloat()) }
        val upright = Bitmap.createBitmap(frame, 0, 0, w, h, transform, true)
        if (frame !== upright) frame.recycle()
        return upright
    }

    override fun close() {
        try {
            codec?.release()
            codec = null
        } finally {
            source.release()
        }
    }
}
