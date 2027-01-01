package com.example.basketball_stats

import android.app.Activity
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.BatteryManager
import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.PoseLandmark
import com.google.mlkit.vision.pose.defaults.PoseDetectorOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import kotlin.math.acos
import kotlin.math.hypot

class MainActivity : FlutterActivity() {
    private var buzzer: ToneGenerator? = null
    private var videoReview: VideoReviewBridge? = null
    private var liveBallDetector: LiveBallDetector? = null
    private val executor = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "basketball/referee").setMethodCallHandler { call, result ->
            when (call.method) {
                "buzz" -> try {
                    val tone = buzzer ?: ToneGenerator(AudioManager.STREAM_MUSIC, 85).also { buzzer = it }
                    tone.startTone(ToneGenerator.TONE_PROP_BEEP2, 800)
                    result.success(null)
                } catch (_: RuntimeException) { result.error("SOUND", "无法播放提示音", null) }
                "battery" -> result.success(getSystemService(BatteryManager::class.java)
                    ?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
                else -> result.notImplemented()
            }
        }
        liveBallDetector = LiveBallDetector(this, flutterEngine.dartExecutor.binaryMessenger)
        videoReview = VideoReviewBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "basketball/pose_video").setMethodCallHandler { call, result ->
            if (call.method != "analyze") { result.notImplemented(); return@setMethodCallHandler }
            if (pending != null) { result.error("BUSY", "分析正在进行", null); return@setMethodCallHandler }
            pending = result
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply { type = "video/*"; addCategory(Intent.CATEGORY_OPENABLE) }
            try { startActivityForResult(intent, 4203) } catch (e: Exception) { pending = null; result.error("PICKER", "无法打开视频选择器", null) }
        }
    }
    @Deprecated("Android activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (videoReview?.handlePicker(requestCode, resultCode, data) == true) return
        if (requestCode != 4203) return
        val result = pending ?: return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { pending = null; result.success(null); return }
        executor.execute {
            val retriever = VideoFrames()
            val options = PoseDetectorOptions.Builder().setDetectorMode(PoseDetectorOptions.STREAM_MODE).build()
            val detector = PoseDetection.getClient(options)
            try {
                val duration = retriever.open(applicationContext, uri)
                if (duration <= 0L) throw IllegalArgumentException("无法读取视频时长")
                if (duration > 180000L) throw IllegalArgumentException("请先将视频剪到 3 分钟以内")
                val events = mutableListOf<Map<String, Any>>()
                val states = arrayOf(ArmState(), ArmState())
                var t = 0L
                var frames = 0
                while (t < duration) {
                    val bitmap = retriever.frameAt(t)
                    if (bitmap != null) {
                        try {
                            val pose = Tasks.await(detector.process(InputImage.fromBitmap(bitmap, 0)))
                            val joints = arrayOf(intArrayOf(PoseLandmark.LEFT_SHOULDER, PoseLandmark.LEFT_ELBOW, PoseLandmark.LEFT_WRIST), intArrayOf(PoseLandmark.RIGHT_SHOULDER, PoseLandmark.RIGHT_ELBOW, PoseLandmark.RIGHT_WRIST))
                            for (i in 0..1) {
                                val s = pose.getPoseLandmark(joints[i][0]); val e = pose.getPoseLandmark(joints[i][1]); val w = pose.getPoseLandmark(joints[i][2])
                                if (s == null || e == null || w == null || minOf(s.inFrameLikelihood, e.inFrameLikelihood, w.inFrameLikelihood) < 0.5f) { states[i].armedAt = null; continue }
                                val ax = s.position.x - e.position.x; val ay = s.position.y - e.position.y
                                val bx = w.position.x - e.position.x; val by = w.position.y - e.position.y
                                val d = hypot(ax.toDouble(), ay.toDouble()) * hypot(bx.toDouble(), by.toDouble())
                                if (d < 0.0001) { states[i].armedAt = null; continue }
                                val angle = Math.toDegrees(acos(((ax * bx + ay * by) / d).coerceIn(-1.0, 1.0)))
                                val state = states[i]
                                if (state.armedAt != null && t - state.armedAt!! > 1200) state.armedAt = null
                                if (w.position.y <= s.position.y && angle < 115) {
                                    if (state.armedAt == null) state.armedAt = t
                                } else if (w.position.y < s.position.y && angle >= 135 && state.armedAt != null) {
                                    state.armedAt = null
                                    if (t - state.lastEvent >= 2000) { state.lastEvent = t; events.add(mapOf("timeMs" to t, "arm" to if (i == 0) "左臂" else "右臂")) }
                                }
                            }
                            frames++
                        } finally { bitmap.recycle() }
                    }
                    t += 200
                }
                main.post { pending = null; result.success(mapOf("events" to events, "frames" to frames, "durationMs" to duration)) }
            } catch (e: Exception) {
                main.post { pending = null; result.error("ANALYSIS", e.message ?: "视频分析失败", null) }
            } finally { detector.close(); retriever.close() }
        }
    }
    private class ArmState(var armedAt: Long? = null, var lastEvent: Long = -10000)
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        buzzer?.release()
        buzzer = null
        videoReview?.close()
        videoReview = null
        liveBallDetector?.close()
        liveBallDetector = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() { executor.shutdownNow(); super.onDestroy() }
}
