package com.superlibrary.super_library

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Adds OTP auto-read through Google's SMS User Consent API.
 *
 * Dart calls "start" on the `superlibrary/sms_consent` channel when the OTP
 * screen opens. When the next SMS with a code arrives, Android shows a
 * one-tap consent sheet; on Allow, the full SMS text is sent back to Dart
 * via "sms", where the 4-digit code is extracted and filled in.
 * No READ_SMS permission and no app-hash in the SMS template are needed.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "superlibrary/sms_consent"
    private val consentRequestCode = 4711
    private var channel: MethodChannel? = null
    private var receiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    try {
                        startListening()
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("sms_consent", e.message, null)
                    }
                }
                "stop" -> {
                    stopListening()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startListening() {
        stopListening()
        SmsRetriever.getClient(this).startSmsUserConsent(null)

        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent == null || intent.action != SmsRetriever.SMS_RETRIEVED_ACTION) return
                val extras: Bundle = intent.extras ?: return
                val status: Status? = if (Build.VERSION.SDK_INT >= 33) {
                    extras.getParcelable(SmsRetriever.EXTRA_STATUS, Status::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    extras.getParcelable(SmsRetriever.EXTRA_STATUS)
                }
                if (status?.statusCode != CommonStatusCodes.SUCCESS) return

                val consent: Intent? = if (Build.VERSION.SDK_INT >= 33) {
                    extras.getParcelable(SmsRetriever.EXTRA_CONSENT_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    extras.getParcelable(SmsRetriever.EXTRA_CONSENT_INTENT)
                }
                if (consent == null) return

                // Only launch Google Play services' own consent screen.
                val target = consent.resolveActivity(packageManager)
                if (target == null || target.packageName != "com.google.android.gms") return
                consent.flags = consent.flags and
                    (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION).inv()
                try {
                    @Suppress("DEPRECATION")
                    startActivityForResult(consent, consentRequestCode)
                } catch (_: Exception) {
                }
            }
        }
        val filter = IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(r, filter, SmsRetriever.SEND_PERMISSION, null, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(r, filter, SmsRetriever.SEND_PERMISSION, null)
        }
        receiver = r
    }

    private fun stopListening() {
        receiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
            }
        }
        receiver = null
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == consentRequestCode) {
            if (resultCode == RESULT_OK && data != null) {
                val message = data.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE)
                if (message != null) channel?.invokeMethod("sms", message)
            }
            stopListening()
        }
    }

    override fun onDestroy() {
        stopListening()
        super.onDestroy()
    }
}
