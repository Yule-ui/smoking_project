package com.smoking.smoking_detector

import android.app.Activity
import android.media.AudioAttributes
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class SpeechOutput(private val activity: Activity) {
    private var engine: TextToSpeech? = null
    private var ready = false
    private var pending: Pair<String, MethodChannel.Result>? = null

    fun speak(text: String, result: MethodChannel.Result) {
        if (ready) {
            play(text, result)
            return
        }
        pending?.second?.error("tts_busy", "语音正在初始化，请稍后重试", null)
        pending = text to result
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
                    override fun onDone(id: String?) { Log.i("SmokingTTS", "语音完成") }
                    @Deprecated("Android callback")
                    override fun onError(id: String?) { Log.w("SmokingTTS", "语音播放失败") }
                })
            }
            val next = pending
            pending = null
            if (ready && next != null) play(next.first, next.second)
            else {
                engine?.shutdown()
                engine = null
                next?.second?.error("tts_unavailable", "手机缺少可用的中文语音引擎，请在系统文字转语音设置中安装中文语音", null)
            }
        } }
    }

    private fun play(text: String, result: MethodChannel.Result) {
        val status = engine?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "clothing_notice")
        if (status == TextToSpeech.SUCCESS) result.success(null)
        else result.error("tts_failed", "语音播放失败，请检查系统文字转语音设置", null)
    }

    fun stop() {
        pending?.second?.error("tts_cancelled", "已取消语音播放", null)
        pending = null
        engine?.stop()
    }

    fun close() {
        stop()
        engine?.shutdown()
        engine = null
        ready = false
    }
}
