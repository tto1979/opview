package com.ct921.topview

import android.util.Log
import java.net.Inet4Address
import java.net.NetworkInterface
import org.webrtc.NetworkChangeDetector
import org.webrtc.NetworkChangeDetectorFactory
import org.webrtc.NetworkMonitor
import org.webrtc.NetworkMonitorAutoDetect

/**
 * TOP: the live view (WebRTC) on the phone that shares its hotspot with the device.
 *
 * libwebrtc on Android gathers ICE candidates only on the networks ConnectivityManager reports, and the hotspot
 * (tethering) interface is not one: on that phone the live view had no candidate that reaches the device, while the
 * app's HTTP requests (drives, settings) did. This reports the hotspot interface to libwebrtc as a network with
 * handle 0, which BindSocketToNetwork treats as "not implemented": the socket is then bound to the interface's
 * address only, not to an Android network, the same way the app's HTTP requests reach the device.
 *
 * libwebrtc keys its networks by handle, so only one interface can get handle 0.
 */
object HotspotNetwork {
    private const val TAG = "topview"

    // hotspot, USB and Bluetooth tethering interfaces (a wlan* only when it isn't one of the phone's networks)
    private val PREFIXES = listOf("ap", "swlan", "softap", "wlan", "rndis", "usb", "ncm", "bt-pan")

    @Volatile private var installed = false

    /** Before the first peer connection: libwebrtc takes the factory only while it isn't watching the networks. */
    fun install() {
        if (installed) return
        try {
            NetworkMonitor.getInstance().setNetworkChangeDetectorFactory(NetworkChangeDetectorFactory { observer, context ->
                Detector(NetworkMonitorAutoDetect(observer, context))
            })
            installed = true
        } catch (e: Throwable) {
            Log.w(TAG, "WebRTC: can't add the hotspot interface", e)
        }
    }

    private class Detector(private val base: NetworkMonitorAutoDetect) : NetworkChangeDetector by base {
        override fun getActiveNetworkList(): List<NetworkChangeDetector.NetworkInformation>? {
            val networks = base.activeNetworkList ?: return null
            val hotspot = try {
                hotspot(networks.map { it.name }.toSet())
            } catch (e: Exception) {
                Log.w(TAG, "WebRTC: can't list the interfaces", e)
                null
            }
            return if (hotspot == null) networks else networks + hotspot
        }
    }

    private fun hotspot(known: Set<String>): NetworkChangeDetector.NetworkInformation? {
        val interfaces = NetworkInterface.getNetworkInterfaces()?.toList() ?: return null
        for (nif in interfaces) {
            val name = nif.name ?: continue
            if (name in known || !nif.isUp || nif.isLoopback || PREFIXES.none { name.startsWith(it) }) continue
            val addresses = nif.inetAddresses.toList()
            if (addresses.none { it is Inet4Address && it.isSiteLocalAddress }) continue
            Log.i(TAG, "WebRTC: hotspot interface $name")
            return NetworkChangeDetector.NetworkInformation(
                name,
                NetworkChangeDetector.ConnectionType.CONNECTION_UNKNOWN,
                NetworkChangeDetector.ConnectionType.CONNECTION_NONE,
                0, // NETWORK_UNSPECIFIED
                addresses.filter { !it.isLinkLocalAddress }.map { NetworkChangeDetector.IPAddress(it.address) }.toTypedArray(),
            )
        }
        return null
    }
}
