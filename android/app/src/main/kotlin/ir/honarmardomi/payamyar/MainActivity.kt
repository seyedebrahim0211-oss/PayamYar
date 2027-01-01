package ir.honarmardomi.payamyar

import android.Manifest
import android.app.role.RoleManager
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.BlockedNumberContract
import android.provider.ContactsContract
import android.provider.Settings
import android.provider.Telephony
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.telecom.TelecomManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

open class MainActivity : FlutterFragmentActivity() {
    companion object {
        /** Set while a PayamYar screen is in front; Notifier then shows the in-app glass banner instead. */
        @Volatile @JvmStatic var foregroundChannel: MethodChannel? = null

        /**
         * Per-install secret placed on PayamYar's own notification, shortcut and bubble intents.
         * MainActivity is exported (sms:/smsto: links), so an "open_address" extra sent by any
         * other app is ignored unless it carries this token.
         */
        @JvmStatic fun launchToken(c: android.content.Context): String {
            val prefs = c.getSharedPreferences("payamyar_security", android.content.Context.MODE_PRIVATE)
            prefs.getString("launch_token", null)?.let { return it }
            val token = java.util.UUID.randomUUID().toString()
            prefs.edit().putString("launch_token", token).commit()
            return token
        }
    }
    // Accessed by the single contacts worker. Reuse the same snapshot for the
    // first inbox page and the rest of the history, then refresh periodically.
    private var nameIndex: Map<String, String> = emptyMap()
    private var nameIndexAt = -1L
    @Volatile private var resumeGeneration = 0
    private var indexedGeneration = -1
    private var observing = false
    @Volatile private var lastBio4 = 0L
    private fun needBio4() {
        check(lastBio4 > 0 && android.os.SystemClock.elapsedRealtime()-lastBio4 in 0L..120000L)
    }
    private var reader: android.speech.tts.TextToSpeech? = null
    private var voiceResult: MethodChannel.Result? = null
    private var contactResult: MethodChannel.Result? = null
    private var permissionResult: MethodChannel.Result? = null
    private var defaultResult: MethodChannel.Result? = null
    private lateinit var channel: MethodChannel
    private var contacts: ContactsChannel? = null
    private var location: LocationChannel? = null
    private var smsBackup: SmsBackupChannel? = null
    private val worker = Executors.newSingleThreadExecutor()
    // Phone-book reads and bulk queueing can take seconds; SIM, status and inbox calls must not
    // wait for them. nameIndex is only touched here.
    private val contactsWorker = Executors.newSingleThreadExecutor()
    private val queueWorker = Executors.newSingleThreadExecutor()
    private fun workerFor(method: String) = when (method) {
        "contactNames", "contactPhoto", "listContacts" -> contactsWorker
        "reviseSms", "queueSmsBatch", "queueSms", "cancelBulkSms", "pauseBulkSms", "recheckBulkSms", "pendingSms" -> queueWorker
        else -> worker
    }
    private val handler = Handler(Looper.getMainLooper())
    private val observer = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean) {
            observeMessages()
            if (observing) channel.invokeMethod("messagesChanged", null)
        }
    }

    // BIOMETRIC_STRONG only: a CryptoObject cannot be used with BIOMETRIC_WEAK/DEVICE_CREDENTIAL.
    private val biometricStrength = BiometricManager.Authenticators.BIOMETRIC_STRONG
    private var activePrompt: BiometricPrompt? = null
    private val bioKeyAlias = "payamyar_bio_v1"

    private fun deleteBioKey() {
        try { KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(bioKeyAlias) } catch (_: Exception) { }
    }

    /**
     * ENCRYPT cipher over a Keystore key that only a biometric auth can unlock and that Android
     * destroys when a new fingerprint/face is enrolled. Null means "use the PIN instead".
     */
    private fun bioCipher(): Cipher? = try {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey(bioKeyAlias, null) as? SecretKey
        val key: SecretKey = if (existing != null) existing else {
            val spec = KeyGenParameterSpec.Builder(bioKeyAlias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true) // API 24 == minSdk
                .build()
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            generator.init(spec)
            generator.generateKey()
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        cipher
    } catch (_: KeyPermanentlyInvalidatedException) {
        // A biometric was enrolled since the key was made: refuse now (PIN fallback);
        // a fresh key is generated on the next attempt.
        deleteBioKey()
        null
    } catch (_: Exception) { null }

    private fun authenticate(result: MethodChannel.Result) {
        if (activePrompt != null || isFinishing || isDestroyed ||
            BiometricManager.from(this).canAuthenticate(biometricStrength) != BiometricManager.BIOMETRIC_SUCCESS) {
            result.success(false)
            return
        }
        val cipher = bioCipher()
        if (cipher == null) { result.success(false); return }
        var finished = false
        fun finish(ok: Boolean) {
            if (finished) return
            finished = true
            activePrompt = null
            lastBio4 = if(ok) android.os.SystemClock.elapsedRealtime() else 0L
            result.success(ok)
        }
        val prompt = BiometricPrompt(this, ContextCompat.getMainExecutor(this),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                    // Trust only the Keystore: doFinal succeeds solely if this auth really
                    // unlocked the key, so a hooked/faked callback cannot unlock the app.
                    val ok = try {
                        val c = auth.cryptoObject?.cipher
                        c != null && c.doFinal(ByteArray(16).also { SecureRandom().nextBytes(it) }).isNotEmpty()
                    } catch (_: KeyPermanentlyInvalidatedException) {
                        deleteBioKey(); false
                    } catch (_: Exception) { false }
                    finish(ok)
                }
                override fun onAuthenticationError(code: Int, message: CharSequence) = finish(false)
                override fun onAuthenticationFailed() {
                    activePrompt?.cancelAuthentication()
                    finish(false)
                }
            })
        activePrompt = prompt
        try {
            prompt.authenticate(BiometricPrompt.PromptInfo.Builder()
                .setTitle("ورود به پیام‌یار")
                .setNegativeButtonText("ورود با رمز")
                .setAllowedAuthenticators(biometricStrength).build(),
                BiometricPrompt.CryptoObject(cipher))
        } catch (_: RuntimeException) { finish(false) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ir.honarmardomi.payamyar/sms")
        contacts = ContactsChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        location = LocationChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        smsBackup = SmsBackupChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        VaultChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Resume only untouched persisted messages after process restart or force-stop.
        // Run off the UI thread: hundreds of encrypted queue rows can exist.
        // On its own thread: the first screen must not wait behind it on [worker].
        Thread { runCatching { SmsCore.resume(applicationContext) };runCatching { LocalBox.sweep(applicationContext) } }.start()
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "biometricAvailable" -> result.success(BiometricManager.from(this)
                    .canAuthenticate(biometricStrength) == BiometricManager.BIOMETRIC_SUCCESS)
                "dictate137" -> {
                    if(voiceResult!=null) result.success(null) else {
                        voiceResult=result
                        try {
                            startActivityForResult(Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                                putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE,"fa-IR")
                                putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL,android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                                putExtra(android.speech.RecognizerIntent.EXTRA_PREFER_OFFLINE,true)
                            }, 4137)
                        } catch(_:Exception){voiceResult=null;result.success(null)}
                    }
                }
                "readAloud" -> {
                    val text = call.argument<String>("text").orEmpty()
                    reader?.shutdown()
                    reader = android.speech.tts.TextToSpeech(this) { status ->
                        handler.post {
                            val tts = reader
                            val ok = runCatching {
                                if (tts==null || status!=android.speech.tts.TextToSpeech.SUCCESS ||
                                    !hasWindowFocus() || isFinishing || isDestroyed) false
                                else {
                                    val voice = tts.voices?.firstOrNull { it.locale.language=="fa" && !it.isNetworkConnectionRequired }
                                    voice!=null && tts.setVoice(voice)==android.speech.tts.TextToSpeech.SUCCESS &&
                                        tts.speak(text, android.speech.tts.TextToSpeech.QUEUE_FLUSH,null,"sms")==android.speech.tts.TextToSpeech.SUCCESS
                                }
                            }.getOrDefault(false)
                            result.success(ok)
                        }
                    }
                }
                "deviceName" -> result.success(android.os.Build.MANUFACTURER+" "+android.os.Build.MODEL)
                "authenticate" -> authenticate(result)
                "pickContact" -> {
                    if (contactResult != null) result.error("BUSY", "Contact picker is already open", null)
                    else {
                        contactResult = result
                        try { startActivityForResult(Intent(Intent.ACTION_PICK, ContactsContract.CommonDataKinds.Phone.CONTENT_URI), 2110) }
                        catch (e: Exception) { contactResult = null; result.error("CONTACTS", "دفترچه مخاطبان در دسترس نیست.", null) }
                    }
                }
                "requestPermissions" -> {
                    // Google Play: never ask for restricted SMS permissions until the user
                    // has deliberately chosen PayamYar as their default SMS handler.
                    if (!SmsCore.isDefault(this)) {
                        result.success(permissionMap())
                        return@setMethodCallHandler
                    }
                    // Completes after the user answers the Android dialog, with the new permission state.
                    if (permissionResult != null || defaultResult != null) {
                        result.success(permissionMap())
                        return@setMethodCallHandler
                    }
                    val permissions = mutableListOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS,
                        Manifest.permission.RECEIVE_SMS, Manifest.permission.RECEIVE_MMS,
                        Manifest.permission.RECEIVE_WAP_PUSH, Manifest.permission.READ_PHONE_STATE)
                    val optional = call.argument<Boolean>("optional") == true
                    if (optional || call.argument<Boolean>("contacts") == true) {
                        permissions.add(Manifest.permission.READ_CONTACTS)
                    }
                    if (optional && Build.VERSION.SDK_INT >= 33) {
                        permissions.add(Manifest.permission.POST_NOTIFICATIONS)
                    }
                    val missing = permissions.filter { !has(it) }
                    if (missing.isEmpty()) result.success(permissionMap())
                    else {
                        permissionResult = result
                        try {
                            ActivityCompat.requestPermissions(this, missing.toTypedArray(), 2104)
                        } catch (_: RuntimeException) {
                            permissionResult = null
                            result.success(permissionMap())
                        }
                    }
                }
                "requestDefault" -> requestDefault(result)
                "loadAllMessages" -> {
                    // One pass over the inbox on its own thread; pages are pushed to Dart as they are read.
                    val generation = call.argument<Int>("generation") ?: 0
                    Thread {
                        try {
                            // Bound outstanding pages so a large inbox cannot flood
                            // the platform/UI thread while it paints the first screen.
                            val slots = java.util.concurrent.Semaphore(2)
                            val total = SmsCore.stream(this) { page ->
                                check(slots.tryAcquire(30, java.util.concurrent.TimeUnit.SECONDS))
                                check(!isDestroyed)
                                runOnUiThread {
                                    channel.invokeMethod("messagesPage", page + ("generation" to generation),
                                        object : MethodChannel.Result {
                                            override fun success(result: Any?) { slots.release() }
                                            override fun error(code: String, message: String?, details: Any?) { slots.release() }
                                            override fun notImplemented() { slots.release() }
                                        })
                                }
                            }
                            runOnUiThread { result.success(total) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("SMS_ERROR", e.message ?: "SMS read failed", null) }
                        }
                    }.start()
                }
                "specialAccess" -> result.success(specialAccess())
                "deviceInfo" -> result.success(DeviceSupport.info(this))
                "openBackgroundSettings" -> result.success(DeviceSupport.openBackgroundSettings(this))
                // Cheap system lookups the first frame depends on: answer without queueing.
                "isAvailable" -> result.success(packageManager.hasSystemFeature(
                    if (Build.VERSION.SDK_INT >= 33) PackageManager.FEATURE_TELEPHONY_MESSAGING
                    else PackageManager.FEATURE_TELEPHONY))
                "permissionStatus" -> result.success(permissionMap())
                "requestBatteryExemption" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                        result.success(true)
                    } catch (e: Exception) {
                        try { startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)); result.success(true) }
                        catch (e2: Exception) { result.success(false) }
                    }
                }
                "requestExactAlarm" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= 31) startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName")))
                        result.success(true)
                    } catch (e: Exception) { result.success(false) }
                }
                "openNotificationSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= 26) startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                        result.success(true)
                    } catch (e: Exception) { result.success(false) }
                }
                "openNotificationChannel" -> {
                    try {
                        Notifier.configureChannels(this)
                        if (Build.VERSION.SDK_INT >= 26) {
                            startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                .putExtra(Settings.EXTRA_CHANNEL_ID,
                                    if (call.argument<String>("channel") == "sent") Notifier.SENT_CHANNEL else Notifier.INCOMING_CHANNEL))
                        } else {
                            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null)))
                        }
                        result.success(true)
                    } catch (_: Exception) { result.success(false) }
                }
                "clearNotifications" -> { Notifier.cancel(this, call.argument<String>("address").orEmpty()); result.success(null) }
                "copyOtp" -> {
                    try {
                        Notifier.copyOtp(this, call.argument<String>("code").orEmpty())
                        result.success(null)
                    } catch (e: RuntimeException) {
                        result.error("CLIPBOARD", "کپی کد انجام نشد.", null)
                    }
                }
                "shareText" -> {
                    try {
                        val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                            .putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject").orEmpty())
                            .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text").orEmpty())
                        startActivity(Intent.createChooser(send, call.argument<String>("title") ?: "ارسال با"))
                        result.success(true)
                    } catch (_: Exception) { result.success(false) }
                }
                "birthdaysChanged" -> { worker.execute { try { Birthdays.schedule(this) } catch (_: Exception) { } }; result.success(null) }
                "billsChanged" -> { worker.execute { runCatching { Bills.run(applicationContext) } }; result.success(null) }
                "birthdaySendNow" -> worker.execute {
                    val ok = try { Birthdays.sendNow(this, call.argument<String>("id").orEmpty()) } catch (e: Exception) { false }
                    runOnUiThread { result.success(ok) }
                }
                "floatingStatus" -> result.success(FloatingNotifications.status(this))
                "floatingPermission" -> {
                    try {
                        startActivity(Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")))
                        result.success(true)
                    } catch (_: Exception) { result.success(false) }
                }
                "floatingEnable" -> result.success(FloatingNotifications.setEnabled(this, call.argument<Boolean>("enabled") == true))
                "floatingConfigure" -> {
                    FloatingNotifications.configure(this,
                        call.argument<Int>("bubbleSize"), call.argument<Int>("textSize"),
                        call.argument<Int>("bubbleSeconds"), call.argument<Double>("bubbleOpacity"),
                        call.argument<Int>("bubbleStyle"), call.argument<Int>("bubbleShape"),
                        call.argument<Int>("bubbleColor"))
                    result.success(null)
                }
                "previewNotification" -> { result.success(Notifier.preview(this, call.argument<String>("source"))) }
                "openBubbleSettings" -> {
                    Notifier.configureChannels(this)
                    try {
                        if (Build.VERSION.SDK_INT >= 29) {
                            startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_BUBBLE_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                        } else {
                            startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                        }
                        result.success(true)
                    } catch (_: Exception) {
                        // Not all Android OEMs expose the bubble preferences activity.
                        // Open the app's notification settings instead of leaving a dead control.
                        try {
                            startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                            result.success(true)
                        } catch (_: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.fromParts("package", packageName, null)))
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                }
                "previewSentSound" -> { SentSound.play(this); result.success(null) }
                "calendarDraft" -> {
                    val action = Intent(Intent.ACTION_INSERT, android.provider.CalendarContract.Events.CONTENT_URI)
                        .putExtra(android.provider.CalendarContract.Events.TITLE, call.argument<String>("title"))
                    (call.argument<Number>("start"))?.toLong()?.let {
                        action.putExtra(android.provider.CalendarContract.EXTRA_EVENT_BEGIN_TIME, it)
                        action.putExtra(android.provider.CalendarContract.EXTRA_EVENT_END_TIME, it + 3_600_000L)
                    }
                    try { startActivity(action); result.success(null) }
                    catch (_: Exception) { result.error("calendar", "تقویم در دسترس نیست", null) }
                }
                "wallpaperAccent" -> {
                    if (Build.VERSION.SDK_INT >= 31) result.success(getColor(android.R.color.system_accent1_500).toLong() and 0xffffffffL)
                    else result.success(null)
                }
                "setSecureScreen" -> {
                    // Blocks screenshots, screen recording and the recent-apps preview of private chats.
                    if (call.argument<Boolean>("on") == true) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                    worker.execute { runCatching { InboxWidget.refresh(this) } }
                    Notifier.redactForLock(this)
                    FloatingNotifications.refresh()
                    result.success(null)
                }
                "openUrl" -> {
                    // Only fixed https pages of the SMS panel provider (charging credit, login).
                    val url = call.argument<String>("url").orEmpty()
                    val host = try { Uri.parse(url).host.orEmpty() } catch (_: Exception) { "" }
                    // '\' and '@' are rejected: browsers and android.net.Uri can disagree on the host
                    // of "https://evil\@melipayamak.com", which would bypass the allow-list.
                    if (url.startsWith("https://") && !url.contains('\\') && !url.contains('@') &&
                        (host == "melipayamak.com" || host.endsWith(".melipayamak.com"))) {
                        try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))); result.success(true) }
                        catch (_: Exception) { result.success(false) }
                    } else result.success(false)
                }
                "signingFingerprint" -> result.success(AppUpdater.installedSignerSha256(this))
                "canInstallUpdate" -> result.success(AppUpdater.canInstall(this))
                "installUpdate" -> {
                    val url = call.argument<String>("url").orEmpty()
                    if (!AppUpdater.canInstall(this)) {
                        // Android asks once: "allow installing apps from PayamYar".
                        try {
                            AppUpdater.openInstallPermission(this)
                            result.success("needs_permission")
                        } catch (_: Exception) {
                            result.error("UPDATE", "تنظیمات نصب در این دستگاه در دسترس نیست.", null)
                        }
                    } else Thread {
                        try {
                            val size = call.argument<Number>("size")?.toLong() ?: 0L
                            val apk = AppUpdater.download(this, url, call.argument<String>("sha256").orEmpty(), size) {
                                p, done, total -> runOnUiThread {
                                    channel.invokeMethod("updateProgress", mapOf("percent" to p, "done" to done, "total" to total))
                                }
                            }
                            // Reading the certificates of a 60 MB file would freeze the screen.
                            AppUpdater.validateUpgrade(this, apk)
                            runOnUiThread {
                                try {
                                    AppUpdater.install(this, apk)
                                    result.success("installing")
                                }
                                catch (e: Exception) { result.error("UPDATE", e.message ?: "نصب انجام نشد.", null) }
                            }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("UPDATE", e.message ?: "دریافت نسخه جدید انجام نشد.", null) }
                        }
                    }.start()
                }
                "openDefaultSmsSettings" -> {
                    val opened = runCatching {
                        startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
                    }.isSuccess
                    result.success(opened)
                }
                "openAppSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
                        result.success(true)
                    } catch (e: Exception) { result.success(false) }
                }
                "manageBlocked" -> {
                    try {
                        startActivity(getSystemService(TelecomManager::class.java).createManageBlockedNumbersIntent())
                        result.success(true)
                    } catch (e: Exception) { result.success(false) }
                }
                "takeComposeIntent" -> {
                    val data = intent
                    val address = data.data?.takeIf { it.scheme in setOf("sms", "smsto", "mms", "mmsto") }
                        ?.schemeSpecificPart?.substringBefore('?')
                        // Cut only between recipients: half a phone number is a wrong recipient.
                        ?.let { if (it.length <= 2000) it else it.take(2000).substringBeforeLast(',', "") }.orEmpty()
                    // RFC 5724 links carry the text in the URI: sms:0912…?body=…
                    val linkBody = data.data?.encodedSchemeSpecificPart?.substringAfter('?', "").orEmpty()
                        .split('&').firstOrNull { it.startsWith("body=") }
                        ?.let { Uri.decode(it.removePrefix("body=")) }.orEmpty()
                    val open = data.getStringExtra("open_address")
                        ?.takeIf { java.security.MessageDigest.isEqual(
                            data.getStringExtra("open_token").orEmpty().toByteArray(),
                            launchToken(this).toByteArray()) }
                    // External text shares are drafts only; never send automatically.
                    // Accept plain text, not arbitrary files or parcelable payloads.
                    val shared = when {
                        data.action == Intent.ACTION_SEND && data.type?.startsWith("text/") == true ->
                            data.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                        data.action == Intent.ACTION_PROCESS_TEXT && data.type == "text/plain" ->
                            data.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
                        else -> null
                    }?.trim()?.take(2000)?.takeIf { it.isNotEmpty() }
                    if (data.action == InboxWidget.OPEN_RECENT) {
                        intent = Intent(this, MainActivity::class.java)
                        worker.execute {
                            val last = if (!SmsCore.isDefault(this)) null else runCatching {
                                contentResolver.query(Telephony.Sms.CONTENT_URI, arrayOf("address"), null, null, "date DESC")?.use {
                                    if (it.moveToFirst()) it.getString(0) else null
                                }
                            }.getOrNull()
                            runOnUiThread { result.success(last?.let { mapOf("open" to it) }) }
                        }
                        return@setMethodCallHandler
                    }
                    result.success(if (open != null) mapOf("open" to open)
                        else if (data.action == Intent.ACTION_SENDTO) mapOf("to" to address,
                            "body" to (data.getStringExtra("sms_body") ?: linkBody).take(2000))
                        else if (shared != null) mapOf("to" to "", "body" to shared)
                        else null)
                    intent = Intent(this, MainActivity::class.java)
                }
                else -> workerFor(call.method).execute {
                    try {
                        val value: Any? = when (call.method) {
                            "cityPhotoLabels" -> {
                                val data=call.argument<ByteArray>("bytes")!!
                                require(data.size<=1536000)
                                val opts=android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds=true }
                                android.graphics.BitmapFactory.decodeByteArray(data,0,data.size,opts)
                                require(opts.outWidth in 1..2000 && opts.outHeight in 1..2000)
                                opts.inJustDecodeBounds=false
                                opts.inSampleSize=if(maxOf(opts.outWidth,opts.outHeight)>950)2 else 1
                                val bitmap=android.graphics.BitmapFactory.decodeByteArray(data,0,data.size,opts)!!
                                val model=com.google.mlkit.vision.label.ImageLabeling.getClient(com.google.mlkit.vision.label.defaults.ImageLabelerOptions.DEFAULT_OPTIONS)
                                try {
                                    val image=com.google.mlkit.vision.common.InputImage.fromBitmap(bitmap,0)
                                    com.google.android.gms.tasks.Tasks.await(model.process(image),15,java.util.concurrent.TimeUnit.SECONDS)
                                        .filter{it.confidence>=0.65f}.sortedByDescending{it.confidence}.map{it.text}
                                } finally { model.close() }
                            }
                            "reportJpeg" -> {
                                val data=call.argument<ByteArray>("bytes")!!
                                require(data.size<=20000000)
                                val opts=android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds=true }
                                android.graphics.BitmapFactory.decodeByteArray(data,0,data.size,opts)
                                require(opts.outWidth in 1..2048 && opts.outHeight in 1..2048)
                                val image=android.graphics.BitmapFactory.decodeByteArray(data,0,data.size)!!
                                try {
                                    val stream=java.io.ByteArrayOutputStream()
                                    check(image.compress(android.graphics.Bitmap.CompressFormat.JPEG,82,stream))
                                    stream.toByteArray()
                                } finally {image.recycle()}
                            }
                            "citySave" -> {
                                val f=android.util.AtomicFile(citySlot(call.argument<Int>("slot") ?: 0))
                                check(!f.baseFile.exists())
                                val data=SecureVault.encryptIncoming(call.argument<String>("value")!!).toByteArray()
                                val out=f.startWrite()
                                try { out.write(data);f.finishWrite(out) } catch(e:Exception){ f.failWrite(out);throw e }
                                true
                            }
                            "cityRead" -> {
                                val f=android.util.AtomicFile(citySlot(call.argument<Int>("slot") ?: 0))
                                if(!f.baseFile.exists())null else {
                                    val raw=String(f.readFully(),Charsets.UTF_8)
                                    require(raw.startsWith("v2:"))
                                    SecureVault.decryptQueue(raw)
                                }
                            }
                            "cityClear" -> { android.util.AtomicFile(citySlot(call.argument<Int>("slot") ?: 0)).delete();true }
                            "boxList" -> { val safe=call.argument<Boolean>("private")==true; if(safe)needBio4(); LocalBox.list(this,safe) }
                            "boxRestore" -> { val key=call.argument<String>("key").orEmpty(); if(key.startsWith("safe_"))needBio4(); LocalBox.restore(this,key) }
                            "boxMove" -> { needBio4();LocalBox.move(this,call.argument<Number>("id")!!.toLong(),true) }
                            "cityNotice" -> { SmsCore.notify(this,4137,"پیام‌یار ۱۳۷","وضعیت گزارش شما تغییر کرد. گزارش‌های من را ببینید.");true }
                            "readMessages" -> SmsCore.read(this, call.argument<Int>("limit") ?: 300)
                            "resolveSendSim" -> SmsCore.resolveSubscription(this, call.argument<Int>("sim") ?: -1)
                            "subscriptions" -> SmsCore.subscriptions(this)
                            "muteConversation" -> {
                                Notifier.mute(this, call.argument<String>("address").orEmpty(), call.argument<Int>("hours") ?: 0)
                                true
                            }
                            "pendingSms" -> SmsCore.pending(this)
                            "bulkSmsState" -> SmsCore.bulkState(this)
                            "resumeBulkSms" -> SmsCore.resumeBulk(this)
                            "pauseBulkSms" -> SmsCore.pauseBulk(this)
                            "cancelBulkSms" -> SmsCore.cancelBulk(this, call.argument<List<String>>("ids")?.toSet(),
                                call.argument<Boolean>("scheduled") == true)
                            "recheckBulkSms" -> { SmsCore.recoverBulk(this); true }
                            "failureReasons" -> SmsCore.failureReasons(this)
                            "queueSmsBatch" -> SmsCore.queueBatch(this,
                                call.argument<List<String>>("to").orEmpty(), call.argument<String>("body").orEmpty(),
                                call.argument<Int>("subscriptionId") ?: -1,
                                call.argument<Number>("delayMs")?.toLong() ?: 5000L,
                                call.argument<Number>("groupTime")?.toLong())
                            "contactNames" -> {
                                if (call.argument<Boolean>("force") == true) nameIndexAt = -1
                                contactNames(call.argument<List<String>>("addresses").orEmpty())
                            }
                            "contactPhoto" -> contactPhoto(call.argument<String>("address").orEmpty())
                            "listContacts" -> listContacts()
                            "blockNumber" -> blockNumber(call.argument<String>("address").orEmpty())
                            "queueSms" -> SmsCore.queue(this, call.argument<String>("to").orEmpty(),
                                call.argument<String>("body").orEmpty(), call.argument<Int>("subscriptionId") ?: -1,
                                (call.argument<Number>("delayMs")?.toLong() ?: 5000L), call.argument<Boolean>("group") == true,
                                call.argument<Number>("groupTime")?.toLong(),call.argument<Boolean>("scheduled")==true)
                            "receiptTimes" -> SmsCore.receiptTimes(this,call.argument<Number>("row")!!.toLong())
                            "reviseSms" -> SmsCore.revise(this,call.argument<String>("id")!!,
                                call.argument<String>("body")!!,call.argument<Number>("due")!!.toLong(),call.argument<Int>("sim") ?: -1)
                            "cancelSms" -> SmsCore.cancel(this, call.argument<String>("requestId").orEmpty())
                            "sendStates" -> call.argument<List<String>>("ids").orEmpty()
                                .take(500).associateWith { SmsCore.status(this, it) }
                            "sendStatus" -> SmsCore.status(this, call.argument<String>("requestId").orEmpty())
                            "readBanner" -> {
                                check(SmsCore.isDefault(this))
                                val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
                                check(!prefs.getBoolean("flutter.appLock", false))
                                val address = requireNotNull(call.argument<String>("address")).also { require(it.isNotBlank()) }
                                val through = requireNotNull(call.argument<Number>("through")).toLong()
                                SmsCore.markAddressRead(this, address, through)
                                true
                            }
                            "markRead" -> SmsCore.mutate(this, call.argument<List<Number>>("ids").orEmpty(), false)
                            "deleteMessages" -> SmsCore.mutate(this, call.argument<List<Number>>("ids").orEmpty(), true)
                            else -> { runOnUiThread { result.notImplemented() }; return@execute }
                        }
                        runOnUiThread { result.success(value) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("SMS_ERROR", e.message ?: "SMS operation failed", null) }
                    }
                }
            }
        }
        observeMessages()
    }

    /** Opens Android's official "default SMS app" dialog and completes with whether PayamYar was chosen. */
    private fun requestDefault(result: MethodChannel.Result) {
        if (SmsCore.isDefault(this)) { result.success(true); return }
        if (defaultResult != null || permissionResult != null) {
            result.success(false)
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                val role = getSystemService(RoleManager::class.java)
                if (!role.isRoleAvailable(RoleManager.ROLE_SMS)) { result.success(false); return }
                defaultResult = result
                startActivityForResult(role.createRequestRoleIntent(RoleManager.ROLE_SMS), 2105)
            } else {
                defaultResult = result
                @Suppress("DEPRECATION")
                startActivityForResult(Intent(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT).putExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME, packageName), 2105)
            }
        } catch (e: Exception) {
            defaultResult = null
            result.success(false)
        }
    }

    private fun permissionMap(): Map<String, Boolean> {
        val smsRole = SmsCore.isDefault(this)
        return mapOf("read" to (smsRole && has(Manifest.permission.READ_SMS)),
            "phone" to has(Manifest.permission.READ_PHONE_STATE),
            "send" to (smsRole && has(Manifest.permission.SEND_SMS) && has(Manifest.permission.READ_PHONE_STATE)),
            "contacts" to has(Manifest.permission.READ_CONTACTS), "default" to smsRole)
    }

    private fun specialAccess(): Map<String, Boolean> {
        val power = getSystemService(android.os.PowerManager::class.java)
        val alarms = getSystemService(android.app.AlarmManager::class.java)
        return mapOf(
            "battery" to power.isIgnoringBatteryOptimizations(packageName),
            "exactAlarm" to (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()),
            "notifications" to androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled())
    }

    private fun phoneKey(number: String): String {
        val digits = StringBuilder()
        for (ch in number) {
            val d = Character.digit(ch, 10)
            if (d >= 0) digits.append(d)
        }
        return if (digits.length > 10) digits.substring(digits.length - 10) else digits.toString()
    }

    /** Display names for phone numbers: the phone book is read in ONE query and matched by the last 10 digits. */
    private fun contactNames(addresses: List<String>): Map<String, String> {
        if (!has(Manifest.permission.READ_CONTACTS)) {
            nameIndex = emptyMap()
            nameIndexAt = -1
            return emptyMap()
        }
        val now = android.os.SystemClock.elapsedRealtime()
        val generation = resumeGeneration
        if (indexedGeneration != generation || nameIndexAt < 0 || now - nameIndexAt >= 120_000L) {
            nameIndex = readNameIndex()
            nameIndexAt = now
            indexedGeneration = generation
        }
        val names = HashMap<String, String>()
        for (address in addresses) {
            if (address.any { it.isLetter() }) continue
            val key = phoneKey(address)
            if (key.length >= 7) nameIndex[key]?.let { names[address] = it }
        }
        return names
    }

    private fun readNameIndex(): Map<String, String> {
        val book = HashMap<String, String>()
        contentResolver.query(ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Phone.NUMBER, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME),
            null, null, null)?.use {
            while (it.moveToNext()) {
                val number = it.getString(0) ?: continue
                val name = it.getString(1)
                val key = phoneKey(number)
                if (key.length >= 7 && !name.isNullOrBlank() && !book.containsKey(key)) book[key] = name
            }
        }
        return book
    }

    /** Read only the local contact thumbnail, never upload a photo or expose the full address book. */
    private fun citySlot(slot:Int): java.io.File {
        require(slot in 0..4)
        return java.io.File(noBackupFilesDir,if(slot==0) "city4" else "city4_$slot")
    }

    private fun contactPhoto(address: String): ByteArray? {
        if (!has(Manifest.permission.READ_CONTACTS) || address.isBlank()) return null
        if (phoneKey(address).length < 7) return null
        return try {
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(address))
            contentResolver.query(uri,
                arrayOf(ContactsContract.PhoneLookup.PHOTO_THUMBNAIL_URI), null, null, null)?.use { cur ->
                if (!cur.moveToFirst()) return null
                val path = cur.getString(0)?.takeIf { it.isNotBlank() } ?: return null
                contentResolver.openInputStream(Uri.parse(path))?.use { stream ->
                    stream.readBytes().takeIf { it.size <= 512 * 1024 }
                }
            }
        } catch (_: Exception) { null }
    }

    /** The in-app contact selector reads the phone book once, not one contact at a time.
     * It returns only display name and telephone number, never any contact data to a server.
     */
    private fun listContacts(): List<Map<String, String>> {
        check(has(Manifest.permission.READ_CONTACTS)) { "برای دیدن مخاطبان، اجازه دفترچه تلفن را بدهید." }
        val entries = LinkedHashMap<String, Map<String, String>>()
        contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                ContactsContract.CommonDataKinds.Phone.NUMBER,
                ContactsContract.CommonDataKinds.Phone.STARRED),
            null, null, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " COLLATE LOCALIZED ASC"
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(0)?.trim().orEmpty()
                val raw = cursor.getString(1)?.trim().orEmpty()
                val digits = buildString {
                    raw.forEach { ch -> val digit = Character.digit(ch, 10); if (digit >= 0) append(digit) }
                }
                if (digits.length !in 7..15) continue
                val number = if (raw.startsWith("+")) "+$digits" else digits
                val key = phoneKey(number)
                if (key.length >= 7 && !entries.containsKey(key))
                    entries[key] = mapOf("name" to (name.ifEmpty { number }), "number" to number,
                        "starred" to if (cursor.getInt(2) == 1) "1" else "")
            }
        }
        return entries.values.toList()
    }

    private fun blockNumber(address: String): Boolean {
        check(address.isNotBlank()) { "شماره معتبر نیست." }
        check(BlockedNumberContract.canCurrentUserBlockNumbers(this)) { "برای مسدود کردن، پیام‌یار باید پیامک‌رسان پیش‌فرض باشد." }
        contentResolver.insert(BlockedNumberContract.BlockedNumbers.CONTENT_URI, ContentValues().apply {
            put(BlockedNumberContract.BlockedNumbers.COLUMN_ORIGINAL_NUMBER, address)
        })
        return true
    }

    private fun observeMessages() {
        val canObserve = SmsCore.isDefault(this) && has(Manifest.permission.READ_SMS)
        if (observing && !canObserve) {
            contentResolver.unregisterContentObserver(observer)
            observing = false
        } else if (!observing && canObserve) {
            try {
                contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, observer)
                observing = true
            } catch (_: SecurityException) {
                // Permission was revoked between the check and the registration.
            }
        }
    }
    override fun onResume() {
        super.onResume()
        resumeGeneration++
        if (::channel.isInitialized) { observeMessages(); foregroundChannel = channel }
        FloatingNotifications.refresh()
    }
    override fun onPause() {
        if (::channel.isInitialized && foregroundChannel === channel) foregroundChannel = null
        reader?.stop()
        super.onPause()
        FloatingNotifications.refresh()
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if(requestCode==4137){
            voiceResult?.success(if(resultCode==RESULT_OK)data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() else null)
            voiceResult=null
            return
        }
        if (contacts?.onActivityResult(requestCode, resultCode, data) == true) return
        if (smsBackup?.onActivityResult(requestCode, resultCode, data) == true) return
        if (requestCode == 2110) {
            val result = contactResult ?: return
            contactResult = null
            try {
                var number: String? = null
                val contactUri = data?.data
                if (resultCode == android.app.Activity.RESULT_OK && contactUri?.scheme == "content" &&
                    contactUri.authority == ContactsContract.AUTHORITY) {
                    contentResolver.query(contactUri, arrayOf(ContactsContract.CommonDataKinds.Phone.NUMBER), null, null, null)?.use {
                        if (it.moveToFirst()) number = it.getString(0)
                    }
                }
                result.success(number)
            } catch (_: Exception) { result.error("CONTACTS", "خواندن شماره مخاطب ممکن نشد.", null) }
        }
        if (requestCode == 2105) {
            observeMessages()
            defaultResult?.success(SmsCore.isDefault(this))
            defaultResult = null
            channel.invokeMethod("messagesChanged", null)
        }
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        contacts?.onPermissionResult(requestCode)
        if (location?.onPermissionResult(requestCode) == true) return
        observeMessages()
        if (requestCode == 2104) {
            permissionResult?.success(permissionMap())
            permissionResult = null
        }
        channel.invokeMethod("messagesChanged", null)
    }
    private fun has(permission: String) = ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent); channel.invokeMethod("composeIntent", null) }
    override fun onDestroy() { reader?.shutdown(); reader=null; location?.stop(); if (observing) contentResolver.unregisterContentObserver(observer); super.onDestroy() }
}
