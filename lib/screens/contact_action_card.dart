import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../contacts/contacts_data.dart';
import '../design/bidi.dart';
import '../sms_bridge.dart';

/// Local-only lookup, batched so even a long conversation queries the Android
/// Contacts provider once per frame rather than once per visible phone number.
class ContactNameLookup {
  static final Map<String, _NameCacheEntry> _cache = {};
  static final Map<String, Completer<String?>> _queued = {};
  static bool _flushing = false;

  static Future<String?> resolve(String raw) {
    final key = phoneKey(raw);
    if (!SmsBridge.supported || !RegExp(r'^09[0-9]{9}$').hasMatch(key)) {
      return Future<String?>.value(null);
    }
    final now = DateTime.now();
    final previous = _cache[key];
    if (previous != null &&
        now.difference(previous.created) < const Duration(minutes: 2)) {
      return previous.result;
    }
    final pending = Completer<String?>();
    if (_cache.length >= 256) _cache.remove(_cache.keys.first);
    _cache[key] = _NameCacheEntry(now, pending.future);
    _queued[key] = pending;
    _queueFlush();
    return pending.future;
  }

  static void _queueFlush() {
    if (_flushing) return;
    _flushing = true;
    scheduleMicrotask(() { unawaited(_flush()); });
  }

  static Future<void> _flush() async {
    final batch = Map<String, Completer<String?>>.from(_queued);
    _queued.clear();
    try {
      final names = await SmsBridge.contactNames(batch.keys.toList());
      for (final request in batch.entries) {
        String? name = names[request.key];
        if (name == null) {
          for (final entry in names.entries) {
            if (phoneKey(entry.key) == request.key) {
              name = entry.value;
              break;
            }
          }
        }
        request.value.complete(name?.trim().isNotEmpty == true ? name!.trim() : null);
      }
    } catch (_) {
      for (final request in batch.values) {
        request.complete(null);
      }
    } finally {
      _flushing = false;
      if (_queued.isNotEmpty) _queueFlush();
    }
  }

  static void invalidate(String raw) => _cache.remove(phoneKey(raw));
}

class _NameCacheEntry {
  final DateTime created;
  final Future<String?> result;
  const _NameCacheEntry(this.created, this.result);
}

Future<void> showContactActionCard(BuildContext context, String raw,
    {String? displayName, VoidCallback? onMessage}) async {
  final number = phoneKey(raw);
  if (!RegExp(r'^\+?[0-9]{7,15}$').hasMatch(number)) return;
  var known = (displayName ?? '').trim();
  if (known.isEmpty || known == raw || known == number) {
    known = await ContactNameLookup.resolve(number) ?? '';
  }
  if (!context.mounted) return;
  final scheme = Theme.of(context).colorScheme;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: scheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (sheet) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(18, 8, 18,
        MediaQuery.paddingOf(sheet).bottom + MediaQuery.viewInsetsOf(sheet).bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              scheme.primaryContainer, scheme.secondaryContainer,
            ], begin: Alignment.topRight, end: Alignment.bottomLeft),
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(24)),
          child: Row(children: [
            CircleAvatar(
              radius: 28, backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary,
              child: known.isEmpty
                  ? const Icon(Icons.person_outline_rounded, size: 28)
                  : Text(String.fromCharCode(known.runes.first),
                      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800))),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (known.isNotEmpty)
                Text(known, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19,
                    color: scheme.onPrimaryContainer)),
              BidiText(number, textDirection: TextDirection.ltr, maxLines: 1,
                overflow: TextOverflow.ellipsis, style: TextStyle(
                  color: scheme.onPrimaryContainer, fontSize: known.isEmpty ? 19 : 14)),
            ])),
          ]),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, constraints) {
          final stacked = MediaQuery.textScalerOf(sheet).scale(14) > constraints.maxWidth / 16;
          final width = stacked ? constraints.maxWidth : (constraints.maxWidth - 16) / 3;
          return Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(width: width, child: _ContactButton(
            icon: Icons.sms_rounded, text: 'پیام',
            onTap: () {
              Navigator.pop(sheet);
              if (onMessage != null) {
                onMessage();
              } else {
                launchUrl(Uri(scheme: 'sms', path: number));
              }
            })),
          SizedBox(width: width, child: _ContactButton(
            icon: Icons.call_rounded, text: 'تماس',
            onTap: () {
              Navigator.pop(sheet);
              launchUrl(Uri(scheme: 'tel', path: number));
            })),
          SizedBox(width: width, child: _ContactButton(
            icon: Icons.badge_outlined, text: 'اطلاعات',
            onTap: () {
              Navigator.pop(sheet);
              _showContactDetails(context, number, known);
            })),
          ]);
        }),
        const SizedBox(height: 14),
        ListTile(
          tileColor: scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          leading: const Icon(Icons.copy_rounded),
          title: const Text('کپی شماره'),
          onTap: () {
            Clipboard.setData(ClipboardData(text: number));
            Navigator.pop(sheet);
          }),
        if (known.isEmpty) ...[
          const SizedBox(height: 8),
          ListTile(
            tileColor: scheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            leading: const Icon(Icons.person_add_alt_rounded),
            title: const Text('ذخیره در مخاطبین'),
            onTap: () {
              Navigator.pop(sheet);
              _saveContact(context, number);
            }),
        ],
      ]),
    ),
  );
}

class _ContactButton extends StatelessWidget {
  final IconData icon;
  final String text;
  final VoidCallback onTap;
  const _ContactButton({required this.icon, required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primaryContainer,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap, borderRadius: BorderRadius.circular(17),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
          child: Column(children: [
            Icon(icon, color: scheme.onPrimaryContainer),
            const SizedBox(height: 4),
            Text(text, style: TextStyle(fontWeight: FontWeight.w700,
              color: scheme.onPrimaryContainer)),
          ]),
        ),
      ),
    );
  }
}

Future<PhoneContact?> _contactForNumber(String number) async {
  if (!ContactsBridge.supported) return null;
  try {
    var permission = await ContactsBridge.permissions();
    if (permission['read'] != true) {
      await ContactsBridge.requestPermissions();
      permission = await ContactsBridge.permissions();
    }
    if (permission['read'] != true) return null;
    for (final contact in await ContactsBridge.list()) {
      if (contact.phones.any((p) => phoneKey(p.value) == phoneKey(number))) {
        return contact;
      }
    }
  } catch (_) {
    // Some OEM contact providers may not expose all columns.
  }
  return null;
}

Future<void> _showContactDetails(
    BuildContext context, String number, String known) async {
  final details = _contactForNumber(number);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => FutureBuilder<PhoneContact?>(
      future: details,
      builder: (ctx, snap) {
        final c = snap.data;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * .75),
          child: SingleChildScrollView(child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.account_circle_rounded, size: 68,
              color: Theme.of(sheet).colorScheme.primary),
            const SizedBox(height: 8),
            Text(c?.displayName ?? (known.isEmpty ? number : known),
              textAlign: TextAlign.center,
              style: Theme.of(sheet).textTheme.titleLarge),
            if (snap.connectionState == ConnectionState.waiting)
              const Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator())
            else ...[
              const SizedBox(height: 10),
              if (c == null)
                ListTile(leading: const Icon(Icons.phone_outlined),
                  title: Text(number, textDirection: TextDirection.ltr),
                  subtitle: const Text('اطلاعات دیگری یافت نشد یا مجوز مخاطبین فعال نیست.')),
              for (final p in c?.phones ?? const <LabeledValue>[])
                ListTile(
                  leading: const Icon(Icons.phone_outlined),
                  title: Text(p.value, textDirection: TextDirection.ltr),
                  subtitle: Text(phoneTypeNames[p.type] ?? 'شماره'),
                  onTap: () => launchUrl(Uri(scheme: 'tel', path: phoneKey(p.value)))),
              for (final e in c?.emails ?? const <LabeledValue>[])
                ListTile(leading: const Icon(Icons.email_outlined),
                  title: SelectableText(e.value)),
              if (c != null && c.org.isNotEmpty)
                ListTile(leading: const Icon(Icons.business_outlined),
                  title: Text(c.org), subtitle: Text(c.title)),
              if (c != null && c.note.isNotEmpty)
                Padding(padding: const EdgeInsets.all(12), child: SelectableText(c.note)),
            ],
          ]),
          )),
        );
      },
    ),
  );
}

Future<void> _saveContact(BuildContext context, String number) async {
  final input = TextEditingController();
  try {
    final label = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('مخاطب جدید'),
        content: TextField(
          controller: input, maxLength: 70,
          decoration: InputDecoration(labelText: 'نام مخاطب', helperText: number)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog),
            child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialog, input.text.trim()),
            child: const Text('ذخیره')),
        ],
      ),
    );
    if (label == null || label.isEmpty || !context.mounted) return;
    var access = await ContactsBridge.permissions();
    if (access['write'] != true) {
      await ContactsBridge.requestPermissions();
      access = await ContactsBridge.permissions();
    }
    if (access['write'] != true) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اجازه ذخیره مخاطب در تنظیمات گوشی فعال نیست.')));
      }
      return;
    }
    await ContactsBridge.save(name: label, phones: [LabeledValue(number)]);
    ContactNameLookup.invalidate(number);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مخاطب ذخیره شد.')));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ذخیره مخاطب انجام نشد.')));
    }
  } finally {
    input.dispose();
  }
}
