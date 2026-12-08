package com.example.xiaoqi_app

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.io.File

class OfflineSpeechChannel : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private val main = Handler(Looper.getMainLooper())
    private var active: Session? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "xiaoqi_app/offline_speech")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        active?.let(::cancel)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "modelDirectory") {
            result.success(File(context.noBackupFilesDir, "offline_speech_plugin").absolutePath)
            return
        }
        val id = call.argument<Int>("session")
        if (id == null) {
            result.error("speech_failed", null, null)
            return
        }
        val session = active?.takeIf { it.id == id }
        when (call.method) {
            "prepare" -> prepare(id, result)
            "start" -> if (session == null) result.error("speech_failed", null, null)
                       else start(session, result)
            "stop" -> if (session == null) result.success("") else stop(session, result)
            "cancel" -> {
                session?.let(::cancel)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun prepare(id: Int, result: MethodChannel.Result) {
        active?.let(::cancel)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            !SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        ) {
            result.error("speech_system_unavailable", null, null)
            return
        }
        val recognizer = try {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        } catch (_: RuntimeException) {
            result.error("speech_system_unavailable", null, null)
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2_500L)
        }
        val session = Session(id, recognizer, intent, result)
        active = session
        recognizer.setRecognitionListener(session)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            // Some recognition services cannot answer support queries. The
            // recognizer remains strictly on-device in that case.
            val timeout = Runnable { finishPreparation(session) }
            session.supportTimeout = timeout
            main.postDelayed(timeout, 2_000)
            try {
                recognizer.checkRecognitionSupport(intent, context.mainExecutor,
                    object : RecognitionSupportCallback {
                        override fun onSupportResult(support: RecognitionSupport) {
                            if (active !== session || session.preparing == null) return
                            val installed = support.installedOnDeviceLanguages
                            val chinese = installed.firstOrNull { tag ->
                                val locale = Locale.forLanguageTag(tag.replace('_', '-'))
                                locale.language in setOf("zh", "cmn") && locale.script != "Hant" &&
                                    locale.country !in setOf("TW", "HK", "MO")
                            }
                            if (chinese == null) {
                                finishPreparation(session, "speech_language_unavailable")
                            } else {
                                intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, chinese.replace('_', '-'))
                                finishPreparation(session)
                            }
                        }

                        override fun onError(error: Int) {
                            finishPreparation(session, when (error) {
                                SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
                                SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                                    "speech_language_unavailable"
                                else -> null
                            })
                        }
                    },
                )
            } catch (_: RuntimeException) {
                finishPreparation(session)
            }
        } else {
            finishPreparation(session)
        }
    }

    private fun finishPreparation(session: Session, error: String? = null) {
        if (active !== session) return
        val result = session.preparing ?: return
        session.preparing = null
        session.supportTimeout?.let(main::removeCallbacks)
        session.supportTimeout = null
        if (error == null) {
            result.success(null)
        } else {
            active = null
            session.destroy()
            result.error(error, null, null)
        }
    }

    private fun start(session: Session, result: MethodChannel.Result) {
        try {
            session.recognizer?.startListening(session.intent)
            result.success(null)
        } catch (_: SecurityException) {
            cancel(session)
            result.error("error_permission", null, null)
        } catch (_: RuntimeException) {
            cancel(session)
            result.error("speech_failed", null, null)
        }
    }

    private fun stop(session: Session, result: MethodChannel.Result) {
        val outcome = session.outcome
        if (outcome != null) {
            active = null
            outcome.reply(result)
            return
        }
        if (session.stopping != null) {
            result.error("speech_failed", null, null)
            return
        }
        session.stopping = result
        if (!session.audioEnded) {
            try {
                session.recognizer?.stopListening()
            } catch (_: RuntimeException) {
                finish(session, Outcome(error = "speech_failed"))
            }
        }
    }

    private fun finish(session: Session, outcome: Outcome) {
        if (active !== session || session.outcome != null) return
        session.outcome = outcome
        session.destroy()
        session.stopping?.let { result ->
            session.stopping = null
            active = null
            outcome.reply(result)
        }
    }

    private fun cancel(session: Session) {
        active = null
        session.supportTimeout?.let(main::removeCallbacks)
        session.preparing?.error("speech_cancelled", null, null)
        session.stopping?.success("")
        session.destroy()
    }

    private data class Outcome(val text: String = "", val error: String? = null) {
        fun reply(result: MethodChannel.Result) {
            if (error == null) result.success(text) else result.error(error, null, null)
        }
    }

    private inner class Session(
        val id: Int,
        var recognizer: SpeechRecognizer?,
        val intent: Intent,
        var preparing: MethodChannel.Result?,
    ) : RecognitionListener {
        var supportTimeout: Runnable? = null
        var stopping: MethodChannel.Result? = null
        var outcome: Outcome? = null
        var audioEnded = false
        private var lastLevelAt = 0L

        fun destroy() {
            recognizer?.destroy()
            recognizer = null
        }

        override fun onResults(results: Bundle?) {
            val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                ?.firstOrNull().orEmpty()
            finish(this, Outcome(text = text))
        }

        override fun onError(error: Int) {
            val code = when (error) {
                SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> null
                SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
                SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE,
                SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
                    "speech_language_unavailable"
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "error_permission"
                else -> "speech_failed"
            }
            finish(this, Outcome(error = code))
        }

        override fun onRmsChanged(rmsdB: Float) {
            if (active !== this || audioEnded || !rmsdB.isFinite()) return
            val now = SystemClock.elapsedRealtime()
            if (now - lastLevelAt < 100) return
            lastLevelAt = now
            val level = ((rmsdB + 2.0) / 12.0).coerceIn(0.0, 1.0)
            channel.invokeMethod("level", mapOf("session" to id, "level" to level))
        }

        override fun onReadyForSpeech(params: Bundle?) = Unit
        override fun onBeginningOfSpeech() = Unit
        override fun onBufferReceived(buffer: ByteArray?) = Unit
        override fun onEndOfSpeech() { audioEnded = true }
        override fun onPartialResults(partialResults: Bundle?) = Unit
        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }
}
