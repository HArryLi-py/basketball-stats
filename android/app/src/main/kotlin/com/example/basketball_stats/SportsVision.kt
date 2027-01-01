package com.example.basketball_stats

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Rect
import com.google.android.gms.tasks.Tasks
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.objectdetector.ObjectDetector
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

internal fun sportsDetector(context: Context, category: String, threshold: Float, limit: Int): ObjectDetector =
    ObjectDetector.createFromOptions(
        context,
        ObjectDetector.ObjectDetectorOptions.builder()
            .setBaseOptions(BaseOptions.builder().setModelAssetPath("efficientdet_lite0_int8.tflite").build())
            .setRunningMode(RunningMode.IMAGE)
            .setCategoryAllowlist(listOf(category))
            .setScoreThreshold(threshold)
            .setMaxResults(limit)
            .build()
    )

internal data class RimCrop(val left: Int, val top: Int, val edge: Int) {
    companion object {
        fun around(width: Int, height: Int, x: Double, y: Double, rimWidth: Double): RimCrop {
            val maxEdge = min(width, height)
            val edge = max(maxEdge * .48, rimWidth * width * 5)
                .roundToInt().coerceIn(1, maxEdge)
            return RimCrop(
                (x * width - edge / 2.0).roundToInt().coerceIn(0, width - edge),
                (y * height - edge * .52).roundToInt().coerceIn(0, height - edge),
                edge,
            )
        }
    }
}

// One square, four rim widths wide. Use the same physical scale on each axis,
// even on portrait frames. Only the 9 KB patch crosses the Flutter bridge.
internal fun rimPatch(frame: Bitmap, x: Double, y: Double, width: Double): ByteArray {
    val w = frame.width
    val h = frame.height
    val step = width * w / 24.0
    val columns = IntArray(96) { (x * w + (it - 47.5) * step).toInt().coerceIn(0, w - 1) }
    val pixels = IntArray(w)
    val result = ByteArray(96 * 96)
    for (row in 0 until 96) {
        val sy = (y * h + (row - 47.5) * step).toInt().coerceIn(0, h - 1)
        frame.getPixels(pixels, 0, w, 0, sy, w, 1)
        for (col in 0 until 96) {
            val rgb = pixels[columns[col]]
            val luma = ((rgb shr 16 and 255) * 77 + (rgb shr 8 and 255) * 150 + (rgb and 255) * 29) shr 8
            result[row * 96 + col] = luma.toByte()
        }
    }
    return result
}

internal class BallReader(context: Context) : AutoCloseable {
    private val detector = sportsDetector(context, "sports ball", .30f, 4)

    fun inFrame(frame: Bitmap, region: RimCrop): List<Map<String, Double>> {
        val regionBitmap = Bitmap.createBitmap(frame, region.left, region.top, region.edge, region.edge)
        val crop = if (regionBitmap === frame) {
            requireNotNull(frame.copy(Bitmap.Config.ARGB_8888, false))
        } else {
            regionBitmap
        }
        try {
            return inCrop(crop, frame.width, frame.height, region)
        } finally {
            if (!crop.isRecycled) crop.recycle()
        }
    }

    fun inCrop(crop: Bitmap, width: Int, height: Int, region: RimCrop): List<Map<String, Double>> {
        val image = BitmapImageBuilder(crop).build()
        try {
            return detector.detect(image).detections().mapNotNull { detection ->
                val category = detection.categories().firstOrNull { it.categoryName() == "sports ball" }
                    ?: return@mapNotNull null
                val box = detection.boundingBox()
                mapOf(
                    "x" to (region.left + box.centerX().toDouble() * region.edge / crop.width) / width,
                    "y" to (region.top + box.centerY().toDouble() * region.edge / crop.height) / height,
                    "score" to category.score().toDouble(),
                )
            }
        } finally {
            image.close()
        }
    }

    override fun close() = detector.close()
}

internal class JerseyReader(context: Context) : AutoCloseable {
    private val detector = sportsDetector(context, "person", .40f, 5)
    private val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    private val digits = Regex("(?:0[0-9]|[0-9]{1,2})")

    // Person detection restricts OCR to upper-body regions; text elsewhere in
    // the frame, including the scoreboard, is not used.
    fun read(frame: Bitmap): List<Map<String, Any>> {
        val image = BitmapImageBuilder(frame).build()
        try {
            val people = detector.detect(image).detections().map { it.boundingBox() }
            val results = mutableListOf<Map<String, Any>>()
            for (person in people) {
                if (person.width() < 27 || person.height() < 64 || person.top < -frame.height * .05f) continue
                val torso = Rect(
                    (person.left + person.width() * .11).roundToInt().coerceIn(0, frame.width),
                    (person.top + person.height() * .14).roundToInt().coerceIn(0, frame.height),
                    (person.right - person.width() * .11).roundToInt().coerceIn(0, frame.width),
                    (person.top + person.height() * .62).roundToInt().coerceIn(0, frame.height),
                )
                if (torso.width() < 22 || torso.height() < 24) continue
                val crop = Bitmap.createBitmap(frame, torso.left, torso.top, torso.width(), torso.height())
                try {
                    val text = Tasks.await(recognizer.process(InputImage.fromBitmap(crop, 0)), 3, TimeUnit.SECONDS)
                    val candidates = text.textBlocks.flatMap { it.lines }.mapNotNull { line ->
                        val bounds = line.boundingBox ?: return@mapNotNull null
                        val number = line.text.trim().removePrefix("#").trim()
                        if (!digits.matches(number) || bounds.height() < 12 ||
                            bounds.height() > torso.height() * .83f) return@mapNotNull null
                        number to bounds.height()
                    }.sortedByDescending { it.second }
                    val best = candidates.firstOrNull() ?: continue
                    if (candidates.drop(1).any { it.first != best.first && it.second >= best.second * .8 }) continue
                    results.add(mapOf(
                        "number" to best.first,
                        "x" to (person.centerX().toDouble() / frame.width).coerceIn(0.0, 1.0),
                        "y" to (torso.exactCenterY().toDouble() / frame.height).coerceIn(0.0, 1.0),
                        "height" to (person.height().toDouble() / frame.height).coerceIn(.0, 1.0),
                    ))
                } finally {
                    if (crop !== frame) crop.recycle()
                }
            }
            return results
        } finally {
            // MPImage owns this bitmap, so release it only after the OCR crops finish.
            image.close()
        }
    }

    override fun close() {
        recognizer.close()
        detector.close()
    }
}

internal class Nv21Frame(
    private val bytes: ByteArray,
    private val width: Int,
    private val height: Int,
    private val rotation: Int,
) {
    init {
        require(width in 2..4096 && height in 2..4096 && width % 2 == 0 && height % 2 == 0)
        require(bytes.size == width * height * 3 / 2)
        require(rotation in setOf(0, 90, 180, 270))
    }

    private val swapped = rotation == 90 || rotation == 270
    val uprightWidth = if (swapped) height else width
    val uprightHeight = if (swapped) width else height

    fun region(left: Int, top: Int, regionWidth: Int, regionHeight: Int, outputWidth: Int, outputHeight: Int): Bitmap {
        val pixels = IntArray(outputWidth * outputHeight)
        val lumaSize = width * height
        for (row in 0 until outputHeight) {
            val y = top + row * regionHeight / outputHeight
            for (col in 0 until outputWidth) {
                val x = left + col * regionWidth / outputWidth
                val rx: Int
                val ry: Int
                when (rotation) {
                    90 -> { rx = y; ry = height - 1 - x }
                    180 -> { rx = width - 1 - x; ry = height - 1 - y }
                    270 -> { rx = width - 1 - y; ry = x }
                    else -> { rx = x; ry = y }
                }
                val chroma = lumaSize + (ry / 2) * width + (rx and -2)
                val luma = ((bytes[ry * width + rx].toInt() and 255) - 16).coerceAtLeast(0)
                val v = (bytes[chroma].toInt() and 255) - 128
                val u = (bytes[chroma + 1].toInt() and 255) - 128
                val r = ((298 * luma + 409 * v + 128) shr 8).coerceIn(0, 255)
                val g = ((298 * luma - 100 * u - 208 * v + 128) shr 8).coerceIn(0, 255)
                val b = ((298 * luma + 516 * u + 128) shr 8).coerceIn(0, 255)
                pixels[row * outputWidth + col] = -16777216 or (r shl 16) or (g shl 8) or b
            }
        }
        return Bitmap.createBitmap(pixels, outputWidth, outputHeight, Bitmap.Config.ARGB_8888)
    }
}
