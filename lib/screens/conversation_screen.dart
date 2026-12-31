import '../finance_logic.dart';
import '../security/vault.dart';
import 'dart:convert' show jsonDecode;
import 'dart:async' show Timer, unawaited;
import 'chat_image_frame.dart';
import 'failed_message_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../app_settings.dart';
import '../bank_privacy.dart';
import '../chat_personalization.dart';
import '../app_store.dart';
import '../chat_theme.dart';
import '../design/tokens.dart';
import '../jalali.dart';
import '../security/chat_drafts.dart';
import '../message_logic.dart';
import '../message_search.dart';
import '../sms_bridge.dart';
import '../smart_assistant.dart';
import '../smart/message_actions.dart';
import '../smart/smart_sms_engine.dart';
import '../conversation_insights.dart';
import 'compose_screen.dart';
import 'compose_tools.dart';
import 'send_control.dart';
import 'home_screen.dart';
import 'widgets.dart';
import 'message_interactions.dart';
import 'share_contact_sms.dart';
import 'writing_options.dart';
part 'dialect_hints.dart';

class ConversationScreen extends StatefulWidget {
  final AppStore store;
  final String address;
  /// Draft placed in the composer, e.g. from an sms: link or the phone's Contacts app.
  final String initialText;
  final String initialSearch;
  final int? initialMessageId;
  const ConversationScreen({super.key, required this.store, required this.address,
    this.initialText = '', this.initialSearch = '', this.initialMessageId});
  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

/// One row of the chat list: a queued send, a message, or a day separator.
class _Entry {
  final MessageRecord? message;
  final PendingSend? pending;
  final String? header;
  const _Entry({this.message, this.pending, this.header});
}

class _ConversationScreenState extends State<ConversationScreen> with WidgetsBindingObserver {
  late final input = TextEditingController(text: widget.initialText);
  final focus = FocusNode();
  Timer? _draftTimer;
  String _lastText = '';
  bool _draftDirty = false;
  void _draftChanged() {
    if (_lastText == input.text) return;
    _lastText = input.text;
    _edited = true;
    _draftDirty = true;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 350), _flushDraft);
  }
  void _flushDraft() {
    _draftTimer?.cancel();
    if (!_draftDirty) return;
    _draftDirty = false;
    final notify = store.onNotice;
    unawaited(ChatDrafts.save(widget.address, input.text).catchError((Object _) {
      notify?.call('ذخیرهٔ پیش‌نویس گفتگو ممکن نشد.');
    }));
  }
  Future<void> _restoreDraft() async {
    try {
      final draft = await ChatDrafts.read(widget.address);
      if (mounted && !_edited && input.text.isEmpty && draft != null) {
        _lastText = draft;
        input.value = TextEditingValue(text: draft, selection: TextSelection.collapsed(offset: draft.length));
      }
    } catch (_) { if (mounted) store.onNotice?.call('خواندن پیش‌نویس گفتگو ممکن نشد.'); }
  }
  bool _edited = false;
  int? _sim;
  Future<void> _useSavedSim()async{
    try{
      final sim=await ChatDrafts.readSim(widget.address);
      if(!mounted||_sim!=null||sim==null)return;
      setState(()=>_sim=sim);
    }catch(_){}
  }
  Future<void> _chooseSim(int id)async{
    setState(()=>_sim=id);
    try{await ChatDrafts.saveSim(widget.address,id);}
    catch(_){if(mounted)store.onNotice?.call('انتخاب سیم‌کارت فقط برای این بار ثبت شد.');}
  }
  final _searchController = TextEditingController();
  final _itemScroll = ItemScrollController();
  // Tracks visible rows so a "jump to latest" button can appear after scrolling
  // back through history; listened to via ValueListenableBuilder (no setState per pixel).
  final _itemPositions = ItemPositionsListener.create();
  bool _searchVisible = false;
  String _searchQuery = '';
  int _matchIndex = 0;
  int? _initialMatchId;
  final _wallKey = GlobalKey();
  int _searchGeneration = 0;
  int _searchRevision = -1;
  Timer? _searchTimer;
  List<MessageRecord> _matches = const [];
  Set<MessageRecord> _matchSet = {};
  bool _searching = false;
  late final Listenable _chatChanges;

  void _scheduleSearch() {
    _searchTimer?.cancel();
    final generation = ++_searchGeneration;
    _searchRevision = store.revision;
    _matches = const [];
    _matchSet = {};
    final tokens = MessageSearch.terms(_searchQuery);
    _searching = _searchVisible && tokens.isNotEmpty;
    if (!_searching) return;
    _searchTimer = Timer(const Duration(milliseconds: 120), () async {
      bool cancelled() => !mounted || generation != _searchGeneration;
      final rows = store.conversationFor(widget.address)?.messages ?? const <MessageRecord>[];
      final hits = await MessageSearch.scan(rows, tokens, Stopwatch()..start(), cancelled);
      if (cancelled()) return;
      setState(() {
        _matches = hits;
        _matchSet = hits.toSet();
        _searching = false;
        final requestedId = _initialMatchId;
        if (requestedId != null) {
          final index = hits.indexWhere((message) => message.id == requestedId);
          if (index >= 0) _matchIndex = index;
          _initialMatchId = null;
        }
      });
      _scrollToMatch();
    });
  }
  bool sending = false;
  final Set<String> _revealedAmounts = {};
  AppStore get store => widget.store;
  static final _fallbackSettings = AppSettings();
  AppSettings get settings => store.settings ?? _fallbackSettings;

  /// Alphanumeric senders (banks, services) cannot receive replies.
  bool get canReply => RegExp(r'\d{3,}').hasMatch(SmsBridge.normalizeNumber(widget.address));
  bool get isPhone => RegExp(r'^\+?\d{7,15}$').hasMatch(SmsBridge.normalizeNumber(widget.address).replaceAll(RegExp(r'[\s()-]'), ''));

  @override
  void initState() {
    super.initState();
    unawaited(_useSavedSim());
    _lastText = input.text;
    input.addListener(_draftChanged);
    if (input.text.isEmpty) unawaited(_restoreDraft());
    _chatChanges = Listenable.merge([store, settings, ChatPersonalizations.instance]);
    unawaited(ChatPersonalizations.instance.load());
    _initialMatchId = widget.initialMessageId;
    _searchQuery = widget.initialSearch;
    _searchVisible = _searchQuery.trim().isNotEmpty;
    _searchController.text = _searchQuery;
    if (_searchVisible) _scheduleSearch();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _markRead());
    store.addListener(_onStoreChanged);
  }

  /// A message that arrives while this conversation is open is marked read right away.
  void _onStoreChanged() {
    if (_searchVisible && _searchRevision != store.revision) _scheduleSearch();
    if ((store.infoFor(widget.address)?.unread ?? 0) > 0) Future.microtask(_markRead);
  }

  void _markRead() {
    if (!mounted) return;
    final c = store.conversationFor(widget.address);
    if (c != null) store.markRead(c);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flushDraft();
    if (state != AppLifecycleState.resumed && _revealedAmounts.isNotEmpty && mounted) {
      setState(_revealedAmounts.clear);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_onStoreChanged);
    _flushDraft();
    input.removeListener(_draftChanged);
    input.dispose();
    _searchTimer?.cancel();
    _searchController.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _send({DateTime? scheduledAt}) async {
    final text = input.text.trim();
    if (text.isEmpty || sending) return;
    setState(() => sending = true);
    PendingSend? pending;
    try {
      final chosen=_sim??store.selectedSim;
      if(store.android&&chosen>=0&&!store.sims.any((s)=>s['id']==chosen)){
        store.onNotice?.call('سیم‌کارت قبلی در دسترس نیست. سیم‌کارت دیگری انتخاب کنید.');return;
      }
      if(!await confirmDestination(context,store,widget.address,text,choice:chosen))return;
      if(chosen!=(_sim??store.selectedSim))return;
      if(!mounted||input.text.trim()!=text)return;
      pending = await store.send(widget.address, text, scheduledAt: scheduledAt,privateSim:chosen>=0?chosen:null);
    } finally {
      // An unexpected error must never leave the send button spinning forever.
      if (mounted) setState(() => sending = false);
    }
    if (!mounted) return;
    if (pending != null || !store.android) {
      if (input.text.trim() == text) input.clear();
      HapticFeedback.selectionClick();
      // Follow the message the user just sent, even if they had scrolled up.
      if (_itemScroll.isAttached) {
        unawaited(_itemScroll.scrollTo(index: 0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
      }
    }
    if (pending != null && scheduledAt != null) {
      store.onNotice?.call('ارسال برای ${Jalali.time(scheduledAt)} زمان‌بندی شد.');
    }
  }

  Future<void> _scheduleSend() async {
    if (input.text.trim().isEmpty) {
      store.onNotice?.call('ابتدا متن پیام را بنویسید.');
      return;
    }
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context, initialDate: now, firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
      helpText: 'انتخاب روز ارسال',
      cancelText: 'انصراف', confirmText: 'بعدی',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context, initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 15))),
      helpText: 'ساعت ارسال', cancelText: 'انصراف', confirmText: 'تأیید',
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    final gap = at.difference(DateTime.now());
    if (gap < const Duration(seconds: 10) || gap > const Duration(days: 30)) {
      store.onNotice?.call('زمان ارسال باید از ۱۰ ثانیه دیگر تا ۳۰ روز آینده باشد.');
      return;
    }
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تأیید ارسال زمان‌دار'),
      content: Text('پیام در ساعت ${Jalali.time(at)} ثبت می‌شود. ممکن است اندروید یا اپراتور ارسال را به تأخیر بیندازد. در صورت نیاز از صفحه گفتگو لغو کنید.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('زمان‌بندی')),
      ],
    ));
    if (confirmed == true && mounted) await _send(scheduledAt: at);
  }

  Future<void> _showInsights() async {
    final messages = store.conversationFor(widget.address)?.messages ?? const <MessageRecord>[];
    final summary = ConversationInsights.summarize(messages);
    final tasks = ConversationInsights.actionItems(messages);
    final warnings = ConversationInsights.securityWarnings(messages);
    final recentIncoming = messages.where((m) => !m.outgoing).take(300).toList();
    final insights = recentIncoming.map((m) => SmartSmsEngine.analyze(m.sender, m.body)).toList();
    final suspiciousCount = insights.where((a) => a.needsReview).length;
    final verificationCount = insights.where((a) => a.containsOneTimeCode).length;
    final expiredCodeCount = recentIncoming.where((m) =>
      SmartSmsEngine.isOldVerification(m.sender, m.body, m.date)).length;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context, showDragHandle: true, isScrollControlled: true,
      builder: (ctx) => SafeArea(child: FractionallySizedBox(
        heightFactor: .72,
        child: ListView(padding: const EdgeInsets.all(18), children: [
          Text('دستیار آفلاین گفتگو', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text('تحلیل قاعده‌محور روی همین گوشی؛ هیچ پیامکی ارسال یا به سرور منتقل نمی‌شود. این تحلیل ممکن است دقیق نباشد.'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 4, children: [
            Chip(avatar: const Icon(Icons.gpp_maybe_outlined, size: 18),
              label: Text('مشکوک: ${Jalali.digits(suspiciousCount)}')),
            Chip(avatar: const Icon(Icons.key_outlined, size: 18),
              label: Text('رمز یک‌بارمصرف: ${Jalali.digits(verificationCount)}')),
            Chip(avatar: const Icon(Icons.history_outlined, size: 18),
              label: Text('رمزهای قدیمی: ${Jalali.digits(expiredCodeCount)}')),
          ]),
          const SizedBox(height: 8),
          const Text('تحلیل پیام‌های دریافتی اخیر به‌صورت آفلاین انجام می‌شود؛ هیچ رمز یا پیامکی به سرور فرستاده نمی‌شود. حذف رمزهای قدیمی فقط به انتخاب کاربر است.'),
          const SizedBox(height: 16),
          Text('مرور پیام‌های اخیر', style: Theme.of(ctx).textTheme.titleMedium),
          SelectableText(summary),
          const SizedBox(height: 16),
          Text('موارد قابل پیگیری', style: Theme.of(ctx).textTheme.titleMedium),
          if (tasks.isEmpty) const Text('مورد مشخصی پیدا نشد.'),
          for (final item in tasks) ListTile(dense: true, leading: const Icon(Icons.task_alt_rounded),
            title: Text(item),
            trailing: IconButton(tooltip: 'کپی این مورد', icon: const Icon(Icons.copy_outlined),
              onPressed: () => Clipboard.setData(ClipboardData(text: item)))),
          const SizedBox(height: 12),
          Text('هشدارهای امنیتی', style: Theme.of(ctx).textTheme.titleMedium),
          if (warnings.isEmpty) const Text('الگوی مشکوک آشکاری شناسایی نشد؛ این نتیجه تأیید امنیت پیام نیست.'),
          for (final warning in warnings) ListTile(dense: true,
            leading: const Icon(Icons.gpp_maybe_outlined), title: Text(warning)),
        ]),
      )),
    );
  }

  /// Keeps a valid cursor; assigning `input.text` resets the selection to -1.
  void _setInput(String text) => input.value = TextEditingValue(
    text: text, selection: TextSelection.collapsed(offset: text.length));

  Future<void> _templates() async {
    final text = await showTemplatesSheet(context, store, currentText: input.text);
    if (text != null) _setInput(text);
  }

  Future<void> _emojiPicker() async {
    const emojis = ['😊', '🙏', '❤️', '🌹', '👍', '😂', '🎉', '✨', '💐', '👌', '🤝', '💚',
      '😍', '🤲', '🌸', '☕', '🎂', '🕊️', '🌙', '⭐', '💯', '🙌', '😅', '🤔'];
    await showModalBottomSheet<void>(
      context: context, showDragHandle: true,
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Wrap(spacing: 12, runSpacing: 12, children: [
          for (final emoji in emojis)
            InkWell(
              onTap: () {
                final value = input.value;
                final start = value.selection.isValid ? value.selection.start : value.text.length;
                final end = value.selection.isValid ? value.selection.end : value.text.length;
                final next = value.text.replaceRange(start, end, emoji);
                input.value = TextEditingValue(text: next,
                  selection: TextSelection.collapsed(offset: start + emoji.length));
                Navigator.pop(sheet);
              },
              borderRadius: BorderRadius.circular(14),
              child: Padding(padding: const EdgeInsets.all(10),
                child: Text(emoji, style: const TextStyle(fontSize: 26))),
            ),
        ]),
      )),
    );
  }

  Future<void> _polish() async {
    if (input.text.trim().isEmpty) {
      store.onNotice?.call('ابتدا متن پیام را بنویسید.');
      return;
    }
    final text = await showPolishSheet(context, input.text);
    if (text != null) _setInput(text);
  }

  Future<void> _mute() async {
    final hours = await showDialog<int>(context: context, builder: (d) => SimpleDialog(
      title: const Text('اعلان‌های این گفتگو'),
      children: [for (final option in const {1: 'سکوت برای یک ساعت', 8: 'سکوت برای هشت ساعت', -1: 'سکوت تا اطلاع بعدی', 0: 'فعال کردن اعلان‌ها'}.entries)
        SimpleDialogOption(onPressed: () => Navigator.pop(d, option.key), child: Text(option.value))]));
    if (hours == null || !mounted) return;
    final notice = store.onNotice;
    try {
      await SmsBridge.muteConversation(widget.address, hours);
      notice?.call(hours == 0 ? 'اعلان‌های این گفتگو فعال شد.' : 'اعلان‌های این گفتگو بی‌صدا شد.');
    } catch (_) { notice?.call('تنظیم اعلان ذخیره نشد.'); }
  }

  void _messageActions(MessageRecord m) {
    final parcel = MessageActions.shipment(m);
    final calendar = MessageActions.calendar(m);
    final pinnedHere = m.id != null && store.pinnedMessageId(widget.address) == m.id;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        if(m.outgoing&&m.id!=null&&SmsBridge.supported)ListTile(leading:const Icon(Icons.done_all),title:const Text('زمان ارسال و تحویل'),onTap:()async{
          Navigator.pop(ctx);
          try{
            const channel=MethodChannel('ir.honarmardomi.payamyar/sms');
            final result=await channel.invokeMapMethod<String,int>('receiptTimes',{'row':m.id});
            if(!mounted)return;
            String stamp(int? at){
              if(at==null||at==0)return 'گزارش موجود نیست';
              final d=DateTime.fromMillisecondsSinceEpoch(at);
              return '${Jalali.dayHeader(d)} • ${Jalali.time(d)}:${Jalali.digits(d.second.toString().padLeft(2,'0'))}';
            }
            await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('زمان دریافت تأیید اپراتور'),
              content:Text('ارسال • ${stamp(result?['sent'])}\nتحویل • ${stamp(result?['delivered'])}'),
              actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('بستن'))]));
          }catch(_){store.onNotice?.call('گزارش موجود نیست.');}
        }),
        if(SmsBridge.supported)ListTile(leading:const Icon(Icons.volume_up_outlined),title:const Text('خواندن با صدای بلند'),onTap:()async{
          Navigator.pop(ctx);
          try{
            const channel=MethodChannel('ir.honarmardomi.payamyar/sms');
            if(await channel.invokeMethod<bool>('readAloud',{'text':m.body})!=true&&mounted)store.onNotice?.call('صدای آفلاین فارسی در گوشی آماده نیست.');
          }catch(_){if(mounted)store.onNotice?.call('خواندن متن ممکن نشد.');}
        }),
        if(SmsBridge.supported)ListTile(leading:const Icon(Icons.alarm_add),title:const Text('یادآوری این پیام'),onTap:()async{
          Navigator.pop(ctx);
          final now=DateTime.now();
          final d=await showDatePicker(context:context,firstDate:now,lastDate:now.add(const Duration(days:365)));
          if(d==null||!mounted)return;
          final t=await showTimePicker(context:context,initialTime:TimeOfDay.fromDateTime(now.add(const Duration(hours:1))));
          if(t==null||!mounted)return;
          final at=DateTime(d.year,d.month,d.day,t.hour,t.minute);
          if(!at.isAfter(DateTime.now())){store.onNotice?.call('زمان آینده را انتخاب کنید.');return;}
          try{await SmsBridge.calendarDraft('بررسی پیامک ${Jalali.dayHeader(m.date)} • ${Jalali.time(m.date)}',at);}
          catch(_){store.onNotice?.call('تقویم در دسترس نیست.');}
        }),
        if (calendar != null && SmsBridge.supported) ListTile(leading: const Icon(Icons.event_outlined),
          title: Text('افزودن ${calendar.title} به تقویم'), onTap: () async {
            Navigator.pop(ctx);
            try { await SmsBridge.calendarDraft(calendar.title, calendar.start); }
            catch (_) { store.onNotice?.call('برنامهٔ تقویم در دسترس نیست.'); }
          }),
        if (parcel != null) ListTile(leading: const Icon(Icons.local_shipping_outlined),
          title: const Text('پیگیری مرسوله'), subtitle: Text('کپی کد و باز کردن ${parcel.site.host}'),
          onTap: () async {
            Navigator.pop(ctx);
            try {
              await Clipboard.setData(ClipboardData(text: parcel.code));
              if (await launchUrl(parcel.site, mode: LaunchMode.externalApplication)) return;
            } catch (_) {}
            store.onNotice?.call('باز کردن سامانهٔ رهگیری ممکن نشد.');
          }),
        if (canReply) ListTile(leading: const Icon(Icons.format_quote), title: const Text('نقل‌قول در پاسخ'), onTap: () {
          Navigator.pop(ctx);
          final excerpt = m.body.characters.take(90).join().replaceAll(RegExp(r'\s+'), ' ');
          _insert('«$excerpt»\n');
          focus.requestFocus();
        }),
        if (m.id != null) ListTile(leading: Icon(store.starredIds.contains(m.id) ? Icons.star : Icons.star_outline),
          title: Text(store.starredIds.contains(m.id) ? 'برداشتن ستاره' : 'ستاره‌زدن پیام'),
          onTap: () { Navigator.pop(ctx); store.toggleStar(m.id!); }),
        ListTile(leading: const Icon(Icons.copy_rounded), title: const Text('کپی متن'), onTap: () {
          Clipboard.setData(ClipboardData(text: m.body));
          Navigator.pop(ctx);
          store.onNotice?.call('متن کپی شد.');
        }),
        if (m.id != null)
          ListTile(
            leading: Icon(pinnedHere ? Icons.push_pin_outlined : Icons.push_pin_rounded),
            title: Text(pinnedHere ? 'برداشتن سنجاق پیام' : 'سنجاق پیام بالای گفتگو'),
            onTap: () {
              Navigator.pop(ctx);
              store.togglePinMessage(widget.address, m.id!);
            }),
        if (m.outgoing && m.type == 5)
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('آماده‌سازی ارسال مجدد'),
            subtitle: const Text('ارسال خودکار انجام نمی‌شود تا پیام تکراری به گیرنده نرسد.'),
            onTap: () {
              Navigator.pop(ctx);
              _setInput(m.body);
              focus.requestFocus();
              store.onNotice?.call('متن برای ارسال مجدد آماده شد؛ پیش از ارسال، شبکه و سابقه پیام را بررسی کنید.');
            },
          ),
        ListTile(leading: const Icon(Icons.forward_rounded), title: const Text('بازارسال'), onTap: () {
          Navigator.pop(ctx);
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ComposeScreen(store: store, initialBody: m.body)));
        }),
        if (m.id != null)
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(ctx).colorScheme.error),
            title: Text('حذف پیام', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            onTap: () async {
              Navigator.pop(ctx);
              final bin=await Vault.get('bin4')=='on';
              if(!mounted)return;
              final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
                title: const Text('حذف پیام؟'),
                content: Text(bin?'پیام به سطل زباله رمزدار می‌رود و تا ۳۰ روز قابل بازیابی است.':'سطل زباله غیرفعال است. این پیام برای همیشه حذف می‌شود.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('انصراف')),
                  // Destructive action is tinted with the error color.
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: Theme.of(dialog).colorScheme.error),
                    onPressed: () => Navigator.pop(dialog, true), child: const Text('حذف')),
                ]));
              if (ok == true) await store.deleteMessages([m.id!]);
            }),
      ])),
    );
  }

  void _toggleSearch() {
    setState(() {
      _searchVisible = !_searchVisible;
      if (!_searchVisible) {
        _searchQuery = '';
        _searchController.clear();
        _scheduleSearch();
        _matchIndex = 0;
      }
    });
  }

  void _changeSearch(String value) {
    _initialMatchId = null;
    setState(() {
      _searchQuery = value;
      _matchIndex = 0;
    });
    _scheduleSearch();
  }

  void _moveMatch(int direction) {
    final matches = _matches;
    if (matches.isEmpty) return;
    setState(() => _matchIndex = (_matchIndex + direction + matches.length) % matches.length);
    _scrollToMatch();
  }

  void _scrollToMatch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_searchVisible) return;
      final messages = store.conversationFor(widget.address)?.messages ?? const <MessageRecord>[];
      final matches = _matches;
      if (matches.isEmpty) return;
      final selected = matches[_matchIndex.clamp(0, matches.length - 1)];
      final key = store.key(widget.address);
      final pending = store.pendingSends.where((p) => store.key(p.to) == key).toList();
      final entries = _entries(messages, pending);
      final index = entries.indexWhere((entry) => identical(entry.message, selected));
      if (index >= 0 && _itemScroll.isAttached) {
        _itemScroll.scrollTo(index: index, duration: const Duration(milliseconds: 280),
          alignment: .42, curve: Curves.easeInOutCubic);
      }
    });
  }

  Future<void> _menu(String value) async {
    final c = store.conversationFor(widget.address);
    switch (value) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: widget.address));
        store.onNotice?.call('شماره کپی شد.');
      case 'archive':
        store.toggleArchive(widget.address);
        if (mounted) Navigator.pop(context);
      case 'block':
        await store.block(widget.address);
      case 'delete':
        if (c == null) return;
        await confirmDeleteConversation(context, store, c);
        if (mounted && store.conversationFor(widget.address) == null) Navigator.pop(context);
    }
  }

  /// A queued copy is shown only until Android's real outbox row takes its place,
  /// so a sent message never appears twice ("در صف ارسال" + "در حال ارسال").
  bool _stillLocal(PendingSend p, List<MessageRecord> messages, DateTime now) {
    if (p.deadline.isAfter(now)) return true;
    // Keep the queued item until the native dispatch watcher resolves it.
    // A fixed four-second timeout makes sent SMS vanish on slow OEM providers.
    final from = p.deadline.subtract(const Duration(seconds: 20));
    for (final m in messages.take(30)) {
      if (m.outgoing && m.body.trim() == p.body.trim() && m.date.isAfter(from)) return false;
    }
    return true;
  }

  int _entryRevision = -1;
  int _entryDay = -1;
  List<_Entry> _history = const [];

  List<_Entry> _entries(List<MessageRecord> messages, List<PendingSend> pending) {
    final now = DateTime.now();
    final day = now.year * 10000 + now.month * 100 + now.day;
    if (_entryRevision != store.revision || _entryDay != day) {
      _entryRevision = store.revision;
      _entryDay = day;
      _history = _historyEntries(messages);
    }
    if (pending.isEmpty) return _history;
    return [
      for (final p in pending.reversed)
        if (_stillLocal(p, messages, now)) _Entry(pending: p),
      ..._history,
    ];
  }

  List<_Entry> _historyEntries(List<MessageRecord> messages) {
    final items = <_Entry>[];
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      items.add(_Entry(message: m));
      final next = i + 1 < messages.length ? messages[i + 1] : null;
      if (next == null || !_sameDay(next.date, m.date)) items.add(_Entry(header: Jalali.dayHeader(m.date)));
    }
    return items;
  }

  int _cachedTone = -1;
  MessageRecord? _suggestionSource;
  List<String> _suggestions = const [];
  List<String> _repliesFor(MessageRecord message) {
    if (!identical(message, _suggestionSource) || _cachedTone != settings.replyTone) {
      _cachedTone = settings.replyTone;
      _suggestionSource = message;
      _suggestions = MessageLogic.category(message) == MessageCategory.personal
          ? SmartAssistant.suggestReplies(message.body, tone: _cachedTone) : const [];
    }
    return _suggestions;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _chatChanges,
      builder: (context, _) {
        final personal = ChatPersonalizations.instance.forAddress(widget.address);
        final look = ChatLook.of(personal.theme ?? settings.chatStyle, scheme);
        final c = store.conversationFor(widget.address);
        final messages = c?.messages ?? const <MessageRecord>[];
        final name = store.displayName(widget.address);
        final key = store.key(widget.address);
        final pending = store.pendingSends.where((p) => store.key(p.to) == key).toList();
        final items = _entries(messages, pending);
        final matches = _matches;
        final matchSet = _matchSet;
        final selectedMatch = matches.isEmpty ? null : matches[_matchIndex.clamp(0, matches.length - 1)];
        final quickReplies = settings.smartReplies && messages.isNotEmpty && !messages.first.outgoing
            ? _repliesFor(messages.first)
            : const <String>[];
        final pinned = store.isPinned(widget.address);
        final pinnedId = store.pinnedMessageId(widget.address);
        MessageRecord? pinnedMessage;
        if (pinnedId != null) {
          for (final m in messages) {
            if (m.id == pinnedId) {
              pinnedMessage = m;
              break;
            }
          }
        }
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: InkWell(
              onTap: isPhone ? () => showPhoneActions(context, widget.address,
                displayName: name, onMessage: () => focus.requestFocus()) : null,
              child: Row(children: [
              SenderAvatar(name: name, address: widget.address, radius: 20,
                category: store.infoFor(widget.address)?.category ?? MessageCategory.personal),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                if (name != widget.address)
                  Text(widget.address, textDirection: TextDirection.ltr,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: scheme.onSurfaceVariant)),
              ])),
            ])),
            actions: [
              IconButton(
                tooltip: 'جست‌وجو در همین گفتگو',
                icon: Icon(_searchVisible ? Icons.search_off_rounded : Icons.search_rounded),
                onPressed: _toggleSearch),
              if (isPhone)
                IconButton(tooltip: 'تماس', icon: const Icon(Icons.call_outlined),
                  onPressed: () => launchUrl(Uri(scheme: 'tel', path: SmsBridge.normalizeNumber(widget.address)))),
              IconButton(
                tooltip: pinned ? 'برداشتن سنجاق' : 'سنجاق کردن گفتگو',
                icon: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  color: pinned ? SColor.goldInk : null),
                onPressed: () => store.togglePin(widget.address)),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'style') { _stylePicker(); }
                  else if (v == 'mute') { _mute(); }
                  else if (v == 'insights') { _showInsights(); }
                  else { _menu(v); }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'style', child: Text('قالب گفتگو')),
                  const PopupMenuItem(value: 'insights', child: Text('دستیار هوشمند آفلاین')),
                  if (SmsBridge.supported) const PopupMenuItem(value: 'mute', child: Text('سکوت گفتگو')),
                  const PopupMenuItem(value: 'copy', child: Text('کپی شماره')),
                  PopupMenuItem(value: 'archive', child: Text(store.isArchived(widget.address) ? 'خارج کردن از بایگانی' : 'بایگانی')),
                  if (SmsBridge.supported) const PopupMenuItem(value: 'block', child: Text('مسدود کردن')),
                  const PopupMenuItem(value: 'delete', child: Text('حذف گفتگو')),
                ]),
            ],
          ),
          body: DecoratedBox(
            key: _wallKey,
            decoration: look.background,
            child: Stack(fit: StackFit.expand, children: [
              if (personal.wallpaperPath != null) ...[
                FramedChatImage(personal.wallpaperPath!, personal.wallFrame),
                ColoredBox(color: scheme.surface.withValues(alpha: scheme.brightness == Brightness.dark ? .52 : .40)),
              ],
              if (personal.wallpaperPath == null && look.pattern != null && !settings.reduceEffects)
                RepaintBoundary(child: CustomPaint(painter: look.pattern, isComplex: true)),
              Column(children: [
                if (_searchVisible)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: TextField(
                      controller: _searchController,
                      autofocus: widget.initialSearch.isEmpty,
                      onChanged: _changeSearch,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: 'جست‌وجوی کلمه در پیام‌های این گفتگو',
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                        suffixIcon: IconButton(
                          tooltip: 'پاک کردن جست‌وجو',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () { _searchController.clear(); _changeSearch(''); }),
                      ),
                    ),
                  ),
                if (_searching) const LinearProgressIndicator(),
                if (!_searching && _searchVisible && _searchQuery.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    child: Row(children: [
                      Expanded(child: Text(matches.isEmpty ? 'پیامی با این عبارت پیدا نشد'
                        : 'نتیجه ${Jalali.digits(_matchIndex.clamp(0, matches.length - 1) + 1)} از ${Jalali.digits(matches.length)}',
                        style: TextStyle(color: scheme.primary, fontSize: 12))),
                      IconButton(tooltip: 'نتیجه جدیدتر',
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        onPressed: matches.isEmpty ? null : () => _moveMatch(-1)),
                      IconButton(tooltip: 'نتیجه قدیمی‌تر',
                        icon: const Icon(Icons.keyboard_arrow_up_rounded),
                        onPressed: matches.isEmpty ? null : () => _moveMatch(1)),
                    ]),
                  ),
                if (pinnedMessage != null)
                  Material(
                    color: scheme.primaryContainer.withValues(alpha: .7),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.push_pin_rounded, size: 18, color: SColor.goldInk),
                      title: Text(BankPrivacy.preview(
                        MessageLogic.category(pinnedMessage), pinnedMessage.body.replaceAll('\n', ' ')),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: IconButton(tooltip: 'برداشتن سنجاق پیام', icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => store.togglePinMessage(widget.address, pinnedId!)),
                      onTap: () {
                        if (MessageLogic.category(pinnedMessage!) == MessageCategory.banking) {
                          store.onNotice?.call('مبالغ بانکی فقط با لمس همان پیام در گفتگو نمایش داده می‌شوند.');
                          return;
                        }
                        Clipboard.setData(ClipboardData(text: pinnedMessage.body));
                        store.onNotice?.call('متن پیام سنجاق‌شده کپی شد.');
                      },
                    ),
                  ),
                Expanded(child: items.isEmpty
                    // Scrollable so opening the keyboard in a new chat cannot overflow.
                    ? const SingleChildScrollView(child: EmptyState(icon: Icons.chat_outlined, title: 'هنوز پیامی نیست', subtitle: 'اولین پیام را بنویسید.'))
                    : Stack(fit: StackFit.expand, children: [
                      ScrollablePositionedList.builder(
                        itemScrollController: _itemScroll,
                        itemPositionsListener: _itemPositions,
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                        initialScrollIndex: widget.initialMessageId == null ? 0 :
                            items.indexWhere((entry) => entry.message?.id == widget.initialMessageId).clamp(0, items.length - 1),
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final e = items[i];
                          if (e.header != null) return _DayHeader(e.header!, look: look);
                          final p = e.pending;
                          if (p != null) {
                            return TweenAnimationBuilder<double>(
                              key: ValueKey('queued-${p.id}'),
                              duration: const Duration(milliseconds: 380),
                              curve: Curves.easeOutCubic,
                              tween: Tween(begin: 0, end: 1),
                              builder: (_, value, child) => Opacity(
                                opacity: value,
                                child: Transform.translate(offset: Offset(0, 18 * (1 - value)), child: child)),
                              child: _Bubble(text: p.body, outgoing: true, look: look, textSize: settings.bubbleText,
                                status: p.scheduled ? 'زمان‌دار • ${Jalali.time(p.deadline)}' : 'در صف ارسال',
                                statusIcon: p.scheduled ? Icons.schedule_rounded : Icons.access_time_rounded,
                                time: ''),
                            );
                          }
                          return _bubbleFor(e.message!, pinnedId, look,
                            searchHit: matchSet.contains(e.message),
                            selectedHit: identical(e.message, selectedMatch));
                        }),
                      // "Jump to latest" appears only once the newest rows (index 0,
                      // bottom of the reversed list) have scrolled out of view.
                      PositionedDirectional(
                        end: 12, bottom: 12,
                        child: ValueListenableBuilder<Iterable<ItemPosition>>(
                          valueListenable: _itemPositions.itemPositions,
                          builder: (context, positions, _) {
                            final away = positions.isNotEmpty &&
                                positions.map((p) => p.index).reduce((a, b) => a < b ? a : b) > 2;
                            if (!away) return const SizedBox.shrink();
                            return FloatingActionButton.small(
                              heroTag: null,
                              tooltip: 'رفتن به آخرین پیام',
                              onPressed: () {
                                if (_itemScroll.isAttached) {
                                  unawaited(_itemScroll.scrollTo(index: 0,
                                    duration: const Duration(milliseconds: 300), curve: Curves.easeOut));
                                }
                              },
                              child: const Icon(Icons.keyboard_double_arrow_down_rounded),
                            );
                          },
                        ),
                      ),
                    ])),
                if (canReply && quickReplies.isNotEmpty)
                  // Height follows the text scale so chips are not clipped at large font sizes.
                  SizedBox(height: MediaQuery.textScalerOf(context).scale(45), child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final suggestion in quickReplies)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 7),
                          child: ActionChip(
                            avatar: Icon(Icons.auto_awesome_outlined, color: scheme.primary, size: 17),
                            label: Text(suggestion, style: const TextStyle(fontSize: 12)),
                            onPressed: () async {
                              final append = input.text.trim().isEmpty ? false : await showDialog<bool>(
                                context: context,
                                builder: (dialog) => AlertDialog(title: const Text('پیش‌نویس پاسخ'), actions: [
                                  TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('انصراف')),
                                  TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('جایگزینی')),
                                  FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('افزودن')),
                                ]),
                              );
                              if (!mounted || append == null) return;
                              final text = append ? '${input.text.trimRight()} $suggestion' : suggestion;
                              input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
                            },
                          ),
                        ),
                    ],
                  )),
                if (canReply) _inputBar(scheme, look) else Container(
                  width: double.infinity,
                  color: scheme.surface.withValues(alpha: .85),
                  // SafeArea keeps the notice above the system navigation bar (edge-to-edge).
                  child: SafeArea(top: false, child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text('این فرستنده پاسخ پیامکی دریافت نمی‌کند.', textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant))))),
              ]),
            ]),
          ),
        );
      },
    );
  }

  Future<void> _pickPersonalImage({required bool wallpaper}) async {
    try {
      final saved = await ChatPersonalizations.instance.chooseImage(
        widget.address, wallpaper: wallpaper);
      if (saved && mounted) {
        await _editFrame(wallpaper);
        store.onNotice?.call(wallpaper ? 'پس‌زمینه همین گفتگو تغییر کرد.' : 'عکس اختصاصی مخاطب ذخیره شد.');
      }
    } on FormatException catch (e) {
      store.onNotice?.call(e.message);
    } catch (_) {
      store.onNotice?.call('انتخاب عکس انجام نشد. یک تصویر JPG، PNG یا WebP انتخاب کنید.');
    }
  }

  Future<void> _editFrame(bool wallpaper) async {
    final rooms = ChatPersonalizations.instance;
    final room = rooms.forAddress(widget.address);
    final path = wallpaper ? room.wallpaperPath : room.avatarPath;
    if (path == null) return;
    final size = _wallKey.currentContext?.size ?? MediaQuery.sizeOf(context);
    final frame = await Navigator.push<ImageFrame>(context, MaterialPageRoute(builder: (_) =>
      ChatFrameEditor(path: path, initial: wallpaper ? room.wallFrame : room.avatarFrame,
        aspect: wallpaper ? size.aspectRatio : 1, wallpaper: wallpaper)));
    if (frame != null && mounted) await rooms.setFrame(widget.address, wallpaper, path, frame);
  }

  Future<void> _stylePicker() async {
    final personalize = ChatPersonalizations.instance;
    await personalize.load();
    if (!mounted) return;
    final visualChanges = Listenable.merge([personalize, settings]);
    await showModalBottomSheet<void>(
      context: context, showDragHandle: true, isScrollControlled: true,
      builder: (sheet) => ListenableBuilder(
        listenable: visualChanges,
        builder: (context, _) {
          final custom = personalize.forAddress(widget.address);
          return SafeArea(child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('شخصی‌سازی همین گفتگو', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 5),
              const Text('تغییرات فقط روی همین گوشی ذخیره می‌شوند و سایر گفتگوها را تغییر نمی‌دهند.',
                style: TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                for (final style in ChatStyle.values)
                  Padding(padding: const EdgeInsetsDirectional.only(end: 10),
                    child: ChatStylePreview(style: style, selected: (custom.theme ?? settings.chatStyle) == style,
                      onTap: () => unawaited(personalize.setTheme(widget.address, style)))),
              ])),
              TextButton.icon(
                onPressed: () => unawaited(personalize.setTheme(widget.address, null)),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('استفاده از تم پیش‌فرض برنامه')),
              const Divider(height: 15),
              ListTile(
                dense: true, leading: const Icon(Icons.account_circle_outlined),
                title: const Text('عکس دلخواه برای این مخاطب'),
                subtitle: const Text('JPG، PNG یا WebP تا ۴ مگابایت'),
                trailing: const Icon(Icons.photo_library_outlined),
                onTap: () { Navigator.pop(sheet); _pickPersonalImage(wallpaper: false); }),
              if (custom.avatarPath != null)
                TextButton.icon(onPressed: () { Navigator.pop(sheet); _editFrame(false); },
                  icon: const Icon(Icons.crop), label: const Text('تنظیم اندازه و جای عکس')),
              if (custom.avatarPath != null)
                TextButton.icon(
                  onPressed: () => unawaited(personalize.clearImage(widget.address, wallpaper: false)),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('حذف عکس اختصاصی مخاطب')),
              ListTile(
                dense: true, leading: const Icon(Icons.wallpaper_rounded),
                title: const Text('پس‌زمینه دلخواه همین گفتگو'),
                subtitle: const Text('تصویر فقط در حافظه خصوصی برنامه می‌ماند'),
                trailing: const Icon(Icons.photo_library_outlined),
                onTap: () { Navigator.pop(sheet); _pickPersonalImage(wallpaper: true); }),
              if (custom.wallpaperPath != null)
                TextButton.icon(onPressed: () { Navigator.pop(sheet); _editFrame(true); },
                  icon: const Icon(Icons.crop), label: const Text('تنظیم اندازه و جای عکس')),
              if (custom.wallpaperPath != null)
                TextButton.icon(
                  onPressed: () => unawaited(personalize.clearImage(widget.address, wallpaper: true)),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('حذف پس‌زمینه اختصاصی')),
              const SizedBox(height: 8),
              Text('اندازه متن حباب‌ها: ${Jalali.digits(settings.bubbleText.round())}'),
              Slider(value: settings.bubbleText, min: 13, max: 20, divisions: 14,
                onChanged: (v) => settings.update(bubbleText: v)),
            ]),
          ));
        },
      ),
    );
  }

  bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _bubbleFor(MessageRecord m, int? pinnedId, ChatLook look, {bool searchHit = false, bool selectedHit = false}) {
    String? status;
    IconData? icon;
    if (m.outgoing) {
      if (m.type == 5) {
        status = 'ارسال نشد'; icon = Icons.error_outline_rounded;
      } else if (m.sendUnconfirmed) {
        status = 'ارسال تأیید نشد'; icon = Icons.help_outline_rounded;
      } else if (m.type == 4 || m.type == 6) {
        final waiting = DateTime.now().difference(m.date).inSeconds >= 25;
        status = waiting ? 'در انتظار تأیید شبکه' : 'در حال ارسال';
        icon = Icons.access_time_rounded;
      } else if (m.type == 3) {
        status = 'پیش‌نویس'; icon = Icons.edit_note_rounded;
      } else if (m.delivery == 0) {
        status = 'تحویل شد'; icon = Icons.done_all_rounded;
      } else if (m.failedSendOrDelivery) {
        status = 'تحویل ناموفق'; icon = Icons.report_gmailerrorred_rounded;
      } else {
        status = 'ارسال شد'; icon = Icons.done_rounded;
      }
    }
    final code = m.outgoing ? null : MessageLogic.otp(m.body);
    final financial = MessageLogic.category(m) == MessageCategory.banking;
    final identity = '${m.id ?? m.date.millisecondsSinceEpoch}|${m.sender}';
    final reveal = _revealedAmounts.contains(identity);
    final entry=financial&&reveal&&code==null?FinanceLogic.parseBankMessage(m):null;
    final masked = financial && !reveal ? BankPrivacy.conceal(m.body) : m.body;
    return _Bubble(
      text: masked,
      searchQuery: searchHit ? _searchQuery : '',
      outgoing: m.outgoing,
      look: look,
      textSize: settings.bubbleText,
      failed: m.failedSendOrDelivery,
      pinned: m.id != null && m.id == pinnedId,
      searchHit: searchHit,
      selectedHit: selectedHit,
      warning: !m.outgoing && MessageLogic.suspicious(m.body),
      time: !m.outgoing && m.simSlot > 0 ? '${Jalali.time(m.date)} · سیم ${Jalali.digits(m.simSlot)}' : Jalali.time(m.date),
      status: status,
      statusIcon: icon,
      onLongPress: () => _messageActions(m),
      onTap: m.failedSendOrDelivery ? () => failedMessageActions(context, store, m) : financial ? () => setState(() {
        if (reveal) { _revealedAmounts.remove(identity); }
        else { _revealedAmounts.add(identity); }
      }) : null,
      sensitive: financial && !m.failedSendOrDelivery,
      onPhoneMessage: (number) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ConversationScreen(store: store, address: number))),
      trailing: entry!=null?Chip(avatar:Icon(entry.kind==FinanceKind.deposit?Icons.south_west:Icons.north_east,size:16),
        label:Text('${entry.kind==FinanceKind.deposit?'واریز':'برداشت'} • ${Jalali.digits(FinanceLogic.formatTomans(entry.amountTomans))}',overflow:TextOverflow.ellipsis)):
        code == null || (financial && !reveal) ? null : ActionChip(
        avatar: const Icon(Icons.copy_rounded, size: 16),
        label: Text('کپی کد ${Jalali.digits(code)}'),
        onPressed: () async {
          try {
            await SmsBridge.copyOtp(code);
          } on PlatformException {
            if (mounted) store.onNotice?.call('کپی کد انجام نشد. دوباره لمس کنید.');
          }
        }),
    );
  }

  void _insert(String value) {
    final v = input.value;
    final start = v.selection.isValid ? v.selection.start : v.text.length;
    final end = v.selection.isValid ? v.selection.end : v.text.length;
    input.value = TextEditingValue(text: v.text.replaceRange(start, end, value),
      selection: TextSelection.collapsed(offset: start + value.length));
  }

  Widget _inputBar(ColorScheme scheme, ChatLook look) {
    final hasSim = store.sims.isNotEmpty;
    final pendingHere = store.pendingSends.where((p) => store.key(p.to) == store.key(widget.address)).toList();
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (hasSim)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 7, end: 7, bottom: 5),
              child: Row(children: [
                const Text('ارسال از:', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                Expanded(child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final sim in store.sims)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 7),
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(sim['label'].toString()),
                          selected: (_sim??store.selectedSim) == sim['id'],
                          onSelected: sending?null:(_) => _chooseSim(sim['id'] as int),
                        ),
                      ),
                  ]),
                )),
              ]),
            ),
          if (store.android && store.sims.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: TextButton(onPressed: store.findingSims ? null : store.refreshSims,
                child: Text(store.findingSims ? 'در حال شناسایی سیم‌کارت…' : store.sendPermissionError ?? store.simError ?? 'جست‌وجوی دوبارهٔ سیم‌کارت',
                style: TextStyle(color: scheme.error, fontSize: 12)))),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: input,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : Padding(padding: const EdgeInsets.only(bottom: 3), child: SmsCounter(text: settings.withSignature(value.text),price:settings.smsPrice))),
          ChatDialectHints(controller: input),
          // Send button on the right edge (LTR order for this row only; the composer stays RTL).
          Row(textDirection: TextDirection.ltr, crossAxisAlignment: CrossAxisAlignment.end, children: [
            // Composer pill: tools inside, typing area in the middle.
            Expanded(child: AnimatedBuilder(
              animation: focus,
              builder: (context, child) => AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                decoration: look.composer.copyWith(
                  border: focus.hasFocus ? Border.all(color: scheme.primary, width: 1.6) : look.composer.border,
                  boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: focus.hasFocus ? .14 : .05),
                    blurRadius: 14, offset: const Offset(0, 4))]),
                child: child),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                IconButton(tooltip: 'شکلک‌ها', onPressed: _emojiPicker,
                  icon: Icon(Icons.emoji_emotions_outlined, color: scheme.primary)),
                Expanded(child: TextField(
                  controller: input,
                  focusNode: focus,
                  minLines: 1,
                  maxLines: 6,
                  maxLength: 2000,
                  style: TextStyle(fontSize: settings.bubbleText),
                  textInputAction: settings.enterToSend ? TextInputAction.send : TextInputAction.newline,
                  onSubmitted: settings.enterToSend ? (_) => _send() : null,
                  decoration: const InputDecoration(
                    hintText: 'پیام بنویسید…',
                    counterText: '',
                    filled: false,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 14),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                )),
                PopupMenuButton<String>(
                  tooltip: 'ابزارهای پیام',
                  icon: Icon(Icons.add_circle_outline_rounded, color: scheme.primary),
                  onSelected: (option) {
                    switch (option) {
                      case 'contact': selectContactForSms(context).then((card) {
                        if (card != null && mounted) _insert('\n$card');
                      });
                      case 'templates': _templates();
                      case 'polish': _polish();
                      case 'schedule': _scheduleSend();
                      case 'signature': if (settings.signature.isNotEmpty) _insert('\n${settings.signature}');
                      case 'paste':
                        Clipboard.getData('text/plain').then((d) { if (d?.text != null) _insert(d!.text!); });
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'contact', child: ListTile(
                      dense: true, leading: Icon(Icons.contact_page_outlined), title: Text('افزودن مخاطب به پیام'))),
                    const PopupMenuItem(value: 'templates', child: ListTile(
                      dense: true, leading: Icon(Icons.library_books_outlined), title: Text('پیام‌های آماده'))),
                    const PopupMenuItem(value: 'polish', child: ListTile(
                      dense: true, leading: Icon(Icons.auto_fix_high_rounded), title: Text('ویرایش و مرتب‌سازی متن'))),
                    const PopupMenuItem(value: 'schedule', child: ListTile(
                      dense: true, leading: Icon(Icons.schedule_send_rounded), title: Text('ارسال زمان‌دار'))),
                    const PopupMenuItem(value: 'paste', child: ListTile(
                      dense: true, leading: Icon(Icons.content_paste_rounded), title: Text('چسباندن'))),
                    if (settings.signature.isNotEmpty && !settings.signatureEnabled)
                      const PopupMenuItem(value: 'signature', child: ListTile(
                        dense: true, leading: Icon(Icons.draw_outlined), title: Text('افزودن امضا'))),
                  ],
                ),
              ]),
            )),
            const SizedBox(width: 6),
            Tooltip(
              message: 'ارسال (لمس طولانی: ارسال زمان‌دار)',
              child: SendControl(
                requests: pendingHere,
                sending: sending,
                onSend: () => _send(),
                onSchedule: _scheduleSend,
                onUndo: () async {
                  final list = store.pendingSends.where(
                    (p) => store.key(p.to) == store.key(widget.address) && !p.scheduled).toList();
                  final sig = settings.signature;
                  String strip(String b) => settings.signatureEnabled && sig.isNotEmpty && b.endsWith('\n$sig')
                      ? b.substring(0, b.length - sig.length - 1) : b;
                  // Every cancelled message comes back (oldest first), and whatever the user
                  // is typing right now is kept instead of being overwritten.
                  final restored = <String>[];
                  for (final p in list) {
                    if (await store.undo(p)) restored.add(strip(p.body));
                  }
                  if (restored.isNotEmpty && mounted) {
                    final current = input.text.trim();
                    final text = [...restored, if (current.isNotEmpty) current].join('\n');
                    input.value = TextEditingValue(
                        text: text, selection: TextSelection.collapsed(offset: text.length));
                  }
                },
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  final String label;
  final ChatLook look;
  const _DayHeader(this.label, {required this.look});
  @override
  Widget build(BuildContext context) => Center(child: Container(
    margin: const EdgeInsets.symmetric(vertical: 10),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    decoration: look.dayChip,
    child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: look.dayInk)),
  ));
}

class _Bubble extends StatelessWidget {
  final String text;
  final bool outgoing;
  final bool failed;
  final bool warning;
  final bool pinned;
  final String searchQuery;
  final bool searchHit;
  final bool selectedHit;
  final String time;
  final String? status;
  final IconData? statusIcon;
  final ChatLook look;
  final double textSize;
  final Widget? trailing;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;
  final bool sensitive;
  final ValueChanged<String>? onPhoneMessage;
  const _Bubble({required this.text, required this.outgoing, required this.time, required this.look,
    this.textSize = 15.5, this.status, this.statusIcon,
    this.failed = false, this.warning = false, this.pinned = false,
    this.searchQuery = '', this.searchHit = false, this.selectedHit = false, this.trailing, this.onLongPress,
    this.onTap, this.sensitive = false, this.onPhoneMessage});

  @override
  Widget build(BuildContext context) {
    final fg = look.ink(outgoing, failed);
    final r = Radius.circular(look.radius);
    final base = look.bubble(outgoing, failed);
    final delivered = statusIcon == Icons.done_all_rounded;
    return Align(
      alignment: outgoing ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
        // A bare GestureDetector gives screen readers no context; describe the bubble
        // and announce what long-press does.
        child: Semantics(
          container: true,
          label: [outgoing ? 'پیام ارسالی' : 'پیام دریافتی', if (time.isNotEmpty) time, if (status != null) status!].join('، '),
          onLongPressHint: onLongPress == null ? null : 'گزینه‌های پیام',
          child: GestureDetector(
          onLongPress: onLongPress,
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3.5),
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
            decoration: base.copyWith(
              border: selectedHit ? Border.all(color: const Color(0xFF009688), width: 2.5)
                : searchHit ? Border.all(color: const Color(0xFF5BB5A9), width: 1.5)
                : pinned ? Border.all(color: SColor.goldInk, width: 1.6) : base.border,
              borderRadius: BorderRadiusDirectional.only(
                topStart: r, topEnd: r,
                bottomStart: outgoing ? r : const Radius.circular(5),
                bottomEnd: outgoing ? const Radius.circular(5) : r,
              ),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (selectedHit) const Padding(padding: EdgeInsets.only(bottom: 4),
                child: Text('نتیجه جست‌وجو', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
              if (warning)
                InkWell(
                  onTap: () {
                    final reasons = MessageLogic.risk(text).reasons;
                    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
                      icon: const Icon(Icons.gpp_maybe_rounded, color: Colors.orange, size: 36),
                      title: const Text('چرا این پیام مشکوک است؟'),
                      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (final r in reasons) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $r')),
                        const SizedBox(height: 6),
                        const Text('روی لینک نزنید، کد یا رمز کارت وارد نکنید و برنامه‌ای از لینک نصب نکنید. '
                          'برای پیگیری، مستقیم به سایت یا برنامه رسمی بروید.', style: TextStyle(fontSize: 12.5, height: 1.7)),
                      ]),
                      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('متوجه شدم'))],
                    ));
                  },
                  child: const Padding(padding: EdgeInsets.only(bottom: 6), child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.warning_amber_rounded, size: 16, color: Colors.orange),
                    SizedBox(width: 4),
                    Flexible(child: Text('احتمال کلاهبرداری؛ روی لینک نزنید (جزئیات)', style: TextStyle(fontSize: 12, color: Colors.orange))),
                  ])),
                ),
              if (sensitive) Padding(padding: const EdgeInsets.only(bottom: 4),
                child: Text('برای نمایش یا مخفی‌کردن اعداد لمس کنید',
                  style: TextStyle(color: fg.withValues(alpha: .68), fontSize: 11))),
              if (failed) Text(text, style: TextStyle(color: fg, fontSize: textSize, height: 1.7))
              else InteractiveMessageText(searchQuery: searchQuery, text: text.trim().isEmpty ? 'پیام بدون متن' : text.trim(),
                style: TextStyle(color: fg, fontSize: textSize, height: 1.7),
                onPhoneMessage: onPhoneMessage),
              if (text.length > 260 || text.split('\n').length > 8)
                TextButton(
                  // Zero padding kept the tap target tiny; keep a 48dp-high minimum.
                  style: TextButton.styleFrom(foregroundColor: fg, padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(64, 48)),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('متن کامل پیام'),
                      content: SizedBox(
                        width: MediaQuery.sizeOf(ctx).width * .85,
                        child: SingleChildScrollView(child: SelectableText(text.trim(),
                          style: const TextStyle(height: 1.8))),
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
                      ],
                    ),
                  ),
                  child: const Text('نمایش متن کامل'),
                ),
              if (trailing != null) Padding(padding: const EdgeInsets.only(top: 6), child: trailing),
              const SizedBox(height: 3),
              Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (pinned) Padding(padding: const EdgeInsetsDirectional.only(end: 4),
                  child: Icon(Icons.push_pin_rounded, size: 12, color: fg.withValues(alpha: .7))),
                if (time.isNotEmpty)
                  Text(time, style: TextStyle(color: fg.withValues(alpha: .7), fontSize: 11)),
                if (status != null) ...[
                  if (statusIcon != null)
                    Icon(statusIcon, size: 14,
                        // آبی روشن قبلی روی حباب فیروزه‌ای در حالت تاریک کنتراست کافی
                        // نداشت؛ طلایی برند در هر دو حالت خوانا است.
                        color: delivered ? SColor.gold : fg.withValues(alpha: .75)),
                  Text(status!, style: TextStyle(color: fg.withValues(alpha: .75), fontSize: 11)),
                ],
              ]),
            ]),
          ),
        ),
        ),
      ),
    );
  }
}

/// Reverse lookup uses only the bundled dictionary. Never send drafts to a server.
class ChatDialectHints extends StatefulWidget {
  const ChatDialectHints({super.key, required this.controller,this.onEdit});
  final VoidCallback? onEdit;
  final TextEditingController controller;

  static final _marks = RegExp(r'[\u064B-\u065F\u0670\u0640\u200C\u200D]');
  static final _word = RegExp(r'[\u0621-\u063A\u0641-\u065F\u0670پچژکگیۀؤئ\u200C\u200D\u0640]+');
  static String _key(String s) => s.replaceAll(_marks, '')
      .replaceAll('ك', 'ک').replaceAll('ي', 'ی').replaceAll('ى', 'ی')
      .trim().replaceAll(RegExp(r'\s+'), ' ');

  static Future<Map<String, List<String>>> _load() async {
    final rows = jsonDecode(await rootBundle.loadString('assets/dialect.json')) as List;
    final index = <String, List<String>>{};
    for (final row in rows) {
      if (row is! List || row.length < 2 || row[0] is! String || row[1] is! String) continue;
      final local = (row[0] as String).trim();
      if (local.isEmpty || local.length > 40) continue;
      for (final meaning in (row[1] as String).split(RegExp(r'[،,؛;–—/\-]'))) {
        final k = _key(meaning);
        if (k.length < 2 || k.length > 40 || k == _key(local) ||
            k.split(' ').length > 3 || _word.allMatches(k).map((m) => m[0]).join(' ') != k) {
          continue;
        }
        final options = index.putIfAbsent(k, () => <String>[]);
        if (!options.contains(local)) options.add(local);
      }
    }
    _ready = index;
    return index;
  }

  static Map<String, List<String>>? _ready;
  static final _dictionary = _load();

  static Future<List<String>> suggestionsFor(String text) async {
    final index = await _dictionary;
    return List<String>.unmodifiable(index[_key(text)] ?? const <String>[]);
  }

  @override
  State<ChatDialectHints> createState()=>_Hints();
}
