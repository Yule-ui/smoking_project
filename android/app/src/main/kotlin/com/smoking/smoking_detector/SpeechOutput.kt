package com.smoking.smoking_detector

import android.app.Activity
import android.media.AudioAttributes
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class SpeechOutput(private val activity: Activity) {
    private data class Request(val text: String, val result: MethodChannel.Result, val wait: Boolean)
    private var engine: TextToSpeech? = null
    private var ready = false
    private var pending: Request? = null
    private var completion: Pair<String, MethodChannel.Result>? = null
    private var serial = 0L

    fun speak(text: String, result: MethodChannel.Result, wait: Boolean = false) {
        val request = Request(text, result, wait)
        if (ready) { play(request); return }
        pending?.result?.error("tts_busy", "语音正在初始化，请稍后重试", null)
        pending = request
        if (engine != null) return
        engine = TextToSpeech(activity) { status -> activity.runOnUiThread {
            if (status == TextToSpeech.SUCCESS) {
                val language = engine?.setLanguage(Locale.SIMPLIFIED_CHINESE) ?: TextToSpeech.LANG_NOT_SUPPORTED
                ready = language >= TextToSpeech.LANG_AVAILABLE
                engine?.setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                engine?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String?) { Log.i("SmokingTTS", "语音开始") }
                    override fun onDone(id: String?) {
                        Log.i("SmokingTTS", "语音完成")
                        complete(id, null)
                    }
                    @Deprecated("Android callback")
                    override fun onError(id: String?) {
                        Log.w("SmokingTTS", "语音播放失败")
                        complete(id, "语音播放失败，请检查系统文字转语音设置")
                    }
                    override fun onStop(id: String?, interrupted: Boolean) { complete(id, "已停止语音播放") }
                })
            }
            val next = pending
            pending = null
            if (ready && next != null) play(next)
            else {
                engine?.shutdown()
                engine = null
                next?.result?.error("tts_unavailable", "手机缺少可用的中文语音引擎，请在系统文字转语音设置中安装中文语音", null)
            }
        } }
    }

    private fun complete(id: String?, error: String?) {
        activity.runOnUiThread {
            val waiting = completion
            if (waiting != null && waiting.first == id) {
                completion = null
                if (error == null) waiting.second.success(null)
                else waiting.second.error("tts_failed", error, null)
            }
        }
    }

    private fun play(request: Request) {
        // 自动警告等待真正播完后才进入冷却；手动试听仍立即返回。
        completion?.second?.error("tts_cancelled", "已替换语音播放", null)
        completion = null
        val id = "clothing_notice_${++serial}"
        if (request.wait) completion = id to request.result
        val status = engine?.speak(request.text, TextToSpeech.QUEUE_FLUSH, null, id)
        if (status != TextToSpeech.SUCCESS) {
            completion = null
            request.result.error("tts_failed", "语音播放失败，请检查系统文字转语音设置", null)
        } else if (!request.wait) request.result.success(null)
    }

    fun stop() {
        pending?.result?.error("tts_cancelled", "已取消语音播放", null)
        pending = null
        completion?.second?.error("tts_cancelled", "已停止语音播放", null)
        completion = null
        engine?.stop()
    }

    fun close() {
        stop()
        engine?.shutdown()
        engine = null
        ready = false
    }
}
