package com.smoking.smoking_detector

import android.app.Activity
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

// 网络请求在后台执行；所有播放器和 Flutter 回调均在主线程操作。
class FishSpeechOutput(private val activity: Activity) {
    companion object {
        const val VOICE_ID = "f863a697cb9144c492d4f82dd559fa79"
    }
    private val executor = Executors.newSingleThreadExecutor()
    @Volatile private var serial = 0L
    @Volatile private var connection: HttpURLConnection? = null
    private var player: MediaPlayer? = null
    private var audioFile: File? = null
    private var pending: MethodChannel.Result? = null

    fun speak(text: String, key: String, result: MethodChannel.Result) {
        stop()
        if (key.isBlank()) {
            result.error("fish_key", "请先在 API 设置中填写 Fish Audio API Key", null)
            return
        }
        val requestId = serial
        pending = result
        executor.execute {
            var file: File? = null
            var request: HttpURLConnection? = null
            try {
                if (serial != requestId) return@execute
                request = URL("https://api.fish.audio/v1/tts").openConnection() as HttpURLConnection
                connection = request
                if (serial != requestId) return@execute
                request.requestMethod = "POST"
                request.connectTimeout = 15000
                request.readTimeout = 40000
                request.instanceFollowRedirects = false
                request.doOutput = true
                request.setRequestProperty("Authorization", "Bearer ${key.trim()}")
                request.setRequestProperty("Content-Type", "application/json")
                request.setRequestProperty("model", "s3-pro")
                val body = JSONObject().put("reference_id", VOICE_ID)
                    .put("text", "[happy] $text").put("format", "mp3")
                    .put("latency", "balanced").toString().toByteArray(Charsets.UTF_8)
                request.outputStream.use { it.write(body) }
                val status = request.responseCode
                if (status != 200) {
                    val message = when (status) {
                        401 -> "Fish 密钥无效，请检查 API 设置"
                        402 -> "Fish API 余额不足，请充值后重试"
                        403 -> "Fish 密钥缺少合成权限，或该音色不可访问"
                        400, 404 -> "Fish 不接受当前音色或参数，请检查音色是否可用"
                        429 -> "Fish 请求过于频繁，请稍后重试"
                        else -> "Fish 服务暂不可用（$status），请稍后重试"
                    }
                    throw IllegalStateException(message)
                }
                // 防止把接口的错误 JSON 当作 MP3 播放。
                if (request.contentType.orEmpty().contains("json", ignoreCase = true)) {
                    throw IllegalStateException("Fish 未返回有效音频，请重试")
                }
                val downloaded = File.createTempFile("fish_notice_", ".mp3", activity.cacheDir)
                file = downloaded
                request.inputStream.use { input -> downloaded.outputStream().use { input.copyTo(it) } }
                check(downloaded.length() > 0) { "Fish 返回空音频，请重试" }
                activity.runOnUiThread {
                    if (serial != requestId) downloaded.delete()
                    else play(downloaded, requestId)
                }
                file = null // 所有权交给主线程，播放结束或取消时删除。
            } catch (error: Exception) {
                val message = when (error) {
                    is IllegalStateException -> error.message ?: "Fish 语音合成失败"
                    is java.net.SocketTimeoutException -> "Fish 合成超时，请检查网络后重试"
                    else -> "无法完成 Fish 语音合成，请检查网络后重试"
                }
                activity.runOnUiThread {
                    if (serial == requestId) finish(message)
                }
            } finally {
                file?.delete()
                request?.disconnect()
                if (connection === request) connection = null
            }
        }
    }

    private fun play(file: File, requestId: Long) {
        try {
            audioFile = file
            val next = MediaPlayer()
            player = next
            next.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            next.setDataSource(file.absolutePath)
            next.setOnPreparedListener {
                if (serial == requestId) {
                    it.start()
                    Log.i("SmokingFish", "语音开始")
                }
            }
            next.setOnCompletionListener {
                if (serial == requestId) {
                    Log.i("SmokingFish", "语音完成")
                    finish(null)
                }
            }
            next.setOnErrorListener { _, _, _ ->
                if (serial == requestId) finish("Fish 音频播放失败，请重新试听")
                true
            }
            next.prepareAsync()
        } catch (_: Exception) {
            finish("Fish 音频播放失败，请重新试听")
        }
    }

    private fun finish(error: String?) {
        player?.release()
        player = null
        audioFile?.delete()
        audioFile = null
        val result = pending
        pending = null
        if (error == null) result?.success(null)
        else result?.error("fish_speech", error, null)
    }

    fun stop() {
        serial++
        val active = connection
        connection = null
        if (active != null) Thread { active.disconnect() }.start()
        finish("已停止语音播放")
    }

    fun close() {
        stop()
        executor.shutdownNow()
    }
}
