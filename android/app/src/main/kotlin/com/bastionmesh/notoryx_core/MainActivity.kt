package com.bastionmesh.notoryx_core

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore

class MainActivity : FlutterFragmentActivity() {
    private var widgetChannel: MethodChannel? = null
    private var deepLinkSink: EventChannel.EventSink? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SecretClipboard.register(this, flutterEngine.dartExecutor.binaryMessenger)
        StayAwake.register(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/keep_alive")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        KeepAliveService.show(
                            this,
                            call.argument<String>("text") ?: "",
                            call.argument<String>("name"),
                            call.argument<String>("about"),
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        KeepAliveService.stop(this)
                        result.success(null)
                    }
                    // Back on the first page: closing it could end the radio link.
                    "toBackground" -> {
                        moveTaskToBack(true)
                        result.success(null)
                    }
                    "batteryUnrestricted" -> result.success(batteryUnrestricted())
                    "powerSave" -> result.success(
                        (getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode,
                    )
                    "requestBatteryUnrestricted" -> {
                        requestBatteryUnrestricted()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Whether using Bluetooth needs the person's leave.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/bluetooth")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "mustAsk" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                    else -> result.notImplemented()
                }
            }
        // Secure storage whose key is broken can't even be emptied by the
        // package that keeps it, so its files and its key go here.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/secure_storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "reset" -> try {
                        resetSecureStorage()
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("reset", e.message, null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Screens holding secrets (SARNEG code words) block screenshots,
        // screen recording and the recent-apps preview while they're open.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/screen_privacy")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Wi-Fi drops traffic sent to a group unless an app asks for it:
        // held while TAK positions are listened for on the group.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/multicast")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hold" -> result.success(holdMulticast())
                    "release" -> {
                        releaseMulticast()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        val heading = HeadingStream(this)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/heading")
            .setStreamHandler(heading)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/compass")
            .setMethodCallHandler(heading::handle)
        // Deep links: streams incoming meshcore:// URIs to Flutter.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/deeplink")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    deepLinkSink = events
                    // Cold-start link: app opened directly via a meshcore:// URI.
                    intent?.data?.takeIf { it.scheme == "meshcore" }?.let { uri ->
                        events?.success(uri.toString())
                        intent.data = null
                    }
                }
                override fun onCancel(arguments: Any?) { deepLinkSink = null }
            })
        widgetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "notoryx/widget")
        widgetChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    StatusWidget.update(this, call.arguments<Map<String, Any?>>() ?: emptyMap())
                    result.success(null)
                }
                "takeLaunch" -> {
                    val opened = intent?.action == StatusWidget.ACTION_OPEN_SAFETY
                    if (opened) intent.action = Intent.ACTION_MAIN
                    result.success(opened)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        StayAwake.unregister(flutterEngine.dartExecutor.binaryMessenger)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        // Backstop for the scheduled clipboard clear (see SecretClipboard).
        SecretClipboard.clearIfDue(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == StatusWidget.ACTION_OPEN_SAFETY) {
            widgetChannel?.invokeMethod("openSafety", null)
        }
        // Hot-start link: app already running, another app sends meshcore://.
        intent.data?.takeIf { it.scheme == "meshcore" }?.let { uri ->
            deepLinkSink?.success(uri.toString())
        }
    }

    override fun onDestroy() {
        releaseMulticast()
        StatusWidget.closed(this)
        KeepAliveService.closed(this)
        super.onDestroy()
    }

    /** Empties secure storage and deletes its key, as on a new install. */
    private fun resetSecureStorage() {
        for (name in listOf(
            "FlutterSecureStorage",
            "FlutterSecureKeyStorage",
            "FlutterSecureStorageConfiguration",
            "FlutterSecureStorageConfiguration:FlutterSecureStorage",
        )) {
            getSharedPreferences(name, Context.MODE_PRIVATE).edit().clear().commit()
        }
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        keys.aliases().toList()
            .filter { it.startsWith("$packageName.FlutterSecureStoragePluginKey") }
            .forEach(keys::deleteEntry)
    }

    private fun holdMulticast(): Boolean {
        return try {
            val lock = multicastLock ?: run {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                val made = wifi.createMulticastLock("notoryx-tak")
                made.setReferenceCounted(false)
                multicastLock = made
                made
            }
            lock.acquire()
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun releaseMulticast() {
        try {
            val lock = multicastLock
            if (lock != null && lock.isHeld) lock.release()
        } catch (e: Exception) {
            // Nothing held.
        }
    }

    private fun batteryUnrestricted(): Boolean {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        return power.isIgnoringBatteryOptimizations(packageName)
    }

    // Opens the system list; Google Play restricts asking for the exemption directly.
    private fun requestBatteryUnrestricted() {
        startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
    }
}
