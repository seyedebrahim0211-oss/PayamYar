import 'dart:async' show Timer, unawaited;
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../app_settings.dart';
import '../app_store.dart';
import '../bank_privacy.dart';
import '../design/tokens.dart';
import '../conversation_logic.dart';
import '../conversation_insights.dart';
import '../jalali.dart';
import '../message_logic.dart';
import '../message_search.dart';
import '../search_highlight.dart';
import '../sms_bridge.dart';
import '../update_service.dart' show formatBytes;
import '../contacts/contacts_screen.dart';
import 'compose_screen.dart';
import 'conversation_screen.dart';
import 'reports_screen.dart';
import 'groups_screen.dart';
import 'failed_messages_screen.dart';
import 'settings_screen.dart';
import 'widgets.dart';
import 'dialect_card.dart';
import 'message_collection.dart';
import 'whats_new_card.dart';
import 'city_report_screen.dart';

class HomeShell extends StatefulWidget {
  final AppStore store;
  final AppSettings settings;
  const HomeShell({super.key, required this.store, required this.settings});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int tab = 0;
  bool _contactsVisited = false;
  // Lets the shell ask the inbox to scroll to top when its tab is tapped again.
  final _inboxKey = GlobalKey<_ConversationsPageState>();

  void _selectTab(int next) {
    // Offstage inbox stays mounted: its focused search field used to keep the
    // keyboard open over Settings and other tabs.
    FocusManager.instance.primaryFocus?.unfocus();
    // Re-tapping the selected "گفتگوها" tab is the familiar "back to top" gesture.
    if (next == tab) {
      if (next == 0) _inboxKey.currentState?.scrollToTop();
      return;
    }
    setState(() {
      tab = next;
      if (next == 1) _contactsVisited = true;
    });
  }
  DateTime? _lastUpdateCheck;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.onComposeIntent = _takeIntent;
    widget.store.onOpenConversation = _openConversation;
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeIntent());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.onComposeIntent = null;
    widget.store.onOpenConversation = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.store.checkPermissions());
      unawaited(widget.store.refresh());
      unawaited(widget.store.refreshContactNames(force: true));
      unawaited(widget.store.resumePendingUpdate());
      final now = DateTime.now();
      if (_lastUpdateCheck == null ||
          now.difference(_lastUpdateCheck!) > const Duration(minutes: 30)) {
        _lastUpdateCheck = now;
        unawaited(widget.store.checkForUpdate());
      }
      _takeIntent();
    }
  }

  /// Opens a chat from the in-app glass banner.
  void _openConversation(String address) {
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ConversationScreen(store: widget.store, address: address)));
  }

  /// Opens the conversation of a tapped notification, or the composer for sms:/smsto: links.
  /// Nothing is ever sent automatically.
  Future<void> _takeIntent() async {
    if (!SmsBridge.supported) return;
    final value = await SmsBridge.composeIntent();
    if (value == null || !mounted) return;
    final open = value['open']?.toString();
    // A malformed link from a web page (e.g. "sms:%ZZ") must not crash the app.
    var to = value['to']?.toString() ?? '';
    try { to = Uri.decodeComponent(to); } catch (_) {}
    to = to.trim();
    final body = value['body']?.toString() ?? '';
    // "Message" from the phone's Contacts app (smsto:NUMBER) goes straight into that
    // person's chat, keeping its history; several recipients still open the composer.
    final single = to.isNotEmpty && !to.contains(RegExp('[,;]')) &&
        RegExp(r'^\+?\d{3,15}$').hasMatch(SmsBridge.normalizeNumber(to).replaceAll(RegExp(r'[\s()-]'), ''));
    final address = open ?? (single ? (widget.store.conversationFor(to)?.address ?? to) : null);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => address != null
        ? ConversationScreen(store: widget.store, address: address, initialText: open != null ? '' : body)
        : ComposeScreen(store: widget.store, initialTo: to, initialBody: body)));
  }

  @override
  Widget build(BuildContext context) {
    final unread = widget.store.unreadConversations;
    return Scaffold(
      extendBody: true, // Let content show through the frosted navigation surface.
      // The inbox stays alive (keeps scroll and search); the other tabs are built only while open.
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // A fast, intentional horizontal swipe changes the section. Short
        // gestures and vertical list scrolling keep their native behavior.
        onHorizontalDragEnd: widget.settings.swipeTabs ? (details) {
          final speed = details.primaryVelocity ?? 0;
          if (speed.abs() < 500) return;
          final isRtl = Directionality.of(context) == TextDirection.rtl;
          final direction = isRtl ? (speed > 0 ? 1 : -1) : (speed < 0 ? 1 : -1);
          final next = (tab + direction).clamp(0, 4);
          if (next != tab && mounted) _selectTab(next);
        } : null,
        child: Stack(children: [
          Offstage(
            offstage: tab != 0,
            child: TickerMode(enabled: tab == 0, child: ConversationsPage(key: _inboxKey, store: widget.store, settings: widget.settings))),
          if (_contactsVisited) Offstage(offstage: tab != 1,
            child: TickerMode(enabled: tab == 1, child: ContactsScreen(store: widget.store))),
          if (tab == 2) GroupsScreen(store: widget.store),
          if (tab == 3) ReportsScreen(store: widget.store, settings: widget.settings),
          if (tab == 4) SettingsScreen(store: widget.store, settings: widget.settings),
        ]),
      ),
      floatingActionButton: tab == 0
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ComposeScreen(store: widget.store))),
              tooltip: 'نوشتن پیام جدید',
              icon: const Icon(Icons.edit_note_rounded),
              label: const Text('پیام جدید', textAlign: TextAlign.center))
          : null,
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .13),
                blurRadius: 26,
                spreadRadius: -6,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: widget.settings.reduceEffects ? 0 : 12,
                sigmaY: widget.settings.reduceEffects ? 0 : 12,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [
                      Theme.of(context).colorScheme.surface.withValues(alpha: .91),
                      Theme.of(context).colorScheme.surfaceContainerHigh.withValues(alpha: .84),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: .18),
                  ),
                ),
                child: NavigationBar(
                  elevation: 0,
                  height: 70,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  indicatorColor: Colors.transparent,
                  selectedIndex: tab,
                  onDestinationSelected: _selectTab,
                  destinations: [
                    NavigationDestination(
                      icon: Badge(
                        isLabelVisible: unread > 0,
                        label: Text(Jalali.digits(unread)),
                        child: _RaisedNavIcon(icon: Icons.chat_bubble_outline_rounded, reduceEffects: widget.settings.reduceEffects),
                      ),
                      selectedIcon: Badge(
                        isLabelVisible: unread > 0,
                        label: Text(Jalali.digits(unread)),
                        child: _RaisedNavIcon(icon: Icons.chat_bubble_rounded, selected: true,
                          reduceEffects: widget.settings.reduceEffects),
                      ),
                      label: 'گفتگوها',
                    ),
                    NavigationDestination(
                      icon: _RaisedNavIcon(icon: Icons.contacts_outlined, reduceEffects: widget.settings.reduceEffects),
                      selectedIcon: _RaisedNavIcon(icon: Icons.contacts_rounded, selected: true, reduceEffects: widget.settings.reduceEffects),
                      label: 'مخاطبین',
                    ),
                    NavigationDestination(
                      icon: _RaisedNavIcon(icon: Icons.groups_outlined, reduceEffects: widget.settings.reduceEffects),
                      selectedIcon: _RaisedNavIcon(icon: Icons.groups_rounded, selected: true, reduceEffects: widget.settings.reduceEffects),
                      label: 'گروه‌ها',
                    ),
                    NavigationDestination(
                      icon: _RaisedNavIcon(icon: Icons.insights_outlined, reduceEffects: widget.settings.reduceEffects),
                      selectedIcon: _RaisedNavIcon(icon: Icons.insights_rounded, selected: true, reduceEffects: widget.settings.reduceEffects),
                      label: 'گزارش‌ها',
                    ),
                    NavigationDestination(
                      icon: _RaisedNavIcon(icon: Icons.settings_outlined, reduceEffects: widget.settings.reduceEffects),
                      selectedIcon: _RaisedNavIcon(icon: Icons.settings_rounded, selected: true, reduceEffects: widget.settings.reduceEffects),
                      label: 'تنظیمات',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A lightweight raised icon: only the selected tab gets depth and motion.
class _RaisedNavIcon extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final bool reduceEffects;
  const _RaisedNavIcon({required this.icon, required this.reduceEffects, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return AnimatedContainer(
      duration: reduceEffects ? Duration.zero : SMotion.fast,
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: selected
            ? LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft,
                colors: [primary.withValues(alpha: .23), primary.withValues(alpha: .07)])
            : null,
        border: selected ? Border.all(color: primary.withValues(alpha: .20)) : null,
        boxShadow: selected && !reduceEffects
            ? [BoxShadow(color: primary.withValues(alpha: .16),
                blurRadius: 10, offset: const Offset(0, 3))]
            : null,
      ),
      child: Icon(icon, size: 22, color: selected ? primary : null),
    );
  }
}

class ConversationsPage extends StatefulWidget {
  final AppStore store;
  final AppSettings settings;
  final bool archive;
  const ConversationsPage({super.key, required this.store, required this.settings, this.archive = false});
  @override
  State<ConversationsPage> createState() => _ConversationsPageState();
}

class _ConversationsPageState extends State<ConversationsPage> {
  String query = '';
  bool unreadOnly = false;
  MessageCategory? category;
  String? folder;
  Timer? _searchDebounce;
  final search = TextEditingController();
  // Owned here (disposed below) so the shell can scroll the inbox back to top.
  final _scroll = ScrollController();
  int _generation = 0;
  int _revision = -1;
  int _directory = -1;
  bool _searching = false;
  List<Conversation> _results = const [];
  Map<String, ({String query, MessageRecord first, int count})> _hits = {};
  // Cache normalized sender names across keystrokes; rebuild only when the
  // on-device contact directory changes.
  final Map<String, String> _senderIndex = {};
  int _senderDirectoryRevision = -1;

  String _senderSearchText(Conversation c) {
    if (_senderDirectoryRevision != store.directoryRevision) {
      _senderIndex.clear();
      _senderDirectoryRevision = store.directoryRevision;
    }
    return _senderIndex.putIfAbsent(c.address, () => MessageSearch.normalize(
      '${store.displayName(c.address)} ${c.address} ${store.key(c.address)} '
      '${MessageSearch.phoneAliases(c.address)}'));
  }

  /// Merged listenable for the rebuild: built once, not on every build.
  late final Listenable _repaint = Listenable.merge([
    store, widget.settings, store.folders, store.smsGroups,
  ]);

  @override
  void initState() {
    super.initState();
    store.addListener(_storeChanged);
  }

  void _storeChanged() {
    if (query.isNotEmpty && (_revision != store.revision || _directory != store.directoryRevision)) {
      _queueSearch(query);
    }
  }

  bool? _outgoingSearch;

  void _queueSearch(String value) {
    _searchDebounce?.cancel();
    final generation = ++_generation;
    final tokens = MessageSearch.terms(value);
    _revision = store.revision;
    _directory = store.directoryRevision;
    setState(() {
      query = value;
      _results = const [];
      _hits = {};
      _searching = tokens.isNotEmpty;
    });
    if (_searching) {
      _searchDebounce = Timer(const Duration(milliseconds: 105), () => _runSearch(tokens, generation));
    }
  }

  Future<void> _runSearch(List<String> tokens, int generation) async {
    bool cancelled() => !mounted || generation != _generation;
    final rows = [...store.visible(archive: widget.archive), if (!widget.archive) ...store.visible(archive: true)];
    final results = <Conversation>[];
    final hits = <String, ({String query, MessageRecord first, int count})>{};
    final budget = Stopwatch()..start();
    final outgoing = _outgoingSearch;
    for (final c in rows) {
      if (budget.elapsedMicroseconds >= 3500) {
        await Future<void>.delayed(Duration.zero);
        if (cancelled()) return;
        budget.reset();
      }
      final sender = _senderSearchText(c);
      final remaining = outgoing == null
          ? tokens.where((t) => !MessageSearch.containsTerms(sender, [t])).toList()
          : tokens;
      if (remaining.isNotEmpty) {
        final matches = await MessageSearch.scan(c.messages, remaining, budget, cancelled,
          outgoing: outgoing);
        if (cancelled()) return;
        if (matches.isEmpty) continue;
        hits[c.address] = (query: remaining.join(' '), first: matches.first, count: matches.length);
      }
      results.add(c);
      // Surface early hits during very large offline searches without blocking
      // scrolling or waiting for the entire SMS history to finish scanning.
      if (results.length % 24 == 0 && !cancelled()) {
        setState(() {
          _results = List<Conversation>.of(results, growable: false);
          _hits = Map.of(hits);
        });
      }
    }
    if (!cancelled()) {
      setState(() { _results = results; _hits = hits; _searching = false; });
    }
  }

  AppStore get store => widget.store;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    store.removeListener(_storeChanged);
    search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void scrollToTop() {
    if (!_scroll.hasClients || _scroll.offset == 0) return;
    unawaited(_scroll.animateTo(0, duration: SMotion.slow, curve: Curves.easeOutCubic));
  }

  List<Conversation> _filtered() {
    if (MessageSearch.terms(query).isNotEmpty) return _results;
    final all = store.visible(archive: widget.archive);
    if (!unreadOnly && category == null && folder == null) return all;
    return all.where((c) {
      if (folder != null && store.folders.forAddress(c.address) != folder) return false;
      if (unreadOnly && store.unreadCount(c) == 0) return false;
      return category == null || store.categoryOf(c) == category;
    }).toList();
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('پوشه جدید'),
      content: TextField(controller: controller, maxLength: 30, autofocus: true,
        decoration: const InputDecoration(hintText: 'مثلاً: خانواده یا کاری')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('ساخت پوشه')),
      ],
    ));
    // The dialog's TextField still uses the controller during its exit animation;
    // disposing right away can throw "used after being disposed".
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (name == null) return;
    final created = await store.folders.create(name);
    if (mounted && !created) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نام پوشه تکراری است یا ظرفیت پوشه‌ها تکمیل شده است.')));
    }
  }

  Future<void> _chooseFolder(String address) async {
    if (store.folders.titles.isEmpty) await _createFolder();
    if (!mounted) return;
    await showModalBottomSheet<void>(context: context, showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: ListView(
        shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16),
        children: [
          const ListTile(title: Text('انتقال گفتگو به پوشه', style: TextStyle(fontWeight: FontWeight.bold))),
          ListTile(leading: const Icon(Icons.all_inbox_outlined),
            title: const Text('بدون پوشه'),
            onTap: () { Navigator.pop(sheetContext); store.folders.assign(address, null); }),
          for (final title in store.folders.titles)
            ListTile(leading: const Icon(Icons.folder_outlined), title: Text(title),
              selected: store.folders.forAddress(address) == title,
              onTap: () { Navigator.pop(sheetContext); store.folders.assign(address, title); }),
          ListTile(leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('پوشه جدید'),
            onTap: () { Navigator.pop(sheetContext); _createFolder(); }),
        ],
      )));
  }

  void _actions(Conversation c) {
    final unread = store.unreadCount(c) > 0;
    final isPinned = store.isPinned(c.address);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(store.displayName(c.address), style: const TextStyle(fontWeight: FontWeight.w800))),
        ListTile(
          leading: Icon(isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
          title: Text(isPinned ? 'برداشتن سنجاق' : 'سنجاق کردن بالای فهرست'),
          onTap: () { Navigator.pop(ctx); store.togglePin(c.address); }),
        if (unread)
          ListTile(leading: const Icon(Icons.mark_chat_read_outlined), title: const Text('علامت‌گذاری به‌عنوان خوانده‌شده'),
            onTap: () { Navigator.pop(ctx); store.markRead(c); }),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('قرار دادن در پوشه'),
          subtitle: Text(store.folders.forAddress(c.address) ?? 'بدون پوشه'),
          onTap: () { Navigator.pop(ctx); _chooseFolder(c.address); }),
        ListTile(
          leading: const Icon(Icons.archive_outlined),
          title: Text(store.isArchived(c.address) ? 'خارج کردن از بایگانی' : 'بایگانی'),
          onTap: () { Navigator.pop(ctx); store.toggleArchive(c.address); }),
        if (SmsBridge.supported)
          ListTile(leading: const Icon(Icons.block_rounded), title: const Text('مسدود کردن فرستنده'),
            onTap: () { Navigator.pop(ctx); store.block(c.address); }),
        ListTile(
          leading: Icon(Icons.delete_outline_rounded, color: Theme.of(ctx).colorScheme.error),
          title: Text('حذف گفتگو', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
          onTap: () async {
            Navigator.pop(ctx);
            await confirmDeleteConversation(context, store, c);
          }),
      ])),
    ));
  }

  /// Left/right gestures cycle inbox views; archiving is an intentional
  /// long-press action and cannot be triggered by an accidental swipe.
  void _cycleInbox(double velocity) {
    if (widget.archive || velocity.abs() < 460) return;
    final current = unreadOnly ? 1 : category == null
        ? 0 : MessageCategory.values.indexOf(category!) + 2;
    final next = (current + (velocity < 0 ? 1 : -1))
        .clamp(0, MessageCategory.values.length + 1);
    if (next == current) return;
    setState(() {
      unreadOnly = next == 1;
      category = next >= 2 ? MessageCategory.values[next - 2] : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      // Created once per state object: a fresh Listenable.merge on every build made
      // AnimatedWidget detach and re-attach its listener on each frame.
      listenable: _repaint,
      builder: (context, _) {
        final list = _filtered();
        final unread = store.unreadConversations;
        return Scaffold(
          appBar: AppBar(
            centerTitle: true,
            titleSpacing: 8,
            toolbarHeight: 64,
            title: widget.archive
                ? const Text('بایگانی', textAlign: TextAlign.center)
                : Semantics(
                    header: true,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('پیام‌یار',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontFamily: 'Vazirmatn',
                              fontWeight: FontWeight.w900, fontSize: 20)),
                          Text(unread > 0
                              ? '${Jalali.digits(unread)} گفتگوی خوانده‌نشده'
                              : 'پیام‌رسان هوشمند ایرانی',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600,
                              color: unread > 0 ? scheme.primary : scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
            actions: [
              if (!widget.archive)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 4),
                  child: Tooltip(
                    message: 'واژه‌نامه و گویش بشرویه',
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(15),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const DialectCard())),
                        child: Ink(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                              scheme.primaryContainer,
                              scheme.tertiaryContainer.withValues(alpha: .7),
                            ]),
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(color: scheme.primary.withValues(alpha: .18)),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.auto_stories_rounded, size: 19, color: scheme.primary),
                            const SizedBox(width: 4),
                            Text('گویش', style: TextStyle(fontSize: 11,
                              fontWeight: FontWeight.w800, color: scheme.onPrimaryContainer)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              if (!widget.archive)
                PopupMenuButton<String>(
                  onSelected: (v) {
                    for (final kind in CollectionKind.values) {
                      if (v == kind.name) {
                        Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => MessageCollection(store: store, kind: kind)));
                        return;
                      }
                    }
                    if (v == 'archive') {
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
                        ConversationsPage(store: store, settings: widget.settings, archive: true)));
                    } else if (v == 'failed') {
                      Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => FailedMessagesScreen(store: store)));
                    } else if (v == 'read') {
                      store.markAllRead();
                    } else if (v == 'blocked') {
                      SmsBridge.manageBlocked();
                    }
                  },
                  itemBuilder: (_) => [
                    for (final kind in CollectionKind.values.where((kind) => kind != CollectionKind.codes))
                      PopupMenuItem(value: kind.name, child: Text(kind.title)),
                    const PopupMenuItem(value: 'archive', child: Text('بایگانی')),
                    const PopupMenuItem(value: 'failed', child: Text('پیام‌های ارسال‌نشده')),
                    const PopupMenuItem(value: 'read', child: Text('خواندن همه')),
                    if (SmsBridge.supported) const PopupMenuItem(value: 'blocked', child: Text('شماره‌های مسدود')),
                  ]),
            ],
          ),
          body: Column(children: [
            if (!widget.archive) CityReportCard(store: store),
            Expanded(child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            // Register the horizontal recogniser only when the user opted in; an always-on
            // detector competes with vertical scrolling and swallows diagonal flicks.
            onHorizontalDragEnd: widget.settings.swipeTabs
                ? (details) => _cycleInbox(details.primaryVelocity ?? 0)
                : null,
            child: RefreshIndicator(
            onRefresh: store.android ? store.loadAll : () async {},
            child: CustomScrollView(controller: _scroll, slivers: [
              SliverToBoxAdapter(child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(21),
                    boxShadow: widget.settings.reduceEffects ? const [] : [
                      BoxShadow(color: scheme.primary.withValues(alpha: .08),
                        blurRadius: 14, offset: const Offset(0, 4)),
                    ],
                  ),
                  child: TextField(
                    controller: search,
                    onChanged: _queueSearch,
                    textAlign: TextAlign.right,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'جست‌وجوی پیام‌ها و مخاطبین',
                      hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5),
                      filled: true,
                      fillColor: scheme.surface,
                      contentPadding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
                      prefixIcon: Icon(Icons.manage_search_rounded, color: scheme.primary, size: 25),
                      suffixIcon: query.isEmpty ? null : IconButton(
                        tooltip: 'پاک کردن جستجو',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () { search.clear(); _queueSearch(''); }),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(21),
                        borderSide: BorderSide(color: scheme.primary.withValues(alpha: .13))),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(21),
                        borderSide: BorderSide(color: scheme.primary, width: 1.4)),
                    ),
                  ),
                ))),
              if (query.trim().isNotEmpty)
                SliverToBoxAdapter(child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Wrap(children: [
                    for (final (value, label) in const <(bool?, String)>[
                      (null, 'همه نتایج'), (false, 'دریافتی'), (true, 'ارسالی'),
                    ])
                      _chip(label, _outgoingSearch == value, () {
                        _outgoingSearch = value;
                        _queueSearch(query);
                      }),
                  ]),
                )),
              if (!widget.archive && query.isEmpty) const SliverToBoxAdapter(child: WhatsNewCard()),

              if (store.update != null && !store.updateDismissed && !widget.archive)
                SliverToBoxAdapter(child: UpdateBanner(store: store)),
              if (store.android && !store.isDefault && !widget.archive)
                SliverToBoxAdapter(child: _ActionBanner(
                  icon: Icons.star_rounded,
                  text: 'پیام‌یار را پیام‌رسان پیش‌فرض کنید تا پیام‌های جدید را دریافت و مدیریت کند.',
                  action: 'فعال‌سازی',
                  onTap: store.requestDefault))
              else if (store.android && !store.access.complete && !widget.archive)
                SliverToBoxAdapter(child: _ActionBanner(
                  icon: Icons.bolt_rounded,
                  text: 'برای دریافت مطمئن پیام‌ها و اعلان‌ها، دسترسی‌های ویژه را کامل کنید.',
                  action: 'تنظیم',
                  onTap: () => showSpecialAccessSheet(context, store))),
              // The whole inbox loads silently in the background; only a first-run empty
              // inbox shows a small spinner instead of the "no messages" state.
              if (store.loadingAll && list.isEmpty && query.isEmpty)
                const SliverToBoxAdapter(child: Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()))),
              if (!widget.archive && query.trim().isEmpty)
                // Scales with text size and leaves room for 48dp chip tap targets.
                SliverToBoxAdapter(child: SizedBox(height: MediaQuery.textScalerOf(context).scale(44) + 16, child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  children: [
                    _chip('همه', !unreadOnly && category == null && folder == null, () =>
                      setState(() { unreadOnly = false; category = null; folder = null; }), icon: Icons.apps_rounded),
                    _chip('خوانده‌نشده', unreadOnly, () => setState(() { unreadOnly = !unreadOnly; }),
                      icon: Icons.mark_email_unread_outlined),
                    _chip(store.failedMessagesCount == 0 ? 'ارسال‌نشده‌ها' :
                      'ارسال‌نشده‌ها (${Jalali.digits(store.failedMessagesCount)})',
                      false,
                      () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => FailedMessagesScreen(store: store))),
                      tint: scheme.error, icon: Icons.outbox_rounded),
                    _chip('پیام‌های گروهی', false, () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => GroupsScreen(store: store)));
                    }, icon: Icons.groups_2_outlined),
                    _chip('کدهای تأیید', false, () => Navigator.push(context, MaterialPageRoute<void>(
                      builder: (_) => MessageCollection(store: store, kind: CollectionKind.codes))), icon: Icons.password),
                    for (final c in MessageCategory.values)
                      _chip(categoryName(c), category == c, () => setState(() => category = category == c ? null : c),
                        tint: _readableTint(_categoryTint(c), scheme.brightness), icon: _categoryIcon(c)),
                    for (final title in store.folders.titles)
                      _chip('📁 $title', folder == title, () => setState(() => folder = folder == title ? null : title)),
                    _chip('＋ پوشه', false, _createFolder),
                  ]))),
              if (store.error != null)
                SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(16),
                  child: Text(store.error!, style: TextStyle(color: scheme.error)))),
              if (_searching) const SliverToBoxAdapter(child: LinearProgressIndicator()),
              if (!_searching && list.isEmpty && !store.loadingAll)
                SliverToBoxAdapter(child: EmptyState(
                  icon: query.isNotEmpty ? Icons.search_off_rounded : Icons.forum_outlined,
                  title: query.isNotEmpty ? 'نتیجه‌ای پیدا نشد' : widget.archive ? 'بایگانی خالی است' : 'پیامی وجود ندارد',
                  subtitle: widget.archive
                      ? 'برای بایگانی، روی گفتگو نگه دارید و «بایگانی» را انتخاب کنید.'
                      : query.isNotEmpty
                          ? 'عبارت کوتاه‌تری جست‌وجو کنید یا فیلترها را تغییر دهید.'
                          : 'برای شروع، اولین پیام خود را بنویسید.',
                  actionLabel: widget.archive ? null : query.isNotEmpty ? 'پاک کردن جست‌وجو' : 'پیام جدید',
                  onAction: widget.archive ? null : () {
                    if (query.isNotEmpty) {
                      search.clear();
                      _queueSearch('');
                    } else {
                      Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => ComposeScreen(store: store)));
                    }
                  })),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(8, 0, 8, 96 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final c = list[i];
                    final tile = ConversationTile(
                      key: ValueKey('conv-${store.key(c.address)}'),
                      store: store,
                      conversation: c,
                      hidePreview: widget.settings.hidePreview,
                      searchQuery: query,
                      hit: _hits[c.address],
                      onLongPress: () => _actions(c),
                    );
                    if (!widget.settings.swipeRows) return tile;
                    final right = Directionality.of(context) == TextDirection.rtl
                        ? DismissDirection.endToStart : DismissDirection.startToEnd;
                    return Dismissible(key: ValueKey('swipe-${store.key(c.address)}'),
                      background: const ColoredBox(color: Color(0xff135956), child: Align(
                        alignment: AlignmentDirectional.centerStart, child: Padding(padding: EdgeInsets.all(16), child: Icon(Icons.mark_email_read, color: Colors.white)))),
                      secondaryBackground: const ColoredBox(color: Color(0xff135956), child: Align(
                        alignment: AlignmentDirectional.centerEnd, child: Padding(padding: EdgeInsets.all(16), child: Icon(Icons.archive, color: Colors.white)))),
                      confirmDismiss: (direction) async {
                        if (direction == right) { store.toggleArchive(c.address); }
                        else { await store.markRead(c); }
                        return false;
                      }, child: tile);
                  },
                ),
              ),
            ]),
            ),
            )),
          ]),
        );
      },
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap,
      {Color? tint, IconData? icon}) {
    final shade = tint ?? Theme.of(context).colorScheme.primary;
    final foreground = tint == null && selected ? Colors.white : shade;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      // Default density/tap-target size keeps each filter at least 48dp tall to tap.
      child: FilterChip(
        labelPadding: const EdgeInsetsDirectional.only(start: 2, end: 3),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        label: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 3),
          ],
          Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700,
            color: foreground)),
        ]),
        selected: selected,
        selectedColor: tint == null ? shade : shade.withValues(alpha: .18),
        backgroundColor: shade.withValues(alpha: .07),
        side: BorderSide(color: shade.withValues(alpha: selected ? .35 : .13)),
        showCheckmark: false,
        onSelected: (_) => onTap(),
        shape: const StadiumBorder(),
      ),
    );
  }
}

/// "New version available" card; downloads, verifies and opens Android's installer inside the app.
class UpdateBanner extends StatelessWidget {
  final AppStore store;
  const UpdateBanner({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    final info = store.update!;
    final progress = store.updateProgress;
    final error = store.updateError;
    final downloading = progress != null;
    const ink = Colors.white;
    final meta = [
      'نسخه ${Jalali.digits(info.version)}',
      if (info.sizeLabel.isNotEmpty) info.sizeLabel,
      'از هنر مردمی',
    ].join('  •  ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Semantics(
        container: true,
        label: 'به‌روزرسانی پیام‌یار',
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft,
              colors: [Color(0xFF0B8C8A), Color(0xFF075A61), Color(0xFF0B3C44)]),
            boxShadow: const [BoxShadow(color: Color(0x33075A61), blurRadius: 18, offset: Offset(0, 8))],
          ),
          child: Stack(children: [
            const Positioned(left: -18, top: -22, child: Opacity(opacity: .10,
              child: Icon(Icons.auto_awesome_rounded, size: 120, color: SColor.gold))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 44, height: 44,
                    decoration: BoxDecoration(color: const Color(0x26FFFFFF), borderRadius: BorderRadius.circular(14)),
                    child: Icon(error != null ? Icons.wifi_off_rounded : Icons.rocket_launch_rounded,
                      color: SColor.gold),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(error != null ? 'دریافت به‌روزرسانی کامل نشد' : 'پیام‌یار تازه‌تر آماده است',
                      textAlign: TextAlign.center,
                       style: const TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 15.5)),
                    Text(meta, textAlign: TextAlign.center,
                       style: const TextStyle(color: Color(0xFFCFE9E4), fontSize: 12)),
                  ])),
                  if (!downloading)
                    IconButton(tooltip: 'بعداً', onPressed: store.dismissUpdate,
                      icon: const Icon(Icons.close_rounded, color: Color(0xFFCFE9E4))),
                ]),
                if (error != null)
                  Padding(padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: const Color(0x33000000), borderRadius: BorderRadius.circular(12)),
                      child: Text(error, style: const TextStyle(color: Color(0xFFFFE2D6), fontSize: 12.5, height: 1.7))))
                else if (info.notes.isNotEmpty && !downloading)
                  Padding(padding: const EdgeInsets.only(top: 10),
                    child: Text(info.notes, textAlign: TextAlign.center,
                      maxLines: 4, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFFE6F4F1), fontSize: 13, height: 1.75))),
                const SizedBox(height: 12),
                if (progress != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: progress == 0 ? null : progress,
                      color: SColor.gold,
                      backgroundColor: const Color(0x33FFFFFF)),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    const Icon(Icons.verified_user_rounded, size: 15, color: Color(0xFFCFE9E4)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                      progress >= 1 ? 'در حال بررسی امضا و صحت فایل…' : 'دریافت امن… ${Jalali.digits((progress * 100).round())}٪',
                      style: const TextStyle(color: ink, fontSize: 12.5, fontWeight: FontWeight.w600))),
                    if (store.updateTotal > 0)
                      Text('${formatBytes(store.updateReceived)} از ${formatBytes(store.updateTotal)}',
                        style: const TextStyle(color: Color(0xFFCFE9E4), fontSize: 11.5)),
                  ]),
                ] else
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: SColor.gold,
                      foregroundColor: const Color(0xFF3A2A05)),
                    onPressed: store.installUpdate,
                    icon: Icon(error != null ? Icons.refresh_rounded : Icons.download_for_offline_rounded, size: 20),
                    label: Text(error != null ? 'تلاش دوباره' : 'دریافت و نصب به‌روزرسانی')),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ActionBanner extends StatelessWidget {
  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onTap;
  const _ActionBanner({required this.icon, required this.text, required this.action, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Card(
        color: scheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(colors: [
                  scheme.primary.withValues(alpha: .18),
                  scheme.primary.withValues(alpha: .07),
                ]),
              ),
              child: Padding(
                padding: const EdgeInsets.all(9),
                child: Icon(icon, color: scheme.onPrimaryContainer, size: 21),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(text, textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onPrimaryContainer, fontSize: 13))),
            const SizedBox(width: 8),
            FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: onTap,
              child: Text(action)),
          ]),
        ),
      ),
    );
  }
}

Color _categoryTint(MessageCategory category) => switch (category) {
  MessageCategory.banking => const Color(0xFF227653),
  MessageCategory.personal => const Color(0xFFA55247),
  MessageCategory.advertising => const Color(0xFFAC6619),
  MessageCategory.service => const Color(0xFF536D83),
};

/// The category tints are dark; on a dark surface they fall below readable
/// contrast, so they are blended toward white in dark mode.
Color _readableTint(Color tint, Brightness brightness) =>
    brightness == Brightness.dark ? Color.lerp(tint, Colors.white, .45)! : tint;

IconData _categoryIcon(MessageCategory category) => switch (category) {
  MessageCategory.banking => Icons.account_balance_rounded,
  MessageCategory.personal => Icons.person_outline_rounded,
  MessageCategory.advertising => Icons.campaign_outlined,
  MessageCategory.service => Icons.miscellaneous_services_outlined,
};

class ConversationTile extends StatelessWidget {
  final AppStore store;
  final Conversation conversation;
  final bool hidePreview;
  final String searchQuery;
  final ({String query, MessageRecord first, int count})? hit;
  final VoidCallback onLongPress;
  const ConversationTile({super.key, required this.store, required this.conversation, required this.hidePreview, required this.onLongPress, this.searchQuery = '', this.hit});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = conversation.latest;
    final info = store.infoFor(conversation.address);
    final unread = info?.unread ?? 0;
    final name = store.displayName(conversation.address);
    final category = info?.category ?? MessageCategory.personal;
    final tint = _readableTint(_categoryTint(category), scheme.brightness);
    final pinned = store.isPinned(conversation.address);
    final bold = unread > 0;
    // Offline nudge: a personal question/request left unanswered for 2h+. Only the latest
    // message is inspected, so this stays cheap for every visible tile.
    final awaiting = !hidePreview && hit == null &&
        ConversationInsights.awaitingReply(conversation.messages.take(1).toList());
    final bodyQuery = hit?.query ?? '';
    final previewMessage = hit?.first ?? m;
    final preview = hidePreview ? 'متن پیام مخفی است' : BankPrivacy.preview(category,
      '${previewMessage.outgoing ? 'شما: ' : ''}${previewMessage.body.replaceAll('\n', ' ')}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Color.alphaBlend(tint.withValues(alpha: pinned ? .10 : .035), scheme.surface),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ConversationScreen(store: store, address: conversation.address,
              initialSearch: bodyQuery, initialMessageId: hit?.first.id))),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(children: [
              SenderAvatar(name: name, address: conversation.address, category: info?.category ?? MessageCategory.personal),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text.rich(searchHighlight(name, searchQuery), maxLines: 1, overflow: TextOverflow.ellipsis,
                    textDirection: name == conversation.address && RegExp(r'^[\d+]').hasMatch(name) ? TextDirection.ltr : null,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 16, fontWeight: bold ? FontWeight.w800 : FontWeight.w600))),
                  Container(
                     margin: const EdgeInsetsDirectional.only(start: 5),
                     padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                     decoration: BoxDecoration(
                       color: tint.withValues(alpha: .12),
                       borderRadius: BorderRadius.circular(9),
                       border: Border.all(color: tint.withValues(alpha: .16)),
                     ),
                     child: Row(mainAxisSize: MainAxisSize.min, children: [
                       Icon(_categoryIcon(category), size: 11, color: tint),
                       const SizedBox(width: 3),
                       Text(categoryName(category), style: TextStyle(
                         color: tint, fontSize: 10, fontWeight: FontWeight.w700)),
                     ]),
                   ),
                  if (pinned)
                    const Padding(padding: EdgeInsetsDirectional.only(start: 4),
                      child: Icon(Icons.push_pin_rounded, size: 16, color: SColor.goldInk)),
                  const SizedBox(width: 6),
                  Text(Jalali.short(m.date), style: TextStyle(fontSize: 12,
                    color: bold ? scheme.primary : scheme.onSurfaceVariant, fontWeight: bold ? FontWeight.w700 : null)),
                ]),
                const SizedBox(height: 3),
                Row(children: [
                  if (info?.suspicious ?? false)
                    const Padding(padding: EdgeInsetsDirectional.only(end: 4),
                      child: Icon(Icons.warning_amber_rounded, size: 16, color: Colors.orange)),
                  Expanded(child: Text.rich(searchHighlight(preview, hidePreview ? '' : bodyQuery), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: bold ? scheme.onSurface : scheme.onSurfaceVariant,
                      fontWeight: bold ? FontWeight.w600 : null))),
                  if (awaiting)
                    Padding(padding: const EdgeInsetsDirectional.only(start: 5),
                      child: Tooltip(message: 'این پیام منتظر پاسخ شماست',
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.reply_rounded, size: 14, color: scheme.tertiary),
                          const SizedBox(width: 2),
                          Text('منتظر پاسخ', style: TextStyle(color: scheme.tertiary, fontSize: 11, fontWeight: FontWeight.w700)),
                        ]))),
                  if (hit != null)
                    Padding(padding: const EdgeInsetsDirectional.only(start: 5),
                      child: Text('${Jalali.digits(hit!.count)} نتیجه',
                        style: TextStyle(color: scheme.primary, fontSize: 11))),
                  if (unread > 0)
                    Container(
                      margin: const EdgeInsetsDirectional.only(start: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(12)),
                      child: Text(Jalali.digits(unread), style: TextStyle(color: scheme.onPrimary, fontSize: 12, fontWeight: FontWeight.w700))),
                ]),
              ])),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> confirmDeleteConversation(BuildContext context, AppStore store, Conversation c) async {
  final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
    title: const Text('حذف گفتگو؟'),
    content: Text('همه ${Jalali.digits(c.count)} پیام گفتگو با ${store.displayName(c.address)} برای همیشه از گوشی حذف می‌شود.'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('انصراف')),
      // Destructive action is tinted with the error color.
      TextButton(
        style: TextButton.styleFrom(foregroundColor: Theme.of(dialog).colorScheme.error),
        onPressed: () => Navigator.pop(dialog, true), child: const Text('حذف')),
    ]));
  if (ok != true) return;
  await store.deleteMessages(c.messages.where((m) => m.id != null).map((m) => m.id!).toList());
}

/// Android "special access" switches that keep PayamYar working reliably in the background.
Future<void> showSpecialAccessSheet(BuildContext context, AppStore store) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: store,
      builder: (ctx, _) {
        final a = store.access;
        Widget row(bool ok, IconData icon, String title, String body, Future<void> Function() open) => ListTile(
          leading: Icon(icon, color: Theme.of(ctx).colorScheme.primary),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(body),
          trailing: ok
              ? const Icon(Icons.check_circle_rounded, color: Colors.green)
              : FilledButton.tonal(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 38)),
                  onPressed: open,
                  child: const Text('فعال‌سازی')),
        );
        return SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('دسترسی‌های ویژه',
              style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            row(a.notifications, Icons.notifications_active_rounded, 'اعلان‌ها',
              'نمایش پیام جدید با پاسخ سریع و کپی کد', SmsBridge.openNotificationSettings),
            row(a.battery, Icons.battery_charging_full_rounded, 'اجرا بدون محدودیت باتری',
              'تا اندروید دریافت پیام در پس‌زمینه را متوقف نکند', SmsBridge.requestBatteryExemption),
            row(a.exactAlarm, Icons.alarm_on_rounded, 'زمان‌بندی دقیق',
              'برای ارسال سر وقت و مهلت لغو ۵ ثانیه‌ای', SmsBridge.requestExactAlarm),
            const SizedBox(height: 6),
            Text('پس از بازگشت از تنظیمات گوشی، وضعیت خودکار به‌روز می‌شود.',
              style: Theme.of(ctx).textTheme.bodySmall),
          ]),
        ));
      },
    ),
  );
}
