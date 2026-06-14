package com.example.expense_tracker

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.MethodChannel

class NotificationListener : NotificationListenerService() {

    companion object {
        // Set by MainActivity when the Flutter engine is running.
        // Null when the app is closed / the engine has been torn down.
        var channel: MethodChannel? = null
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val text = sbn.notification.extras
            .getCharSequence("android.text")?.toString() ?: return

        // Quick pre-filter: too short or contains OTP — skip.
        if (text.length < 10 || text.contains("OTP", ignoreCase = true)) return

        val ch = channel
        if (ch != null) {
            // App is running — delegate to Flutter/Dart for full processing
            // (includes BLE scan + auto-split).
            ch.invokeMethod("onNotification", text)
        } else {
            // App is closed — write the transaction natively so it is
            // available the next time the user opens the app.
            NativeTransactionProcessor.process(applicationContext, text)
        }
    }
}
