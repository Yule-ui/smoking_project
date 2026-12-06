package com.smoking.smoking_detector

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.view.View
import android.view.ViewGroup
import androidx.camera.core.Camera
import androidx.camera.core.ImageAnalysis
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.ultralytics.yolo.BasePredictor
import com.ultralytics.yolo.InferenceModel
import com.ultralytics.yolo.YOLOView
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var noticePlayer: MediaPlayer? = null
    private var detectionFullscreen = false
    private val speech by lazy { FishSpeechOutput(this) }
    private val vlmSettings by lazy { VlmSettings(this) }

    private fun applyFullscreen() {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (detectionFullscreen) controller.hide(WindowInsetsCompat.Type.systemBars())
        else controller.show(WindowInsetsCompat.Type.systemBars())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyFullscreen()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smoking_detector/vlm")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getApiKey" -> result.success(vlmSettings.read())
                        "getFishApiKey" -> result.success(vlmSettings.read("fish_secret"))
                        "setFishApiKey" -> {
                            vlmSettings.save(call.arguments as? String ?: "", "fish_secret")
                            result.success(null)
                        }
                        "getHandledSmokeEvent" -> result.success(vlmSettings.handledSmokeEvent())
                        "setHandledSmokeEvent" -> {
                            vlmSettings.saveHandledSmokeEvent(call.arguments as String)
                            result.success(null)
                        }
                        "setApiKey" -> {
                            vlmSettings.save(call.arguments as? String ?: "")
                            result.success(null)
                        }
                        "previewFish" -> {
                            stopNotice()
                            speech.speak("[语气庄重而坚定] 穿白色衬衫的朋友，烟气害及旁人，有伤公共福祉。<emphasis>此处严禁吸烟</emphasis>，<forceful>请勿违规</forceful>，望您配合。", call.arguments as? String ?: "", result)
                        }
                        "speak" -> {
                            stopNotice()
                            speech.speak(call.arguments as? String ?: "", vlmSettings.read("fish_secret"), result)
                        }
                        "speakAndWait" -> {
                            stopNotice()
                            speech.speak(call.arguments as? String ?: "", vlmSettings.read("fish_secret"), result)
                        }
                        "stopSpeech" -> { speech.stop(); result.success(null) }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("vlm_native", "手机端设置或语音操作失败，请重试", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smoking_detector/display")
            .setMethodCallHandler { call, result ->
                if (call.method == "fullscreen") {
                    detectionFullscreen = call.arguments == true
                    applyFullscreen()
                    result.success(null)
                } else result.notImplemented()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smoking_detector/audio")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        speech.stop()
                        stopNotice()
                        try {
                            val player = MediaPlayer()
                            noticePlayer = player
                            player.setAudioAttributes(AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build())
                            val asset = FlutterInjector.instance().flutterLoader()
                                .getLookupKeyForAsset("SpongeBob.mp3")
                            assets.openFd(asset).use { file ->
                                player.setDataSource(file.fileDescriptor, file.startOffset, file.length)
                            }
                            player.setOnCompletionListener { stopNotice() }
                            player.prepare()
                            player.start()
                            result.success(null)
                        } catch (error: Exception) {
                            stopNotice()
                            result.error("audio_playback", error.toString(), null)
                        }
                    }
                    "stop" -> {
                        stopNotice()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smoking_detector/diagnostics")
            .setMethodCallHandler { call, result ->
                if (call.method != "snapshot") {
                    result.notImplemented()
                } else {
                    try {
                        result.success(cameraSnapshot())
                    } catch (error: Exception) {
                        result.error("diagnostic_snapshot", error.toString(), null)
                    }
                }
            }
    }

    private fun stopNotice() {
        noticePlayer?.release()
        noticePlayer = null
    }

    override fun onStop() {
        stopNotice()
        speech.stop()
        super.onStop()
    }

    override fun onDestroy() {
        speech.close()
        super.onDestroy()
    }

    private fun findYolo(view: View): YOLOView? {
        if (view is YOLOView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                findYolo(view.getChildAt(i))?.let { return it }
            }
        }
        return null
    }

    private fun readField(owner: Any, type: Class<*>, name: String): Any? =
        type.getDeclaredField(name).apply { isAccessible = true }.get(owner)

    private fun cameraSnapshot(): Map<String, Any?> {
        val view = findYolo(window.decorView) ?: return mapOf("ready" to false)
        val analysis = readField(view, YOLOView::class.java, "imageAnalysisUseCase") as? ImageAnalysis
        val camera = readField(view, YOLOView::class.java, "camera") as? Camera
        val predictor = readField(view, YOLOView::class.java, "predictor") as? BasePredictor
        val model = predictor?.let {
            readField(it, BasePredictor::class.java, "rtModel") as? InferenceModel
        }
        val resolution = analysis?.resolutionInfo
        return mapOf(
            "ready" to (predictor != null && camera != null && resolution != null),
            "activityHasWindowFocus" to hasWindowFocus(),
            "activityDestroyed" to isDestroyed,
            "analysisBound" to (resolution != null),
            "cameraPermission" to (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED),
            "analysisResolution" to resolution?.resolution?.let { listOf(it.width, it.height) },
            "analysisCropRect" to resolution?.cropRect?.let { listOf(it.left, it.top, it.right, it.bottom) },
            "analysisOutputFormat" to analysis?.outputImageFormat?.let {
                if (it == ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888) "RGBA_8888" else it.toString()
            },
            "analysisRotationDegrees" to resolution?.rotationDegrees,
            "lastFrameRotationDegrees" to predictor?.cameraRotationDegrees,
            "sensorRotationDegrees" to camera?.cameraInfo?.sensorRotationDegrees,
            "displayRotation" to view.display?.rotation,
            "viewSize" to listOf(view.width, view.height),
            "frontCamera" to predictor?.isFrontCamera,
            "accelerator" to model?.accelerator,
            "inputDimsNHWC" to model?.inputDims?.toList(),
            "inputUsesNchw" to model?.inputUsesNchw,
            "outputDims" to model?.outputDims?.map { it.toList() },
            "modelSize" to predictor?.inputSize?.let { listOf(it.width, it.height) },
            "nativeConfidenceThreshold" to predictor?.CONFIDENCE_THRESHOLD,
            "nativeIouThreshold" to predictor?.IOU_THRESHOLD,
            "classNames" to predictor?.labels,
        )
    }
}
