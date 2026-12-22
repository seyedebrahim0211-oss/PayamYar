package ir.honarmardomi.payamyar

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * One position fix for a city report, only when the user taps the button. Uses the phone's
 * own GPS (no Google service), so it also works without internet. Nothing runs in background.
 */
class LocationChannel(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val REQ_LOCATION = 2130
        private const val TIMEOUT_MS = 30_000L
        private const val GOOD_METERS = 25f
        private const val MAX_AGE_MS = 120_000L
    }

    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var best: Location? = null
    private val timeout = Runnable { finish() }

    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            val old = best
            if (old == null || !old.hasAccuracy() || (location.hasAccuracy() && location.accuracy <= old.accuracy)) best = location
            if (location.hasAccuracy() && location.accuracy <= GOOD_METERS) finish()
        }
        // Abstract before Android 11: leaving these out crashes older phones.
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    init {
        MethodChannel(messenger, "ir.honarmardomi.payamyar/location").setMethodCallHandler { call, result ->
            if (call.method != "current") result.notImplemented()
            else if (pending != null) result.error("BUSY", "یافتن موقعیت در حال انجام است.", null)
            else {
                pending = result
                if (has(Manifest.permission.ACCESS_FINE_LOCATION) || has(Manifest.permission.ACCESS_COARSE_LOCATION)) locate()
                else ActivityCompat.requestPermissions(activity, arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), REQ_LOCATION)
            }
        }
    }

    private fun has(permission: String) =
        ContextCompat.checkSelfPermission(activity, permission) == PackageManager.PERMISSION_GRANTED

    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQ_LOCATION) return false
        if (pending == null) return true
        if (has(Manifest.permission.ACCESS_FINE_LOCATION) || has(Manifest.permission.ACCESS_COARSE_LOCATION)) locate()
        else fail("DENIED", "اجازه موقعیت داده نشد؛ محل را بنویسید یا اجازه را از تنظیمات برنامه روشن کنید.")
        return true
    }

    @SuppressLint("MissingPermission")
    private fun locate() {
        val manager = activity.getSystemService(LocationManager::class.java)
        val fine = has(Manifest.permission.ACCESS_FINE_LOCATION)
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).filter {
            (it != LocationManager.GPS_PROVIDER || fine) && runCatching { manager.isProviderEnabled(it) }.getOrDefault(false)
        }
        if (providers.isEmpty()) {
            return fail("OFF", "موقعیت مکانی گوشی خاموش است؛ آن را روشن کنید و دوباره بزنید.")
        }
        best = null
        for (provider in providers) {
            val last = runCatching { manager.getLastKnownLocation(provider) }.getOrNull() ?: continue
            val age = (SystemClock.elapsedRealtimeNanos() - last.elapsedRealtimeNanos) / 1_000_000
            if (age in 0..MAX_AGE_MS && last.hasAccuracy() && last.accuracy <= (best?.accuracy ?: Float.MAX_VALUE)) best = last
        }
        if ((best?.accuracy ?: Float.MAX_VALUE) <= GOOD_METERS) return finish()
        main.postDelayed(timeout, TIMEOUT_MS)
        for (provider in providers) {
            runCatching { manager.requestLocationUpdates(provider, 1000L, 0f, listener, Looper.getMainLooper()) }
        }
    }

    private fun release(): MethodChannel.Result? {
        main.removeCallbacks(timeout)
        runCatching { activity.getSystemService(LocationManager::class.java).removeUpdates(listener) }
        return pending.also { pending = null }
    }

    private fun finish() {
        val found = best
        if (found == null) return fail("TIMEOUT", "موقعیت پیدا نشد؛ در فضای باز دوباره امتحان کنید یا محل را بنویسید.")
        release()?.success(mapOf("lat" to found.latitude, "lng" to found.longitude,
            "accuracy" to if (found.hasAccuracy()) found.accuracy.toDouble() else -1.0))
    }

    private fun fail(code: String, message: String) { release()?.error(code, message, null) }

    /** The screen is gone: stop the GPS at once. */
    fun stop() { release() }
}
