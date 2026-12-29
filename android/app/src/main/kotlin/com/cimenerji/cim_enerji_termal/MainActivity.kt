package com.cimenerji.cim_enerji_termal

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.cimenerji.termal/wifi"
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var boundNetwork: Network? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanWifiNetworks" -> scanWifiNetworks(result)
                    "getCurrentWifiSsid" -> result.success(getCurrentWifiSsid())
                    "bindToWifiNetwork" -> {
                        val ssid = call.argument<String>("ssid") ?: "ESP32_Ustoz_AP"
                        val password = call.argument<String>("password")
                        bindToWifiNetwork(ssid, password, result)
                    }
                    "bindCurrentWifi" -> bindCurrentWifiForLocalTraffic(result)
                    "unbindNetwork" -> {
                        unbindProcessNetwork()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun scanWifiNetworks(result: MethodChannel.Result) {
        try {
            val wifiManager =
                applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            if (!wifiManager.isWifiEnabled) {
                result.success(
                    mapOf(
                        "wifiEnabled" to false,
                        "networks" to emptyList<Map<String, Any>>()
                    )
                )
                return
            }
            try {
                wifiManager.startScan()
            } catch (_: SecurityException) {
                // Konum/Wi-Fi izni eksikse son önbellekteki sonuçları dene
            }
            val scanResults = try {
                wifiManager.scanResults ?: emptyList()
            } catch (_: SecurityException) {
                emptyList()
            }
            val networks = scanResults
                .filter { it.SSID.isNotBlank() }
                .groupBy { it.SSID }
                .map { (_, items) ->
                    val best = items.maxByOrNull { it.level }!!
                    mapOf(
                        "ssid" to best.SSID,
                        "bssid" to (best.BSSID ?: ""),
                        "rssi" to best.level,
                        "frequency" to best.frequency,
                        "capabilities" to (best.capabilities ?: "")
                    )
                }
                .sortedByDescending { it["rssi"] as Int }

            result.success(
                mapOf(
                    "wifiEnabled" to true,
                    "currentSsid" to (getCurrentWifiSsid() ?: ""),
                    "networks" to networks
                )
            )
        } catch (e: Exception) {
            result.error("WIFI_SCAN_ERROR", e.message, null)
        }
    }

    @Suppress("DEPRECATION")
    private fun getCurrentWifiSsid(): String? {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = boundNetwork ?: cm.activeNetwork
            val caps = if (network != null) cm.getNetworkCapabilities(network) else null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && caps?.transportInfo is WifiInfo) {
                val ssid = (caps.transportInfo as WifiInfo).ssid
                cleanSsid(ssid)
            } else {
                val wifiManager =
                    applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                cleanSsid(wifiManager.connectionInfo?.ssid)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun cleanSsid(raw: String?): String? {
        if (raw.isNullOrBlank() || raw == "<unknown ssid>") return null
        return raw.removePrefix("\"").removeSuffix("\"")
    }

    /**
     * İnternet bağlantısı olmayan yerel ESP32 Wi-Fi ağına (ESP32_Ustoz_AP)
     * uygulama sürecini yönlendirir.
     */
    private fun bindCurrentWifiForLocalTraffic(result: MethodChannel.Result) {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            var foundWifi: Network? = null
            for (net in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(net)
                if (caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                    foundWifi = net
                    break
                }
            }
            if (foundWifi != null) {
                cm.bindProcessToNetwork(foundWifi)
                boundNetwork = foundWifi
                result.success(
                    mapOf(
                        "bound" to true,
                        "ssid" to (getCurrentWifiSsid() ?: ""),
                        "message" to "Yerel trafik Wi-Fi ağına yönlendirildi."
                    )
                )
            } else {
                result.success(
                    mapOf(
                        "bound" to false,
                        "message" to "Aktif Wi-Fi ağı bulunamadı. Lütfen telefonda ESP32_Ustoz_AP ağına bağlanın."
                    )
                )
            }
        } catch (e: Exception) {
            result.error("BIND_WIFI_ERROR", e.message, null)
        }
    }

    /**
     * Android 10+ (API 29+) için WifiNetworkSpecifier kullanarak doğrudan ESP32 SoftAP
     * ağına bağlanır ve internet olmasa bile HTTP trafiğini bu ağa yönlendirir.
     */
    private fun bindToWifiNetwork(
        ssid: String,
        password: String?,
        result: MethodChannel.Result
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            bindCurrentWifiForLocalTraffic(result)
            return
        }

        try {
            unbindProcessNetwork()
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val specBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
            if (!password.isNullOrBlank()) {
                specBuilder.setWpa2Passphrase(password)
            }
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specBuilder.build())
                .build()

            var responded = false
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    boundNetwork = network
                    cm.bindProcessToNetwork(network)
                    if (!responded) {
                        responded = true
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "bound" to true,
                                    "ssid" to ssid,
                                    "message" to "$ssid ağına bağlanıldı ve yerel trafik yönlendirildi."
                                )
                            )
                        }
                    }
                }

                override fun onUnavailable() {
                    if (!responded) {
                        responded = true
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "bound" to false,
                                    "message" to "$ssid ağına bağlantı kurulamadı veya kullanıcı tarafından iptal edildi."
                                )
                            )
                        }
                    }
                }

                override fun onLost(network: Network) {
                    if (boundNetwork == network) {
                        cm.bindProcessToNetwork(null)
                        boundNetwork = null
                    }
                }
            }

            networkCallback = callback
            cm.requestNetwork(request, callback)
        } catch (e: Exception) {
            result.error("CONNECT_WIFI_ERROR", e.message, null)
        }
    }

    private fun unbindProcessNetwork() {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            cm.bindProcessToNetwork(null)
            networkCallback?.let {
                try {
                    cm.unregisterNetworkCallback(it)
                } catch (_: Exception) {
                }
            }
            networkCallback = null
            boundNetwork = null
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        unbindProcessNetwork()
        super.onDestroy()
    }
}
