package com.hoowhoami.echotv

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Main-process side of the process-isolated Hiker evaluator.
///
/// Dart serialises evaluations, so at most one request is in
/// flight. If the :hiker process dies mid-evaluation (native
/// crash in untrusted rule code), the pending call completes
/// with an error instead of taking the app down, and the next
/// call binds a fresh process.
object HikerEvalClient {
    private var appContext: Context? = null
    private var service: Messenger? = null
    private var binding = false
    private var pending: MethodChannel.Result? = null
    private var pendingPaths: Pair<String, String>? = null

    private val replyMessenger = Messenger(Handler(Looper.getMainLooper()) { message ->
        if (message.what == HikerEvalService.MSG_RESULT) {
            val result = pending
            pending = null
            pendingPaths = null
            if (message.arg1 == HikerEvalService.STATUS_OK) {
                result?.success(true)
            } else {
                result?.error("hiker_eval_failed", "规则执行失败或超过资源限制", null)
            }
        }
        true
    })

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            binding = false
            service = binder?.let { Messenger(it) }
            sendPending()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            // The :hiker process died, most likely a native crash
            // while evaluating rule code. Fail the pending call;
            // the next evaluation rebinds a fresh process.
            service = null
            binding = false
            val result = pending
            pending = null
            pendingPaths = null
            result?.error(
                "hiker_eval_crashed",
                "海阔规则运行组件异常退出，已隔离重启，请重试",
                null,
            )
        }
    }

    fun register(context: Context, messenger: BinaryMessenger) {
        appContext = context.applicationContext
        MethodChannel(messenger, "dtv/hiker_eval").setMethodCallHandler { call, result ->
            if (call.method != "evaluate") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val input = call.argument<String>("input")
            val output = call.argument<String>("output")
            if (input == null || output == null) {
                result.error("hiker_eval_args", "缺少规则文件路径", null)
                return@setMethodCallHandler
            }
            if (pending != null) {
                result.error("hiker_eval_busy", "规则运行组件忙，请重试", null)
                return@setMethodCallHandler
            }
            pending = result
            pendingPaths = input to output
            if (service != null) {
                sendPending()
            } else if (!binding) {
                binding = true
                val intent = Intent(appContext, HikerEvalService::class.java)
                val bound = appContext?.bindService(
                    intent,
                    connection,
                    Context.BIND_AUTO_CREATE,
                ) ?: false
                if (!bound) {
                    binding = false
                    pending = null
                    pendingPaths = null
                    result.error(
                        "hiker_eval_unavailable",
                        "安装包缺少海阔规则运行组件",
                        null,
                    )
                }
            }
        }
    }

    private fun sendPending() {
        val paths = pendingPaths ?: return
        val target = service ?: return
        try {
            target.send(
                HikerEvalService.evalMessage(paths.first, paths.second, replyMessenger),
            )
        } catch (_: Throwable) {
            // Binder died between connect and send.
            service = null
            val result = pending
            pending = null
            pendingPaths = null
            result?.error(
                "hiker_eval_crashed",
                "海阔规则运行组件异常退出，已隔离重启，请重试",
                null,
            )
        }
    }
}
