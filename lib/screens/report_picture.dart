import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../security/app_lock.dart';
import '../app_store.dart';
import '../city_report.dart';
import 'error_report_screen.dart';

final reportBoundary = GlobalKey();
Future<void> reportPage(BuildContext context, AppStore store) async {
  final route = ModalRoute.of(context);
  Uint8List? bytes;
  final consent = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
              title: const Text('گزارش مشکل این صفحه'),
              content: Text(AppLock.instance.canCapture
                  ? 'تصویر ممکن است شامل اطلاعات شخصی باشد. قبل از ارسال می‌توانید آن را برش دهید یا اطلاعات را بپوشانید.'
                  : 'محافظت صفحه روشن است. گزارش بدون تصویر ثبت می‌شود.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('بدون تصویر')),
                if (AppLock.instance.canCapture)
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('گرفتن تصویر'))
              ]));
  if (consent == null || !context.mounted) return;
  if (consent) {
    await Future<void>.delayed(const Duration(milliseconds: 330));
    await WidgetsBinding.instance.endOfFrame;
    if (!context.mounted ||
        route?.isCurrent != true ||
        !AppLock.instance.canCapture) {
      return;
    }
    try {
      final boundary = reportBoundary.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      final img = await boundary.toImage(
          pixelRatio: math.min(2.0, 1700 / boundary.size.longestSide));
      bytes = (await img.toByteData(format: ui.ImageByteFormat.png))
          ?.buffer
          .asUint8List();
      img.dispose();
    } catch (_) {}
    if (!context.mounted ||
        route?.isCurrent != true ||
        !AppLock.instance.canCapture) {
      return;
    }
    if (bytes != null) {
      bytes = await editPicture(context, bytes);
      if (bytes == null) return;
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('تصویر گرفته نشد. می‌توانید آن را از گالری انتخاب کنید.')));
    }
  }
  if (context.mounted) {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => ErrorReportScreen(store: store, initial: bytes)));
  }
}

Future<Uint8List?> editPicture(BuildContext context, Uint8List bytes) async {
  final image = await decodeImageFromList(bytes);
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  return Navigator.push(
      context, MaterialPageRoute<Uint8List>(builder: (_) => _Editor(image)));
}

class _Editor extends StatefulWidget {
  const _Editor(this.image);
  final ui.Image image;
  @override
  State<_Editor> createState() => _EditState();
}

class _EditState extends State<_Editor> {
  bool cropping = false, busy = false;
  Rect? crop, drag;
  Offset start = Offset.zero;
  final covers = <Rect>[];
  @override
  void dispose() {
    widget.image.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      final image = widget.image;
      final area = crop ??
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      final scale = math.min(1.0, 1800 / area.longestSide);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..scale(scale)
        ..translate(-area.left, -area.top);
      canvas.drawImage(image, Offset.zero, Paint());
      for (final r in covers) {
        canvas.drawRect(r.inflate(2), Paint()..color = Colors.black);
      }
      final picture = recorder.endRecording();
      final cut = await picture.toImage(
          (area.width * scale).floor(), (area.height * scale).floor());
      picture.dispose();
      final png = await cut.toByteData(format: ui.ImageByteFormat.png);
      cut.dispose();
      final jpg = await CityReportService.native.invokeMethod<Uint8List>(
          'reportJpeg', {'bytes': png!.buffer.asUint8List()});
      if (jpg == null || jpg.length > CityReportService.maxPhotoBytes) {
        throw const FormatException();
      }
      if (mounted) Navigator.pop(context, jpg);
    } catch (_) {
      if (mounted) {
        setState(() => busy = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'آماده‌سازی تصویر ممکن نشد. تصویر کوچک‌تری انتخاب کنید.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.image;
    return Scaffold(
        appBar: AppBar(title: const Text('بازبینی تصویر'), actions: [
          IconButton(
              tooltip: 'شروع دوباره',
              icon: const Icon(Icons.refresh),
              onPressed: () => setState(() {
                    covers.clear();
                    crop = null;
                  }))
        ]),
        body: SafeArea(
            child: Column(children: [
          const Text('روی تصویر بکشید تا محدوده را مشخص کنید.'),
          Expanded(
              child: Center(
                  child: AspectRatio(
                      aspectRatio: img.width / img.height,
                      child: LayoutBuilder(builder: (context, box) {
                        final factor = box.maxWidth / img.width;
                        Rect display(Rect r) => Rect.fromLTRB(
                            r.left * factor,
                            r.top * factor,
                            r.right * factor,
                            r.bottom * factor);
                        return GestureDetector(
                            onPanStart: (d) => start = d.localPosition / factor,
                            onPanUpdate: (d) => setState(() => drag =
                                Rect.fromPoints(start, d.localPosition / factor)
                                    .intersect(Rect.fromLTWH(
                                        0,
                                        0,
                                        img.width.toDouble(),
                                        img.height.toDouble()))),
                            onPanEnd: (_) => setState(() {
                                  if (drag != null && drag!.shortestSide > 3) {
                                    if (cropping) {
                                      crop = drag;
                                    } else {
                                      covers.add(drag!);
                                    }
                                  }
                                  drag = null;
                                }),
                            child: Stack(fit: StackFit.expand, children: [
                              RawImage(image: img, fit: BoxFit.fill),
                              for (final r in covers)
                                Positioned.fromRect(
                                    rect: display(r),
                                    child:
                                        const ColoredBox(color: Colors.black)),
                              if (crop != null)
                                Positioned.fromRect(
                                    rect: display(crop!),
                                    child: DecoratedBox(
                                        decoration: BoxDecoration(
                                            border: Border.all(
                                                width: 3,
                                                color: Colors.amber)))),
                              if (drag != null && !drag!.isEmpty)
                                Positioned.fromRect(
                                    rect: display(drag!),
                                    child: ColoredBox(
                                        color: cropping
                                            ? Colors.amber.withAlpha(96)
                                            : Colors.black))
                            ]));
                      })))),
          Wrap(spacing: 6, children: [
            ChoiceChip(
                selected: !cropping,
                onSelected: (_) => setState(() => cropping = false),
                label: const Text('پوشاندن')),
            ChoiceChip(
                selected: cropping,
                onSelected: (_) => setState(() => cropping = true),
                label: const Text('برش')),
            FilledButton(
                onPressed: busy ? null : save,
                child: const Text('پیوست به گزارش'))
          ]),
        ])));
  }
}
