package com.hoowhoami.echotv

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import java.io.File

/// Process-isolated Hiker (海阔) QuickJS evaluator.
///
/// Runs in the `:hiker` process (see AndroidManifest). Rule code
/// is untrusted third-party JavaScript; evaluating it in-process
/// segfaulted the whole app on Jason's TV box (1.1.80/1.1.81:
/// entering a title from home and opening a mini-program both
/// crashed to the launcher, even after evaluations were
/// serialised). In its own process a native crash only kills
/// this service: the main app gets a binder-death error, shows
/// a readable message, and the next evaluation rebinds a fresh
/// process. Scripts and results travel through cache files
/// because Binder transactions cap out near 1 MB while rule
/// scripts with network responses run to several MB.
class HikerEvalService : Service() {
    private lateinit var thread: Thread
    private lateinit var looper: Looper
    private lateinit var messenger: Messenger

    override fun onCreate() {
        super.onCreate()
        System.loadLibrary("dtv_hiker_js")
        // Explicit 8 MB stack: HandlerThread's default stack is
        // small, and deep rule evaluation (detail pages parse
        // whole HTML/JSON payloads in C) overflowed it and
        // segfaulted this process on Jason's TV box — home
        // listed fine, tapping a title always died with
        // 异常退出 (1.1.82). QuickJS's own stack limit only
        // guards JS frames, not C recursion in its parsers.
        val ready = java.util.concurrent.CountDownLatch(1)
        thread = Thread(null, {
            Looper.prepare()
            looper = Looper.myLooper()!!
            messenger = Messenger(Handler(looper) { message ->
                if (message.what == MSG_EVAL) evaluate(message)
                true
            })
            ready.countDown()
            Looper.loop()
        }, "dtv-hiker-eval", 8L * 1024 * 1024)
        thread.start()
        ready.await()
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        looper.quitSafely()
        super.onDestroy()
    }

    private fun evaluate(message: Message) {
        val data = message.data
        val inputPath = data.getString(KEY_INPUT)
        val outputPath = data.getString(KEY_OUTPUT)
        val replyTo = message.replyTo ?: return
        var status = STATUS_ERROR
        try {
            if (inputPath != null && outputPath != null) {
                val source = File(inputPath).readBytes()
                val output = nativeEval(source)
                if (output != null) {
                    File(outputPath).writeBytes(output)
                    status = STATUS_OK
                }
            }
        } catch (_: Throwable) {
            status = STATUS_ERROR
        }
        val reply = Message.obtain(null, MSG_RESULT, status, 0)
        try {
            replyTo.send(reply)
        } catch (_: Throwable) {
            // Main process gone; nothing to report to.
        }
    }

    private external fun nativeEval(source: ByteArray): ByteArray?

    companion object {
        const val MSG_EVAL = 1
        const val MSG_RESULT = 2
        const val STATUS_OK = 0
        const val STATUS_ERROR = 1
        const val KEY_INPUT = "input"
        const val KEY_OUTPUT = "output"

        fun evalMessage(inputPath: String, outputPath: String, replyTo: Messenger): Message {
            val message = Message.obtain(null, MSG_EVAL)
            message.data = Bundle().apply {
                putString(KEY_INPUT, inputPath)
                putString(KEY_OUTPUT, outputPath)
            }
            message.replyTo = replyTo
            return message
        }
    }
}
