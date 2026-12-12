package com.qsm.qsm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.Collections

internal const val mobileHostChannel = "qsm/mobile_host"
internal const val mobileHostEngine = "qsm_application"

class MobileHotspotService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var closing = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == stopAction) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            fail("Le point d’accès local de QSM demande Android 8 ou plus récent.")
            return START_NOT_STICKY
        }
        if (reservation != null || active != null || pending == null) return START_NOT_STICKY
        try {
            val notification = foregroundNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(notificationId, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(notificationId, notification)
            }
            val before = wifiAddresses().toSet()
            val manager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            manager.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(value: WifiManager.LocalOnlyHotspotReservation) {
                    if (closing) {
                        value.close()
                        return
                    }
                    reservation = value
                    val ssid: String?
                    val password: String?
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        ssid = value.softApConfiguration.ssid
                        password = value.softApConfiguration.passphrase
                    } else {
                        @Suppress("DEPRECATION")
                        val configuration = value.wifiConfiguration
                        ssid = configuration?.SSID?.removeSurrounding("\"")
                        password = configuration?.preSharedKey?.removeSurrounding("\"")
                    }
                    if (ssid.isNullOrEmpty() || password.isNullOrEmpty()) {
                        fail("Android a renvoyé un point d’accès sans identifiants.")
                        return
                    }
                    readAddress(before, ssid, password, 24)
                }

                override fun onStopped() {
                    if (!closing) fail("Le point d’accès local a été arrêté par Android.")
                }

                override fun onFailed(reason: Int) {
                    fail("Android ne peut pas démarrer le point d’accès local ($reason). Vérifie le Wi-Fi, la localisation et le partage de connexion.")
                }
            }, handler)
            handler.postDelayed({
                if (pending != null) fail("Le démarrage du point d’accès a expiré.")
            }, 20000)
        } catch (error: Exception) {
            fail("Android a refusé le démarrage du point d’accès local. Vérifie les autorisations.")
        }
        return START_NOT_STICKY
    }

    private fun foregroundNotification(): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(NotificationChannel(
            notificationChannel, "Magasin QSM local", NotificationManager.IMPORTANCE_LOW
        ))
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, MobileHotspotService::class.java).setAction(stopAction),
            PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, notificationChannel)
            .setContentTitle("QSM • Téléphone hôte")
            .setContentText("Point d’accès local du magasin")
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Arrêter", stop).build())
            .setOngoing(true)
            .build()
    }

    private fun wifiAddresses(): List<Pair<String, String>> {
        val interfaces = NetworkInterface.getNetworkInterfaces() ?: return emptyList()
        return Collections.list(interfaces).flatMap { item ->
            val name = item.name.lowercase()
            if (!listOf("wlan", "ap", "swlan", "wifi", "softap", "br").any { name.startsWith(it) }) {
                return@flatMap emptyList()
            }
            Collections.list(item.inetAddresses).filterIsInstance<Inet4Address>()
                .filter { it.isSiteLocalAddress }
                .mapNotNull { address -> address.hostAddress?.let { name to it } }
        }
    }

    private fun readAddress(before: Set<Pair<String, String>>, ssid: String, password: String, attempts: Int) {
        if (closing) return
        val addresses = runCatching { wifiAddresses() }.getOrDefault(emptyList())
        val address = addresses.firstOrNull { it !in before && !it.first.startsWith("wlan") }
            ?: addresses.firstOrNull { it !in before }
        if (address != null) {
            val details = mapOf("ssid" to ssid, "password" to password, "address" to address.second)
            active = details
            pending?.success(details)
            pending = null
        } else if (attempts > 0) {
            handler.postDelayed({ readAddress(before, ssid, password, attempts - 1) }, 500)
        } else {
            fail("Android n’a pas attribué d’adresse IPv4 au point d’accès du magasin.")
        }
    }

    private fun fail(message: String) {
        pending?.error("HOTSPOT", message, null)
        pending = null
        stopSelf()
    }

    override fun onDestroy() {
        closing = true
        handler.removeCallbacksAndMessages(null)
        reservation?.close()
        reservation = null
        val wasActive = active != null
        active = null
        pending?.error("HOTSPOT", "Le démarrage a été interrompu.", null)
        pending = null
        if (wasActive) {
            FlutterEngineCache.getInstance().get(mobileHostEngine)?.let {
                MethodChannel(it.dartExecutor.binaryMessenger, mobileHostChannel).invokeMethod("stopped", null)
            }
        }
        super.onDestroy()
    }

    companion object {
        private const val notificationId = 8741
        private const val notificationChannel = "qsm_store_host"
        private const val stopAction = "com.qsm.qsm.STOP_LOCAL_STORE"
        private var pending: MethodChannel.Result? = null
        var active: Map<String, String>? = null
            private set

        fun start(context: Context, result: MethodChannel.Result) {
            active?.let { result.success(it); return }
            if (pending != null) {
                result.error("HOTSPOT", "Un démarrage est déjà en cours.", null)
                return
            }
            pending = result
            try {
                context.startForegroundService(Intent(context, MobileHotspotService::class.java))
            } catch (error: Exception) {
                pending = null
                result.error("HOTSPOT", "Démarre le partage lorsque QSM est au premier plan.", null)
            }
        }
    }
}
