import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../contacts/contacts_data.dart';
import '../search_highlight.dart';
import '../sms_bridge.dart';
import 'contact_action_card.dart';

/// Shared contact actions for ordinary SMS and the optional provider inbox.
/// Nothing is saved or dialled without an explicit user action.
Future<void> showPhoneActions(
  BuildContext context,
  String raw, {
  String? displayName,
  VoidCallback? onMessage,
}) => showContactActionCard(
  context,
  raw,
  displayName: displayName,
  onMessage: onMessage,
);

/// Link and phone parsing is local and deterministic. URLs only open after
/// the user reviews the exact HTTPS destination; SMS phishing needs caution.
class InteractiveMessageText extends StatefulWidget {
  final String text;
  final String searchQuery;
  final TextStyle? style;
  final ValueChanged<String>? onPhoneMessage;
  const InteractiveMessageText({
    super.key,
    required this.text,
    this.searchQuery = '',
    this.style,
    this.onPhoneMessage,
  });

  @override
  State<InteractiveMessageText> createState() => _InteractiveMessageTextState();
}

class _InteractiveMessageTextState extends State<InteractiveMessageText> {
  static const _digit = '[0-9۰-۹٠-٩]';
  static const _numeric =
      r'(?:[*#](?:D+[*#])+D*[#*]?|IR[ \t-]*(?:D[ \t-]*){23}D|(?:D{4}[ -]){3}D{4}|\+?D+(?:[\-/:.٬٫,]D+)*[٪%]?)';
  static final _pattern = RegExp(
    r'(?:https?://|www\.)[^\s<>"،؛]+|(?:[a-z0-9-]+\.)+(?:ir|com|net|org|io|app)(?![a-z0-9.-])(?:[/\?#][^\s<>"،؛]*)?|'
    r'(?:\+98|0098|0|\+۹۸|۰۰۹۸|۰|\+٩٨|٠٠٩٨|٠)[9۹٩](?:[0-9۰-۹٠-٩][ -]?){8}[0-9۰-۹٠-٩](?![0-9۰-۹٠-٩])|'
    "${_numeric.replaceAll('D', _digit)}",
    caseSensitive: false,
  );
  static final _urlStart = RegExp(
    r'^(?:https?://|www\.|(?:[a-z0-9-]+\.)+(?:ir|com|net|org|io|app))',
    caseSensitive: false,
  );
  static final _mobile = RegExp(r'^(?:\+98|0098|0)9[0-9]{9}$');
  static final _urlControl = RegExp(
    r'[\u0000-\u0020\u007f-\u009f\u061c\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff\\]',
  );
  static final _trailingPunctuation = RegExp(r'[.,،؛!?؟]+$');
  static final _numberSpacing = RegExp(r'[ \t-]');
  final _recognizers = <int, TapGestureRecognizer>{};

  @override
  void didUpdateWidget(covariant InteractiveMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _disposeRecognizers();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  Future<void> _openLink(String value) async {
    if (_urlControl.hasMatch(value)) return;
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return;
    }
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('باز کردن لینک'),
        content: SingleChildScrollView(
          child: SelectableText(
            uri.toString(),
            textDirection: TextDirection.ltr,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('انصراف'),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: uri.toString()));
              if (dialog.mounted) Navigator.pop(dialog, false);
            },
            child: const Text('کپی آدرس'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('باز کردن در مرورگر'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Some devices have no enabled browser.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('مرورگر باز نشد. می‌توانید آدرس را کپی کنید.'),
        ),
      );
    }
  }

  Future<void> _copyNumber(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('عدد کپی شد.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final query = widget.searchQuery;
    final spans = <InlineSpan>[];
    var start = 0;
    for (final match in _pattern.allMatches(text).take(45)) {
      if (match.start > start) {
        spans.add(searchHighlight(text.substring(start, match.start), query));
      }
      start = match.end;
      final raw = match.group(0)!;
      final url = _urlStart.hasMatch(raw);
      if (url && match.start > 0 && text[match.start - 1] == '@') {
        spans.add(searchHighlight(raw, query));
        continue;
      }
      final value = url ? raw.replaceFirst(_trailingPunctuation, '') : raw;
      final compact = SmsBridge.normalizeNumber(value)
          .toUpperCase()
          .replaceAll(_numberSpacing, '');
      final mobile = !url && _mobile.hasMatch(compact);
      final action = _recognizers.putIfAbsent(
        match.start,
        TapGestureRecognizer.new,
      );
      action.onTap = () {
        if (url) {
          _openLink(value);
        } else if (mobile) {
          showPhoneActions(
            context,
            value,
            onMessage: widget.onPhoneMessage == null
                ? null
                : () => widget.onPhoneMessage!(phoneKey(value)),
          );
        } else {
          _copyNumber(compact);
        }
      };
      final highlight = searchHighlight(value, query);
      final tokenStyle = TextStyle(
        decoration: url || mobile ? TextDecoration.underline : null,
        fontWeight: url || mobile ? FontWeight.w700 : null,
      );
      // Inline runs share the paragraph's baseline, shaping and text scaling.
      // Keep punctuation in numbers and USSD codes in the source order.
      spans.add(const TextSpan(text: '\u2066', semanticsLabel: ''));
      final pieces = highlight.children ?? [highlight];
      for (final piece in pieces.cast<TextSpan>()) {
        spans.add(
          TextSpan(
            text: piece.text,
            style: tokenStyle.merge(piece.style),
            recognizer: action,
          ),
        );
      }
      spans.add(const TextSpan(text: '\u2069', semanticsLabel: ''));
      if (value.length != raw.length) {
        spans.add(TextSpan(text: raw.substring(value.length)));
      }
    }
    if (start < text.length) {
      spans.add(searchHighlight(text.substring(start), query));
    }
    return Text.rich(TextSpan(children: spans), style: widget.style);
  }
}
