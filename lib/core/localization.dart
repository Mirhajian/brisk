import 'package:flutter/widgets.dart';

enum AppLanguage { en, fa }

class AppStrings {
  const AppStrings(this.language);

  final AppLanguage language;

  bool get isRtl => language == AppLanguage.fa;
  TextDirection get direction => isRtl ? TextDirection.rtl : TextDirection.ltr;

  String get appName => isRtl ? 'بی\u200cریسک' : 'Brisk';
  String get tagline => isRtl ? 'پیام‌رسان سبک و سریع ماتریکس' : 'Fast Matrix chat & calls';

  String get homeserverLabel => isRtl ? 'آدرس سرور ماتریکس' : 'Homeserver URL';
  String get usernameLabel => isRtl ? 'نام کاربری' : 'Username';
  String get passwordLabel => isRtl ? 'رمز عبور' : 'Password';
  String get signIn => isRtl ? 'ورود' : 'Sign in';
  String get signingIn => isRtl ? 'در حال ورود…' : 'Signing in…';
  String get createAccount => isRtl ? 'ساخت حساب' : 'Create account';
  String get creatingAccount => isRtl ? 'در حال ساخت حساب…' : 'Creating account…';
  String get confirmPasswordLabel => isRtl ? 'تکرار رمز عبور' : 'Confirm password';
  String get registrationTokenLabel =>
      isRtl ? 'کد ثبت‌نام (اختیاری)' : 'Registration token (optional)';
  String get passwordsDoNotMatch => isRtl ? 'رمزهای عبور مطابقت ندارند.' : 'Passwords do not match.';
  String get signOut => isRtl ? 'خروج' : 'Sign out';
  String get restoringSession => isRtl ? 'در حال بازیابی نشست…' : 'Restoring session…';

  String get searchChats => isRtl ? 'جستجوی گفتگوها…' : 'Search chats (Cmd+K)…';
  String get searchInChat => isRtl ? 'جستجو در گفتگو…' : 'Search in chat (Cmd+F)…';
  String get folderAll => isRtl ? 'همه' : 'All';
  String get folderUnread => isRtl ? 'خوانده‌نشده' : 'Unread';
  String get folderDms => isRtl ? 'شخصی' : 'DMs';
  String get folderAdmin => isRtl ? 'ادمین' : 'Admin';
  String get adminBadge => isRtl ? 'ادمین' : 'ADMIN';

  String get noChats => isRtl ? 'هنوز گفتگویی همگام‌سازی نشده' : 'No chats synced yet';
  String get selectChat => isRtl ? 'یک گفتگو را انتخاب کنید' : 'Select a chat to start messaging';
  String get messageHint => isRtl ? 'پیامی بنویسید…' : 'Write a message…';
  String get adminCommandHint => isRtl
      ? 'دستور ادمین (مثلاً help) — Shift+Enter برای خط جدید'
      : 'Admin command (e.g. help) — Shift+Enter for new line';
  String get send => isRtl ? 'ارسال' : 'Send';
  String get copy => isRtl ? 'کپی' : 'Copy';
  String get copied => isRtl ? 'کپی شد' : 'Copied';
  String get reply => isRtl ? 'پاسخ' : 'Reply';
  String get edit => isRtl ? 'ویرایش' : 'Edit';
  String get delete => isRtl ? 'حذف' : 'Delete';
  String get forward => isRtl ? 'فوروارد' : 'Forward';
  String get pin => isRtl ? 'سنجاق' : 'Pin';
  String get unpin => isRtl ? 'برداشتن سنجاق' : 'Unpin';
  String get edited => isRtl ? 'ویرایش‌شده' : 'edited';
  String get attachFile => isRtl ? 'پیوست فایل' : 'Attach file';
  String get emoji => isRtl ? 'ایموجی' : 'Emoji';
  String get voiceMessage => isRtl ? 'پیام صوتی' : 'Voice message';
  String get voiceRecorderNotWired => isRtl
      ? 'ضبط پیام صوتی در مرحله بعدی فعال می‌شود.'
      : 'Voice note recording will be wired in the next audio milestone.';
  String get linkCopied => isRtl ? 'لینک کپی شد' : 'Link copied (no preview fetched for privacy)';
  String get retry => isRtl ? 'تلاش مجدد' : 'Retry';
  String get uploading => isRtl ? 'در حال ارسال فایل…' : 'Uploading file…';
  String get pinnedMessage => isRtl ? 'پیام سنجاق‌شده' : 'Pinned message';
  String get mute => isRtl ? 'بی‌صدا' : 'Mute';
  String get unmute => isRtl ? 'باصدا' : 'Unmute';
  String get call => isRtl ? 'تماس' : 'Call';
  String get videoCall => isRtl ? 'تصویری' : 'Video';
  String get search => isRtl ? 'جستجو' : 'Search';
  String get wallpaper => isRtl ? 'پس‌زمینه گفتگو' : 'Wallpaper';
  String get themes => isRtl ? 'تم‌ها' : 'Themes';
  String get security => isRtl ? 'Encryption & security' : 'Encryption & security';
  String get securityTab => isRtl ? 'امنیت' : 'Security';
  String get mediaTab => isRtl ? 'رسانه' : 'Media';
  String get filesTab => isRtl ? 'فایل‌ها' : 'Files';
  String get linksTab => isRtl ? 'لینک‌ها' : 'Links';
  String get noSharedMedia => isRtl ? 'هنوز رسانه‌ای نیست' : 'No media loaded in this chat yet';
  String get noSharedFiles => isRtl ? 'هنوز فایلی نیست' : 'No files loaded in this chat yet';
  String get noSharedLinks => isRtl ? 'هنوز لینکی نیست' : 'No links found in loaded messages';

  String get roomInfo => isRtl ? 'اطلاعات گفتگو' : 'Room info';
  String get members => isRtl ? 'اعضا' : 'Members';
  String get encrypted => isRtl ? 'رمزنگاری سرتاسری' : 'Encrypted';
  String get unencrypted => isRtl ? 'بدون رمزنگاری' : 'Not encrypted';
  String get roomId => isRtl ? 'شناسه گفتگو' : 'Room ID';
  String get syncConnected => isRtl ? 'متصل' : 'Connected';
  String get syncConnecting => isRtl ? 'در حال اتصال…' : 'Connecting…';
  String get syncReconnecting => isRtl ? 'در حال اتصال مجدد…' : 'Reconnecting…';
  String get syncError => isRtl ? 'خطای اتصال' : 'Sync error';
  String get syncConnectionLost => isRtl
      ? 'اتصال قطع شد. در حال اتصال مجدد…'
      : 'Connection lost. Reconnecting…';
  String get syncOffline => isRtl ? 'اتصال قطع شده است' : 'You are offline';
  String get syncOfflineQueued => isRtl
      ? 'آفلاین — پیام‌ها پس از اتصال ارسال می‌شوند'
      : 'Offline — messages will send when connected';

  /// Maps a sanitized sync error code (`offline`, `timeout`, `dns`, `tls`,
  /// `auth`, `server`, `connection`) to a short, friendly localized message.
  /// Never displays raw URLs or internal error strings.
  String friendlySyncError(String? errorCode) {
    final code = (errorCode ?? '').trim().toLowerCase();
    return switch (code) {
      'offline' || 'dns' => isRtl
          ? 'اتصال اینترنت برقرار نیست. در حال اتصال مجدد…'
          : 'No internet connection. Reconnecting…',
      'timeout' => isRtl
          ? 'پاسخ سرور طول کشید. در حال اتصال مجدد…'
          : 'Server took too long to respond. Reconnecting…',
      'tls' => isRtl
          ? 'اعتبار اتصال امن تأیید نشد.'
          : 'Secure connection could not be verified.',
      'auth' => isRtl
          ? 'نشست شما منقضی شده است. دوباره وارد شوید.'
          : 'Your session expired. Please sign in again.',
      'server' => isRtl
          ? 'سرور موقتاً در دسترس نیست. در حال تلاش مجدد…'
          : 'Server is temporarily unavailable. Retrying…',
      _ => syncConnectionLost,
    };
  }

  String get newChat => isRtl ? 'گفتگوی جدید (Cmd+N)' : 'New chat (Cmd+N)';
  String get tabDm => isRtl ? 'پیام مستقیم' : 'Direct';
  String get tabGroup => isRtl ? 'گروه' : 'Group';
  String get tabJoin => isRtl ? 'پیوستن' : 'Join';
  String get recipientLabel => isRtl ? 'نام کاربری یا آیدی ماتریکس' : 'Username or Matrix ID';
  String get groupNameLabel => isRtl ? 'نام گروه' : 'Group name';
  String get groupTopicLabel => isRtl ? 'توضیحات (اختیاری)' : 'Topic (optional)';
  String get inviteUsersLabel =>
      isRtl ? 'دعوت اعضا (جدا با کاما)' : 'Invite users (comma-separated)';
  String get roomAliasLabel => isRtl ? 'آدرس یا شناسه اتاق' : 'Room alias or ID';
  String get enableEncryption =>
      isRtl ? 'فعال‌سازی رمزنگاری سرتاسری (E2EE)' : 'Enable end-to-end encryption';
  String get create => isRtl ? 'ساختن' : 'Create';
  String get join => isRtl ? 'پیوستن' : 'Join';
  String get inviteBadge => isRtl ? 'دعوت' : 'INVITE';
  String get acceptInvite => isRtl ? 'پذیرش' : 'Accept';
  String get declineInvite => isRtl ? 'رد کردن' : 'Decline';
  String get invitePrompt =>
      isRtl ? 'شما به این گفتگو دعوت شده‌اید.' : 'You have been invited to join this chat.';

  String get settings => isRtl ? 'تنظیمات' : 'Settings';
  String get settingsShortcut => isRtl ? 'تنظیمات (Cmd+,)' : 'Settings (Cmd+,)';
  String get appearance => isRtl ? 'ظاهر' : 'Appearance';
  String get chatSettings => isRtl ? 'تنظیمات گفتگو' : 'Chat Settings';
  String get notifications => isRtl ? 'اعلان‌ها و صدا' : 'Notifications';
  String get privacySecurity => isRtl ? 'حریم خصوصی و امنیت' : 'Privacy & Security';
  String get callsSettings => isRtl ? 'تماس و ویدیو' : 'Calls & Video';
  String get dataStorage => isRtl ? 'داده‌ها و حافظه' : 'Data & Storage';
  String get languageLabel => isRtl ? 'زبان' : 'Language';
  String get aboutApp => isRtl ? 'درباره بی\u200cریسک' : 'About Brisk';
  String get back => isRtl ? 'بازگشت' : 'Back';
  String get close => isRtl ? 'بستن' : 'Close';
  String get fontSizeLabel => isRtl ? 'اندازه متن پیام' : 'Message text size';
  String get bubbleRadiusLabel => isRtl ? 'گردی گوشه حباب' : 'Bubble corner radius';
  String get compactRowsLabel => isRtl ? 'فهرست گفتگوی فشرده' : 'Compact chat list rows';
  String get animationsLabel => isRtl ? 'انیمیشن‌های رابط' : 'Interface animations';
  String get sendOnEnterLabel => isRtl ? 'ارسال با کلید Enter' : 'Send message with Enter';
  String get sendOnCmdEnterHint =>
      isRtl ? 'وقتی خاموش است، ارسال با Cmd+Enter انجام می‌شود.' : 'When off, press Cmd+Enter to send.';
  String get desktopNotificationsLabel => isRtl ? 'اعلان‌های دسکتاپ' : 'Desktop notifications';
  String get soundEffectsLabel => isRtl ? 'صداهای برنامه' : 'Message sound effects';
  String get clearCache => isRtl ? 'پاک‌سازی حافظه موقت رسانه' : 'Clear media cache';
  String get cacheCleared => isRtl ? 'حافظه موقت پاک شد' : 'Media cache cleared';
  String get checkTurnServer => isRtl ? 'بررسی سرور TURN' : 'Check TURN server';
  String get checkRtcSupport => isRtl ? 'بررسی پشتیبانی MatrixRTC' : 'Check MatrixRTC support';
  String get darkTheme => isRtl ? 'تم تیره' : 'Dark theme';
  String get lightTheme => isRtl ? 'تم روشن' : 'Light theme';
  String get languageToggle => isRtl ? 'English' : 'فارسی';

  String get destructiveTitle =>
      isRtl ? 'تأیید دستور حساس ادمین' : 'Confirm Destructive Admin Command';
  String get cancel => isRtl ? 'لغو' : 'Cancel';
  String get sendAnyway => isRtl ? 'بله، ارسال شود' : 'Send anyway';

  String get errorPinPermissionDenied => isRtl
      ? 'شما اجازه سنجاق کردن پیام در این گفتگو را ندارید.'
      : "You don't have permission to pin messages in this room.";
  String get errorPermissionDenied => isRtl
      ? 'شما اجازه انجام این کار را در این گفتگو ندارید.'
      : "You don't have permission to perform this action in this room.";
  String get errorFileTooLarge => isRtl
      ? 'حجم فایل بیشتر از حد مجاز سرور است.'
      : 'This file exceeds the server upload size limit.';
  String get errorRateLimited => isRtl
      ? 'درخواست‌های زیادی ارسال شده است. چند لحظه صبر کنید و دوباره تلاش کنید.'
      : 'Too many requests. Please wait a moment and try again.';
  String get errorEncryption => isRtl
      ? 'کلید رمزنگاری این پیام در این دستگاه در دسترس نیست.'
      : 'Encryption keys are unavailable on this device for this action.';
  String get errorServerUnavailable => isRtl
      ? 'سرور موقتاً در دسترس نیست. چند لحظه بعد دوباره تلاش کنید.'
      : 'The server is temporarily unavailable. Please try again shortly.';
  String get errorRoomNotFound => isRtl
      ? 'این گفتگو در حساب فعلی پیدا نشد.'
      : 'Conversation not found in this account.';
  String errorTimeout({required String action, bool queued = false}) {
    if (isRtl) {
      return queued
          ? 'اتصال به سرور بیش از حد طول کشید — در صف ارسال نگه داشته شد.'
          : 'اتصال به سرور بیش از حد طول کشید — دوباره تلاش کنید.';
    }
    return queued
        ? 'Connection timed out — could not $action. Kept in queue.'
        : 'Connection timed out — could not $action.';
  }

  String errorNetwork({required String action}) => isRtl
      ? 'مشکل در اتصال به سرور — دوباره تلاش کنید.'
      : 'Network issue — could not $action. Check your connection.';

  String errorGeneric({required String action}) => isRtl
      ? 'انجام عملیات ناموفق بود. دوباره تلاش کنید.'
      : 'Could not $action. Please try again.';

  String get moreReactions => isRtl ? 'واکنش‌های بیشتر' : 'More reactions';
  String get reactionsTitle => isRtl ? 'واکنش‌ها' : 'Reactions';
  String get reactionAll => isRtl ? 'همه' : 'All';
  String get noReactionSenders => isRtl
      ? 'جزئیات ارسال‌کنندگان در دسترس نیست.'
      : 'No sender details available.';
  String get youLabel => isRtl ? 'شما' : 'You';
  String get jumpToMessageUnavailable => isRtl
      ? 'این پیام در تاریخچه در دسترس نیست.'
      : 'This message is unavailable in the loaded history.';
  String get mentionSuggestionsTitle => isRtl ? 'اشاره به عضو' : 'Mention';
}
