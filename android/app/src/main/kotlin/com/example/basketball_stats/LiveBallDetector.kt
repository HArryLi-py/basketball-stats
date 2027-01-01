package com.example.basketball_stats

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal class LiveBallDetector(private val activity: Activity, messenger: BinaryMessenger) {
    private val appContext = activity.applicationContext
    private val worker = Executors.newSingleThreadExecutor()
    private val jerseyWorker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "basketball/live_ball")
    private var balls: BallReader? = null
    private var jerseys: JerseyReader? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "keepAwake" -> {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
                    result.success(null)
                }
                "prepare" -> worker.execute { reply(result) { ballReader(); null } }
                "detect" -> worker.execute {
                    reply(result) {
                        val frame = inputFrame(call)
                        val region = RimCrop.around(
                            frame.uprightWidth, frame.uprightHeight,
                            requireNotNull(call.argument<Double>("rimX")),
                            requireNotNull(call.argument<Double>("rimY")),
                            requireNotNull(call.argument<Double>("rimWidth")),
                        )
                        val crop = frame.region(region.left, region.top, region.edge, region.edge, 320, 320)
                        try {
                            val output = mutableMapOf<String, Any>()
                            if (call.argument<Boolean>("motion") == true) {
                                val rimX = requireNotNull(call.argument<Double>("rimX"))
                                val rimY = requireNotNull(call.argument<Double>("rimY"))
                                val rimWidth = requireNotNull(call.argument<Double>("rimWidth"))
                                output["patch"] = rimPatch(
                                    crop, (rimX * frame.uprightWidth - region.left) / region.edge,
                                    (rimY * frame.uprightHeight - region.top) / region.edge,
                                    rimWidth * frame.uprightWidth / region.edge
                                )
                            }
                            output["balls"] = ballReader().inCrop(crop, frame.uprightWidth, frame.uprightHeight, region)
                            output
                        } finally {
                            if (!crop.isRecycled) crop.recycle()
                        }
                    }
                }
                "readJerseys" -> jerseyWorker.execute {
                    reply(result) {
                        val frame = inputFrame(call)
                        val bitmap = frame.region(0, 0, frame.uprightWidth, frame.uprightHeight,
                            frame.uprightWidth, frame.uprightHeight)
                        try {
                            val reader = jerseys ?: JerseyReader(appContext).also { jerseys = it }
                            reader.read(bitmap)
                        } finally {
                            if (!bitmap.isRecycled) bitmap.recycle()
                        }
                    }
                }
                "release" -> {
                    jerseyWorker.execute { closeJerseys() }
                    worker.execute { reply(result) { closeBalls(); null } }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun inputFrame(call: MethodCall) = Nv21Frame(
        requireNotNull(call.argument<ByteArray>("bytes")),
        requireNotNull(call.argument<Int>("width")),
        requireNotNull(call.argument<Int>("height")),
        requireNotNull(call.argument<Int>("rotation")),
    )

    private fun ballReader(): BallReader = balls ?: BallReader(appContext).also { balls = it }

    private fun reply(result: MethodChannel.Result, work: () -> Any?) {
        try {
            val value = work()
            main.post { result.success(value) }
        } catch (error: Exception) {
            Log.w("BasketballVision", "Native detection error", error)
            main.post { result.error("DETECTION", "相机识别失败，请重新打开机位。", null) }
        } catch (error: LinkageError) {
            Log.w("BasketballVision", "Native runtime unavailable", error)
            main.post { result.error("MODEL", "此设备无法加载本地检测模型。", null) }
        }
    }

    private fun closeBalls() { balls?.close(); balls = null }
    private fun closeJerseys() { jerseys?.close(); jerseys = null }

    fun close() {
        channel.setMethodCallHandler(null)
        worker.execute { closeBalls() }
        jerseyWorker.execute { closeJerseys() }
        worker.shutdown()
        jerseyWorker.shutdown()
    }
}
