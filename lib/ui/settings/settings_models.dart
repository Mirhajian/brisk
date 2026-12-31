import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/localization.dart';
import '../../services/server_capabilities_service.dart';
import '../../state/app_controller.dart';

/// Top-level Settings categories.
///
/// Legacy values (`folders`, `calls`, `language`) are retained so older deep
/// links continue to compile, and [canonical] maps them cleanly onto the new
/// consolidated Information Architecture.
enum SettingsCategory {
  account,
  privacy,
  appearance,
  notifications,
  chat,
  storage,
  about,
  // Legacy aliases kept strictly for compatibility with external callers.
  folders,
  calls,
  language,
}

/// Primary categories displayed in the new Settings navigation.
const List<SettingsCategory> kPrimarySettingsCategories = <SettingsCategory>[
  SettingsCategory.account,
  SettingsCategory.privacy,
  SettingsCategory.appearance,
  SettingsCategory.notifications,
  SettingsCategory.chat,
  SettingsCategory.storage,
  SettingsCategory.about,
];

extension SettingsCategoryX on SettingsCategory {
  /// Resolves legacy aliases into the active IA category.
  SettingsCategory get canonical => switch (this) {
        SettingsCategory.folders => SettingsCategory.chat,
        SettingsCategory.calls => SettingsCategory.chat,
        SettingsCategory.language => SettingsCategory.appearance,
        _ => this,
      };

  IconData get icon => switch (canonical) {
        SettingsCategory.account => LucideIcons.user,
        SettingsCategory.privacy => LucideIcons.shieldCheck,
        SettingsCategory.appearance => LucideIcons.palette,
        SettingsCategory.notifications => LucideIcons.bell,
        SettingsCategory.chat => LucideIcons.messageSquare,
        SettingsCategory.storage => LucideIcons.database,
        SettingsCategory.about => LucideIcons.info,
        _ => LucideIcons.settings,
      };

  String label(AppStrings s) => switch (canonical) {
        SettingsCategory.account =>
          s.isRtl ? 'حساب و پروفایل' : 'Account & Profile',
        SettingsCategory.privacy =>
          s.isRtl ? 'امنیت و حریم خصوصی' : 'Privacy & Security',
        SettingsCategory.appearance =>
          s.isRtl ? 'ظاهر و زبان' : 'Appearance & Language',
        SettingsCategory.notifications =>
          s.isRtl ? 'اعلان‌ها و صدا' : 'Notifications & Sounds',
        SettingsCategory.chat => s.isRtl ? 'گفتگو و تماس' : 'Chat & Calls',
        SettingsCategory.storage =>
          s.isRtl ? 'داده و حافظه' : 'Data & Storage',
        SettingsCategory.about => s.isRtl ? 'درباره بی\u200cریسک' : 'About Brisk',
        _ => s.settings,
      };

  String subtitle(AppStrings s) => switch (canonical) {
        SettingsCategory.account =>
          s.isRtl ? 'پروفایل، بیوگرافی و حساب‌ها' : 'Profile, bio & accounts',
        SettingsCategory.privacy => s.isRtl
            ? 'قفل برنامه، رمزنگاری، پشتیبان و نشست‌ها'
            : 'App lock, backup, sessions & verification',
        SettingsCategory.appearance => s.isRtl
            ? 'پوسته، رنگ، زبان و اندازه متن'
            : 'Theme, accent, language & text size',
        SettingsCategory.notifications => s.isRtl
            ? 'هشدارها، صدای پیام و زنگ تماس'
            : 'Alerts, chimes & call ringtones',
        SettingsCategory.chat =>
          s.isRtl ? 'رفتار ارسال، میان‌برها و تماس' : 'Composer, shortcuts & calls',
        SettingsCategory.storage =>
          s.isRtl ? 'کش رسانه و امنیت محلی' : 'Media cache & local security',
        SettingsCategory.about => s.isRtl
            ? 'نسخه، سرور و قابلیت‌ها'
            : 'Version, server & capabilities',
        _ => '',
      };
}

/// Search index entry for individual Settings controls across all sections.
///
/// Entries are filtered through [visibleWhen] so unsupported server features
/// (e.g. presence on Conduit) and admin-only entries never leak into search.
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.id,
    required this.category,
    required this.titleEn,
    required this.titleFa,
    required this.keywords,
    this.isAdminEntry = false,
    this.visibleWhen,
  });

  final String id;
  final SettingsCategory category;
  final String titleEn;
  final String titleFa;
  final String keywords;
  final bool isAdminEntry;
  final bool Function(AppController controller, ServerCapabilities caps)?
      visibleWhen;

  String title(AppStrings s) => s.isRtl ? titleFa : titleEn;

  bool isVisible(AppController c, ServerCapabilities caps) {
    if (visibleWhen != null) return visibleWhen!(c, caps);
    return true;
  }

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return titleEn.toLowerCase().contains(q) ||
        titleFa.toLowerCase().contains(q) ||
        keywords.toLowerCase().contains(q);
  }
}

/// Complete registry of searchable individual Settings controls.
List<SettingsSearchEntry> buildSettingsSearchIndex({
  required bool isMacOS,
  required bool isDesktop,
}) {
  return <SettingsSearchEntry>[
    // Account & Profile
    const SettingsSearchEntry(
      id: 'profile_photo',
      category: SettingsCategory.account,
      titleEn: 'Profile photo & display name',
      titleFa: 'تصویر پروفایل و نام نمایشی',
      keywords: 'account profile avatar photo name edit حساب پروفایل عکس نام',
    ),
    const SettingsSearchEntry(
      id: 'bio',
      category: SettingsCategory.account,
      titleEn: 'Bio & status',
      titleFa: 'بیوگرافی و وضعیت',
      keywords: 'bio about status emoji activity بیوگرافی وضعیت فعالیت',
    ),
    const SettingsSearchEntry(
      id: 'switch_accounts',
      category: SettingsCategory.account,
      titleEn: 'Switch or add account',
      titleFa: 'تغییر یا افزودن حساب',
      keywords: 'multi account switch add remove حساب تغییر افزودن',
    ),

    // Privacy & Security
    const SettingsSearchEntry(
      id: 'app_lock',
      category: SettingsCategory.privacy,
      titleEn: 'App Lock & PIN',
      titleFa: 'قفل برنامه و پین',
      keywords:
          'lock pin passcode password touch id biometric fingerprint auto lock قفل پین رمز اثر انگشت بیومتریک',
    ),
    SettingsSearchEntry(
      id: 'presence_privacy',
      category: SettingsCategory.privacy,
      titleEn: 'Last Seen & Online',
      titleFa: 'آخرین بازدید و وضعیت آنلاین',
      keywords:
          'last seen online presence privacy nobody contacts everybody آخرین بازدید آنلاین حضور حریم خصوصی',
      visibleWhen: (_, caps) => caps.canUsePresence,
    ),
    const SettingsSearchEntry(
      id: 'device_verification',
      category: SettingsCategory.privacy,
      titleEn: 'Device verification & cross-signing',
      titleFa: 'تأیید دستگاه و امضای متقابل',
      keywords:
          'e2ee encryption verification cross signing trust security sas emoji رمزنگاری امضای متقابل تایید دستگاه ایموجی امنیت',
    ),
    const SettingsSearchEntry(
      id: 'link_previews',
      category: SettingsCategory.privacy,
      titleEn: 'Link previews',
      titleFa: 'پیش‌نمایش لینک‌ها',
      keywords:
          'link preview url og opengraph privacy encrypted e2ee پیش نمایش لینک آدرس حریم خصوصی رمزنگاری',
    ),
    const SettingsSearchEntry(
      id: 'blocked_users',
      category: SettingsCategory.privacy,
      titleEn: 'Blocked users',
      titleFa: 'کاربران مسدودشده',
      keywords:
          'block unblock ignore user privacy مسدود رفع مسدودی کاربر حریم خصوصی',
    ),
    SettingsSearchEntry(
      id: 'key_backup',
      category: SettingsCategory.privacy,
      titleEn: 'Key Backup & Recovery Key',
      titleFa: 'پشتیبان کلید و کلید بازیابی',
      keywords:
          'key backup recovery restore create new recovery key rotate megolm room keys export import پشتیبان کلید بازیابی ساخت کلید جدید خروجی ورود',
      visibleWhen: (_, caps) => caps.canUseKeyBackup,
    ),
    const SettingsSearchEntry(
      id: 'portable_keys',
      category: SettingsCategory.privacy,
      titleEn: 'Export & Import Room Keys',
      titleFa: 'خروجی و ورود کلیدهای اتاق',
      keywords: 'export import megolm file keys خروجی ورود فایل کلید',
    ),
    SettingsSearchEntry(
      id: 'active_sessions',
      category: SettingsCategory.privacy,
      titleEn: 'Active Sessions & Devices',
      titleFa: 'نشست‌های فعال و دستگاه‌ها',
      keywords:
          'active sessions devices terminate logout sign out rename نشست فعال دستگاه پایان خروج',
      visibleWhen: (_, caps) => caps.canUseDevicesApi,
    ),
    SettingsSearchEntry(
      id: 'change_password',
      category: SettingsCategory.privacy,
      titleEn: 'Change password',
      titleFa: 'تغییر رمز عبور',
      keywords:
          'change password update account credentials security logout devices تغییر رمز عبور گذرواژه امنیت خروج دستگاه',
      visibleWhen: (_, caps) => caps.supportsChangePassword != false,
    ),
    const SettingsSearchEntry(
      id: 'sign_out',
      category: SettingsCategory.privacy,
      titleEn: 'Sign out safely',
      titleFa: 'خروج امن از حساب',
      keywords: 'sign out log out logout exit خروج امن لاگ اوت',
    ),

    // Appearance & Language
    const SettingsSearchEntry(
      id: 'theme',
      category: SettingsCategory.appearance,
      titleEn: 'Theme (Light & Dark)',
      titleFa: 'پوسته (روشن و تیره)',
      keywords: 'theme dark light preset system پوسته تم روشن تیره سیستم',
    ),
    const SettingsSearchEntry(
      id: 'accent',
      category: SettingsCategory.appearance,
      titleEn: 'Accent color',
      titleFa: 'رنگ تأکید',
      keywords: 'accent color cobalt glacier emerald amber رنگ تاکید تم',
    ),
    const SettingsSearchEntry(
      id: 'wallpaper',
      category: SettingsCategory.appearance,
      titleEn: 'Chat wallpaper',
      titleFa: 'پس‌زمینه گفتگو',
      keywords: 'wallpaper background solid dots پس زمینه گفتگو',
    ),
    const SettingsSearchEntry(
      id: 'language',
      category: SettingsCategory.appearance,
      titleEn: 'Language (English / فارسی)',
      titleFa: 'زبان (انگلیسی / فارسی)',
      keywords: 'language english persian farsi rtl en fa زبان انگلیسی فارسی راست چین',
    ),
    const SettingsSearchEntry(
      id: 'text_size',
      category: SettingsCategory.appearance,
      titleEn: 'Message text size',
      titleFa: 'اندازه متن پیام‌ها',
      keywords: 'font size text scale bubble preview فونت اندازه متن پیام',
    ),
    const SettingsSearchEntry(
      id: 'compact_rows',
      category: SettingsCategory.appearance,
      titleEn: 'Compact chat list',
      titleFa: 'فهرست گفتگوی فشرده',
      keywords: 'compact density rows chat list فشرده تراکم ردیف',
    ),
    if (isMacOS)
      const SettingsSearchEntry(
        id: 'app_icon',
        category: SettingsCategory.appearance,
        titleEn: 'App icon style',
        titleFa: 'سبک آیکون برنامه',
        keywords: 'app icon dock liquid glass macos آیکون برنامه داک',
      ),

    // Notifications & Sounds
    const SettingsSearchEntry(
      id: 'alerts',
      category: SettingsCategory.notifications,
      titleEn: 'Message notifications',
      titleFa: 'اعلان پیام‌ها',
      keywords: 'notifications alerts banner desktop push muted اعلان هشدار بی‌صدا',
    ),
    const SettingsSearchEntry(
      id: 'notif_sound',
      category: SettingsCategory.notifications,
      titleEn: 'Message sound',
      titleFa: 'صدای پیام',
      keywords: 'sound chime alert preview audio صدا زنگ پیام',
    ),
    const SettingsSearchEntry(
      id: 'ringtone',
      category: SettingsCategory.notifications,
      titleEn: 'Call ringtone',
      titleFa: 'زنگ تماس ورودی',
      keywords: 'ringtone call sound incoming preview زنگ تماس ورودی',
    ),

    // Chat & Calls
    const SettingsSearchEntry(
      id: 'send_enter',
      category: SettingsCategory.chat,
      titleEn: 'Send with Enter',
      titleFa: 'ارسال با کلید Enter',
      keywords: 'composer enter send keyboard ارسال کلید اینتر',
    ),
    if (isDesktop)
      const SettingsSearchEntry(
        id: 'shortcuts',
        category: SettingsCategory.chat,
        titleEn: 'Keyboard shortcuts',
        titleFa: 'میان‌برهای صفحه‌کلید',
        keywords: 'keyboard shortcuts hotkeys cmd ctrl میانبر صفحه کلید',
      ),
    const SettingsSearchEntry(
      id: 'call_connectivity',
      category: SettingsCategory.chat,
      titleEn: 'Call connectivity check',
      titleFa: 'بررسی اتصال تماس',
      keywords: 'call turn stun matrixrtc livekit video voice تماس صوتی تصویری اتصال',
    ),
    const SettingsSearchEntry(
      id: 'call_diagnostics',
      category: SettingsCategory.chat,
      titleEn: 'Export call diagnostics',
      titleFa: 'خروجی گزارش تشخیصی تماس',
      keywords: 'call diagnostics export log audio codec webrtc json گزارش تشخیصی تماس صدا خروجی',
    ),

    // Data & Storage
    const SettingsSearchEntry(
      id: 'media_cache',
      category: SettingsCategory.storage,
      titleEn: 'Media cache & clear',
      titleFa: 'کش رسانه و پاک‌سازی',
      keywords: 'storage cache media clear memory حافظه کش رسانه پاک کردن',
    ),
    const SettingsSearchEntry(
      id: 'local_security',
      category: SettingsCategory.storage,
      titleEn: 'Local encrypted database',
      titleFa: 'پایگاه داده رمزنگاری‌شده محلی',
      keywords: 'sqlite keychain keystore encrypted storage پایگاه داده امنیت کلید',
    ),

    // Admin Console (only for admins)
    SettingsSearchEntry(
      id: 'admin_console',
      category: SettingsCategory.about,
      titleEn: 'Admin Console',
      titleFa: 'کنسول مدیریت',
      keywords: 'admin console server rooms users ادمین مدیریت سرور',
      isAdminEntry: true,
      visibleWhen: (c, _) => c.hasAdminRoom,
    ),

    // About Brisk
    const SettingsSearchEntry(
      id: 'about_brisk',
      category: SettingsCategory.about,
      titleEn: 'About Brisk & server info',
      titleFa: 'درباره بی\u200cریسک و اطلاعات سرور',
      keywords:
          'about brisk version server capabilities sync درباره نسخه سرور بی‌ریسک',
    ),
  ];
}
