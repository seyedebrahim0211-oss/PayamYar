package ir.honarmardomi.payamyar

import android.app.Activity
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** Facts for the user's own error report and shortcuts to maker-specific background settings. */
internal object DeviceSupport {
    /** No serial number, account, phone number or message: only what a bug needs to be reproduced. */
    fun info(c: Context): Map<String, Any> = mapOf(
        "maker" to Build.MANUFACTURER.orEmpty(), "brand" to Build.BRAND.orEmpty(),
        "model" to Build.MODEL.orEmpty(), "android" to Build.VERSION.RELEASE.orEmpty(),
        "sdk" to Build.VERSION.SDK_INT, "exits" to exits(c))

    /** The last abnormal ends of this app, as Android recorded them (Android 11 and newer). */
    private fun exits(c: Context): List<String> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return runCatching {
            c.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(c.packageName, 0, 20)
                .mapNotNull { exit -> reason(exit.reason)?.let { "${exit.timestamp}|$it" } }.take(5)
        }.getOrDefault(emptyList())
    }

    private fun reason(code: Int): String? = if (Build.VERSION.SDK_INT < 30) null else when (code) {
        ApplicationExitInfo.REASON_CRASH -> "crash"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "native_crash"
        ApplicationExitInfo.REASON_ANR -> "not_responding"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "low_memory"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "stopped_by_battery_manager"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "start_failure"
        else -> null
    }

    // Makers move these screens between versions, so every known place is tried in turn.
    private val screens = mapOf(
        "xiaomi" to listOf("com.miui.securitycenter/com.miui.permcenter.autostart.AutoStartManagementActivity"),
        "huawei" to listOf(
            "com.huawei.systemmanager/com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.huawei.systemmanager/com.huawei.systemmanager.optimize.process.ProtectActivity"),
        "honor" to listOf(
            "com.hihonor.systemmanager/com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.huawei.systemmanager/com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
        "oppo" to listOf(
            "com.coloros.safecenter/com.coloros.safecenter.permission.startup.StartupAppListActivity",
            "com.coloros.safecenter/com.coloros.safecenter.startupapp.StartupAppListActivity",
            "com.oppo.safe/com.oppo.safe.permission.startup.StartupAppListActivity"),
        "vivo" to listOf("com.vivo.permissionmanager/com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
        "samsung" to listOf(
            "com.samsung.android.lool/com.samsung.android.sm.battery.ui.BatteryActivity",
            "com.samsung.android.lool/com.samsung.android.sm.ui.battery.BatteryActivity"))
    private val families = mapOf("redmi" to "xiaomi", "poco" to "xiaomi", "realme" to "oppo", "iqoo" to "vivo")

    /** "maker" when the phone's own screen opened, "app" for Android's page of this app, "" for neither. */
    fun openBackgroundSettings(activity: Activity): String {
        val maker = Build.MANUFACTURER.orEmpty().lowercase()
        for (name in screens[families[maker] ?: maker].orEmpty()) {
            val component = ComponentName.unflattenFromString(name) ?: continue
            // Missing or closed on this version: try the next one.
            if (runCatching { activity.startActivity(Intent().setComponent(component)) }.isSuccess) return "maker"
        }
        return if (runCatching {
                activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", activity.packageName, null)))
            }.isSuccess) "app" else ""
    }
}
