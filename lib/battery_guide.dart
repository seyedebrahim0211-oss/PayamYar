/// Where each phone maker hides the switch that stops apps in the background.
class BatteryGuide {
  final String title;
  final List<String> steps;
  const BatteryGuide(this.title, this.steps);

  static const _honor = ['«تنظیمات» گوشی را باز کنید و به «باتری» بروید (در بعضی مدل‌ها: برنامهٔ «مدیریت گوشی» یا Optimizer).',
    '«راه‌اندازی برنامه» (App launch) را بزنید و «پیام‌یار» را پیدا کنید.',
    '«مدیریت خودکار» را خاموش کنید و هر سه گزینه را روشن بگذارید: راه‌اندازی خودکار، راه‌اندازی ثانویه و اجرا در پس‌زمینه.'];

  static const families = <String, BatteryGuide>{
    'xiaomi': BatteryGuide('شیائومی، ردمی و پوکو', [
      'روی نشان پیام‌یار انگشت نگه دارید و «اطلاعات برنامه» را بزنید.',
      '«شروع خودکار» (Autostart) را روشن کنید.',
      'در همان صفحه «ذخیرهٔ باتری» (Battery saver) را روی «بدون محدودیت» بگذارید.',
      'در فهرست برنامه‌های باز، روی پیام‌یار نگه دارید و قفل را بزنید تا با پاک‌سازی بسته نشود.']),
    'huawei': BatteryGuide('هواوی', _honor),
    'honor': BatteryGuide('آنر', _honor),
    'samsung': BatteryGuide('سامسونگ', [
      'روی نشان پیام‌یار انگشت نگه دارید، «اطلاعات برنامه» و سپس «باتری» را بزنید و «نامحدود» (Unrestricted) را انتخاب کنید.',
      'در «تنظیمات ← باتری ← محدودیت استفاده در پس‌زمینه» (Background usage limits)، پیام‌یار را به «برنامه‌هایی که هرگز به خواب نمی‌روند» اضافه کنید.']),
    'oppo': BatteryGuide('اوپو، ریلمی و وان‌پلاس', [
      'روی نشان پیام‌یار انگشت نگه دارید و «اطلاعات برنامه» را بزنید.',
      '«مصرف باتری» را باز کنید و «اجازهٔ فعالیت در پس‌زمینه» را روشن کنید.',
      'در همان صفحه «راه‌اندازی خودکار» (Auto launch) را هم روشن کنید.']),
    'vivo': BatteryGuide('ویوو و آیکو', [
      'در «تنظیمات ← باتری ← مدیریت مصرف در پس‌زمینه»، پیام‌یار را باز کنید و «محدود نکن» را بزنید.',
      'در «اطلاعات برنامه ← مجوزها»، «شروع خودکار» (Autostart) را روشن کنید.']),
    '': BatteryGuide('گوشی‌های دیگر', [
      'روی نشان پیام‌یار انگشت نگه دارید و «اطلاعات برنامه» را بزنید.',
      '«باتری» را باز کنید و «نامحدود» (Unrestricted) را انتخاب کنید.',
      'اگر گزینهٔ «شروع خودکار» یا «اجرا در پس‌زمینه» دیدید، آن را روشن کنید.']),
  };

  static const _aliases = {'redmi': 'xiaomi', 'poco': 'xiaomi', 'realme': 'oppo', 'oneplus': 'oppo', 'iqoo': 'vivo'};

  /// Key in [families] for what Android reports; '' when the maker is not known.
  static String familyOf(String maker, String brand) {
    for (final name in [brand.trim().toLowerCase(), maker.trim().toLowerCase()]) {
      final key = _aliases[name] ?? name;
      if (key.isNotEmpty && families.containsKey(key)) return key;
    }
    return '';
  }
}
