# Android device acceptance tests (not yet executed)

Use two test phones and synthetic messages; do not send to real contacts without consent.

1. Reject default-role and permission dialogs: no crash, no provider mutation, no demo messages presented as real on Android.
2. Grant role then SMS/notification permissions. Receive one Persian multipart SMS while foreground, background and process removed from recents. Verify one complete inbox row and private notification.
3. Send single and multipart messages on each SIM; compare provider outbox/sent/failed states with recipient phone. Confirm delivery indicator only changes after carrier report.
4. Tap send twice rapidly; verify one queued message. Cancel before five seconds; verify no SMS is transmitted. Attempt cancellation after deadline; cancellation must report failure.
5. Kill process during the five-second grace period; check alarm dispatch and no duplicate sends. Reboot during the grace period: immediate queued sends must not be transmitted; their text must appear under failed messages with one notification. Future scheduled SMS should be re-armed after boot; force-stop and Doze may defer sends.
6. Airplane mode/no service/invalid default SIM: preserve draft, mark failures, never claim delivered. No automatic retry of an ambiguous radio request.
7. Delete confirmation: Cancel leaves the provider unchanged; Confirm removes only the chosen message. Revoke default role then retry: reject mutation.
8. Read older pages containing identical timestamps; no duplicates or skipped IDs. New-message refresh preserves the number of loaded pages.
9. Archive conversation, restart, unarchive. Unread filter reflects incoming provider read flag. Check text scaling and RTL with Latin phone numbers.
10. Open sms/smsto links in cold and warm activity; prefill only, never send automatically.
11. Verify MMS warning before default role. This build does not retrieve MMS; do not use it as default on an MMS-dependent device.
12. Verify APK signature and application ID before upgrading an existing install; never uninstall a user's copy without exporting needed local drafts/settings.

13. Device-specific false-failure regression: send a short Persian SMS between two phones. Verify that an Android SENT callback with resultCode=0 is shown as unconfirmed (not failed); a later successful delivery report must update the provider row and dismiss any stale failure notice. Test true radio-off and invalid-SIM errors separately.
14. Hold the right-side send arrow; select a date/time 10+ seconds ahead; confirm, close and reopen the app, confirm queued item is still visible. Cancel before due time. Verify 5-second undo behavior is unchanged.
15. Select 51 and 500 consenting contacts; validate duplicate removal, selection summary, confirmations and message counts. Confirm carrier and OS rate-limit responses are clearly shown without repeated retries or overwhelming UI notifications.
16. Inspect Persian date/time picker, chat bubbles, editor preview, settings version/website links, right-side send button, and notification appearance on at least two Android ROMs. System notification background is controlled by Android; app cannot guarantee a glass effect on every lock screen.
17. Verify GitHub Actions artifact, stable release signing, upgrade over existing install, and GitHub Releases APK asset. The GitHub repository is private; the Releases URL is not a public download without repository access.

18. Android 14+ with "Alarms & reminders" denied: send from a chat and from the floating reply card, then lock the screen at once. Both must leave within seconds, exactly once.
19. Force-stop during the undo window, reopen within one hour: sent once. Reopen after more than one hour: not sent, text listed under failed messages.
20. Replace the remembered SIM, then reply from a notification: the active SIM is used. Remove all SIMs and reply again: the typed text is kept under failed messages.
21. Municipality card: SMS report with mobile data and Wi-Fi off, with and without a GPS position (also refuse the permission once, and switch GPS off), internet report, repeated tap after a timeout (one report only), with a photo, a second report at the same spot, and a status change by the admin.
22. Reports tab: compare every bank total with the bank's own app after a purchase, a deposit and a card payment.
23. App lock with TalkBack on: no chat text is read behind the PIN screen.
24. In-app update: allow "install unknown apps" when asked; the download must continue after returning.

## قابلیت‌های مالی و پشتیبان (۳.۱.۰)

25. در «گزارش‌ها» کنار یک حساب «این موجودی اشتباه است» را بزنید: متن نمایش‌داده‌شده نباید هیچ رقم واقعی، نام یا لینکی داشته باشد.
26. پیامک قسط با سررسید فردا: پس از ساعت ۹ و با برنامهٔ بسته باید یک اعلان بیاید، و پس از علامت «پرداخت شد» اعلان دیگری نیاید. این را پس از راه‌اندازی دوبارهٔ گوشی هم بررسی کنید.
27. بودجه را کمتر از خرج این ماه بگذارید: هشدار فقط یک بار نمایش داده شود.
28. پشتیبان پیامک بسازید، در گوشی دیگر بازیابی کنید و تعداد، تاریخ و جهت پیام‌ها را مقایسه کنید. بازیابی دوباره نباید پیام تکراری بسازد و رمز اشتباه نباید هیچ پیامی اضافه کند.
