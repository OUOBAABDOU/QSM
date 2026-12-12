package com.qsm.qsm

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(mobileHostEngine)

    override fun shouldDestroyEngineWithHost(): Boolean = MobileHotspotService.active == null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (shouldDestroyEngineWithHost()) FlutterEngineCache.getInstance().remove(mobileHostEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FlutterEngineCache.getInstance().put(mobileHostEngine, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mobileHostChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> startHotspot(result)
                    "status" -> result.success(MobileHotspotService.active)
                    "stop" -> {
                        stopService(Intent(this, MobileHotspotService::class.java))
                        result.success(null)
                    }
                    "identity" -> {
                        val context = applicationContext
                        thread(name = "QSM Host Identity") {
                            val identity = runCatching { MobileStoreIdentity.read(context) }
                            runOnUiThread {
                                identity.onSuccess { result.success(it) }.onFailure {
                                    result.error("HOST_IDENTITY", "L’identité sécurisée de l’hôte est indisponible.", null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("HOTSPOT", "Le point d’accès local demande Android 8 ou plus récent.", null)
            return
        }
        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            Manifest.permission.ACCESS_FINE_LOCATION
        }
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            MobileHotspotService.start(this, result)
        } else if (permissionResult == null) {
            permissionResult = result
            val permissions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                arrayOf(permission)
            } else {
                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, permission)
            }
            requestPermissions(permissions, hotspotRequest)
        } else {
            result.error("HOTSPOT", "Une autorisation est déjà en cours.", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != hotspotRequest) return
        val result = permissionResult ?: return
        permissionResult = null
        if (grantResults.lastOrNull() == PackageManager.PERMISSION_GRANTED) {
            MobileHotspotService.start(this, result)
        } else {
            result.error("HOTSPOT", "Autorise les appareils à proximité ou la localisation pour créer le point d’accès.", null)
        }
    }

    companion object {
        private const val hotspotRequest = 8742
    }
}
