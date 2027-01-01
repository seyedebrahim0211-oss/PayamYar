import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'security/vault.dart';
import 'sms_bridge.dart';

/// One position fix from the phone's own GPS; works without internet.
class CityLocation {
  final double lat;
  final double lng;
  /// Radius in metres, negative when Android did not say.
  final double accuracy;
  const CityLocation(this.lat, this.lng, {this.accuracy = -1});

  static const _channel = MethodChannel('ir.honarmardomi.payamyar/location');

  /// Asks Android for the permission if needed. Throws [PlatformException] with a Persian
  /// message when the user refuses, GPS is off or no fix is found.
  static Future<CityLocation?> current() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('current');
    final lat = (raw?['lat'] as num?)?.toDouble(), lng = (raw?['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    return CityLocation(lat, lng, accuracy: (raw?['accuracy'] as num?)?.toDouble() ?? -1);
  }

  // Five decimals are about one metre.
  String get link => 'https://maps.google.com/?q=${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';
}

/// One citizen report (a broken street light, a pothole…) for Boshruyeh municipality's 137 service.
class CityReport {
  static const categories = <String>[
    'آسفالت و چالهٔ معبر', 'روشنایی', 'زباله و نظافت', 'آب‌گرفتگی و جوی',
    'فضای سبز', 'تابلو و ترافیک', 'سایر',
  ];
  static const maxPlace = 150, maxDetails = 500, maxName = 60;

  final String category;
  final String place;
  final String details;
  /// Optional and used only by the internet report; an SMS already shows its sender.
  final String phone;
  /// Optional; shown to the officials who follow the report up.
  final String name;
  final CityLocation? location;
  const CityReport({required this.category, required this.place, required this.details,
    this.phone = '', this.name = '', this.location});

  /// First problem the user must fix, or null when the report can be sent.
  String? get problem {
    if (category.isEmpty) return 'نوع خرابی را انتخاب کنید.';
    if (location == null && place.trim().length < 5) {
      return 'محل خرابی را دقیق‌تر بنویسید یا «افزودن موقعیت من» را بزنید.';
    }
    if (details.trim().length < 5) return 'مشکل را کوتاه توضیح دهید.';
    if (phone.trim().isNotEmpty && !CityReportService.isNumber(phone)) return 'شماره تماس معتبر نیست.';
    return null;
  }

  /// Short on purpose: every 67 Persian characters cost one more SMS.
  String get text => [
    CityReportText.marker,
    'نوع: $category',
    if (place.trim().isNotEmpty) 'محل: ${_oneLine(place)}',
    if (location != null) 'نقشه: ${location!.link}',
    if (_name.isNotEmpty) 'نام: $_name',
    'شرح: ${details.trim()}',
  ].join('\n');

  static String _oneLine(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');
  String get _name => _oneLine(name);

  Map<String, Object> toJson() => {
    'category': category, 'place': place.trim(), 'details': details.trim(),
    'phone': CityReportService.cleanNumber(phone),
    if (_name.isNotEmpty) 'name': _name,
    if (location != null) ...{'lat': location!.lat, 'lng': location!.lng},
  };
}

/// Reads a report back from the text that [CityReport.text] wrote, also from older versions.
class CityReportText {
  /// First line of every report: the server tells 137 messages apart by it.
  static const marker = 'گزارش ۱۳۷';
  final String raw;
  const CityReportText(this.raw);

  static bool isReport(String body) => body.startsWith(marker) && body.contains('\nنوع: ');

  /// The value of one line, or '' when absent. The description is last and may span lines.
  String field(String label) {
    final lines = raw.split('\n');
    final at = lines.indexWhere((l) => l.startsWith('$label: '));
    final free = lines.indexWhere((l) => l.startsWith('شرح: '));
    // A label typed inside the free text is not a field.
    if (at < 0 || (free >= 0 && at > free)) return '';
    final value = label == 'شرح' ? lines.skip(at).join('\n') : lines[at];
    return value.substring(label.length + 2).trim();
  }

  /// Only the link form the app itself writes is ever opened.
  String? get mapLink {
    final link = field('نقشه');
    return RegExp(r'^https://maps\.google\.com/\?q=-?[0-9.]+,-?[0-9.]+$').hasMatch(link) ? link : null;
  }
}

/// The server has no active city service yet (plugin missing or switched off).
class CityServiceMissing implements Exception {
  const CityServiceMissing();
}

class CityReceipt {
  final String code;
  /// Someone already reported the same problem at the same spot.
  final bool duplicate;
  final bool photoSaved;
  const CityReceipt(this.code, {this.duplicate = false,this.photoSaved=false});
}

/// A report filed from this phone. Its secret key stays in the Android Keystore vault.
class SavedCityReport {
  final String code;
  final String category;
  final DateTime date;
  final String status;
  final String note;
  /// The report as it was sent; empty for reports filed before version 3.2.
  final String text;
  /// The official sent a photo after the repair.
  final bool after;
  const SavedCityReport({required this.code, required this.category, required this.date,
    this.status = 'new', this.note = '', this.text = '', this.after = false});

  /// Nothing more is expected. The repair photo often comes some time after "رفع شد".
  bool get settled => status == 'rejected' || (status == 'done' &&
      (after || DateTime.now().difference(date) > const Duration(days: 60)));
  bool get closed => status == 'done' || status == 'rejected';
  String get statusLabel => switch (status) {
    'review' => 'در حال بررسی', 'done' => 'رفع شد', 'rejected' => 'رد شد', _ => 'ثبت شد',
  };
  SavedCityReport copyWith({required String status, required String note, required bool after}) =>
      SavedCityReport(code: code, category: category, date: date, status: status, note: note, text: text, after: after);

  String encode() => jsonEncode({'code': code, 'category': category,
    'date': date.millisecondsSinceEpoch, 'status': status, 'note': note, 'text': text, 'after': after});
  static SavedCityReport? decode(String raw) {
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      if (!CityReportService.isCode(d['code'].toString())) return null;
      return SavedCityReport(code: d['code'].toString(), category: d['category'].toString(),
        date: DateTime.fromMillisecondsSinceEpoch((d['date'] as num).toInt()),
        status: d['status']?.toString() ?? 'new', note: d['note']?.toString() ?? '',
        text: d['text']?.toString() ?? '', after: d['after'] == true);
    } catch (_) {
      return null;
    }
  }
}

/// Talks only to honarmardomi.ir. Bale/Eitaa bot tokens and the receivers the admin
/// chose stay on that server: anything inside an APK can be extracted by anyone.
class CityReportService {
  static final Uri base = Uri.parse('https://honarmardomi.ir/wp-json/payamyar-137/v1/');
  static const _oldLocalKey = 'city137_sms_number';
  static const _onlineKey = 'city137_online';
  static const _serverKey = 'city137_server_number';
  static const _reportsKey = 'city137_reports';
  static const native = MethodChannel('ir.honarmardomi.payamyar/sms');
  static String? suggestCategory(Iterable<String> labels) {
    for(final label in labels){
      final suggestion=switch(label.toLowerCase()){
        'road' || 'asphalt' || 'pavement' || 'road surface' || 'pothole' => 0,
        'street light' || 'streetlight' || 'lamp' || 'light bulb' => 1,
        'waste' || 'garbage' || 'trash' || 'litter' => 2,
        'water' || 'flood' || 'puddle' => 3,
        'tree' || 'plant' || 'grass' || 'flower' || 'garden' => 4,
        'traffic light' || 'traffic sign' || 'sign' || 'vehicle' => 5,
        _ => -1,
      };
      if(suggestion>=0)return CityReport.categories[suggestion];
    }
    return null;
  }
  static bool sending = false;
  static bool adding=false;
  static Future<Map?> pending(int slot)async{
    final raw=await native.invokeMethod<String>('cityRead',{'slot':slot});
    return raw==null?null:jsonDecode(raw) as Map;
  }
  static Future<Map<int,String>> pendingList()async{
    final result=<int,String>{};
    for(int i=0;i<5;i++){
      final item=await pending(i);
      if(item!=null)result[i]=item['category'] as String;
    }
    return result;
  }
  static Future<bool> cancel(int slot,String expected)async{
    if(sending||adding)return false;
    sending=true;
    try{
      if((await pending(slot))?['secret']!=expected)return false;
      return await native.invokeMethod<bool>('cityClear',{'slot':slot})==true;
    }finally{sending=false;}
  }
  static Future<void> queue(CityReport report,String key,Uint8List? image) async {
    if(adding)throw StateError('در حال ذخیره');
    adding=true;
    try{
      final slots=await pendingList();
      final slot=List.generate(5,(i)=>i).firstWhere((i)=>!slots.containsKey(i));
      final ok=await native.invokeMethod<bool>('citySave',{'slot':slot,'value':jsonEncode({...report.toJson(),'secret':key,
       if(image!=null)'image':base64Encode(image)})});
      if(ok!=true)throw StateError('ذخیره نشد');
    }finally{adding=false;}
  }
  static Future<void> retryQueue() async {
    if(sending)return;
    sending=true;
    try {
      for(int slot=0;slot<5;slot++){
       try{
        final data=await pending(slot);
        if(data==null)continue;
        final report=CityReport(category:data['category'],place:data['place'],details:data['details'],
          phone:data['phone'],name:data['name']??'',location:data['lat']==null?null:CityLocation(data['lat'],data['lng']));
        final receipt=await submit(report,requestId:data['secret'],photo:data['image']==null?null:base64Decode(data['image']));
        await remember(receipt.code,report.category,data['secret'],text:report.text);
        await native.invokeMethod<bool>('cityClear',{'slot':slot});
        await native.invokeMethod<bool>('cityNotice');
       }catch(_){/* Keep the original encrypted entry and receipt key for the next retry. */}
      }
    }finally{sending=false;}
  }
  static const _maxReports = 30;
  static const maxPhotoBytes = 1500 * 1024;

  static String cleanNumber(String value) =>
      SmsBridge.normalizeNumber(value).replaceAll(RegExp(r'[\s()\-]'), '');
  static bool isNumber(String value) => RegExp(r'^\+?[0-9]{3,15}$').hasMatch(cleanNumber(value));
  static bool isCode(String value) => RegExp(r'^137-[0-9]{1,12}$').hasMatch(value);
  static String _secretName(String code) => 'city_${code.replaceAll('-', '_')}';

  /// The number published on honarmardomi.ir; it can only be changed there.
  /// Empty until it was read once: the app never guesses where a report should go.
  static Future<String> smsNumber() async =>
      (await SharedPreferences.getInstance()).getString(_serverKey) ?? '';

  /// Whether the server accepts internet reports, as last seen.
  static Future<bool> onlineOpen() async =>
      (await SharedPreferences.getInstance()).getBool(_onlineKey) ?? false;

  /// Quietly caches the admin's settings while online, so SMS mode works offline later.
  static Future<void> refreshConfig({http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final response = await c.get(base.resolve('config')).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final number = data is Map ? cleanNumber(data['sms_number']?.toString() ?? '') : '';
      final p = await SharedPreferences.getInstance();
      if (isNumber(number)) {
        await p.setString(_serverKey, number);
      } else {
        await p.remove(_serverKey);
      }
      await p.setBool(_onlineKey, data is Map && data['enabled'] == true);
      await p.remove(_oldLocalKey); // Up to 3.1 a number could be typed on the phone.
    } catch (_) {
      // Offline is the normal case for SMS mode.
    } finally {
      if (client == null) c.close();
    }
  }

  static String newRequestId() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  static String smsProof(String secret) => sha256.convert(utf8.encode(secret)).toString();
  static String smsKey(String proof) => 'py_${proof.substring(0, 24)}';

  static Future<SavedCityReport?> smsStatus(String proof, DateTime date, String body) async {
    final c = http.Client();
    SavedCityReport? cached;
    try {
      final name = smsKey(proof);
      final secret = await Vault.get(name);
      if (secret == null || smsProof(secret) != proof) return null;
      cached = SavedCityReport.decode(await Vault.get('r$name') ?? '');
      if (cached == null) {
        final res = await c.post(base.resolve('sms-receipt'),
          headers: {'X-PayamYar-Report': secret}).timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) return null;
        final code = (jsonDecode(res.body) as Map)['code'].toString();
        if (!isCode(code)) return null;
        cached = SavedCityReport(code: code, date: date, text: body,
          category: CityReportText(body).field('نوع'));
      }
      await Vault.put(_secretName(cached.code), secret);
      final fresh = await _status(cached, c);
      if (fresh.encode() != cached.encode() || await Vault.get('r$name') == null) {
        await Vault.put('r$name', fresh.encode());
      }
      return fresh;
    } catch (_) {
      return cached;
    } finally {
      c.close();
    }
  }

  static bool isJpeg(Uint8List bytes) =>
      bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;

  /// Files the report. Repeating the same [requestId] after a timeout never files a second
  /// one. The ID is also the secret that later reads this report's status.
  static Future<CityReceipt> submit(CityReport report, {required String requestId, Uint8List? photo,
      http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final response = await c.post(base.resolve('reports'),
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode({...report.toJson(), 'request_id': requestId,
          if (photo != null) 'photo': base64Encode(photo)}),
      ).timeout(Duration(seconds: photo == null ? 20 : 60));
      if (response.statusCode == 404 || response.statusCode == 503) throw const CityServiceMissing();
      if(response.statusCode==422)throw StateError('عکس ذخیره نشد. تصویر دیگری انتخاب کنید.');
      if (response.statusCode == 429) throw StateError('تعداد گزارش‌ها زیاد است؛ کمی بعد دوباره تلاش کنید.');
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw StateError('سامانه گزارش را نپذیرفت (${response.statusCode}).');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final code = data is Map ? data['code']?.toString() ?? '' : '';
      if (!isCode(code)) throw StateError('پاسخ سامانه معتبر نبود.');
      return CityReceipt(code, duplicate: (data as Map)['duplicate'] == true,photoSaved:data['photo_saved']==true);
    } finally {
      if (client == null) c.close();
    }
  }

  // ───────────── reports filed from this phone ─────────────

  static Future<List<SavedCityReport>> saved() async {
    final p = await SharedPreferences.getInstance();
    final rows = p.getStringList(_reportsKey) ?? const <String>[];
    final result=<SavedCityReport>[];
    for(final value in rows){
      final raw=isCode(value) ? await Vault.get('file_${_secretName(value)}') : value;
      if(raw==null)continue;
      final record=SavedCityReport.decode(raw);
      if(record!=null)result.add(record);
    }
    return result;
  }

  static Future<void> _write(List<SavedCityReport> list) async {
    final p = await SharedPreferences.getInstance();
    for(final r in list){
      await Vault.put('file_${_secretName(r.code)}',r.encode());
    }
    if(!await p.setStringList(_reportsKey, [for (final r in list) r.code])){
      throw StateError('ذخیره فهرست گزارش‌ها انجام نشد.');
    }
  }

  static Future<void> remember(String code, String category, String secret, {String text = ''}) async {
    await Vault.put(_secretName(code), secret);
    final all = [SavedCityReport(code: code, category: category, date: DateTime.now(), text: text),
      ...(await saved()).where((r) => r.code != code)];
    await _write(all.take(_maxReports).toList());
    for (final old in all.skip(_maxReports)) {
      await Vault.remove(_secretName(old.code));
      await Vault.remove('file_${_secretName(old.code)}');
    }
  }

  /// Reads the current status of every open report; keeps the last known one when offline.
  static Future<List<SavedCityReport>> refreshStatuses({http.Client? client}) async {
    final list = await saved();
    if (list.isEmpty) return list;
    final c = client ?? http.Client();
    try {
      final fresh=<SavedCityReport>[];
      for(int i=0;i<list.length;i+=4){
        fresh.addAll(await Future.wait(list.skip(i).take(4).map((r)=>_status(r,c))));
      }
      // A report may have been filed while the statuses were loading.
      final updated = {for (final r in fresh) r.code: r};
      final merged = [for (final r in await saved()) updated[r.code] ?? r];
      await _write(merged);
      return merged;
    } finally {
      if (client == null) c.close();
    }
  }

  static Future<SavedCityReport> _status(SavedCityReport report, http.Client c) async {
    try {
      final secret = await Vault.get(_secretName(report.code));
      if (secret == null) return report;
      final response = await c.get(base.resolve('reports/${report.code.substring(4)}'),
        headers: {'X-PayamYar-Report': secret, 'Cache-Control': 'no-store'})
        .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return report;
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final status = data['status']?.toString() ?? '';
      if (!const {'new', 'review', 'done', 'rejected'}.contains(status)) return report;
      return report.copyWith(status: status, note: data['note']?.toString() ?? '',
        after: data['after'] == true);
    } catch (_) {
      return report;
    }
  }

  /// The photo taken after the repair, or null when it cannot be read now.
  static Future<Uint8List?> afterPhoto(SavedCityReport report, {http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final secret = await Vault.get(_secretName(report.code));
      if (secret == null) return null;
      final response = await c.get(base.resolve('reports/${report.code.substring(4)}/after'),
        headers: {'X-PayamYar-Report': secret, 'Cache-Control': 'no-store'})
        .timeout(const Duration(seconds: 30));
      final bytes = response.bodyBytes;
      return response.statusCode == 200 && isJpeg(bytes) && bytes.length <= 4 * 1024 * 1024 ? bytes : null;
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }
}
