import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/admin_commands.dart';
import '../core/localization.dart';
import '../core/theme.dart';
import '../core/wallpapers.dart';
import '../platform/notification_service.dart';
import '../platform/secure_storage.dart';
import '../platform/sound_service.dart';
import '../services/account_prefs_store.dart';
import '../services/app_lock_service.dart';
import '../services/app_update_service.dart';
import '../services/background_account_watcher.dart';
import '../services/call_history_store.dart';
import '../services/legacy_saved_messages_cleanup.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../services/presence_store.dart';
import '../services/rust_matrix_service.dart';
import '../services/saved_messages_helpers.dart';
import '../services/server_capabilities_service.dart';
import '../services/server_url_utils.dart';

enum AuthPhase { checking, loggedOut, loggingIn, loggedIn }

class AppController extends ChangeNotifier {
  AppController({
    required this.matrixService,
    required this.secureStorage,
    SoundService? soundService,
    NotificationService? notificationService,
    AppLockService? appLockService,
    CallHistoryStore? callHistoryStore,
    PresenceStore? presenceStore,
    AccountPrefsStore? accountPrefsStore,
    ServerCapabilitiesService? serverCapabilitiesService,
    ServerCapabilities? initialServerCapabilities,
    AppUpdateService? updateService,
    this.defaultHomeserverUrl = '',
    Future<String> Function()? storePathResolver,
    DateTime Function()? now,
    bool? enableFirstLoginPreferencesOverride,
  })  : soundService = soundService ?? SoundService(),
        notificationService = notificationService ?? NotificationService(),
        appLockService = appLockService ?? AppLockService(),
        callHistoryStore = callHistoryStore ?? CallHistoryStore(),
        presenceStore = presenceStore ?? PresenceStore(),
        accountPrefsStore = accountPrefsStore ?? AccountPrefsStore(),
        serverCapabilitiesService =
            serverCapabilitiesService ?? ServerCapabilitiesService(),
        serverCapabilities =
            initialServerCapabilities ?? ServerCapabilities.unknown,
        updateService = updateService ?? AppUpdateService(),
        _storePathResolver = storePathResolver,
        _clock = now ?? DateTime.now,
        _enableFirstLoginPreferencesOverride =
            enableFirstLoginPreferencesOverride {
    _backgroundWatcher = BackgroundAccountWatcher(onAlert: _handleBackgroundAlert);
    this.presenceStore.addListener(_onPresenceStoreChanged);
  }

  void _onPresenceStoreChanged() {
    typingNotifier.emit();
    _notifyTypingOnly();
  }

  late final BackgroundAccountWatcher _backgroundWatcher;

  final MatrixService matrixService;
  final SecureStorage secureStorage;
  final SoundService soundService;
  final NotificationService notificationService;
  final AppLockService appLockService;
  final CallHistoryStore callHistoryStore;
  final PresenceStore presenceStore;
  final AccountPrefsStore accountPrefsStore;
  final ServerCapabilitiesService serverCapabilitiesService;
  ServerCapabilities serverCapabilities;
  final AppUpdateService updateService;
  final String defaultHomeserverUrl;
  final Future<String> Function()? _storePathResolver;
  final DateTime Function() _clock;
  final bool? _enableFirstLoginPreferencesOverride;

  static const String kFirstLoginPrefsDoneKey = 'brisk_first_login_prefs_done_v1';

  bool get _shouldPromptFirstLoginPreferences {
    final override = _enableFirstLoginPreferencesOverride;
    if (override != null) return override;
    if (kIsWeb) return true;
    return !Platform.environment.containsKey('FLUTTER_TEST');
  }

  /// True only right after the user's first interactive sign-in/registration,
  /// until skipped or completed. Never shown on session restore or 2nd account.
  bool showFirstLoginPreferences = false;
  bool _firstLoginPrefsDone = false;
  bool _hasExplicitThemePref = false;

  /// Optional UI callback wired by Settings to open Privacy & Security →
  /// Encryption & Chat History directly.
  VoidCallback? onOpenEncryptionSettings;

  /// Optional cleanup hook invoked before switching accounts or logging out
  /// (e.g. wired by [BriskApp] to reset or terminate active calls).
  Future<void> Function()? onAccountChangedOrLogout;

  AuthPhase authPhase = AuthPhase.checking;
  SessionInfo? session;
  List<SessionInfo> accounts = const [];
  bool isAddingAccount = false;
  String? authError;

  final Map<String, int> _lastUnreadByRoom = {};
  final Map<String, String> _lastMarkedEventByRoom = {};
  final Map<String, DateTime> _lastMarkReadAttemptAtByRoom = {};
  static const Duration _markReadRetryCooldown = Duration(seconds: 2);
  static const Duration syncErrorGraceWindow = Duration(seconds: 8);
  DateTime? _syncErrorFirstSeenAt;
  Timer? _syncErrorGraceTimer;
  final Map<String, bool> _scrolledUpByRoom = {};
  final Set<String> _notifiedEventIds = {};
  final Map<String, ({String preview, DateTime at})> _recentRoomStreamNotifs = {};
  final Map<String, ({String preview, DateTime at})> _recentMsgStreamNotifs = {};
  static const int _maxNotifiedEventIds = 200;
  bool isWindowFocused = true;
  String? savedMessagesRoomId;
  bool isEnsuringSavedMessages = false;
  bool _legacySavedCleanupDone = false;
  final Map<String, List<String>> _savedTagsOverrides = {};
  String? activeSavedTagFilter;
  String? pendingJumpToEventId;
  int pendingJumpNonce = 0;

  Map<String, List<String>> get savedTagsOverrides =>
      Map<String, List<String>>.unmodifiable(_savedTagsOverrides);

  List<String> tagsForSavedMessage(ChatMessage msg) =>
      effectiveTagsForSavedMessage(msg, _savedTagsOverrides);

  Map<String, int> get savedTagCounts {
    final id = savedMessagesRoomId;
    if (id == null) return const {};
    final msgs = _messagesByRoom[id] ?? const <ChatMessage>[];
    return computeSavedTagCounts(msgs, _savedTagsOverrides);
  }

  List<String> get allSavedTags => savedTagCounts.keys.toList(growable: false);

  bool get showingSavedMessages => isSavedMessagesRoom(selectedRoomId);
  bool isSavedMessagesRoom(String? roomId) =>
      roomId != null &&
      savedMessagesRoomId != null &&
      roomId == savedMessagesRoomId;
  RoomSummary? get savedMessagesRoom =>
      savedMessagesRoomId == null ? null : _roomsById[savedMessagesRoomId!];
  BriskNotifSound notifSound = BriskNotifSound.chime;
  BriskRingtone callRingtone = BriskRingtone.warmMarimba;
  String appIconStyle = 'daylight';

  static const Set<String> _validAppIconStyles = {
    'daylight',
    'midnight',
    'cobalt',
    'slate',
    'ocean',
    'mono',
  };

  static const Map<String, String> _legacyAppIconMap = {
    'glass_light': 'daylight',
    'glass_dark': 'midnight',
    'azure': 'cobalt',
    'clear': 'daylight',
    'obsidian': 'slate',
    'aurora': 'ocean',
  };

  static String _normalizeAppIconStyle(String style) {
    final mapped = _legacyAppIconMap[style] ?? style;
    return _validAppIconStyles.contains(mapped) ? mapped : 'daylight';
  }

  static const MethodChannel _nativeAppChannel = MethodChannel('io.github.mirhajian.brisk/native');

  /// Scoped change notifiers so high-frequency sync, message, and typing ticks
  /// do not rebuild `MaterialApp` or unrelated subtrees.
  final ScopedChangeNotifier themeNotifier = ScopedChangeNotifier();
  final ScopedChangeNotifier roomsNotifier = ScopedChangeNotifier();
  final ScopedChangeNotifier timelineNotifier = ScopedChangeNotifier();
  final ScopedChangeNotifier typingNotifier = ScopedChangeNotifier();

  bool _chatListVisibleReported = false;
  (
    BriskThemePreset,
    BriskAccent,
    Brightness,
    bool,
    bool,
    AppLanguage,
    AuthPhase,
    bool,
  )? _lastThemeSnap;
  Object? _lastRoomsSnap;
  int _roomsVersion = 0;
  bool _timelineDirtyOnNotify = true;

  bool get useSdkTimeline => matrixService.useSdkTimeline;

  Future<void> setUseSdkTimeline(bool enabled) async {
    await matrixService.setUseSdkTimeline(enabled);
    notifyListeners();
  }

  Future<bool> getUseSdkTimeline() => matrixService.getUseSdkTimeline();

  /// Marks the initial chat list visible once, triggering Android
  /// `reportFullyDrawn()` and emitting `[BRISK_PERF] chat_list_visible`.
  void markChatListVisible() {
    if (_chatListVisibleReported) return;
    _chatListVisibleReported = true;
    debugPrint('[BRISK_PERF] chat_list_visible');
    unawaited(
      _nativeAppChannel.invokeMethod<bool>('reportFullyDrawn').catchError((_) => false),
    );
  }

  Future<void> setAppIconStyle(String style) async {
    final normalized = _normalizeAppIconStyle(style);
    if (appIconStyle == normalized) return;
    appIconStyle = normalized;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('app_icon_style', normalized)));
    try {
      await _nativeAppChannel.invokeMethod<bool>('setAppIcon', {'style': normalized});
    } catch (_) {}
  }

  SyncConnectionState syncState = SyncConnectionState.disconnected;

  /// Always returns a sanitized sync error code (`offline`, `timeout`, `dns`,
  /// `tls`, `auth`, `server`, `connection`) or `null` — never raw URLs or
  /// internal exception details.
  String? get syncError {
    final raw = matrixService.lastSyncError;
    if (raw == null || raw.trim().isEmpty) return null;
    return RustMatrixService.sanitizeSyncErrorCode(raw);
  }

  /// Friendly localized sync error text for UI banners and popovers.
  String get friendlySyncError => strings.friendlySyncError(syncError);

  /// Whether a persistent sync error banner should be shown in the UI.
  ///
  /// Transient failures stay silent during [syncErrorGraceWindow] (~8 seconds)
  /// so app switches, unlocks, and brief network handoffs never flash red
  /// error banners.
  bool get isSyncErrorBannerVisible {
    if (syncState != SyncConnectionState.error) return false;
    final firstAt = _syncErrorFirstSeenAt;
    if (firstAt == null) return false;
    return _clock().difference(firstAt) >= syncErrorGraceWindow;
  }

  /// Silently nudges the sync loop (e.g. on app resume, system wake, or
  /// network change) without flashing an error banner.
  Future<void> nudgeSilentReconnect({bool fromWakeOrResume = false}) async {
    if (_disposed || session == null || authPhase != AuthPhase.loggedIn) return;
    if (fromWakeOrResume) {
      _syncErrorFirstSeenAt = null;
      _syncErrorGraceTimer?.cancel();
      _syncErrorGraceTimer = null;
    }
    if (fromWakeOrResume ||
        syncState == SyncConnectionState.error ||
        syncState == SyncConnectionState.disconnected) {
      try {
        await matrixService.startSync();
      } catch (_) {
        // Sync stream handles retries quietly within the grace window.
      }
    }
  }

  List<RoomSummary> _allRooms = const [];
  final Map<String, List<ChatMessage>> _messagesByRoom = {};
  final Map<String, List<ChatMessage>> _optimisticByRoom = {};
  final Map<String, double?> _uploadProgressByLocalId = {};
  final Set<String> _cancelledUploadIds = {};
  final Map<String, List<RoomMember>> _membersByRoom = {};
  final Set<String> _loadingRooms = {};
  final Set<String> _loadedRooms = {};
  final Set<String> _loadingOlderRooms = {};
  final Map<String, int> _historyLimitByRoom = {};
  int _selectRoomGen = 0;
  final Map<String, String> _draftsByRoom = {};
  final Map<String, Uint8List> _mediaCache = {};
  final Map<String, Future<Uint8List?>> _inFlightMedia = {};
  final Map<String, DateTime> _failedMediaAt = {};
  final Map<String, Uint8List> _avatarCache = {};
  final Map<String, Future<Uint8List?>> _inFlightAvatars = {};
  final Map<String, DateTime> _failedAvatarAt = {};
  static const int _maxMediaCacheEntries = 48;
  static const int _maxAvatarCacheEntries = 96;
  static const int _maxFailedCacheEntries = 256;
  static const Duration _failedFetchCooldown = Duration(minutes: 2);
  final Set<String> _mutedRoomIds = {};
  final Set<String> _pinnedRoomIds = {};
  final Map<String, bool> _pendingPinOps = {};
  bool _pinsTagMigrated = false;
  bool _flushingPinOps = false;

  // Derived room caches (invalidated by _invalidateRoomDerivedCaches).
  List<RoomSummary>? _filteredRoomsCache;
  Map<String, RoomSummary>? _roomsByIdCache;
  Map<ChatFolder, int>? _unreadByFolderCache;
  int? _totalUnreadCache;
  bool? _hasAdminRoomCache;
  final Set<ChatFolder> visibleFolders = {
    ChatFolder.all,
    ChatFolder.dms,
    ChatFolder.unread,
    ChatFolder.groups,
    ChatFolder.admin,
  };
  final List<PendingOutgoing> _pendingQueue = [];

  MyProfile? myProfile;
  EncryptionStatus? encryptionStatus;

  String? selectedRoomId;
  ChatFolder activeFolder = ChatFolder.all;
  RightPanelMode rightPanelMode = RightPanelMode.expressions;
  String searchQuery = '';
  String inChatSearchQuery = '';
  bool showInChatSearch = false;
  bool showInfoPanel = true;
  bool adminConsoleMode = true;
  bool adminBotThread = false;
  final Map<String, int> _lastSeenBotTsByRoom = {};
  bool isUploading = false;
  bool isUpdating = false;
  bool isSwitchingAccount = false;
  int _accountGen = 0;
  String? sendError;
  final Map<String, _AccountCacheSnapshot> _accountCaches = {};
  final Map<String, MyProfile> _profilesByAccount = {};

  MyProfile? profileForAccount(String userId) {
    if (session?.userId == userId && myProfile != null) return myProfile;
    return _profilesByAccount[userId] ?? _accountCaches[userId]?.myProfile;
  }

  void setAdminConsoleMode(bool value) {
    if (adminConsoleMode == value) return;
    adminConsoleMode = value;
    notifyListeners();
  }

  void setAdminBotThread(bool value) {
    if (adminBotThread == value) return;
    adminBotThread = value;
    notifyListeners();
  }

  int lastSeenBotTsForRoom(String roomId) => _lastSeenBotTsByRoom[roomId] ?? 0;

  void markBotThreadSeen(String roomId, int timestampMs) {
    if ((_lastSeenBotTsByRoom[roomId] ?? 0) < timestampMs) {
      _lastSeenBotTsByRoom[roomId] = timestampMs;
    }
  }

  ChatMessage? replyingTo;
  ChatMessage? editingMessage;

  Brightness brightness = Brightness.light;
  BriskThemePreset themePreset = BriskThemePreset.dayCrisp;
  BriskAccent accent = BriskAccent.azure;
  ChatWallpaper wallpaper = ChatWallpaper.aurora;
  ChatColorMode chatColorMode = ChatColorMode.colorful;
  AppSidebarSection sidebarSection = AppSidebarSection.chats;
  bool useSystemTheme = false;
  AppLanguage language = AppLanguage.en;
  double sidebarWidth = 304.0;
  double messageFontSize = 13.5;
  double bubbleRadius = 16.0;
  bool compactRows = false;
  bool animationsEnabled = true;
  bool sendOnEnter = true;
  bool notificationsEnabled = true;
  bool soundEnabled = true;

  static const double minSidebarWidth = 240.0;
  static const double maxSidebarWidth = 420.0;
  static const double defaultSidebarWidth = 304.0;

  int get mediaCacheCount => _mediaCache.length;
  CacheUsage cacheUsage = CacheUsage.empty;
  bool isLoadingCacheUsage = false;

  void clearMediaCache() {
    if (_mediaCache.isEmpty && _failedMediaAt.isEmpty) return;
    _mediaCache.clear();
    _failedMediaAt.clear();
    notifyListeners();
  }

  Future<CacheUsage> refreshCacheUsage() async {
    if (session == null) {
      cacheUsage = CacheUsage.empty;
      notifyListeners();
      return cacheUsage;
    }
    isLoadingCacheUsage = true;
    notifyListeners();
    try {
      cacheUsage = await matrixService.getCacheUsage();
      return cacheUsage;
    } catch (_) {
      return cacheUsage;
    } finally {
      isLoadingCacheUsage = false;
      notifyListeners();
    }
  }

  Future<CacheUsage> updateCachePolicy({
    required int maxCacheSizeMb,
    required int expiryDays,
  }) async {
    cacheUsage = await matrixService.setCachePolicy(
      maxCacheSizeMb: maxCacheSizeMb,
      expiryDays: expiryDays,
    );
    notifyListeners();
    return cacheUsage;
  }

  Future<CacheUsage> clearDiskCache({
    bool clearMedia = true,
    bool clearMessages = false,
    String? roomId,
  }) async {
    if (clearMedia) {
      _mediaCache.clear();
      _failedMediaAt.clear();
      if (roomId == null) {
        _avatarCache.clear();
        _failedAvatarAt.clear();
      }
    }
    cacheUsage = await matrixService.clearCache(
      clearMedia: clearMedia,
      clearMessages: clearMessages,
      roomId: roomId,
    );
    notifyListeners();
    return cacheUsage;
  }

  RoomSummary? roomById(String roomId) => _roomsById[roomId];

  /// Safely deletes an account's isolated SQLite store directory only when it
  /// resides directly inside [supportDir] AND belongs to [userId] (verified via
  /// `.owner` marker or exact `matrix_store_<safeUserId>` directory basename).
  static Future<bool> deleteAccountStoreDirectory(
    String userId,
    String storePath, {
    Directory? supportDir,
  }) async {
    if (userId.isEmpty || storePath.isEmpty) return false;
    try {
      final base = supportDir ?? await getApplicationSupportDirectory();
      final target = Directory(storePath);
      if (!await target.exists()) return false;

      final resolvedBase = base.resolveSymbolicLinksSync();
      final resolvedTarget = target.resolveSymbolicLinksSync();
      final sep = Platform.pathSeparator;
      final expectedParent = resolvedBase.replaceAll(RegExp(r'[/\\]+$'), '');
      final lastSep = resolvedTarget.lastIndexOf(sep);
      if (lastSep <= 0) return false;
      final actualParent =
          resolvedTarget.substring(0, lastSep).replaceAll(RegExp(r'[/\\]+$'), '');
      if (actualParent != expectedParent) return false;

      final basename = resolvedTarget.substring(lastSep + 1);
      final safe = userId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final expectedName = 'matrix_store_$safe';
      final ownerFile = File('$resolvedTarget$sep.owner');
      String? recordedOwner;
      if (await ownerFile.exists()) {
        final raw = (await ownerFile.readAsString()).trim();
        if (raw.isNotEmpty) recordedOwner = raw;
      }

      if (recordedOwner != null && recordedOwner != userId) return false;
      if (recordedOwner == null && basename != expectedName) return false;

      await target.delete(recursive: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _purgeNativeNotificationAttachments() async {
    if (kIsWeb || !Platform.isMacOS) return;
    try {
      await const MethodChannel('io.github.mirhajian.brisk/native')
          .invokeMethod<bool>('clearNotificationAttachments');
    } catch (_) {}
  }

  final FocusNode chatSearchFocusNode = FocusNode();

  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()]+');

  void _invalidateRoomDerivedCaches() {
    _filteredRoomsCache = null;
    _roomsByIdCache = null;
    _unreadByFolderCache = null;
    _totalUnreadCache = null;
    _hasAdminRoomCache = null;
    _roomsVersion++;
  }

  void _setAllRooms(List<RoomSummary> rooms) {
    _allRooms = rooms;
    _invalidateRoomDerivedCaches();
  }

  void _onMessagesMutated() {
    _timelineDirtyOnNotify = true;
    if (searchQuery.trim().isNotEmpty) {
      _invalidateRoomDerivedCaches();
    }
  }

  Map<String, RoomSummary> get _roomsById {
    final existing = _roomsByIdCache;
    if (existing != null) return existing;
    final map = <String, RoomSummary>{
      for (final r in _allRooms) r.id: r,
    };
    _roomsByIdCache = map;
    return map;
  }

  void _ensureFolderMetricsCache() {
    if (_unreadByFolderCache != null) return;
    final counts = <ChatFolder, int>{
      ChatFolder.all: 0,
      ChatFolder.unread: 0,
      ChatFolder.dms: 0,
      ChatFolder.groups: 0,
      ChatFolder.admin: 0,
    };
    var hasAdmin = false;
    var totalUnread = 0;
    for (final r in _allRooms) {
      if (r.isAdminRoom) hasAdmin = true;
      final unread = r.unreadCount;
      if (unread <= 0 || isMuted(r.id)) continue;
      totalUnread += unread;
      counts[ChatFolder.all] = counts[ChatFolder.all]! + unread;
      counts[ChatFolder.unread] = counts[ChatFolder.unread]! + unread;
      if (r.isDirect) {
        counts[ChatFolder.dms] = counts[ChatFolder.dms]! + unread;
      } else if (r.isAdminRoom) {
        counts[ChatFolder.admin] = counts[ChatFolder.admin]! + unread;
      } else {
        counts[ChatFolder.groups] = counts[ChatFolder.groups]! + unread;
      }
    }
    _unreadByFolderCache = counts;
    _totalUnreadCache = totalUnread;
    _hasAdminRoomCache = hasAdmin;
  }

  int get totalUnreadCount {
    _ensureFolderMetricsCache();
    return _totalUnreadCache!;
  }

  List<ChatMessage> get sharedMediaMessages => currentMessages
      .where((m) => m.mediaKind == 'image' && m.mediaSourceJson != null)
      .toList();

  List<ChatMessage> get sharedFileMessages => currentMessages
      .where((m) => m.mediaKind != null && m.mediaKind != 'image')
      .toList();

  List<({ChatMessage message, String url})> get sharedLinkItems {
    final results = <({ChatMessage message, String url})>[];
    for (final m in currentMessages.reversed) {
      for (final match in _urlRegex.allMatches(m.body)) {
        final url = match.group(0);
        if (url != null) results.add((message: m, url: url));
      }
    }
    return results;
  }

  AppStrings get strings => AppStrings(language);

  StreamSubscription<SyncConnectionState>? _syncSub;
  StreamSubscription<List<RoomSummary>>? _roomsSub;
  StreamSubscription<List<ChatMessage>>? _msgSub;
  StreamSubscription<TypingUpdateEvent>? _typingSub;
  StreamSubscription<PresenceUpdateEvent>? _presenceSub;
  StreamSubscription<SendQueueEvent>? _sendQueueSub;
  Timer? _typingTimer;
  String? _typingRoomId;
  DateTime? _lastTypingSentAt;
  bool _presenceEndpointUnsupported = false;
  final Map<String, DateTime> _lastPresenceFetchAt = {};

  bool get hasAdminRoom {
    _ensureFolderMetricsCache();
    return _hasAdminRoomCache!;
  }

  List<UserDirectoryEntry> userSearchResults = const [];
  bool isSearchingUsers = false;
  int _userSearchGen = 0;

  void Function(List<String> paths, double? dropYFraction)? onNativeFilesDropped;
  final ValueNotifier<({bool visible, int count, bool hasMedia, double? dropYFraction})>
      dragOverlayState =
      ValueNotifier((visible: false, count: 0, hasMedia: true, dropYFraction: null));

  List<RoomSummary> get allRooms => _allRooms;

  List<RoomSummary> get filteredRooms {
    final cached = _filteredRoomsCache;
    if (cached != null) return cached;

    final q = searchQuery.trim().toLowerCase();
    final filtered = _allRooms.where((r) {
      if (savedMessagesRoomId != null && r.id == savedMessagesRoomId) {
        return false;
      }
      if (q.isNotEmpty) {
        final inRoomMeta = r.displayName.toLowerCase().contains(q) ||
            r.lastMessage.toLowerCase().contains(q) ||
            (r.canonicalAlias?.toLowerCase().contains(q) ?? false);
        final inLocalMsgs = (_messagesByRoom[r.id] ?? const []).any(
          (m) => m.body.toLowerCase().contains(q),
        );
        if (!inRoomMeta && !inLocalMsgs) return false;
      }
      return switch (activeFolder) {
        ChatFolder.all => true,
        ChatFolder.unread => r.unreadCount > 0,
        ChatFolder.dms => r.isDirect,
        ChatFolder.groups => !r.isDirect && !r.isAdminRoom,
        ChatFolder.admin => r.isAdminRoom,
      };
    }).toList();

    filtered.sort((a, b) {
      if (a.isAdminRoom != b.isAdminRoom) return a.isAdminRoom ? -1 : 1;
      final aPin = isRoomPinned(a);
      final bPin = isRoomPinned(b);
      if (aPin != bPin) return aPin ? -1 : 1;
      if (aPin && bPin) {
        final ao = a.pinOrder;
        final bo = b.pinOrder;
        if (ao != null && bo != null && ao != bo) {
          return ao.compareTo(bo);
        }
        if (ao != null && bo == null) return -1;
        if (ao == null && bo != null) return 1;
      }
      if (a.isInvite != b.isInvite) return a.isInvite ? -1 : 1;
      return (b.lastTimestampMs ?? 0).compareTo(a.lastTimestampMs ?? 0);
    });
    final unmodifiable = List<RoomSummary>.unmodifiable(filtered);
    _filteredRoomsCache = unmodifiable;
    return unmodifiable;
  }

  RoomSummary? get selectedRoom {
    final id = selectedRoomId;
    if (id == null) return null;
    return _roomsById[id];
  }

  bool get isLoadingCurrentRoom {
    final id = selectedRoomId;
    if (id == null) return false;
    return _loadingRooms.contains(id) && !_loadedRooms.contains(id);
  }

  bool get isLoadingOlderMessages {
    final id = selectedRoomId;
    if (id == null) return false;
    return _loadingOlderRooms.contains(id);
  }

  Future<int> loadOlderMessages([String? roomId]) async {
    final target = roomId ?? selectedRoomId;
    if (target == null || _loadingOlderRooms.contains(target)) return 0;
    final prevCount = _messagesByRoom[target]?.length ?? 0;
    final nextLimit = ((_historyLimitByRoom[target] ?? 120) + 120).clamp(120, 500);
    _historyLimitByRoom[target] = nextLimit;
    _loadingOlderRooms.add(target);
    notifyListeners();
    try {
      if (matrixService.useSdkTimeline) {
        await matrixService.paginateSdkTimelineBackwards(target, limit: 120);
      }
      final msgs = await matrixService.loadMessages(target, limit: nextLimit);
      _messagesByRoom[target] = msgs;
      _onMessagesMutated();
      _loadedRooms.add(target);
      return (msgs.length - prevCount).clamp(0, 500);
    } catch (_) {
      return 0;
    } finally {
      _loadingOlderRooms.remove(target);
      notifyListeners();
    }
  }

  List<ChatMessage> get currentMessages {
    final id = selectedRoomId;
    if (id == null) return const [];
    final server = _messagesByRoom[id] ?? const [];
    final optimistic = _optimisticByRoom[id] ?? const [];
    final List<ChatMessage> combined;
    if (optimistic.isEmpty) {
      combined = server;
    } else {
      final serverIds = <String>{for (final m in server) m.id};
      final deduped = optimistic.where((m) => !serverIds.contains(m.id));
      combined = <ChatMessage>[...server, ...deduped];
    }
    final q = inChatSearchQuery.trim().toLowerCase();
    if (q.isEmpty) return combined;
    return combined.where((m) => m.body.toLowerCase().contains(q)).toList();
  }

  List<RoomMember> get currentMembers {
    final id = selectedRoomId;
    if (id == null) return const [];
    return _membersByRoom[id] ?? const [];
  }

  List<PendingOutgoing> get currentPending => selectedRoomId == null
      ? const []
      : _pendingQueue.where((p) => p.roomId == selectedRoomId).toList();

  ChatMessage? findMessageById(String roomId, String eventId) {
    for (final m in _messagesByRoom[roomId] ?? const []) {
      if (m.id == eventId) return m;
    }
    return null;
  }

  bool isMuted(String roomId) => _mutedRoomIds.contains(roomId);

  bool isRoomPinned(RoomSummary room) {
    final override = _pendingPinOps[room.id];
    if (override != null) return override;
    if (!_pinsTagMigrated && _pinnedRoomIds.contains(room.id)) return true;
    return room.isPinned;
  }

  static bool _isPermanentPinError(Object error) {
    final s = error.toString().toLowerCase();
    return s.contains('m_forbidden') ||
        s.contains('m_not_found') ||
        s.contains('room not found') ||
        s.contains('403') ||
        s.contains('404');
  }

  Future<void> _setPendingPinOp(String roomId, bool pinned) async {
    _pendingPinOps[roomId] = pinned;
    final userId = session?.userId;
    if (userId != null) {
      await accountPrefsStore.savePendingPinOps(userId, _pendingPinOps);
    }
  }

  Future<void> _clearPendingPinOp(String roomId) async {
    if (_pendingPinOps.remove(roomId) == null) return;
    final userId = session?.userId;
    if (userId != null) {
      await accountPrefsStore.savePendingPinOps(userId, _pendingPinOps);
    }
  }

  /// One-time copy-not-delete migration of local `pinned_rooms` to Matrix `m.tag`.
  /// Never deletes `pinned_rooms` or legacy global keys.
  Future<void> _migrateLocalPinsToServerIfNeeded(List<RoomSummary> rooms) async {
    final userId = session?.userId;
    if (userId == null || _pinsTagMigrated) return;
    if (_pinnedRoomIds.isEmpty) {
      _pinsTagMigrated = true;
      await accountPrefsStore.savePinsTagMigrated(userId, true);
      return;
    }

    final roomIdsPresent = rooms.map((r) => r.id).toSet();
    final serverPinned = rooms.where((r) => r.isPinned).map((r) => r.id).toSet();
    var added = false;
    for (final localPinId in _pinnedRoomIds) {
      if (roomIdsPresent.contains(localPinId) && !serverPinned.contains(localPinId)) {
        _pendingPinOps.putIfAbsent(localPinId, () => true);
        added = true;
      }
    }
    if (added) {
      _filteredRoomsCache = null;
      await accountPrefsStore.savePendingPinOps(userId, _pendingPinOps);
      _pinsTagMigrated = true;
      await accountPrefsStore.savePinsTagMigrated(userId, true);
      notifyListeners();
      unawaited(_flushPendingPinOps());
    } else {
      _pinsTagMigrated = true;
      await accountPrefsStore.savePinsTagMigrated(userId, true);
    }
  }

  Future<void> _flushPendingPinOps() async {
    if (_flushingPinOps || _pendingPinOps.isEmpty || session == null) return;
    final activeUid = session!.userId;
    _flushingPinOps = true;
    try {
      final entries = _pendingPinOps.entries.toList();
      for (final entry in entries) {
        if (session?.userId != activeUid) break;
        final roomId = entry.key;
        final pinned = entry.value;
        try {
          await matrixService.setRoomPinned(
            roomId: roomId,
            pinned: pinned,
            order: pinned ? 0.5 : null,
          );
          if (session?.userId == activeUid) {
            await _clearPendingPinOp(roomId);
          }
        } catch (e) {
          if (_isPermanentPinError(e)) {
            if (session?.userId == activeUid) {
              await _clearPendingPinOp(roomId);
              sendError = _friendlyError(e, action: 'update pin');
              _filteredRoomsCache = null;
              notifyListeners();
            }
          }
          // Transient/offline errors stay queued in _pendingPinOps for next sync reconnect.
        }
      }
    } finally {
      _flushingPinOps = false;
    }
  }

  Future<void> togglePinRoom(String roomId) async {
    final room = _roomsById[roomId];
    final currentlyPinned = room != null
        ? isRoomPinned(room)
        : (_pendingPinOps[roomId] ?? false);
    final nextPinned = !currentlyPinned;
    await _setPendingPinOp(roomId, nextPinned);
    _filteredRoomsCache = null;
    notifyListeners();
    try {
      await matrixService.setRoomPinned(
        roomId: roomId,
        pinned: nextPinned,
        order: nextPinned ? 0.5 : null,
      );
      await _clearPendingPinOp(roomId);
    } catch (e) {
      if (_isPermanentPinError(e)) {
        await _clearPendingPinOp(roomId);
        sendError = _friendlyError(e, action: 'update pin');
      }
      // Transient/offline errors remain persisted in _pendingPinOps until reconnect.
      _filteredRoomsCache = null;
      notifyListeners();
    }
  }

  bool isTimelineVisible = true;

  void setTimelineVisible(bool visible) {
    if (isTimelineVisible == visible) return;
    isTimelineVisible = visible;
    if (visible) {
      markSelectedRoomReadIfVisible();
    }
  }

  bool isTimelineScrolledUp(String roomId) => _scrolledUpByRoom[roomId] ?? false;

  void setTimelineScrolledUp(String roomId, bool scrolledUp) {
    final prev = _scrolledUpByRoom[roomId] ?? false;
    if (prev == scrolledUp) return;
    if (scrolledUp) {
      _scrolledUpByRoom[roomId] = true;
    } else {
      _scrolledUpByRoom.remove(roomId);
      markSelectedRoomReadIfVisible();
    }
  }

  bool isRoomActivelyVisible(String roomId) =>
      isWindowFocused &&
      !appLockService.isLocked &&
      isTimelineVisible &&
      sidebarSection == AppSidebarSection.chats &&
      selectedRoomId == roomId &&
      !isTimelineScrolledUp(roomId);

  void _announceOwnPresence(String state, {String? statusMsg}) {
    if (session == null || _presenceEndpointUnsupported) return;
    final effectiveState =
        presenceStore.lastSeenPrivacy == LastSeenPrivacy.nobody
            ? 'offline'
            : state;
    unawaited(
      matrixService
          .setMyPresence(state: effectiveState, statusMsg: statusMsg)
          .catchError((Object e) {
        if (_isPresenceUnsupportedError(e)) {
          _presenceEndpointUnsupported = true;
          if (serverCapabilities.supportsPresence != false) {
            serverCapabilities = serverCapabilities.copyWith(
              supportsPresence: false,
            );
            notifyListeners();
          }
        }
      }),
    );
  }

  static bool _isPresenceUnsupportedError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('m_unrecognized') ||
        s.contains('403') ||
        s.contains('404') ||
        s.contains('405') ||
        s.contains('501');
  }

  void _stopTyping({String? roomId}) {
    final target = roomId ?? _typingRoomId;
    _typingTimer?.cancel();
    _typingTimer = null;
    if (target == null) return;
    if (_typingRoomId == target) {
      _typingRoomId = null;
      _lastTypingSentAt = null;
    }
    unawaited(
      matrixService.sendTyping(roomId: target, typing: false).catchError((_) {}),
    );
  }

  void setWindowFocused(bool focused) {
    if (isWindowFocused == focused) return;
    isWindowFocused = focused;
    if (!focused) {
      _stopTyping();
      _announceOwnPresence('unavailable');
    } else {
      _announceOwnPresence('online');
      markSelectedRoomReadIfVisible();
    }
    notifyListeners();
  }

  Future<void> _cleanupLegacySavedMessagesIfVerified(String roomId) async {
    if (_legacySavedCleanupDone || roomId.isEmpty) return;
    _legacySavedCleanupDone = true;
    await deleteLegacyLocalSavedMessagesFiles();
  }

  Future<void> refreshSavedMessagesRoomId() async {
    if (session == null) return;
    final gen = _accountGen;
    try {
      final id = await matrixService.getSavedMessagesRoomId();
      if (gen != _accountGen || id == null || id.isEmpty) return;
      if (savedMessagesRoomId != id) {
        savedMessagesRoomId = id;
        _filteredRoomsCache = null;
        notifyListeners();
      }
      await _cleanupLegacySavedMessagesIfVerified(id);
    } catch (_) {}
  }

  Future<String?> ensureSavedMessagesRoom() async {
    if (session == null) return null;
    if (savedMessagesRoomId != null && savedMessagesRoomId!.isNotEmpty) {
      return savedMessagesRoomId;
    }
    if (isEnsuringSavedMessages) return savedMessagesRoomId;
    final gen = _accountGen;
    isEnsuringSavedMessages = true;
    notifyListeners();
    try {
      final id = await matrixService.ensureSavedMessagesRoom();
      if (gen != _accountGen) return null;
      savedMessagesRoomId = id;
      _filteredRoomsCache = null;
      await _cleanupLegacySavedMessagesIfVerified(id);
      return id;
    } catch (e) {
      if (gen == _accountGen) {
        sendError = _friendlyError(e, action: 'open Saved Messages');
      }
      return null;
    } finally {
      if (gen == _accountGen) {
        isEnsuringSavedMessages = false;
        notifyListeners();
      }
    }
  }

  Future<bool> openSavedMessages() async {
    final id = await ensureSavedMessagesRoom();
    if (id == null || id.isEmpty) return false;
    await selectRoom(id);
    return true;
  }

  Future<void> saveMessageToSavedMessages({
    required RoomSummary room,
    required ChatMessage message,
  }) async {
    final id = await ensureSavedMessagesRoom();
    if (id == null || id.isEmpty) return;
    final senderLabel = message.senderName.isNotEmpty
        ? message.senderName
        : message.senderId.split(':').first.replaceFirst('@', '');
    await matrixService.forwardMessage(
      targetRoomId: id,
      body: message.body.isNotEmpty
          ? message.body
          : (message.mediaFilename ?? ''),
      sourceSender: senderLabel,
      sourceRoom: room.displayName,
      mediaKind: message.mediaKind,
      mediaFilename: message.mediaFilename,
      mediaSourceJson: message.mediaSourceJson,
    );
  }

  Future<void> saveMessagesToSavedMessages({
    required RoomSummary room,
    required List<ChatMessage> messages,
  }) async {
    if (messages.isEmpty) return;
    for (final m in messages) {
      await saveMessageToSavedMessages(room: room, message: m);
    }
  }

  Future<void> refreshSavedMessageTags({String? roomId}) async {
    final targetId = roomId ?? savedMessagesRoomId;
    if (session == null || targetId == null || targetId.isEmpty) return;
    final gen = _accountGen;
    try {
      final loaded = await matrixService.loadSavedMessageTags(targetId);
      if (gen != _accountGen || savedMessagesRoomId != targetId) return;
      _savedTagsOverrides
        ..clear()
        ..addAll(loaded);
      notifyListeners();
    } catch (_) {}
  }

  Future<bool> updateSavedMessageTags(
    String eventId,
    List<String> tags,
  ) async {
    final roomId = savedMessagesRoomId;
    if (session == null || roomId == null || roomId.isEmpty || eventId.isEmpty) {
      return false;
    }
    final normalized = normalizeSavedTags(tags);
    final hadPrev = _savedTagsOverrides.containsKey(eventId);
    final prev = _savedTagsOverrides[eventId];
    final gen = _accountGen;
    _savedTagsOverrides[eventId] = List<String>.unmodifiable(normalized);
    if (activeSavedTagFilter != null &&
        !savedTagCounts.containsKey(activeSavedTagFilter)) {
      activeSavedTagFilter = null;
    }
    notifyListeners();
    try {
      final saved = await matrixService.setSavedMessageTags(
        roomId: roomId,
        targetEventId: eventId,
        tags: normalized,
      );
      if (gen != _accountGen || savedMessagesRoomId != roomId) return false;
      _savedTagsOverrides[eventId] = List<String>.unmodifiable(saved);
      notifyListeners();
      return true;
    } catch (e) {
      if (gen == _accountGen) {
        if (hadPrev && prev != null) {
          _savedTagsOverrides[eventId] = prev;
        } else {
          _savedTagsOverrides.remove(eventId);
        }
        sendError = _friendlyError(e, action: 'update message tags');
        notifyListeners();
      }
      return false;
    }
  }

  void setSavedTagFilter(String? tag) {
    final normalized = tag == null ? null : normalizeSavedTag(tag);
    final next = (normalized == null || normalized.isEmpty) ? null : normalized;
    if (activeSavedTagFilter == next) return;
    activeSavedTagFilter = next;
    notifyListeners();
  }

  void clearSavedTagFilter() {
    if (activeSavedTagFilter == null) return;
    activeSavedTagFilter = null;
    notifyListeners();
  }

  void requestJumpToEvent(String eventId) {
    if (eventId.isEmpty) return;
    // Clear tag filter so the target message is guaranteed to be in the timeline.
    if (showingSavedMessages && activeSavedTagFilter != null) {
      activeSavedTagFilter = null;
    }
    pendingJumpToEventId = eventId;
    pendingJumpNonce++;
    notifyListeners();
  }

  void consumePendingJumpToEvent() {
    pendingJumpToEventId = null;
  }

  void markSelectedRoomReadIfVisible() {
    final roomId = selectedRoomId;
    if (roomId == null) return;
    _triggerMarkRoomRead(roomId, _messagesByRoom[roomId]);
  }

  void _markLatestReadIfVisible(String roomId, List<ChatMessage> msgs) {
    _triggerMarkRoomRead(roomId, msgs);
  }

  void _triggerMarkRoomRead(String roomId, List<ChatMessage>? msgs) {
    if (!isRoomActivelyVisible(roomId)) return;
    final room = _roomsById[roomId];
    if (room?.isInvite == true) return;
    final hasUnread = (room?.unreadCount ?? 0) > 0;

    String? targetEventId;
    if (msgs != null && msgs.isNotEmpty) {
      for (var i = msgs.length - 1; i >= 0; i--) {
        if (!msgs[i].id.startsWith('local-')) {
          targetEventId = msgs[i].id;
          break;
        }
      }
    }

    if (targetEventId == null && !hasUnread) return;
    final effectiveEventId = targetEventId ?? '';

    final now = _clock();
    final sameTarget = _lastMarkedEventByRoom[roomId] == effectiveEventId;
    if (!hasUnread && effectiveEventId.isNotEmpty && sameTarget) {
      return;
    }
    if (hasUnread && sameTarget) {
      final lastAttempt = _lastMarkReadAttemptAtByRoom[roomId];
      if (lastAttempt != null &&
          now.difference(lastAttempt) < _markReadRetryCooldown) {
        return;
      }
    }

    _lastMarkReadAttemptAtByRoom[roomId] = now;
    _lastMarkedEventByRoom[roomId] = effectiveEventId;

    final gen = _accountGen;
    unawaited(
      matrixService
          .markRead(roomId: roomId, eventId: effectiveEventId)
          .then((_) async {
        if (_disposed || gen != _accountGen) return;
        if (hasUnread) {
          // Optimistically zero the local unread badge immediately so leaving
          // the chat before the 20s /v3/sync response never shows a stale count.
          final idx = _allRooms.indexWhere((r) => r.id == roomId);
          if (idx != -1 && _allRooms[idx].unreadCount > 0) {
            final updated = List<RoomSummary>.from(_allRooms);
            updated[idx] = _allRooms[idx].copyWith(unreadCount: 0);
            _setAllRooms(updated);
            notifyListeners();
          }
          final nextRooms =
              await matrixService.loadRooms().catchError((_) => _allRooms);
          if (_disposed || gen != _accountGen) return;
          if (!_roomsListEqual(_allRooms, nextRooms)) {
            _setAllRooms(nextRooms);
            notifyListeners();
          }
        }
      }).catchError((_) {
        // Clear latches on failure so reopening or retrying immediately retries.
        _lastMarkedEventByRoom.remove(roomId);
        _lastMarkReadAttemptAtByRoom.remove(roomId);
      }),
    );
  }

  Future<void> markRoomRead(String roomId) async {
    final msgs = _messagesByRoom[roomId];
    String eventId = '';
    if (msgs != null && msgs.isNotEmpty) {
      for (var i = msgs.length - 1; i >= 0; i--) {
        if (!msgs[i].id.startsWith('local-')) {
          eventId = msgs[i].id;
          break;
        }
      }
    } else {
      final loaded = await matrixService
          .loadMessages(roomId, limit: 1)
          .catchError((_) => <ChatMessage>[]);
      if (loaded.isNotEmpty && !loaded.last.id.startsWith('local-')) {
        eventId = loaded.last.id;
      }
    }
    try {
      await matrixService.markRead(roomId: roomId, eventId: eventId);
      if (eventId.isNotEmpty) {
        _lastMarkedEventByRoom[roomId] = eventId;
      }
    } catch (_) {
      _lastMarkedEventByRoom.remove(roomId);
      _lastMarkReadAttemptAtByRoom.remove(roomId);
    }
    final nextRooms = await matrixService.loadRooms().catchError((_) => _allRooms);
    if (_roomsListEqual(_allRooms, nextRooms)) return;
    _setAllRooms(nextRooms);
    notifyListeners();
  }

  Future<void> leaveRoom(String roomId) async {
    await matrixService.declineInvite(roomId);
    _setAllRooms(await matrixService.loadRooms());
    _messagesByRoom.remove(roomId);
    _onMessagesMutated();
    _membersByRoom.remove(roomId);
    _draftsByRoom.remove(roomId);
    if (selectedRoomId == roomId) {
      selectedRoomId = filteredRooms.isNotEmpty ? filteredRooms.first.id : null;
    }
    notifyListeners();
  }

  Future<void> toggleMute(String roomId) async {
    if (_mutedRoomIds.contains(roomId)) {
      _mutedRoomIds.remove(roomId);
    } else {
      _mutedRoomIds.add(roomId);
    }
    _unreadByFolderCache = null;
    _totalUnreadCache = null;
    notifyListeners();
    final userId = session?.userId;
    if (userId != null) {
      await accountPrefsStore.saveMutedRooms(userId, _mutedRoomIds);
    }
  }

  String draftFor(String roomId) => _draftsByRoom[roomId] ?? '';

  void updateDraft(String roomId, String text) {
    _draftsByRoom[roomId] = text;
    if (text.trim().isNotEmpty) {
      final now = DateTime.now();
      final shouldKeepAlive = _typingRoomId != roomId ||
          _lastTypingSentAt == null ||
          now.difference(_lastTypingSentAt!) >= const Duration(seconds: 4);
      _typingTimer?.cancel();
      _typingRoomId = roomId;
      if (shouldKeepAlive) {
        _lastTypingSentAt = now;
        unawaited(
          matrixService.sendTyping(roomId: roomId, typing: true).catchError((_) {}),
        );
      }
      _typingTimer = Timer(const Duration(seconds: 4), () {
        if (_typingRoomId == roomId) {
          _typingRoomId = null;
          _lastTypingSentAt = null;
        }
        unawaited(
          matrixService.sendTyping(roomId: roomId, typing: false).catchError((_) {}),
        );
      });
    } else if (_typingRoomId == roomId) {
      _stopTyping(roomId: roomId);
    }
  }

  Future<void> initialize() async {
    authPhase = AuthPhase.checking;
    notifyListeners();

    await _loadPreferences();
    unawaited(appLockService.initialize());
    _bindGlobalStreams();

    try {
      accounts = await secureStorage.readAccounts();
      final saved = await secureStorage.readSession();
      final existingAccountIds = <String>{
        ...accounts.map((a) => a.userId),
        if (saved != null) saved.userId,
      };
      try {
        await accountPrefsStore.migrateLegacyIfNeeded(
          existingAccountIds: existingAccountIds,
        );
      } catch (_) {
        // Leave migration sentinel unset so the next launch retries safely.
      }
      if (saved == null) {
        _resetAccountPrefs();
        _backgroundWatcher.stop();
        unawaited(callHistoryStore.switchAccount(null));
        unawaited(presenceStore.switchAccount(null));
        authPhase = AuthPhase.loggedOut;
        notifyListeners();
        return;
      }
      // Existing users restoring a session have already onboarded; never show
      // first-login preferences or flip an unset legacy dark theme on upgrade.
      if (!_firstLoginPrefsDone) {
        _firstLoginPrefsDone = true;
        unawaited(_savePref((p) => p.setBool(kFirstLoginPrefsDoneKey, true)));
      }
      if (!_hasExplicitThemePref && !useSystemTheme) {
        themePreset = BriskThemePreset.nightBlue;
        brightness = Brightness.dark;
      }
      final storePath = await _resolveStorePath(userHint: saved.userId);
      final passphrase = await _resolvePassphrase();
      await matrixService.restoreSession(
        session: saved,
        storePath: storePath,
        storePassphrase: passphrase,
      );
      _recordStoreOwner(storePath, saved.userId);
      session = saved;
      await _loadAccountPrefs(saved.userId);
      unawaited(callHistoryStore.switchAccount(saved.userId));
      unawaited(presenceStore.switchAccount(saved.userId));
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
      await _afterLogin();
    } catch (e) {
      authError = e.toString();
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
    }
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isDark = prefs.getBool('dark_theme');
      final presetName = prefs.getString('theme_preset');
      useSystemTheme = prefs.getBool('use_system_theme') ?? false;
      _hasExplicitThemePref =
          isDark != null || presetName != null || useSystemTheme;
      _firstLoginPrefsDone = prefs.getBool(kFirstLoginPrefsDoneKey) ?? false;
      if (isDark != null) {
        brightness = isDark ? Brightness.dark : Brightness.light;
        themePreset = isDark ? BriskThemePreset.nightBlue : BriskThemePreset.dayCrisp;
      }
      if (presetName != null) {
        for (final pr in BriskThemePreset.values) {
          if (pr.name == presetName) {
            themePreset = pr;
            brightness = pr.brightness;
          }
        }
      }
      if (useSystemTheme) {
        final sysBrightness =
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
        brightness = sysBrightness;
        if (themePreset.brightness != sysBrightness) {
          themePreset = sysBrightness == Brightness.dark
              ? BriskThemePreset.nightBlue
              : BriskThemePreset.dayCrisp;
        }
      }
      final savedSidebar = prefs.getDouble('sidebar_width');
      if (savedSidebar != null) {
        sidebarWidth = savedSidebar.clamp(minSidebarWidth, maxSidebarWidth);
      }
      final savedFontSize = prefs.getDouble('msg_font_size');
      if (savedFontSize != null) messageFontSize = savedFontSize.clamp(11.5, 18.0);
      final savedRadius = prefs.getDouble('bubble_radius');
      if (savedRadius != null) bubbleRadius = savedRadius.clamp(6.0, 22.0);
      compactRows = prefs.getBool('compact_rows') ?? compactRows;
      animationsEnabled = prefs.getBool('animations_enabled') ?? animationsEnabled;
      sendOnEnter = prefs.getBool('send_on_enter') ?? sendOnEnter;
      notificationsEnabled = prefs.getBool('notifications_enabled') ?? notificationsEnabled;
      soundEnabled = prefs.getBool('sound_enabled') ?? soundEnabled;
      final cmName = prefs.getString('chat_color_mode');
      if (cmName != null) {
        for (final m in ChatColorMode.values) {
          if (m.name == cmName) chatColorMode = m;
        }
      }
      final notifName = prefs.getString('notif_sound');
      if (notifName != null) {
        for (final s in BriskNotifSound.values) {
          if (s.name == notifName) notifSound = s;
        }
      }
      final ringName = prefs.getString('call_ringtone');
      if (ringName != null) {
        for (final r in BriskRingtone.values) {
          if (r.name == ringName) callRingtone = r;
        }
      }
      final accentName = prefs.getString('accent');
      if (accentName != null) {
        for (final a in BriskAccent.values) {
          if (a.name == accentName) accent = a;
        }
      }
      final wpName = prefs.getString('wallpaper');
      if (wpName != null) {
        for (final w in ChatWallpaper.values) {
          if (w.name == wpName) wallpaper = w;
        }
      }
      final lang = prefs.getString('lang');
      if (lang == 'fa') {
        language = AppLanguage.fa;
      } else if (lang == 'en') {
        language = AppLanguage.en;
      }
      final savedIcon = prefs.getString('app_icon_style');
      if (savedIcon != null && savedIcon.isNotEmpty) {
        final migrated = _normalizeAppIconStyle(savedIcon);
        appIconStyle = migrated;
        if (migrated != savedIcon) {
          unawaited(_savePref((p) => p.setString('app_icon_style', migrated)));
        }
        unawaited(
          _nativeAppChannel
              .invokeMethod<bool>('setAppIcon', {'style': migrated})
              .catchError((_) => false),
        );
      }
    } catch (_) {
      // Tests without platform channel ignore preferences safely.
    }
  }

  void _applyAccountPrefs(AccountPrefs prefs) {
    _mutedRoomIds
      ..clear()
      ..addAll(prefs.mutedRoomIds);
    _pinnedRoomIds
      ..clear()
      ..addAll(prefs.pinnedRoomIds);
    _pendingPinOps
      ..clear()
      ..addAll(prefs.pendingPinOps);
    _pinsTagMigrated = prefs.pinsTagMigrated;
    visibleFolders
      ..clear()
      ..add(ChatFolder.all)
      ..addAll(prefs.visibleFolders);
    if (!visibleFolders.contains(activeFolder)) {
      activeFolder = ChatFolder.all;
    }
    _invalidateRoomDerivedCaches();
  }

  void _resetAccountPrefs() {
    _applyAccountPrefs(AccountPrefs.defaults());
  }

  Future<void> _loadAccountPrefs(String userId) async {
    final prefs = await accountPrefsStore.loadForAccount(userId);
    _applyAccountPrefs(prefs);
  }

  Future<void> _savePref(Future<void> Function(SharedPreferences p) fn) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await fn(prefs);
    } catch (_) {}
  }

  Future<void> login({
    required String homeserverUrl,
    required String username,
    required String password,
  }) async {
    final parsedUrl = ServerUrlUtils.normalizeHomeserverInput(homeserverUrl);
    if (!parsedUrl.isValid) {
      authError = _friendlyServerInputError(parsedUrl.errorCode);
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
      return;
    }

    final normalizedUrl = parsedUrl.normalizedUrl!;
    final normalizedHost = parsedUrl.host!;
    final trimmedUser = username.trim();
    final wasAddingAccount = isAddingAccount;
    final previousSession = session;
    final wasFirstAccount =
        !wasAddingAccount && accounts.isEmpty && previousSession == null;

    authPhase = AuthPhase.loggingIn;
    authError = null;
    notifyListeners();

    var pausedPreviousAccount = false;
    var switchedBackendClient = false;

    try {
      if (wasAddingAccount && previousSession != null) {
        pausedPreviousAccount = true;
        _stopTyping();
        try {
          await onAccountChangedOrLogout?.call();
        } catch (_) {}
        _backgroundWatcher.stop();
        await _msgSub?.cancel();
        _msgSub = null;
        await matrixService.stopSync().catchError((_) {});
        if (_disposed) return;
      }

      final fullHint = trimmedUser.startsWith('@')
          ? trimmedUser
          : '@$trimmedUser:$normalizedHost';
      final storePath = await _resolveStorePath(userHint: fullHint);
      if (_disposed) return;
      final passphrase = await _resolvePassphrase();
      if (_disposed) return;

      final info = await matrixService.loginPassword(
        homeserverUrl: normalizedUrl,
        username: trimmedUser,
        password: password,
        storePath: storePath,
        storePassphrase: passphrase,
      );
      switchedBackendClient = true;
      if (_disposed) return;

      final canonicalStorePath =
          await _resolveStorePath(userHint: info.userId);
      if (_disposed) return;
      _recordStoreOwner(canonicalStorePath, info.userId);

      _saveCurrentAccountCache();
      ++_accountGen;
      serverCapabilities = ServerCapabilities.unknown;
      _presenceEndpointUnsupported = false;
      await secureStorage.saveAccount(info);
      accounts = await secureStorage.readAccounts();
      session = info;
      await _loadAccountPrefs(info.userId);
      isAddingAccount = false;
      sidebarSection = AppSidebarSection.chats;
      _clearRoomState();
      unawaited(callHistoryStore.switchAccount(info.userId));
      unawaited(presenceStore.switchAccount(info.userId));
      if (wasFirstAccount &&
          !_firstLoginPrefsDone &&
          _shouldPromptFirstLoginPreferences) {
        showFirstLoginPreferences = true;
      }
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
    } catch (e) {
      if (_disposed) return;
      // Never log passwords or tokens — log only error runtimeType/code.
      debugPrint(
        '[BRISK_AUTH] login failed (${e.runtimeType}): ${_sanitizeAuthLog(e)}',
      );
      if (wasAddingAccount && previousSession != null && pausedPreviousAccount) {
        if (switchedBackendClient) {
          try {
            final prevStore =
                await _resolveStorePath(userHint: previousSession.userId);
            final prevPass = await _resolvePassphrase();
            await matrixService.restoreSession(
              session: previousSession,
              storePath: prevStore,
              storePassphrase: prevPass,
            );
          } catch (_) {}
        }
      }
      authError = _friendlyError(e, action: 'sign in');
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
      return;
    }

    if (_disposed) return;
    try {
      await _afterLogin();
    } catch (e) {
      // Login already succeeded; surface post-login sync issue without bouncing
      // back to LoginScreen with a misleading "Could not sign in" error.
      debugPrint('[BRISK_AUTH] post-login sync error: ${_sanitizeAuthLog(e)}');
    }
  }

  Future<void> register({
    required String homeserverUrl,
    required String username,
    required String password,
    String? registrationToken,
  }) async {
    final parsedUrl = ServerUrlUtils.normalizeHomeserverInput(homeserverUrl);
    if (!parsedUrl.isValid) {
      authError = _friendlyServerInputError(parsedUrl.errorCode);
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
      return;
    }

    final normalizedUrl = parsedUrl.normalizedUrl!;
    final normalizedHost = parsedUrl.host!;
    final trimmedUser = username.trim();
    final wasAddingAccount = isAddingAccount;
    final previousSession = session;
    final wasFirstAccount =
        !wasAddingAccount && accounts.isEmpty && previousSession == null;

    authPhase = AuthPhase.loggingIn;
    authError = null;
    notifyListeners();

    var pausedPreviousAccount = false;
    var switchedBackendClient = false;

    try {
      if (wasAddingAccount && previousSession != null) {
        pausedPreviousAccount = true;
        _stopTyping();
        try {
          await onAccountChangedOrLogout?.call();
        } catch (_) {}
        _backgroundWatcher.stop();
        await _msgSub?.cancel();
        _msgSub = null;
        await matrixService.stopSync().catchError((_) {});
        if (_disposed) return;
      }

      final fullHint = trimmedUser.startsWith('@')
          ? trimmedUser
          : '@$trimmedUser:$normalizedHost';
      final storePath = await _resolveStorePath(userHint: fullHint);
      if (_disposed) return;
      final passphrase = await _resolvePassphrase();
      if (_disposed) return;

      final info = await matrixService.registerAccount(
        homeserverUrl: normalizedUrl,
        username: trimmedUser,
        password: password,
        registrationToken: registrationToken,
        storePath: storePath,
        storePassphrase: passphrase,
      );
      switchedBackendClient = true;
      if (_disposed) return;

      final canonicalStorePath =
          await _resolveStorePath(userHint: info.userId);
      if (_disposed) return;
      _recordStoreOwner(canonicalStorePath, info.userId);

      _saveCurrentAccountCache();
      ++_accountGen;
      serverCapabilities = ServerCapabilities.unknown;
      _presenceEndpointUnsupported = false;
      await secureStorage.saveAccount(info);
      accounts = await secureStorage.readAccounts();
      session = info;
      await _loadAccountPrefs(info.userId);
      isAddingAccount = false;
      sidebarSection = AppSidebarSection.chats;
      _clearRoomState();
      unawaited(callHistoryStore.switchAccount(info.userId));
      unawaited(presenceStore.switchAccount(info.userId));
      if (wasFirstAccount &&
          !_firstLoginPrefsDone &&
          _shouldPromptFirstLoginPreferences) {
        showFirstLoginPreferences = true;
      }
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
    } catch (e) {
      if (_disposed) return;
      debugPrint(
        '[BRISK_AUTH] register failed (${e.runtimeType}): ${_sanitizeAuthLog(e)}',
      );
      if (wasAddingAccount && previousSession != null && pausedPreviousAccount) {
        if (switchedBackendClient) {
          try {
            final prevStore =
                await _resolveStorePath(userHint: previousSession.userId);
            final prevPass = await _resolvePassphrase();
            await matrixService.restoreSession(
              session: previousSession,
              storePath: prevStore,
              storePassphrase: prevPass,
            );
          } catch (_) {}
        }
      }
      authError = _friendlyError(e, action: 'create account');
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
      return;
    }

    if (_disposed) return;
    try {
      await _afterLogin();
    } catch (e) {
      debugPrint('[BRISK_AUTH] post-register sync error: ${_sanitizeAuthLog(e)}');
    }
  }

  /// Changes the active account's password via Matrix UIAA.
  /// Never logs passwords; throws a localized user-friendly error message on failure.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required bool logoutDevices,
  }) async {
    if (session == null) {
      throw Exception(
        strings.isRtl ? 'هیچ حساب فعالی وارد نشده است.' : 'No active account.',
      );
    }
    try {
      await matrixService.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
        logoutDevices: logoutDevices,
      );
    } catch (e) {
      throw Exception(_friendlyError(e, action: 'change password'));
    }
  }

  void completeFirstLoginPreferences() {
    if (!showFirstLoginPreferences && _firstLoginPrefsDone) return;
    showFirstLoginPreferences = false;
    _firstLoginPrefsDone = true;
    notifyListeners();
    unawaited(_savePref((p) => p.setBool(kFirstLoginPrefsDoneKey, true)));
  }

  String _friendlyServerInputError(String? code) {
    final fa = strings.isRtl;
    if (code == 'empty') {
      return fa
          ? 'نشانی سرور را وارد کنید (مثلاً example.org).'
          : 'Enter a server address (e.g. example.org).';
    }
    if (code == 'unsupported_scheme') {
      return fa
          ? 'فقط نشانی‌های امن https:// پشتیبانی می‌شوند.'
          : 'Only https:// server addresses are supported.';
    }
    return fa
        ? 'نشانی سرور معتبر نیست (مثلاً example.org).'
        : 'Enter a valid server address (e.g. example.org).';
  }

  static String _sanitizeAuthLog(Object err) {
    var msg = err.toString();
    msg = msg.replaceAll(RegExp(r'https?://[^\s"\x27]+', caseSensitive: false), '[url]');
    msg = msg.replaceAll(RegExp(r'\b(?:syt|syr|mct|mat)_[A-Za-z0-9._~+/=-]+'), '[token]');
    msg = msg.replaceAll(RegExp(r'password["\x27:= ]+[^\s,}\]]+', caseSensitive: false), 'password=[redacted]');
    if (msg.length > 200) msg = '${msg.substring(0, 200)}…';
    return msg;
  }

  Future<void> _afterLogin() async {
    await matrixService.startSync();
    final rooms = await matrixService.loadRooms();
    _setAllRooms(rooms);
    sendError = null;
    unawaited(refreshEncryptionStatus());
    unawaited(refreshServerCapabilities());
    unawaited(refreshMyProfile());
    unawaited(refreshSavedMessagesRoomId());
    _announceOwnPresence('online');
    final selectedStillExists =
        selectedRoomId != null && rooms.any((r) => r.id == selectedRoomId);
    if (!selectedStillExists) {
      selectedRoomId = null;
      if (filteredRooms.isNotEmpty) {
        await selectRoom(filteredRooms.first.id);
      }
    } else if (selectedRoomId != null) {
      await selectRoom(selectedRoomId!);
    }
    _syncBackgroundWatcher();
    notifyListeners();
  }

  Future<void> refreshMyProfile() async {
    try {
      final p = await matrixService.getMyProfile();
      if (p != null) {
        final prev = myProfile;
        final changed = prev == null ||
            prev.userId != p.userId ||
            prev.displayName != p.displayName ||
            prev.avatarUrl != p.avatarUrl;
        myProfile = p;
        _profilesByAccount[p.userId] = p;
        _syncBackgroundWatcher();
        if (changed) notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> updateMyDisplayName(String displayName) async {
    await matrixService.setMyDisplayName(displayName);
    await refreshMyProfile();
  }

  Future<void> updateMyAvatar({required String filePath, required String mimeType}) async {
    final mxc = await matrixService.setMyAvatar(filePath: filePath, mimeType: mimeType);
    if (mxc != null) {
      _avatarCache.remove(mxc);
      _inFlightAvatars.remove(mxc);
      _failedAvatarAt.remove(mxc);
    }
    await refreshMyProfile();
  }

  Future<void> removeMyAvatar() async {
    final oldMxc = myProfile?.avatarUrl;
    await matrixService.removeMyAvatar();
    if (oldMxc != null) {
      _avatarCache.remove(oldMxc);
      _inFlightAvatars.remove(oldMxc);
      _failedAvatarAt.remove(oldMxc);
    }
    await refreshMyProfile();
  }

  Uint8List? cachedAvatarBytes(String? mxcUrl) {
    if (mxcUrl == null || mxcUrl.isEmpty) return null;
    return _avatarCache[mxcUrl];
  }

  void _putBoundedCache<K, V>(Map<K, V> cache, K key, V value, int maxEntries) {
    cache.remove(key);
    while (cache.length >= maxEntries) {
      cache.remove(cache.keys.first);
    }
    cache[key] = value;
  }

  bool _isInFailureCooldown(Map<String, DateTime> failedMap, String key) {
    final failedAt = failedMap[key];
    if (failedAt == null) return false;
    if (DateTime.now().difference(failedAt) < _failedFetchCooldown) {
      return true;
    }
    failedMap.remove(key);
    return false;
  }

  Future<Uint8List?> getAvatarBytes(String mxcUrl, {String? roomId}) {
    if (mxcUrl.isEmpty) return Future.value(null);
    final cached = _avatarCache[mxcUrl];
    if (cached != null) {
      // Promote to MRU.
      _avatarCache.remove(mxcUrl);
      _avatarCache[mxcUrl] = cached;
      return Future.value(cached);
    }
    final inFlight = _inFlightAvatars[mxcUrl];
    if (inFlight != null) return inFlight;
    if (_isInFailureCooldown(_failedAvatarAt, mxcUrl)) {
      return Future.value(null);
    }

    final gen = _accountGen;
    late final Future<Uint8List?> future;
    future = () async {
      try {
        final bytes = await matrixService.downloadAvatarBytes(
          mxcUrl,
          roomId: roomId,
        );
        if (gen != _accountGen) return null;
        if (bytes == null || bytes.isEmpty) {
          _putBoundedCache(_failedAvatarAt, mxcUrl, DateTime.now(), _maxFailedCacheEntries);
          return null;
        }
        _failedAvatarAt.remove(mxcUrl);
        _putBoundedCache(_avatarCache, mxcUrl, bytes, _maxAvatarCacheEntries);
        return bytes;
      } catch (_) {
        if (gen == _accountGen) {
          _putBoundedCache(_failedAvatarAt, mxcUrl, DateTime.now(), _maxFailedCacheEntries);
        }
        return null;
      } finally {
        if (identical(_inFlightAvatars[mxcUrl], future)) {
          _inFlightAvatars.remove(mxcUrl);
        }
      }
    }();
    _inFlightAvatars[mxcUrl] = future;
    return future;
  }

  void setRightPanelMode(RightPanelMode mode) {
    if (rightPanelMode == mode && showInfoPanel) return;
    rightPanelMode = mode;
    showInfoPanel = true;
    notifyListeners();
  }

  void toggleFolderVisibility(ChatFolder folder) {
    if (folder == ChatFolder.all) return;
    if (visibleFolders.contains(folder)) {
      visibleFolders.remove(folder);
      if (activeFolder == folder) {
        activeFolder = ChatFolder.all;
        _filteredRoomsCache = null;
      }
    } else {
      visibleFolders.add(folder);
    }
    notifyListeners();
    final userId = session?.userId;
    if (userId != null) {
      unawaited(accountPrefsStore.saveVisibleFolders(userId, visibleFolders));
    }
  }

  Future<void> refreshServerCapabilities({bool force = false}) async {
    final active = session;
    if (active == null) return;
    if (serverCapabilities.isProbing) return;
    if (!force && serverCapabilities.probedAt != null) {
      final age = DateTime.now().difference(serverCapabilities.probedAt!);
      if (age < const Duration(minutes: 5)) return;
    }
    final gen = _accountGen;
    final expectedUserId = active.userId;
    serverCapabilities = serverCapabilities.copyWith(isProbing: true);
    notifyListeners();
    try {
      final probed = await serverCapabilitiesService.probe(
        session: active,
        matrixService: matrixService,
      );
      if (gen != _accountGen || session?.userId != expectedUserId) return;
      final resolved = _presenceEndpointUnsupported && probed.supportsPresence == null
          ? probed.copyWith(supportsPresence: false)
          : probed;
      if (resolved.supportsPresence == false) {
        _presenceEndpointUnsupported = true;
      } else if (resolved.supportsPresence == true) {
        _presenceEndpointUnsupported = false;
      }
      serverCapabilities = resolved;
      notifyListeners();
    } catch (_) {
      if (gen != _accountGen || session?.userId != expectedUserId) return;
      serverCapabilities = serverCapabilities.copyWith(isProbing: false);
      notifyListeners();
    }
  }

  Future<void> refreshEncryptionStatus() async {
    try {
      final next = await matrixService.getEncryptionStatus();
      final prev = encryptionStatus;
      final changed = prev == null ||
          prev.userId != next.userId ||
          prev.deviceId != next.deviceId ||
          prev.recoveryState != next.recoveryState ||
          prev.backupState != next.backupState ||
          prev.isCrossSigningReady != next.isCrossSigningReady ||
          prev.backupExistsOnServer != next.backupExistsOnServer;
      encryptionStatus = next;
      if (changed) notifyListeners();
    } catch (_) {}
  }

  Future<String> enableKeyBackup({String? passphrase}) async {
    final recoveryKey = await matrixService.enableKeyBackup(passphrase: passphrase);
    unawaited(refreshEncryptionStatus());
    unawaited(refreshServerCapabilities());
    return recoveryKey;
  }

  /// Rotates the account's recovery key using matrix-sdk's `Recovery::reset_key()`.
  /// Never stores or logs the returned key.
  Future<String> resetRecoveryKey() async {
    final newKey = await matrixService.resetRecoveryKey();
    unawaited(refreshEncryptionStatus());
    unawaited(refreshServerCapabilities());
    return newKey;
  }

  Future<bool> restoreKeyBackup(String recoveryKey) async {
    final ok = await matrixService.restoreKeyBackup(recoveryKey);
    unawaited(refreshEncryptionStatus());
    unawaited(refreshServerCapabilities());
    if (ok) {
      await _refreshSelectedRoomMessages();
    }
    return ok;
  }

  Future<void> exportRoomKeys({
    required String path,
    required String passphrase,
  }) async {
    await matrixService.exportRoomKeys(path: path, passphrase: passphrase);
  }

  Future<int> importRoomKeys({
    required String path,
    required String passphrase,
  }) async {
    final count = await matrixService.importRoomKeys(
      path: path,
      passphrase: passphrase,
    );
    unawaited(refreshEncryptionStatus());
    unawaited(refreshServerCapabilities());
    if (count > 0) {
      await _refreshSelectedRoomMessages();
    }
    return count;
  }

  Future<void> downloadRoomKeys(String roomId) async {
    await matrixService.downloadRoomKeys(roomId);
    if (selectedRoomId == roomId) {
      await _refreshSelectedRoomMessages();
    }
  }

  Future<void> openEncryptionBackupSettings() async {
    setSidebarSection(AppSidebarSection.settings);
    onOpenEncryptionSettings?.call();
  }

  Future<void> _refreshSelectedRoomMessages() async {
    final roomId = selectedRoomId;
    if (roomId == null) return;
    try {
      final limit = _historyLimitByRoom[roomId] ?? 120;
      final msgs = await matrixService.loadMessages(roomId, limit: limit);
      final prevMsgs = _messagesByRoom[roomId];
      if (prevMsgs != null && _messagesListEqual(prevMsgs, msgs) && _loadedRooms.contains(roomId)) {
        return;
      }
      _messagesByRoom[roomId] = msgs;
      _onMessagesMutated();
      _loadedRooms.add(roomId);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> selectRoom(String roomId) async {
    final prevRoom = selectedRoomId;
    if (prevRoom != null && prevRoom != roomId) {
      _stopTyping(roomId: prevRoom);
    }
    final gen = ++_selectRoomGen;
    selectedRoomId = roomId;
    replyingTo = null;
    editingMessage = null;
    sendError = null;
    if (!_loadedRooms.contains(roomId)) {
      _loadingRooms.add(roomId);
    }
    notifyListeners();

    final summary = _roomsById[roomId];
    if (summary != null && summary.isDirect) {
      final peerId = directPeerUserId(summary);
      if (peerId != null && !_presenceEndpointUnsupported) {
        final lastFetch = _lastPresenceFetchAt[peerId];
        if (lastFetch == null ||
            DateTime.now().difference(lastFetch) >= const Duration(seconds: 30)) {
          _lastPresenceFetchAt[peerId] = DateTime.now();
          unawaited(refreshUserPresence(peerId));
        }
      }
    }

    unawaited(_refreshPendingSendsForRoom(roomId, gen));
    if (isSavedMessagesRoom(roomId)) {
      unawaited(refreshSavedMessageTags(roomId: roomId));
    } else if (activeSavedTagFilter != null) {
      activeSavedTagFilter = null;
    }
    await _msgSub?.cancel();
    if (gen != _selectRoomGen || selectedRoomId != roomId) return;

    var hasInitialRoomSnapshot = _messagesByRoom.containsKey(roomId);
    _msgSub = matrixService.roomMessagesStream(roomId).listen((msgs) {
      if (gen != _selectRoomGen || selectedRoomId != roomId) return;
      final prevMsgs = _messagesByRoom[roomId] ?? const [];
      final wasLoaded = _loadedRooms.contains(roomId);
      final wasLoading = _loadingRooms.contains(roomId);
      if (wasLoaded && !wasLoading && _messagesListEqual(prevMsgs, msgs)) {
        hasInitialRoomSnapshot = true;
        if ((_roomsById[roomId]?.unreadCount ?? 0) > 0) {
          _markLatestReadIfVisible(roomId, msgs);
        }
        return;
      }
      final prevIds = hasInitialRoomSnapshot
          ? <String>{for (final m in prevMsgs) m.id}
          : const <String>{};
      final prevMaxTs = (hasInitialRoomSnapshot && prevMsgs.isNotEmpty)
          ? prevMsgs.fold<int>(
              0,
              (maxTs, m) => m.timestampMs > maxTs ? m.timestampMs : maxTs,
            )
          : 0;
      _messagesByRoom[roomId] = msgs;
      _onMessagesMutated();
      _loadedRooms.add(roomId);
      _loadingRooms.remove(roomId);
      _markLatestReadIfVisible(roomId, msgs);
      if (hasInitialRoomSnapshot && !isSwitchingAccount && session != null) {
        final room = _roomsById[roomId];
        for (final msg in msgs) {
          if (!msg.isOwn && !msg.id.startsWith('local-') && !prevIds.contains(msg.id)) {
            presenceStore.clearTypingUser(roomId, msg.senderId);
          }
        }
        if (room != null && !isMuted(roomId) && notificationsEnabled) {
          for (final msg in msgs) {
            if (msg.isOwn ||
                msg.id.startsWith('local-') ||
                prevIds.contains(msg.id) ||
                msg.timestampMs < prevMaxTs) {
              continue;
            }
            if (isRoomActivelyVisible(roomId)) continue;
            unawaited(_notifyIncomingActiveRoomMessage(room: room, message: msg));
          }
        }
      }
      hasInitialRoomSnapshot = true;
      notifyListeners();
    });

    try {
      final msgs = await matrixService.loadMessages(roomId, limit: 120);
      final prevMsgs = _messagesByRoom[roomId];
      final msgsChanged = prevMsgs == null || !_messagesListEqual(prevMsgs, msgs);
      final stateChanged = !_loadedRooms.contains(roomId) || _loadingRooms.contains(roomId);
      _messagesByRoom[roomId] = msgs;
      if (msgsChanged) _onMessagesMutated();
      _loadedRooms.add(roomId);
      _loadingRooms.remove(roomId);
      hasInitialRoomSnapshot = true;
      if (gen != _selectRoomGen || selectedRoomId != roomId) return;
      _markLatestReadIfVisible(roomId, msgs);
      if (msgsChanged || stateChanged) notifyListeners();

      final members = await matrixService.loadRoomMembers(roomId).catchError((_) => <RoomMember>[]);
      if (gen != _selectRoomGen || selectedRoomId != roomId) return;
      final prevMembers = _membersByRoom[roomId];
      if (prevMembers == null || !_membersListEqual(prevMembers, members)) {
        _membersByRoom[roomId] = members;
        notifyListeners();
      }
    } catch (e) {
      _loadingRooms.remove(roomId);
      if (gen != _selectRoomGen || selectedRoomId != roomId) return;
      final errText = e.toString().toLowerCase();
      // Gracefully clear stale room selection when switching accounts.
      if (errText.contains('room not found')) {
        if (!_roomsById.containsKey(roomId)) {
          selectedRoomId = filteredRooms.isNotEmpty ? filteredRooms.first.id : null;
        }
        sendError = null;
        notifyListeners();
        return;
      }
      final isTransientNet = errText.contains('timed out') ||
          errText.contains('timeout') ||
          errText.contains('unexpected-eof') ||
          errText.contains('close_notify') ||
          errText.contains('connection error');
      if (isTransientNet) {
        // Retry once quietly instead of flashing a raw exception banner on flaky links.
        unawaited(Future<void>.delayed(const Duration(milliseconds: 900), () async {
          if (gen != _selectRoomGen || selectedRoomId != roomId) return;
          try {
            final retryMsgs = await matrixService.loadMessages(roomId, limit: 120);
            if (gen != _selectRoomGen || selectedRoomId != roomId) return;
            _messagesByRoom[roomId] = retryMsgs;
            _onMessagesMutated();
            _loadedRooms.add(roomId);
            sendError = null;
            _markLatestReadIfVisible(roomId, retryMsgs);
            notifyListeners();
          } catch (_) {}
        }));
        notifyListeners();
        return;
      }
      sendError = e.toString();
      notifyListeners();
    }
  }

  void startReply(ChatMessage message) {
    if (message.id.startsWith('local-')) return;
    editingMessage = null;
    replyingTo = message;
    notifyListeners();
  }

  void startEdit(ChatMessage message) {
    if (message.id.startsWith('local-')) return;
    replyingTo = null;
    editingMessage = message;
    notifyListeners();
  }

  void clearReplyOrEdit() {
    replyingTo = null;
    editingMessage = null;
    notifyListeners();
  }

  Future<void> sendMessage(String rawText, {bool forcePlainText = false}) async {
    final room = selectedRoom;
    final text = rawText.trimRight();
    if (room == null || text.trim().isEmpty) return;

    final outgoingBody = room.isAdminRoom && !forcePlainText && session != null
        ? AdminCommands.formatCommand(text, session!.serverName)
        : text;

    final editing = editingMessage;
    final replying = replyingTo;

    sendError = null;
    editingMessage = null;
    replyingTo = null;
    _draftsByRoom[room.id] = '';
    _stopTyping(roomId: room.id);

    // Keep optimistic local message separate so background sync never wipes it while sending.
    final localId = 'local-${DateTime.now().microsecondsSinceEpoch}';
    if (editing == null) {
      final list = List<ChatMessage>.from(_optimisticByRoom[room.id] ?? const []);
      list.add(
        ChatMessage(
          id: localId,
          roomId: room.id,
          senderId: session?.userId ?? '',
          senderName: myProfile?.displayName ?? session?.userId.split(':').first.replaceFirst('@', '') ?? 'You',
          body: outgoingBody,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          isOwn: true,
          deliveryStatus: DeliveryStatus.sending,
          replyToEventId: replying?.id,
        ),
      );
      _optimisticByRoom[room.id] = list;
    }
    notifyListeners();

    try {
      String txnId;
      if (editing != null) {
        txnId = await matrixService.editMessage(
          roomId: room.id,
          eventId: editing.id,
          newBody: outgoingBody,
        );
      } else if (replying != null) {
        txnId = await matrixService.sendReplyMessage(
          roomId: room.id,
          replyToEventId: replying.id,
          body: outgoingBody,
        );
      } else {
        txnId = await matrixService.sendTextMessage(roomId: room.id, body: outgoingBody);
      }
      if (editing == null) {
        // Re-key optimistic bubble to the SDK TransactionId and track it in
        // SDK-backed SendQueue state (single send path; cleared on sent_event).
        final current = List<ChatMessage>.from(_optimisticByRoom[room.id] ?? const []);
        final idx = current.indexWhere((m) => m.id == localId);
        if (idx != -1) {
          final old = current[idx];
          current[idx] = ChatMessage(
            id: txnId.isNotEmpty ? txnId : old.id,
            roomId: old.roomId,
            senderId: old.senderId,
            senderName: old.senderName,
            body: old.body,
            timestampMs: old.timestampMs,
            isOwn: true,
            deliveryStatus: DeliveryStatus.sending,
            replyToEventId: old.replyToEventId,
          );
          _optimisticByRoom[room.id] = current;
        }
        if (txnId.isNotEmpty) {
          _upsertPendingOutgoing(
            PendingOutgoing(
              localId: txnId,
              roomId: room.id,
              body: outgoingBody,
              replyToEventId: replying?.id,
              status: PendingSendStatus.sending,
              error: '',
            ),
          );
        }
        notifyListeners();
      }
    } catch (e) {
      if (editing == null) {
        final errText = _friendlyError(e);
        _setOptimisticStatus(room.id, localId, DeliveryStatus.failed);
        _upsertPendingOutgoing(
          PendingOutgoing(
            localId: localId,
            roomId: room.id,
            body: outgoingBody,
            replyToEventId: replying?.id,
            status: PendingSendStatus.failedPermanent,
            error: errText,
          ),
        );
      }
      sendError = _friendlyError(e);
      notifyListeners();
    }
  }

  String _friendlyError(Object err, {String action = 'send message'}) {
    final raw = err.toString().toLowerCase();
    final fa = strings.isRtl;
    final isAuth = action == 'sign in' ||
        action == 'create account' ||
        action == 'change password';
    if (isAuth) {
      if (raw.contains('m_user_deactivated') ||
          raw.contains('user has been deactivated') ||
          raw.contains('account deactivated')) {
        return fa
            ? 'این حساب غیرفعال شده است.'
            : 'This account has been deactivated.';
      }
      if (raw.contains('m_user_in_use') ||
          raw.contains('already taken') ||
          raw.contains('user already exists') ||
          raw.contains('username is already')) {
        return fa
            ? 'این نام کاربری قبلاً انتخاب شده است.'
            : 'This username is already taken.';
      }
      if (raw.contains('m_invalid_username') ||
          raw.contains('invalid username')) {
        return fa
            ? 'لطفاً یک نام کاربری معتبر وارد کنید.'
            : 'Please enter a valid username.';
      }
      if (raw.contains('m_weak_password') ||
          raw.contains('password is too weak') ||
          raw.contains('password too short')) {
        return fa
            ? 'رمز عبور ضعیف است. لطفاً رمز قوی‌تری انتخاب کنید.'
            : 'This password is too weak. Please choose a stronger password.';
      }
      if (raw.contains('m_limit_exceeded') ||
          raw.contains('too many requests') ||
          raw.contains('rate limit')) {
        return fa
            ? 'تلاش‌های زیادی انجام شده است. چند لحظه صبر کنید و دوباره تلاش کنید.'
            : 'Too many attempts. Please wait a moment and try again.';
      }
      if (raw.contains('registration is disabled') ||
          raw.contains('registration disabled')) {
        return fa
            ? 'ثبت‌نام روی این سرور غیرفعال است.'
            : 'Registration is disabled on this server.';
      }
      if (raw.contains('registration token') ||
          (action == 'create account' && raw.contains('token'))) {
        return fa
            ? 'کد ثبت‌نام نامعتبر است.'
            : 'Invalid registration token.';
      }
      if (raw.contains('m_forbidden') ||
          raw.contains('wrong username or password') ||
          raw.contains('invalid username or password') ||
          raw.contains('invalid password') ||
          raw.contains('bad credentials') ||
          raw.contains('unauthorized')) {
        if (action == 'change password') {
          return fa
              ? 'رمز عبور فعلی اشتباه است.'
              : 'Current password is incorrect.';
        }
        return fa
            ? 'نام کاربری یا رمز عبور اشتباه است.'
            : 'Incorrect username or password.';
      }
      if (raw.contains('https_downgrade') ||
          raw.contains('insecure http')) {
        return fa
            ? 'سرور به نشانی ناامن HTTP هدایت کرد و اتصال متوقف شد.'
            : 'Server redirected to an insecure HTTP address. Connection blocked.';
      }
      if (raw.contains('tls') ||
          raw.contains('ssl') ||
          raw.contains('certificate') ||
          raw.contains('rustls') ||
          raw.contains('webpki') ||
          raw.contains('handshake')) {
        return fa
            ? 'اتصال امن (TLS) با این سرور برقرار نشد. گواهی سرور را بررسی کنید.'
            : 'Secure connection (TLS) failed. Check the server certificate.';
      }
      if (raw.contains('mismatchedaccount') ||
          raw.contains("doesn't match the account in the constructor") ||
          raw.contains('openstoreerror') ||
          raw.contains('sqlite')) {
        return fa
            ? 'خطا در ذخیره‌سازی محلی حساب. لطفاً دوباره تلاش کنید.'
            : 'Local account storage error. Please try again.';
      }
      if (raw.contains('platformexception') ||
          raw.contains('keychain') ||
          raw.contains('secitem')) {
        return fa
            ? 'دسترسی به حافظه امن سیستم (Keychain) با خطا مواجه شد.'
            : 'Could not save credentials to system secure storage.';
      }
      if (raw.contains('invalid url') ||
          raw.contains('missing scheme') ||
          raw.contains('relative url') ||
          raw.contains('relativeurl') ||
          raw.contains('invalidservername') ||
          raw.contains('emptyhost') ||
          raw.contains('invalidport') ||
          raw.contains('invaliddomaincharacter')) {
        return fa
            ? 'نشانی سرور معتبر نیست. نشانی سرور را بررسی کنید.'
            : 'Invalid server address. Check the server URL.';
      }
      if (raw.contains('autodiscovery') ||
          raw.contains('well-known') ||
          raw.contains('m_unrecognized') ||
          raw.contains('non-json') ||
          raw.contains('deserialization') ||
          raw.contains('404')) {
        if (action == 'change password') {
          return fa
              ? 'این سرور از تغییر رمز عبور در برنامه پشتیبانی نمی‌کند.'
              : 'This server does not support changing passwords here.';
        }
        return fa
            ? 'سرور ماتریکس در این نشانی پیدا نشد. نشانی سرور را بررسی کنید.'
            : 'No Matrix server was found at this address. Check the server URL.';
      }
      if (raw.contains('500') ||
          raw.contains('502') ||
          raw.contains('503') ||
          raw.contains('504') ||
          raw.contains('bad gateway') ||
          raw.contains('service unavailable')) {
        return fa
            ? 'سرور موقتاً در دسترس نیست. چند لحظه بعد دوباره تلاش کنید.'
            : 'The server is temporarily unavailable. Please try again shortly.';
      }
    }
    if (raw.contains('timed out') || raw.contains('timeout')) {
      if (isAuth) {
        return fa
            ? 'پاسخ سرور بیش از حد طول کشید. اتصال اینترنت و نشانی سرور را بررسی کنید.'
            : 'Server timed out. Check your internet connection and server address.';
      }
      if (action == 'send message') {
        return fa
            ? 'اتصال به سرور بیش از حد طول کشید — در صف ارسال نگه داشته شد.'
            : 'Connection timed out — could not $action. Kept in queue.';
      }
      return fa
          ? 'اتصال به سرور بیش از حد طول کشید — دوباره تلاش کنید.'
          : 'Connection timed out — could not $action.';
    }
    if (raw.contains('socketexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('connection refused') ||
        raw.contains('no such host') ||
        raw.contains('unreachable') ||
        raw.contains('connect') ||
        raw.contains('network') ||
        raw.contains('connection error') ||
        raw.contains('dns') ||
        raw.contains('unexpected-eof')) {
      if (isAuth) {
        return fa
            ? 'امکان اتصال به سرور وجود ندارد. اینترنت و نشانی سرور را بررسی کنید.'
            : 'Could not reach the server. Check your internet connection and server address.';
      }
      return fa
          ? 'مشکل در اتصال به سرور — دوباره تلاش کنید.'
          : 'Network issue — could not $action. Check your connection.';
    }
    if (raw.contains('room not found')) {
      return fa ? 'این گفتگو در حساب فعلی پیدا نشد.' : 'Conversation not found in this account.';
    }
    return fa ? 'انجام عملیات ناموفق بود. دوباره تلاش کنید.' : 'Could not $action. Please try again.';
  }

  void _upsertPendingOutgoing(PendingOutgoing item) {
    final idx = _pendingQueue.indexWhere(
      (p) => p.roomId == item.roomId && p.localId == item.localId,
    );
    if (idx != -1) {
      _pendingQueue[idx] = item;
    } else {
      _pendingQueue.add(item);
    }
  }

  Future<void> _refreshPendingSendsForRoom(String roomId, int gen) async {
    try {
      final items = await matrixService.listPendingSends(roomId);
      if (gen != _selectRoomGen || selectedRoomId != roomId) return;
      _pendingQueue.removeWhere((p) => p.roomId == roomId);
      _pendingQueue.addAll(items);
      notifyListeners();
    } catch (_) {}
  }

  void _setOptimisticStatus(String roomId, String id, DeliveryStatus status) {
    final optList = _optimisticByRoom[roomId];
    if (optList == null) return;
    final optIdx = optList.indexWhere((m) => m.id == id);
    if (optIdx == -1) return;
    final old = optList[optIdx];
    final updated = List<ChatMessage>.from(optList);
    updated[optIdx] = ChatMessage(
      id: old.id,
      roomId: old.roomId,
      senderId: old.senderId,
      senderName: old.senderName,
      body: old.body,
      timestampMs: old.timestampMs,
      isOwn: true,
      deliveryStatus: status,
      replyToEventId: old.replyToEventId,
      mediaKind: old.mediaKind,
      mediaFilename: old.mediaFilename,
      mediaSourceJson: old.mediaSourceJson,
      reactions: old.reactions,
      forwardedFromSender: old.forwardedFromSender,
      forwardedFromRoom: old.forwardedFromRoom,
    );
    _optimisticByRoom[roomId] = updated;
  }

  void _rebindOptimisticId(String roomId, String oldId, String newId) {
    if (newId.isEmpty || newId == oldId) return;
    final optList = _optimisticByRoom[roomId];
    if (optList == null) return;
    final optIdx = optList.indexWhere((m) => m.id == oldId);
    if (optIdx == -1) return;
    final old = optList[optIdx];
    final updated = List<ChatMessage>.from(optList);
    updated[optIdx] = ChatMessage(
      id: newId,
      roomId: old.roomId,
      senderId: old.senderId,
      senderName: old.senderName,
      body: old.body,
      timestampMs: old.timestampMs,
      isOwn: true,
      deliveryStatus: DeliveryStatus.sending,
      replyToEventId: old.replyToEventId,
      mediaKind: old.mediaKind,
      mediaFilename: old.mediaFilename,
      mediaSourceJson: old.mediaSourceJson,
      reactions: old.reactions,
      forwardedFromSender: old.forwardedFromSender,
      forwardedFromRoom: old.forwardedFromRoom,
    );
    _optimisticByRoom[roomId] = updated;
  }

  Future<void> retryPending(PendingOutgoing item) async {
    final idx = _pendingQueue.indexWhere(
      (p) => p.roomId == item.roomId && p.localId == item.localId,
    );
    if (idx != -1) {
      _pendingQueue[idx] = _pendingQueue[idx].copyWith(
        status: PendingSendStatus.sending,
        error: '',
      );
    }
    _setOptimisticStatus(item.roomId, item.localId, DeliveryStatus.sending);
    notifyListeners();
    try {
      // Synchronous pre-queue failures (synthetic local-* IDs) never received
      // an SDK TransactionId, so re-submit once to enqueue them properly.
      // Real SDK TransactionIds strictly use retryPendingSend (single send path).
      if (item.localId.startsWith('local-')) {
        final String txnId;
        if (item.replyToEventId != null && item.replyToEventId!.isNotEmpty) {
          txnId = await matrixService.sendReplyMessage(
            roomId: item.roomId,
            replyToEventId: item.replyToEventId!,
            body: item.body,
          );
        } else {
          txnId = await matrixService.sendTextMessage(
            roomId: item.roomId,
            body: item.body,
          );
        }
        if (txnId.isNotEmpty) {
          _rebindOptimisticId(item.roomId, item.localId, txnId);
          final pIdx = _pendingQueue.indexWhere(
            (p) => p.roomId == item.roomId && p.localId == item.localId,
          );
          if (pIdx != -1) {
            _pendingQueue[pIdx] = PendingOutgoing(
              localId: txnId,
              roomId: item.roomId,
              body: item.body,
              replyToEventId: item.replyToEventId,
              status: PendingSendStatus.sending,
              error: '',
            );
          }
          notifyListeners();
        }
      } else {
        await matrixService.retryPendingSend(
          roomId: item.roomId,
          transactionId: item.localId,
        );
      }
    } catch (e) {
      final errIdx = _pendingQueue.indexWhere(
        (p) => p.roomId == item.roomId && p.localId == item.localId,
      );
      if (errIdx != -1) {
        _pendingQueue[errIdx] = _pendingQueue[errIdx].copyWith(
          status: PendingSendStatus.failedPermanent,
          error: _friendlyError(e),
        );
      }
      _setOptimisticStatus(item.roomId, item.localId, DeliveryStatus.failed);
      notifyListeners();
    }
  }

  void dismissPending(String localId) {
    final idx = _pendingQueue.indexWhere((p) => p.localId == localId);
    final roomId = idx != -1 ? _pendingQueue[idx].roomId : selectedRoomId;
    _pendingQueue.removeWhere((p) => p.localId == localId);
    if (roomId != null) {
      _removeOptimisticMessage(roomId, localId);
      if (!localId.startsWith('local-')) {
        unawaited(
          matrixService
              .cancelPendingSend(roomId: roomId, transactionId: localId)
              .catchError((_) => false),
        );
      }
    }
    notifyListeners();
  }

  Future<void> deleteMessage(ChatMessage msg) async {
    if (msg.id.startsWith('local-')) {
      if (_uploadProgressByLocalId.containsKey(msg.id)) {
        _cancelledUploadIds.add(msg.id);
        _uploadProgressByLocalId.remove(msg.id);
      }
      _removeOptimisticMessage(msg.roomId, msg.id);
      _pendingQueue.removeWhere((p) => p.roomId == msg.roomId && p.body == msg.body);
      isUploading = _uploadProgressByLocalId.isNotEmpty;
      sendError = null;
      notifyListeners();
      return;
    }
    try {
      await matrixService.deleteMessage(roomId: msg.roomId, eventId: msg.id);
      sendError = null;
    } catch (e) {
      sendError = e.toString();
      notifyListeners();
    }
  }

  Future<void> reactToMessage(ChatMessage msg, String emoji) async {
    if (msg.id.startsWith('local-')) return;
    try {
      await matrixService.sendReaction(roomId: msg.roomId, eventId: msg.id, emoji: emoji);
    } catch (e) {
      sendError = e.toString();
      notifyListeners();
    }
  }

  Future<void> togglePin(RoomSummary room, ChatMessage msg) async {
    if (msg.id.startsWith('local-')) return;
    try {
      if (room.pinnedEventIds.contains(msg.id)) {
        await matrixService.unpinMessage(roomId: room.id, eventId: msg.id);
      } else {
        await matrixService.pinMessage(roomId: room.id, eventId: msg.id);
      }
      _setAllRooms(await matrixService.loadRooms());
      notifyListeners();
    } catch (e) {
      sendError = e.toString();
      notifyListeners();
    }
  }

  Future<void> forwardMessage(ChatMessage msg, String targetRoomId) async {
    try {
      final forwardedBody = '↪ Forwarded from ${msg.senderName}:\n${msg.body}';
      await matrixService.sendTextMessage(roomId: targetRoomId, body: forwardedBody);
    } catch (e) {
      sendError = e.toString();
      notifyListeners();
    }
  }

  double? uploadProgressFor(String localId) => _uploadProgressByLocalId[localId];

  void cancelUpload(String localId) {
    _cancelledUploadIds.add(localId);
    _uploadProgressByLocalId.remove(localId);
    for (final roomId in _optimisticByRoom.keys.toList()) {
      _removeOptimisticMessage(roomId, localId);
    }
    isUploading = _uploadProgressByLocalId.isNotEmpty;
    notifyListeners();
  }

  void _removeOptimisticMessage(String roomId, String localId) {
    final current = List<ChatMessage>.from(_optimisticByRoom[roomId] ?? const []);
    final before = current.length;
    current.removeWhere((m) => m.id == localId);
    if (current.length == before) return;
    if (current.isEmpty) {
      _optimisticByRoom.remove(roomId);
    } else {
      _optimisticByRoom[roomId] = current;
    }
  }

  void _markOptimisticFailed(String roomId, String localId) {
    final current = List<ChatMessage>.from(_optimisticByRoom[roomId] ?? const []);
    final idx = current.indexWhere((m) => m.id == localId);
    if (idx == -1) return;
    final old = current[idx];
    current[idx] = ChatMessage(
      id: old.id,
      roomId: old.roomId,
      senderId: old.senderId,
      senderName: old.senderName,
      body: old.body,
      timestampMs: old.timestampMs,
      isOwn: true,
      deliveryStatus: DeliveryStatus.failed,
      mediaKind: old.mediaKind,
      mediaFilename: old.mediaFilename,
      mediaSourceJson: old.mediaSourceJson,
    );
    _optimisticByRoom[roomId] = current;
  }

  bool _looksLikeSticker(String filename, String mimeType) {
    final lower = filename.toLowerCase();
    return RegExp(
          r'^\d{3}_[A-Za-z0-9_-]{6,}(\.(webp|gif|png))?$',
          caseSensitive: false,
        ).hasMatch(filename) ||
        lower.endsWith('.webp') ||
        mimeType.toLowerCase() == 'image/webp';
  }

  String _inferOptimisticMediaKind(String filename, String mimeType) {
    if (_looksLikeSticker(filename, mimeType)) return 'sticker';
    final lowerMime = mimeType.toLowerCase();
    if (lowerMime == 'application/octet-stream') return 'file';
    final lower = filename.toLowerCase();
    if (lowerMime.startsWith('image/') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif') ||
        lower.endsWith('.bmp')) {
      return 'image';
    }
    if (lowerMime.startsWith('video/') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.avi')) {
      return 'video';
    }
    return 'file';
  }

  Future<void> sendFile({
    required String filePath,
    required String filename,
    required String mimeType,
    String caption = '',
  }) async {
    final room = selectedRoom;
    if (room == null) return;
    final trimmedCaption = caption.trim();
    final mediaKind = _inferOptimisticMediaKind(filename, mimeType);
    final localId = 'local-file-${DateTime.now().microsecondsSinceEpoch}';

    final list = List<ChatMessage>.from(_optimisticByRoom[room.id] ?? const []);
    list.add(
      ChatMessage(
        id: localId,
        roomId: room.id,
        senderId: session?.userId ?? '',
        senderName: myProfile?.displayName ??
            session?.userId.split(':').first.replaceFirst('@', '') ??
            'You',
        body: trimmedCaption,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        isOwn: true,
        deliveryStatus: DeliveryStatus.sending,
        mediaKind: mediaKind,
        mediaFilename: filename,
        mediaSourceJson: 'file://$filePath',
      ),
    );
    _optimisticByRoom[room.id] = list;
    _uploadProgressByLocalId[localId] = null;

    isUploading = true;
    sendError = null;
    notifyListeners();
    try {
      await matrixService.sendFileAttachment(
        roomId: room.id,
        filePath: filePath,
        filename: filename,
        mimeType: mimeType,
      );
      if (_cancelledUploadIds.contains(localId)) {
        return;
      }
      _uploadProgressByLocalId.remove(localId);
      _removeOptimisticMessage(room.id, localId);
      if (trimmedCaption.isNotEmpty) {
        await matrixService.sendTextMessage(roomId: room.id, body: trimmedCaption);
      }
    } catch (e) {
      if (_cancelledUploadIds.contains(localId)) {
        return;
      }
      sendError = _friendlyError(e, action: 'upload file');
      _markOptimisticFailed(room.id, localId);
    } finally {
      _cancelledUploadIds.remove(localId);
      _uploadProgressByLocalId.remove(localId);
      isUploading = _uploadProgressByLocalId.isNotEmpty;
      notifyListeners();
    }
  }

  Future<void> sendMediaBatch({
    required List<({String filePath, String filename, String mimeType})> items,
    String caption = '',
  }) async {
    final room = selectedRoom;
    if (room == null || items.isEmpty) return;

    final trimmedCaption = caption.trim();
    if (items.length == 1) {
      final it = items.first;
      await sendFile(
        filePath: it.filePath,
        filename: it.filename,
        mimeType: it.mimeType,
        caption: trimmedCaption,
      );
      return;
    }

    final baseMs = DateTime.now().millisecondsSinceEpoch;
    final senderId = session?.userId ?? '';
    final senderName = myProfile?.displayName ??
        session?.userId.split(':').first.replaceFirst('@', '') ??
        'You';
    final staged = <({
      String localId,
      String filePath,
      String filename,
      String mimeType,
    })>[];

    final list = List<ChatMessage>.from(_optimisticByRoom[room.id] ?? const []);
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final localId = 'local-file-${DateTime.now().microsecondsSinceEpoch}-$i';
      final mediaKind = _inferOptimisticMediaKind(it.filename, it.mimeType);
      list.add(
        ChatMessage(
          id: localId,
          roomId: room.id,
          senderId: senderId,
          senderName: senderName,
          body: i == 0 ? trimmedCaption : '',
          timestampMs: baseMs + i,
          isOwn: true,
          deliveryStatus: DeliveryStatus.sending,
          mediaKind: mediaKind,
          mediaFilename: it.filename,
          mediaSourceJson: 'file://${it.filePath}',
        ),
      );
      _uploadProgressByLocalId[localId] = null;
      staged.add((
        localId: localId,
        filePath: it.filePath,
        filename: it.filename,
        mimeType: it.mimeType,
      ));
    }
    _optimisticByRoom[room.id] = list;
    isUploading = true;
    sendError = null;
    notifyListeners();

    var anySucceeded = false;
    try {
      for (final entry in staged) {
        if (_cancelledUploadIds.contains(entry.localId)) {
          _cancelledUploadIds.remove(entry.localId);
          _uploadProgressByLocalId.remove(entry.localId);
          continue;
        }
        try {
          await matrixService.sendFileAttachment(
            roomId: room.id,
            filePath: entry.filePath,
            filename: entry.filename,
            mimeType: entry.mimeType,
          );
          if (_cancelledUploadIds.contains(entry.localId)) {
            _cancelledUploadIds.remove(entry.localId);
            _uploadProgressByLocalId.remove(entry.localId);
            continue;
          }
          anySucceeded = true;
          _uploadProgressByLocalId.remove(entry.localId);
          _removeOptimisticMessage(room.id, entry.localId);
          notifyListeners();
        } catch (e) {
          _uploadProgressByLocalId.remove(entry.localId);
          if (_cancelledUploadIds.contains(entry.localId)) {
            _cancelledUploadIds.remove(entry.localId);
            continue;
          }
          sendError = _friendlyError(e, action: 'upload media');
          _markOptimisticFailed(room.id, entry.localId);
          notifyListeners();
        }
      }
      if (trimmedCaption.isNotEmpty && anySucceeded) {
        await matrixService.sendTextMessage(roomId: room.id, body: trimmedCaption);
      }
    } catch (e) {
      sendError = e.toString();
    } finally {
      for (final entry in staged) {
        _cancelledUploadIds.remove(entry.localId);
        _uploadProgressByLocalId.remove(entry.localId);
      }
      isUploading = _uploadProgressByLocalId.isNotEmpty;
      notifyListeners();
    }
  }

  Future<Uint8List?> getMediaBytes(
    String mediaSourceJson, {
    String? roomId,
    String? mediaKind,
  }) {
    if (mediaSourceJson.isEmpty) return Future.value(null);
    final cached = _mediaCache[mediaSourceJson];
    if (cached != null) {
      // Promote to MRU.
      _mediaCache.remove(mediaSourceJson);
      _mediaCache[mediaSourceJson] = cached;
      return Future.value(cached);
    }
    final inFlight = _inFlightMedia[mediaSourceJson];
    if (inFlight != null) return inFlight;
    if (_isInFailureCooldown(_failedMediaAt, mediaSourceJson)) {
      return Future.value(null);
    }

    String? resolvedRoomId = roomId ?? selectedRoomId;
    String? resolvedKind = mediaKind;
    if (resolvedKind == null) {
      for (final entry in _messagesByRoom.entries) {
        for (final m in entry.value) {
          if (m.mediaSourceJson == mediaSourceJson) {
            resolvedRoomId ??= entry.key;
            resolvedKind = m.mediaKind;
            break;
          }
        }
        if (resolvedKind != null) break;
      }
    }

    final gen = _accountGen;
    late final Future<Uint8List?> future;
    future = () async {
      try {
        final bytes = await matrixService.downloadMediaBytes(
          mediaSourceJson,
          roomId: resolvedRoomId,
          mediaKind: resolvedKind,
        );
        if (gen != _accountGen) return null;
        if (bytes.isEmpty) {
          _putBoundedCache(_failedMediaAt, mediaSourceJson, DateTime.now(), _maxFailedCacheEntries);
          return null;
        }
        _failedMediaAt.remove(mediaSourceJson);
        _putBoundedCache(_mediaCache, mediaSourceJson, bytes, _maxMediaCacheEntries);
        return bytes;
      } catch (_) {
        if (gen == _accountGen) {
          _putBoundedCache(_failedMediaAt, mediaSourceJson, DateTime.now(), _maxFailedCacheEntries);
        }
        return null;
      } finally {
        if (identical(_inFlightMedia[mediaSourceJson], future)) {
          _inFlightMedia.remove(mediaSourceJson);
        }
      }
    }();
    _inFlightMedia[mediaSourceJson] = future;
    return future;
  }

  Future<void> createDm(String userId) async {
    final roomId = await matrixService.createDm(userId);
    _setAllRooms(await matrixService.loadRooms());
    await selectRoom(roomId);
  }

  Future<void> createGroup({
    required String name,
    String? topic,
    bool encrypted = true,
    List<String> inviteUsers = const [],
  }) async {
    final roomId = await matrixService.createGroup(
      name: name,
      topic: topic,
      encrypted: encrypted,
      inviteUsers: inviteUsers,
    );
    _setAllRooms(await matrixService.loadRooms());
    await selectRoom(roomId);
  }

  Future<void> joinRoom(String roomIdOrAlias) async {
    final roomId = await matrixService.joinRoom(roomIdOrAlias);
    _setAllRooms(await matrixService.loadRooms());
    await selectRoom(roomId);
  }

  Future<void> acceptInvite(String roomId) async {
    await matrixService.acceptInvite(roomId);
    _setAllRooms(await matrixService.loadRooms());
    await selectRoom(roomId);
  }

  Future<void> declineInvite(String roomId) async {
    await matrixService.declineInvite(roomId);
    _setAllRooms(await matrixService.loadRooms());
    if (selectedRoomId == roomId) {
      selectedRoomId = filteredRooms.isNotEmpty ? filteredRooms.first.id : null;
    }
    notifyListeners();
  }

  void setNotifSound(BriskNotifSound next) {
    if (notifSound == next) return;
    notifSound = next;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('notif_sound', next.name)));
  }

  void setCallRingtone(BriskRingtone next) {
    if (callRingtone == next) return;
    callRingtone = next;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('call_ringtone', next.name)));
  }

  void previewNotifSound(BriskNotifSound s) {
    unawaited(soundService.playNotification(s));
  }

  void previewCallRingtone(BriskRingtone r) {
    unawaited(soundService.startRingtone(r));
    Timer(const Duration(milliseconds: 3200), () {
      unawaited(soundService.stopCallAudio());
    });
  }

  void startAddAccount() {
    isAddingAccount = true;
    authError = null;
    authPhase = AuthPhase.loggedOut;
    notifyListeners();
  }

  void cancelAddAccount() {
    if (session != null) {
      isAddingAccount = false;
      authError = null;
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
      unawaited(matrixService.startSync().catchError((_) {}));
      if (selectedRoomId != null) {
        unawaited(selectRoom(selectedRoomId!));
      }
      _syncBackgroundWatcher();
    }
  }

  void _saveCurrentAccountCache() {
    final uid = session?.userId;
    if (uid == null || uid.isEmpty) return;
    _accountCaches[uid] = _AccountCacheSnapshot(
      rooms: List<RoomSummary>.from(_allRooms),
      messagesByRoom: {
        for (final e in _messagesByRoom.entries) e.key: List<ChatMessage>.from(e.value),
      },
      membersByRoom: {
        for (final e in _membersByRoom.entries) e.key: List<RoomMember>.from(e.value),
      },
      loadedRooms: Set<String>.from(_loadedRooms),
      selectedRoomId: selectedRoomId,
      myProfile: myProfile,
      encryptionStatus: encryptionStatus,
      serverCapabilities: serverCapabilities,
    );
  }

  bool _restoreAccountCache(String userId) {
    final snap = _accountCaches[userId];
    _selectRoomGen++;
    _optimisticByRoom.clear();
    _uploadProgressByLocalId.clear();
    _cancelledUploadIds.clear();
    isUploading = false;
    _loadingRooms.clear();
    _loadingOlderRooms.clear();
    _historyLimitByRoom.clear();
    _draftsByRoom.clear();
    _pendingQueue.clear();
    replyingTo = null;
    editingMessage = null;
    sendError = null;

    if (snap == null) {
      _setAllRooms(const []);
      _messagesByRoom.clear();
      _membersByRoom.clear();
      _loadedRooms.clear();
      selectedRoomId = null;
      myProfile = null;
      encryptionStatus = null;
      serverCapabilities = ServerCapabilities.unknown;
      return false;
    }

    _setAllRooms(List<RoomSummary>.from(snap.rooms));
    _messagesByRoom
      ..clear()
      ..addAll({
        for (final e in snap.messagesByRoom.entries) e.key: List<ChatMessage>.from(e.value),
      });
    _membersByRoom
      ..clear()
      ..addAll({
        for (final e in snap.membersByRoom.entries) e.key: List<RoomMember>.from(e.value),
      });
    _loadedRooms
      ..clear()
      ..addAll(snap.loadedRooms);
    selectedRoomId = snap.selectedRoomId;
    myProfile = snap.myProfile;
    encryptionStatus = snap.encryptionStatus;
    serverCapabilities = snap.serverCapabilities;
    return true;
  }

  Future<void> switchAccount(String userId) async {
    if (session?.userId == userId) return;
    SessionInfo? target;
    for (final a in accounts) {
      if (a.userId == userId) target = a;
    }
    if (target == null) return;

    final previousSession = session;
    final previousAuthPhase = authPhase;

    // Stop outgoing typing and mark old account unavailable BEFORE switching client.
    _stopTyping();
    _announceOwnPresence('unavailable');
    await (onAccountChangedOrLogout?.call() ?? Future<void>.value())
        .catchError((_) {});

    final gen = ++_accountGen;
    isSwitchingAccount = true;
    isUpdating = true;
    _syncErrorFirstSeenAt = null;
    _syncErrorGraceTimer?.cancel();
    _syncErrorGraceTimer = null;
    _backgroundWatcher.stop();
    _saveCurrentAccountCache();
    final hasCache = _restoreAccountCache(target.userId);
    _lastUnreadByRoom.clear();
    _lastMarkedEventByRoom.clear();
    _lastMarkReadAttemptAtByRoom.clear();
    _scrolledUpByRoom.clear();
    _notifiedEventIds.clear();
    _recentRoomStreamNotifs.clear();
    _recentMsgStreamNotifs.clear();
    _lastSeenBotTsByRoom.clear();
    _presenceEndpointUnsupported = false;
    _lastPresenceFetchAt.clear();
    _avatarCache.clear();
    _inFlightAvatars.clear();
    _failedAvatarAt.clear();
    _mediaCache.clear();
    _inFlightMedia.clear();
    _failedMediaAt.clear();
    userSearchResults = const [];
    isSearchingUsers = false;
    _pendingQueue.clear();
    session = target;
    final nextPrefs = await accountPrefsStore.loadForAccount(target.userId);
    if (gen != _accountGen) return;
    _applyAccountPrefs(nextPrefs);
    authPhase = hasCache ? AuthPhase.loggedIn : AuthPhase.checking;
    // Await all per-account store switches atomically before unlocking UI.
    await Future.wait([
      callHistoryStore.switchAccount(target.userId),
      presenceStore.switchAccount(target.userId),
    ]);
    if (gen != _accountGen) return;
    notifyListeners();

    try {
      await _msgSub?.cancel();
      _msgSub = null;
      await matrixService.stopSync();
      if (gen != _accountGen) return;
      final storePath = await _resolveStorePath(userHint: target.userId);
      final passphrase = await _resolvePassphrase();
      await matrixService.restoreSession(
        session: target,
        storePath: storePath,
        storePassphrase: passphrase,
      );
      if (gen != _accountGen) return;
      _recordStoreOwner(storePath, target.userId);
      await secureStorage.setActiveAccount(userId);
      if (gen != _accountGen) return;
      authPhase = AuthPhase.loggedIn;
      sidebarSection = AppSidebarSection.chats;
      await _afterLogin();
      if (gen != _accountGen) return;
      isSwitchingAccount = false;
    } catch (e) {
      if (gen != _accountGen) return;
      final switchErr = _friendlyError(e, action: 'switch account');
      if (previousSession != null) {
        // Roll back cleanly to previous account instead of dropping to loggedOut.
        session = previousSession;
        _restoreAccountCache(previousSession.userId);
        sendError = switchErr;
        final prevPrefs =
            await accountPrefsStore.loadForAccount(previousSession.userId);
        if (gen != _accountGen) return;
        _applyAccountPrefs(prevPrefs);
        await Future.wait([
          callHistoryStore.switchAccount(previousSession.userId),
          presenceStore.switchAccount(previousSession.userId),
        ]);
        if (gen != _accountGen) return;
        authPhase = previousAuthPhase == AuthPhase.loggedOut
            ? AuthPhase.loggedIn
            : previousAuthPhase;
        try {
          final prevPath = await _resolveStorePath(userHint: previousSession.userId);
          final prevPass = await _resolvePassphrase();
          await matrixService.restoreSession(
            session: previousSession,
            storePath: prevPath,
            storePassphrase: prevPass,
          );
          if (gen == _accountGen) {
            await matrixService.startSync();
          }
        } catch (_) {
          // Best-effort restore of previous backend client; cached UI stays intact.
        }
      } else {
        authError = e.toString();
        authPhase = AuthPhase.loggedOut;
      }
      isSwitchingAccount = false;
      notifyListeners();
    } finally {
      if (gen == _accountGen) {
        isSwitchingAccount = false;
        isUpdating = false;
        notifyListeners();
      }
    }
  }

  Future<int> countPendingUnsentSends() async {
    try {
      final fromSdk = await matrixService.countPendingSends();
      if (fromSdk > 0) return fromSdk;
    } catch (_) {}
    return _pendingQueue.length;
  }

  static String formatUnsentLogoutWarning(int count, {required bool isRtl}) {
    if (count <= 0) return '';
    return isRtl
        ? 'شما $count پیام ارسال‌نشده در صف دارید. با خروج از حساب، این پیام‌ها حذف می‌شوند و قابل بازیابی نیستند.'
        : 'You have $count unsent message${count == 1 ? '' : 's'} queued. Signing out will permanently discard ${count == 1 ? 'it' : 'them'}.';
  }

  Future<void> removeAccount(String userId) async {
    final wasActive = session?.userId == userId;
    _accountCaches.remove(userId);
    await secureStorage.removeAccount(userId);
    await accountPrefsStore.removeAccount(userId);
    accounts = await secureStorage.readAccounts();
    if (!wasActive) {
      try {
        await matrixService.closeAccountClient(userId);
      } catch (_) {}
      if (_storePathResolver == null) {
        final path = await _resolveStorePath(userHint: userId);
        await deleteAccountStoreDirectory(userId, path);
      }
      await _purgeNativeNotificationAttachments();
    }
    if (wasActive) {
      if (accounts.isNotEmpty) {
        try {
          await matrixService.closeAccountClient(userId);
        } catch (_) {}
        if (_storePathResolver == null) {
          final path = await _resolveStorePath(userHint: userId);
          await deleteAccountStoreDirectory(userId, path);
        }
        await _purgeNativeNotificationAttachments();
        session = null;
        await switchAccount(accounts.first.userId);
      } else {
        await logout();
      }
    } else {
      _syncBackgroundWatcher();
      notifyListeners();
    }
  }

  void _clearRoomState() {
    _selectRoomGen++;
    _setAllRooms(const []);
    _messagesByRoom.clear();
    _optimisticByRoom.clear();
    _uploadProgressByLocalId.clear();
    _cancelledUploadIds.clear();
    isUploading = false;
    _membersByRoom.clear();
    _loadingRooms.clear();
    _loadedRooms.clear();
    _loadingOlderRooms.clear();
    _historyLimitByRoom.clear();
    _draftsByRoom.clear();
    _mediaCache.clear();
    _inFlightMedia.clear();
    _failedMediaAt.clear();
    _avatarCache.clear();
    _inFlightAvatars.clear();
    _failedAvatarAt.clear();
    _lastUnreadByRoom.clear();
    _lastMarkedEventByRoom.clear();
    _lastMarkReadAttemptAtByRoom.clear();
    _scrolledUpByRoom.clear();
    _notifiedEventIds.clear();
    _recentRoomStreamNotifs.clear();
    _recentMsgStreamNotifs.clear();
    myProfile = null;
    _pendingQueue.clear();
    selectedRoomId = null;
    savedMessagesRoomId = null;
    isEnsuringSavedMessages = false;
    _legacySavedCleanupDone = false;
    _savedTagsOverrides.clear();
    activeSavedTagFilter = null;
    pendingJumpToEventId = null;
    replyingTo = null;
    editingMessage = null;
  }

  Future<void> logout() async {
    _stopTyping();
    _announceOwnPresence('offline');
    await (onAccountChangedOrLogout?.call() ?? Future<void>.value())
        .catchError((_) {});
    _syncErrorFirstSeenAt = null;
    _syncErrorGraceTimer?.cancel();
    _syncErrorGraceTimer = null;
    _backgroundWatcher.stop();
    await _msgSub?.cancel();
    _msgSub = null;
    await matrixService.stopSync();
    await matrixService.logout();
    final oldUserId = session?.userId;
    await secureStorage.clearSession();
    accounts = await secureStorage.readAccounts();
    if (oldUserId != null && !accounts.any((a) => a.userId == oldUserId)) {
      await accountPrefsStore.removeAccount(oldUserId);
      if (_storePathResolver == null) {
        final path = await _resolveStorePath(userHint: oldUserId);
        await deleteAccountStoreDirectory(oldUserId, path);
      }
    }
    await _purgeNativeNotificationAttachments();
    cacheUsage = CacheUsage.empty;
    _clearRoomState();
    _lastSeenBotTsByRoom.clear();
    _presenceEndpointUnsupported = false;
    _lastPresenceFetchAt.clear();
    session = null;
    _invalidateRoomDerivedCaches();
    encryptionStatus = null;
    serverCapabilities = ServerCapabilities.unknown;
    syncState = SyncConnectionState.disconnected;
    if (oldUserId != null && accounts.isNotEmpty) {
      await switchAccount(accounts.first.userId);
      return;
    }
    _resetAccountPrefs();
    await Future.wait([
      callHistoryStore.switchAccount(null),
      presenceStore.switchAccount(null),
    ]);
    authPhase = AuthPhase.loggedOut;
    notifyListeners();
  }

  void setFolder(ChatFolder folder) {
    if (activeFolder == folder) return;
    activeFolder = folder;
    _filteredRoomsCache = null;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (searchQuery == query) return;
    searchQuery = query;
    _filteredRoomsCache = null;
    notifyListeners();
  }

  void toggleInChatSearch() {
    showInChatSearch = !showInChatSearch;
    if (!showInChatSearch) inChatSearchQuery = '';
    notifyListeners();
  }

  void setInChatSearchQuery(String query) {
    if (inChatSearchQuery == query) return;
    inChatSearchQuery = query;
    notifyListeners();
  }

  void toggleInfoPanel() {
    showInfoPanel = !showInfoPanel;
    notifyListeners();
  }

  void toggleTheme() {
    if (themePreset.brightness == Brightness.dark) {
      setThemePreset(BriskThemePreset.dayCrisp);
    } else {
      setThemePreset(BriskThemePreset.nightBlue);
    }
  }

  int unreadCountForFolder(ChatFolder folder) {
    _ensureFolderMetricsCache();
    return _unreadByFolderCache![folder] ?? 0;
  }

  void setSidebarSection(AppSidebarSection section) {
    if (sidebarSection == section) return;
    sidebarSection = section;
    notifyListeners();
    if (section == AppSidebarSection.chats) {
      markSelectedRoomReadIfVisible();
    }
  }

  void setChatColorMode(ChatColorMode mode) {
    chatColorMode = mode;
    if (mode == ChatColorMode.minimalist) {
      wallpaper = ChatWallpaper.solid;
    } else if (wallpaper == ChatWallpaper.solid) {
      wallpaper = ChatWallpaper.aurora;
    }
    notifyListeners();
    unawaited(_savePref((p) async {
      await p.setString('chat_color_mode', mode.name);
      await p.setString('wallpaper', wallpaper.name);
    }));
  }

  void setUseSystemTheme(bool enabled) {
    useSystemTheme = enabled;
    _hasExplicitThemePref = true;
    if (enabled) {
      final sysBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
      themePreset = sysBrightness == Brightness.dark
          ? BriskThemePreset.nightBlue
          : BriskThemePreset.dayCrisp;
      brightness = sysBrightness;
    }
    notifyListeners();
    unawaited(_savePref((p) => p.setBool('use_system_theme', enabled)));
  }

  void handlePlatformBrightnessChanged(Brightness sysBrightness) {
    if (!useSystemTheme) return;
    final nextPreset = sysBrightness == Brightness.dark
        ? BriskThemePreset.nightBlue
        : BriskThemePreset.dayCrisp;
    if (brightness == sysBrightness && themePreset == nextPreset) return;
    brightness = sysBrightness;
    themePreset = nextPreset;
    notifyListeners();
  }

  void deselectRoom() {
    _stopTyping();
    selectedRoomId = null;
    notifyListeners();
  }

  void setThemePreset(BriskThemePreset next) {
    useSystemTheme = false;
    _hasExplicitThemePref = true;
    themePreset = next;
    brightness = next.brightness;
    notifyListeners();
    unawaited(_savePref((p) async {
      await p.setBool('use_system_theme', false);
      await p.setString('theme_preset', next.name);
      await p.setBool('dark_theme', next.brightness == Brightness.dark);
    }));
  }

  void setSidebarWidth(double next, {bool persist = false}) {
    final clamped = next.clamp(minSidebarWidth, maxSidebarWidth);
    if ((clamped - sidebarWidth).abs() < 0.5 && !persist) return;
    sidebarWidth = clamped;
    notifyListeners();
    if (persist) {
      unawaited(_savePref((p) => p.setDouble('sidebar_width', clamped)));
    }
  }

  void setMessageFontSize(double next) {
    final clamped = next.clamp(11.5, 18.0);
    if (messageFontSize == clamped) return;
    messageFontSize = clamped;
    notifyListeners();
    unawaited(_savePref((p) => p.setDouble('msg_font_size', clamped)));
  }

  void setBubbleRadius(double next) {
    final clamped = next.clamp(6.0, 22.0);
    if (bubbleRadius == clamped) return;
    bubbleRadius = clamped;
    notifyListeners();
    unawaited(_savePref((p) => p.setDouble('bubble_radius', clamped)));
  }

  void setCompactRows(bool value) {
    if (compactRows == value) return;
    compactRows = value;
    notifyListeners();
    unawaited(_savePref((p) => p.setBool('compact_rows', value)));
  }

  void setAnimationsEnabled(bool value) {
    if (animationsEnabled == value) return;
    animationsEnabled = value;
    notifyListeners();
    unawaited(_savePref((p) => p.setBool('animations_enabled', value)));
  }

  void setSendOnEnter(bool value) {
    if (sendOnEnter == value) return;
    sendOnEnter = value;
    notifyListeners();
    unawaited(_savePref((p) => p.setBool('send_on_enter', value)));
  }

  void setNotificationsEnabled(bool value) {
    if (notificationsEnabled == value) return;
    notificationsEnabled = value;
    notifyListeners();
    unawaited(_savePref((p) => p.setBool('notifications_enabled', value)));
  }

  void setSoundEnabled(bool value) {
    if (soundEnabled == value) return;
    soundEnabled = value;
    notifyListeners();
    unawaited(_savePref((p) => p.setBool('sound_enabled', value)));
  }

  void focusChatSearch() {
    chatSearchFocusNode.requestFocus();
  }

  void setAccent(BriskAccent next) {
    if (accent == next) return;
    accent = next;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('accent', next.name)));
  }

  void setWallpaper(ChatWallpaper next) {
    if (wallpaper == next) return;
    wallpaper = next;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('wallpaper', next.name)));
  }

  void setLanguage(AppLanguage next) {
    if (language == next) return;
    language = next;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('lang', language.name)));
  }

  void toggleLanguage() {
    setLanguage(language == AppLanguage.en ? AppLanguage.fa : AppLanguage.en);
  }

  static bool _stringListsEqual(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _roomsListEqual(List<RoomSummary> a, List<RoomSummary> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.id != y.id ||
          x.displayName != y.displayName ||
          x.lastMessage != y.lastMessage ||
          x.unreadCount != y.unreadCount ||
          x.isDirect != y.isDirect ||
          x.isEncrypted != y.isEncrypted ||
          x.encryptionState != y.encryptionState ||
          x.directPeerUserId != y.directPeerUserId ||
          x.isAdminRoom != y.isAdminRoom ||
          x.isPinned != y.isPinned ||
          x.pinOrder != y.pinOrder ||
          x.isInvite != y.isInvite ||
          x.memberCount != y.memberCount ||
          x.lastTimestampMs != y.lastTimestampMs ||
          x.canonicalAlias != y.canonicalAlias ||
          x.topic != y.topic ||
          x.avatarUrl != y.avatarUrl ||
          !_stringListsEqual(x.pinnedEventIds, y.pinnedEventIds)) {
        return false;
      }
    }
    return true;
  }

  static bool _reactionsEqual(List<ReactionCount> a, List<ReactionCount> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].key != b[i].key ||
          a[i].count != b[i].count ||
          a[i].reactedByMe != b[i].reactedByMe) {
        return false;
      }
    }
    return true;
  }

  static bool _messagesListEqual(List<ChatMessage> a, List<ChatMessage> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.id != y.id ||
          x.roomId != y.roomId ||
          x.senderId != y.senderId ||
          x.senderName != y.senderName ||
          x.body != y.body ||
          x.timestampMs != y.timestampMs ||
          x.isOwn != y.isOwn ||
          x.deliveryStatus != y.deliveryStatus ||
          x.isNotice != y.isNotice ||
          x.isEdited != y.isEdited ||
          x.replyToEventId != y.replyToEventId ||
          x.mediaKind != y.mediaKind ||
          x.mediaFilename != y.mediaFilename ||
          x.mediaSourceJson != y.mediaSourceJson ||
          x.forwardedFromSender != y.forwardedFromSender ||
          x.forwardedFromRoom != y.forwardedFromRoom ||
          !_reactionsEqual(x.reactions, y.reactions)) {
        return false;
      }
    }
    return true;
  }

  static bool _membersListEqual(List<RoomMember> a, List<RoomMember> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.userId != y.userId ||
          x.displayName != y.displayName ||
          x.powerLevel != y.powerLevel ||
          x.role != y.role ||
          x.avatarUrl != y.avatarUrl) {
        return false;
      }
    }
    return true;
  }

  static List<String> _normalizeTypingIds(List<String> raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final id in raw) {
      final t = id.trim();
      if (t.isNotEmpty && seen.add(t)) out.add(t);
    }
    return out;
  }

  bool _presenceChangeIsMeaningful({
    required UserPresenceInfo? prev,
    required OnlineState nextState,
    required DateTime? nextLastActiveAt,
    required String? nextStatusMsg,
  }) {
    if (prev == null) return true;
    if (prev.state != nextState) return true;
    final normalizedNextStatus = nextStatusMsg?.trim() ?? '';
    if (prev.statusText != normalizedNextStatus) return true;
    if (nextLastActiveAt != null) {
      if (prev.lastActiveAt == null) return true;
      if (prev.lastActiveAt!.difference(nextLastActiveAt).inSeconds.abs() >= 30) {
        return true;
      }
    }
    return false;
  }

  void _bindGlobalStreams() {
    _syncSub?.cancel();
    _syncSub = matrixService.syncStateStream.listen((state) {
      final nextUpdating = state == SyncConnectionState.syncing ? false : isUpdating;
      if (state == SyncConnectionState.syncing) {
        _syncErrorFirstSeenAt = null;
        _syncErrorGraceTimer?.cancel();
        _syncErrorGraceTimer = null;
        if (_pendingPinOps.isNotEmpty) {
          unawaited(_flushPendingPinOps());
        }
      } else if (state == SyncConnectionState.disconnected) {
        _syncErrorFirstSeenAt = null;
        _syncErrorGraceTimer?.cancel();
        _syncErrorGraceTimer = null;
      } else if (state == SyncConnectionState.error) {
        final now = _clock();
        _syncErrorFirstSeenAt ??= now;
        final elapsed = now.difference(_syncErrorFirstSeenAt!);
        if (elapsed < syncErrorGraceWindow && _syncErrorGraceTimer == null) {
          final remaining = syncErrorGraceWindow - elapsed;
          _syncErrorGraceTimer = Timer(remaining, () {
            _syncErrorGraceTimer = null;
            if (!_disposed && syncState == SyncConnectionState.error) {
              _timelineDirtyOnNotify = true;
              notifyListeners();
            }
          });
        }
      }
      if (syncState == state && isUpdating == nextUpdating) return;
      syncState = state;
      isUpdating = nextUpdating;
      notifyListeners();
    });

    _roomsSub?.cancel();
    _roomsSub = matrixService.roomsStream.listen((rooms) {
      if (isSwitchingAccount) return;
      if (!_pinsTagMigrated && rooms.isNotEmpty) {
        unawaited(_migrateLocalPinsToServerIfNeeded(rooms));
      }
      final isFirstBatch = _lastUnreadByRoom.isEmpty;
      for (final r in rooms) {
        final prevUnread = _lastUnreadByRoom[r.id] ?? 0;
        _lastUnreadByRoom[r.id] = r.unreadCount;
        if (!isFirstBatch &&
            r.unreadCount > prevUnread &&
            !isMuted(r.id) &&
            !isRoomActivelyVisible(r.id) &&
            notificationsEnabled &&
            session != null) {
          final preview = r.lastMessage.isNotEmpty ? r.lastMessage : 'New message';
          if (_shouldSuppressAdminBotPreview(r, preview)) continue;
          if (_consumeRecentCrossStreamNotif(_recentMsgStreamNotifs, r.id, preview)) {
            continue;
          }
          _recentRoomStreamNotifs[r.id] = (preview: preview, at: DateTime.now());
          final latestNonOwn = _findMatchingRecentMessage(r.id, preview);
          if (latestNonOwn != null) {
            if (_notifiedEventIds.contains(latestNonOwn.id)) continue;
            _rememberNotifiedEventId(latestNonOwn.id);
          }
          unawaited(
            _fireActiveAccountNotification(
              notifId: 'msg-${r.id}-${r.unreadCount}',
              room: r,
              preview: preview,
              senderId: latestNonOwn?.senderId,
              senderName: latestNonOwn?.senderName,
            ),
          );
        }
      }
      final roomsChanged = !_roomsListEqual(_allRooms, rooms);
      if (roomsChanged) {
        _setAllRooms(rooms);
      }
      if (selectedRoomId == null && filteredRooms.isNotEmpty) {
        unawaited(selectRoom(filteredRooms.first.id));
      } else {
        if (selectedRoomId != null &&
            (_roomsById[selectedRoomId!]?.unreadCount ?? 0) > 0 &&
            isRoomActivelyVisible(selectedRoomId!)) {
          markSelectedRoomReadIfVisible();
        }
        if (roomsChanged) {
          notifyListeners();
        }
      }
    });

    _typingSub?.cancel();
    _typingSub = matrixService.typingStream.listen((event) {
      if (isSwitchingAccount) return;
      final prev = presenceStore.typingUsersForRoom(event.roomId);
      final next = _normalizeTypingIds(event.userIds);
      final changed = !_stringListsEqual(prev, next);
      // Always refresh PresenceStore so its auto-expiry timer stays current.
      presenceStore.setTypingUsers(event.roomId, event.userIds);
      if (changed) {
        typingNotifier.emit();
        _notifyTypingOnly();
      }
    });

    _presenceSub?.cancel();
    _presenceSub = matrixService.presenceStream.listen((event) {
      if (isSwitchingAccount) return;
      final state = switch (event.state) {
        'online' => OnlineState.online,
        'unavailable' => OnlineState.away,
        _ => OnlineState.offline,
      };
      final lastActiveAt = event.lastActiveAgoMs != null
          ? DateTime.now().subtract(Duration(milliseconds: event.lastActiveAgoMs!))
          : null;
      final prev = presenceStore.profileFor(event.userId);
      if (!_presenceChangeIsMeaningful(
        prev: prev,
        nextState: state,
        nextLastActiveAt: lastActiveAt,
        nextStatusMsg: event.statusMsg,
      )) {
        return;
      }
      presenceStore.updatePresence(
        userId: event.userId,
        state: state,
        lastActiveAt: lastActiveAt,
        statusText: event.statusMsg?.trim() ?? '',
        clearStatusText: event.statusMsg == null || event.statusMsg!.trim().isEmpty,
      );
      notifyListeners();
    });

    _sendQueueSub?.cancel();
    _sendQueueSub = matrixService.sendQueueStream.listen(_handleSendQueueEvent);
  }

  void _handleSendQueueEvent(SendQueueEvent event) {
    if (isSwitchingAccount) return;
    switch (event.kind) {
      case 'new_local_event':
        _upsertPendingOutgoing(
          PendingOutgoing(
            localId: event.transactionId,
            roomId: event.roomId,
            body: event.body ?? '',
            replyToEventId: event.replyToEventId,
            status: event.status ?? PendingSendStatus.sending,
            error: event.error ?? '',
            isMedia: event.isMedia,
          ),
        );
        notifyListeners();
      case 'sent_event':
        _pendingQueue.removeWhere(
          (p) => p.roomId == event.roomId && p.localId == event.transactionId,
        );
        _removeOptimisticMessage(event.roomId, event.transactionId);
        _uploadProgressByLocalId.remove(event.transactionId);
        isUploading = _uploadProgressByLocalId.isNotEmpty;
        notifyListeners();
      case 'cancelled_local_event':
        _pendingQueue.removeWhere(
          (p) => p.roomId == event.roomId && p.localId == event.transactionId,
        );
        _removeOptimisticMessage(event.roomId, event.transactionId);
        _uploadProgressByLocalId.remove(event.transactionId);
        isUploading = _uploadProgressByLocalId.isNotEmpty;
        notifyListeners();
      case 'send_error':
        final status = event.status ??
            ((event.isRecoverable ?? true)
                ? PendingSendStatus.pausedTransient
                : PendingSendStatus.failedPermanent);
        final errText = event.error != null && event.error!.isNotEmpty
            ? _friendlyError(event.error!)
            : '';
        final idx = _pendingQueue.indexWhere(
          (p) => p.roomId == event.roomId && p.localId == event.transactionId,
        );
        if (idx != -1) {
          _pendingQueue[idx] = _pendingQueue[idx].copyWith(
            status: status,
            error: errText,
          );
        } else {
          _pendingQueue.add(
            PendingOutgoing(
              localId: event.transactionId,
              roomId: event.roomId,
              body: event.body ?? '',
              replyToEventId: event.replyToEventId,
              status: status,
              error: errText,
              isMedia: event.isMedia,
            ),
          );
        }
        final optList = _optimisticByRoom[event.roomId];
        if (optList != null) {
          final optIdx = optList.indexWhere((m) => m.id == event.transactionId);
          if (optIdx != -1) {
            final old = optList[optIdx];
            final updated = List<ChatMessage>.from(optList);
            updated[optIdx] = ChatMessage(
              id: old.id,
              roomId: old.roomId,
              senderId: old.senderId,
              senderName: old.senderName,
              body: old.body,
              timestampMs: old.timestampMs,
              isOwn: true,
              deliveryStatus: status == PendingSendStatus.failedPermanent
                  ? DeliveryStatus.failed
                  : DeliveryStatus.sending,
              replyToEventId: old.replyToEventId,
            );
            _optimisticByRoom[event.roomId] = updated;
          }
        }
        notifyListeners();
      case 'retry_event':
        final idx = _pendingQueue.indexWhere(
          (p) => p.roomId == event.roomId && p.localId == event.transactionId,
        );
        if (idx != -1) {
          _pendingQueue[idx] = _pendingQueue[idx].copyWith(
            status: PendingSendStatus.sending,
            error: '',
          );
        }
        _setOptimisticStatus(event.roomId, event.transactionId, DeliveryStatus.sending);
        notifyListeners();
      case 'media_upload':
        if (event.progress != null) {
          _uploadProgressByLocalId[event.transactionId] = event.progress;
          isUploading = _uploadProgressByLocalId.isNotEmpty;
          notifyListeners();
        }
    }
  }

  /// Normalizes `@username` or `@username:domain.com` into a full Matrix user ID.
  String normalizeMentionToUserId(String raw) {
    final trimmed = raw.trim().replaceFirst(RegExp(r'^@+'), '');
    if (trimmed.isEmpty) return '';
    if (trimmed.contains(':')) return '@$trimmed';
    final server = session?.serverName ?? 'example.org';
    return '@$trimmed:$server';
  }

  /// Returns display metadata for inline mention hover pills from known room members / directory.
  ({String displayName, String handle, Uint8List? avatarBytes})? resolveMentionPreview(String raw) {
    final userId = normalizeMentionToUserId(raw);
    if (userId.isEmpty) return null;
    final handle = userId.split(':').first.replaceFirst('@', '');
    if (session?.userId == userId) {
      return (
        displayName: myProfile?.displayName ?? handle,
        handle: handle,
        avatarBytes: cachedAvatarBytes(myProfile?.avatarUrl),
      );
    }
    for (final list in _membersByRoom.values) {
      for (final m in list) {
        if (m.userId.toLowerCase() == userId.toLowerCase()) {
          return (
            displayName: m.displayName.isNotEmpty ? m.displayName : handle,
            handle: handle,
            avatarBytes: cachedAvatarBytes(m.avatarUrl),
          );
        }
      }
    }
    for (final u in userSearchResults) {
      if (u.userId.toLowerCase() == userId.toLowerCase()) {
        return (
          displayName: u.bestName,
          handle: handle,
          avatarBytes: cachedAvatarBytes(u.avatarUrl),
        );
      }
    }
    return (
      displayName: handle,
      handle: handle,
      avatarBytes: null,
    );
  }

  /// Searches global homeserver users for the sidebar search box.
  Future<void> searchUsersDirectory(String query) async {
    final clean = query.trim().replaceFirst(RegExp(r'^@+'), '');
    if (clean.length < 2) {
      _userSearchGen++;
      if (userSearchResults.isNotEmpty || isSearchingUsers) {
        userSearchResults = const [];
        isSearchingUsers = false;
        notifyListeners();
      }
      return;
    }
    final gen = ++_userSearchGen;
    isSearchingUsers = true;
    notifyListeners();
    try {
      final results = await matrixService.searchUsers(clean, limit: 12);
      if (gen != _userSearchGen) return;
      final myId = session?.userId.toLowerCase();
      userSearchResults =
          results.where((u) => u.userId.toLowerCase() != myId).toList();
    } catch (_) {
      if (gen != _userSearchGen) return;
      userSearchResults = const [];
    } finally {
      if (gen == _userSearchGen) {
        isSearchingUsers = false;
        notifyListeners();
      }
    }
  }

  /// Returns a human typing label for a room (`typing…`, `Ali is typing…`, etc.).
  String? typingLabelForRoom(String roomId, {bool shortForm = false}) {
    final ids = presenceStore.typingUsersForRoom(roomId);
    if (ids.isEmpty) return null;
    final myId = session?.userId;
    final others = ids.where((id) => id != myId).toList();
    if (others.isEmpty) return null;
    final room = _roomsById[roomId];
    if ((room?.isDirect ?? false) || shortForm && others.length == 1 && (room?.isDirect ?? false)) {
      return strings.isRtl ? 'در حال نوشتن…' : 'typing…';
    }
    final names = others.map((uid) {
      final members = _membersByRoom[roomId] ?? const [];
      for (final m in members) {
        if (m.userId == uid && m.displayName.trim().isNotEmpty) {
          return m.displayName.trim().split(' ').first;
        }
      }
      return uid.split(':').first.replaceFirst('@', '');
    }).toList();
    if (names.length == 1) {
      return strings.isRtl
          ? '${names.first} در حال نوشتن…'
          : '${names.first} is typing…';
    }
    if (names.length == 2) {
      return strings.isRtl
          ? '${names[0]} و ${names[1]} در حال نوشتن…'
          : '${names[0]} and ${names[1]} are typing…';
    }
    return strings.isRtl
        ? '${names.length} نفر در حال نوشتن…'
        : '${names.length} people are typing…';
  }

  /// Finds the peer member ID for a direct chat room.
  String? directPeerUserId(RoomSummary room) {
    if (!room.isDirect) return null;
    final fromSummary = room.directPeerUserId?.trim();
    if (fromSummary != null && fromSummary.isNotEmpty) return fromSummary;
    final myId = session?.userId;
    final members = _membersByRoom[room.id] ?? const [];
    for (final m in members) {
      if (m.userId != myId) return m.userId;
    }
    return null;
  }

  /// Forwards a message to multiple rooms and/or Saved Messages with optional comment & hideSender.
  Future<void> forwardMessageToTargets({
    required ChatMessage message,
    required List<String> targetRoomIds,
    bool includeSavedMessages = false,
    bool hideSender = false,
    String comment = '',
  }) async {
    final sourceRoom = _roomsById[message.roomId];
    final senderLabel = message.senderName.isNotEmpty
        ? message.senderName
        : message.senderId.split(':').first.replaceFirst('@', '');

    final targets = <String>[...targetRoomIds];
    if (includeSavedMessages) {
      final savedId = await ensureSavedMessagesRoom();
      if (savedId != null && savedId.isNotEmpty && !targets.contains(savedId)) {
        targets.add(savedId);
      }
    }

    for (final targetId in targets) {
      if (comment.trim().isNotEmpty) {
        await matrixService.sendTextMessage(roomId: targetId, body: comment.trim());
      }
      if (hideSender) {
        if (message.mediaSourceJson != null && message.mediaSourceJson!.isNotEmpty) {
          await matrixService.forwardMessage(
            targetRoomId: targetId,
            body: message.body,
            sourceSender: '',
            mediaKind: message.mediaKind,
            mediaFilename: message.mediaFilename,
            mediaSourceJson: message.mediaSourceJson,
          );
        } else {
          await matrixService.sendTextMessage(roomId: targetId, body: message.body);
        }
      } else {
        await matrixService.forwardMessage(
          targetRoomId: targetId,
          body: message.body,
          sourceSender: senderLabel,
          sourceRoom: sourceRoom?.displayName,
          mediaKind: message.mediaKind,
          mediaFilename: message.mediaFilename,
          mediaSourceJson: message.mediaSourceJson,
        );
      }
    }
  }

  /// Fetches live presence for a user (best-effort; Conduit may return null).
  Future<void> refreshUserPresence(String userId) async {
    if (_presenceEndpointUnsupported) return;
    final PresenceUpdateEvent? p;
    try {
      p = await matrixService.getUserPresence(userId);
    } catch (e) {
      if (_isPresenceUnsupportedError(e)) {
        _presenceEndpointUnsupported = true;
      }
      return;
    }
    if (p == null) return;
    final state = switch (p.state) {
      'online' => OnlineState.online,
      'unavailable' => OnlineState.away,
      _ => OnlineState.offline,
    };
    final lastActiveAt = p.lastActiveAgoMs != null
        ? DateTime.now().subtract(Duration(milliseconds: p.lastActiveAgoMs!))
        : null;
    final prev = presenceStore.profileFor(p.userId);
    if (!_presenceChangeIsMeaningful(
      prev: prev,
      nextState: state,
      nextLastActiveAt: lastActiveAt,
      nextStatusMsg: p.statusMsg,
    )) {
      return;
    }
    presenceStore.updatePresence(
      userId: p.userId,
      state: state,
      lastActiveAt: lastActiveAt,
      statusText: p.statusMsg?.trim() ?? '',
      clearStatusText: p.statusMsg == null || p.statusMsg!.trim().isEmpty,
    );
    notifyListeners();
  }

  /// Updates own bio/status/activity locally (per-account) and best-effort status on server.
  Future<void> updateMyBio(String bio) async {
    await presenceStore.setMyBio(bio);
    notifyListeners();
  }

  Future<void> updateMyStatus(String emoji, String text) async {
    await presenceStore.setMyStatus(emoji, text);
    final statusMsg = [emoji.trim(), text.trim()].where((s) => s.isNotEmpty).join(' ');
    unawaited(matrixService.setMyPresence(
      state: 'online',
      statusMsg: statusMsg.isEmpty ? null : statusMsg,
    ));
    notifyListeners();
  }

  Future<void> updateMyActivity(ActivityKind kind, String title, String detail) async {
    if (kind == ActivityKind.none) {
      await presenceStore.clearMyActivity();
    } else {
      await presenceStore.setMyActivity(kind: kind, title: title, detail: detail);
    }
    notifyListeners();
  }

  Future<void> updateLastSeenPrivacy(LastSeenPrivacy privacy) async {
    await presenceStore.setLastSeenPrivacy(privacy);
    if (privacy == LastSeenPrivacy.nobody) {
      unawaited(matrixService.setMyPresence(state: 'offline'));
    } else {
      unawaited(matrixService.setMyPresence(state: 'online'));
    }
    notifyListeners();
  }

  void _recordStoreOwner(String storePath, String userId) {
    if (_storePathResolver != null || userId.isEmpty) return;
    try {
      final dir = Directory(storePath);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      File('$storePath/.owner').writeAsStringSync(userId, flush: true);
    } catch (_) {}
  }

  String? _readStoreOwner(String storePath) {
    try {
      final f = File('$storePath/.owner');
      if (!f.existsSync()) return null;
      final owner = f.readAsStringSync().trim();
      return owner.isEmpty ? null : owner;
    } catch (_) {
      return null;
    }
  }

  Future<String> _resolveStorePath({String? userHint}) async {
    if (_storePathResolver != null) return _storePathResolver();
    final dir = await getApplicationSupportDirectory();
    final legacyPath = '${dir.path}/matrix_store';
    if (userHint == null || userHint.isEmpty) return legacyPath;

    // 1. Always prefer the exact legacy store if it belongs to this account.
    final legacyDir = Directory(legacyPath);
    if (legacyDir.existsSync()) {
      final legacyOwner = _readStoreOwner(legacyPath);
      if (legacyOwner == userHint) return legacyPath;
      // Legacy store without an owner marker: only reuse for the single/first account
      // and never while adding an additional account.
      if (legacyOwner == null &&
          !isAddingAccount &&
          (accounts.isEmpty || accounts.first.userId == userHint)) {
        return legacyPath;
      }
    }

    // 2. Otherwise use a dedicated per-account store directory (never share across accounts).
    final safe = userHint.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${dir.path}/matrix_store_$safe';
  }

  Future<String> _resolvePassphrase() => secureStorage.getOrCreateStorePassphrase(() {
        final rng = Random.secure();
        final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
        return base64UrlEncode(bytes);
      });

  /// Opens the target account and room when the user clicks a native notification.
  Future<void> openNotificationTarget({
    String? accountUserId,
    String? roomId,
  }) async {
    if (accountUserId != null &&
        accountUserId.isNotEmpty &&
        session?.userId != accountUserId) {
      await switchAccount(accountUserId);
    }
    sidebarSection = AppSidebarSection.chats;
    if (roomId != null && roomId.isNotEmpty) {
      await selectRoom(roomId);
    } else {
      notifyListeners();
    }
  }

  void _syncBackgroundWatcher() {
    if (session == null) {
      _backgroundWatcher.stop();
      return;
    }
    final displayNames = <String, String?>{
      for (final a in accounts) a.userId: profileForAccount(a.userId)?.displayName,
    };
    _backgroundWatcher.updateAccounts(
      accounts: accounts,
      activeUserId: session?.userId,
      displayNames: displayNames,
    );
  }

  String _accountDisplayLabel(SessionInfo account) {
    final name = profileForAccount(account.userId)?.displayName?.trim();
    if (name != null && name.isNotEmpty) {
      return '$name · ${account.userId}';
    }
    return account.userId;
  }

  bool _shouldSuppressAdminBotPreview(RoomSummary r, String preview) {
    if (!r.isAdminRoom) return false;
    // Keep routine bot commands/replies muted while allowing important alerts
    // (new registrations, updates, warnings, runtime errors) to notify admins.
    final previewLower = preview.trimLeft().toLowerCase();
    final isImportantAlert = RegExp(
      r'\b(new user|user registered|account created|update available|new version|security update|warning|critical|fatal|panic|crashed|out of memory|failed to|database error|server error)\b',
      caseSensitive: false,
    ).hasMatch(previewLower);
    if (isImportantAlert) return false;
    return previewLower.startsWith('@conduit:') ||
        previewLower.startsWith('!admin') ||
        previewLower.startsWith('conduit:') ||
        previewLower.startsWith('error: unrecognized') ||
        previewLower.startsWith('rooms:') ||
        previewLower.startsWith('usage: @conduit:') ||
        previewLower.startsWith('approximate memory usage');
  }

  void _rememberNotifiedEventId(String eventId) {
    _notifiedEventIds.add(eventId);
    while (_notifiedEventIds.length > _maxNotifiedEventIds) {
      _notifiedEventIds.remove(_notifiedEventIds.first);
    }
  }

  bool _consumeRecentCrossStreamNotif(
    Map<String, ({String preview, DateTime at})> map,
    String roomId,
    String preview,
  ) {
    final entry = map[roomId];
    if (entry == null) return false;
    final age = DateTime.now().difference(entry.at);
    if (age > const Duration(seconds: 10)) {
      map.remove(roomId);
      return false;
    }
    if (entry.preview == preview) {
      map.remove(roomId);
      return true;
    }
    return false;
  }

  ChatMessage? _findMatchingRecentMessage(String roomId, String preview) {
    final msgs = _messagesByRoom[roomId];
    if (msgs == null || msgs.isEmpty) return null;
    for (var i = msgs.length - 1; i >= 0 && i >= msgs.length - 5; i--) {
      final m = msgs[i];
      if (!m.isOwn && !m.id.startsWith('local-') && m.body == preview) {
        return m;
      }
    }
    return null;
  }

  Future<Uint8List?> _resolveNotificationAvatarBytes({
    required RoomSummary room,
    String? senderId,
  }) async {
    String? mxcUrl;
    final members = _membersByRoom[room.id] ?? const [];
    if (!room.isDirect && senderId != null && senderId.isNotEmpty) {
      for (final m in members) {
        if (m.userId == senderId && (m.avatarUrl?.isNotEmpty ?? false)) {
          mxcUrl = m.avatarUrl;
          break;
        }
      }
    }
    mxcUrl ??= (room.avatarUrl?.isNotEmpty ?? false) ? room.avatarUrl : null;
    if (mxcUrl == null && room.isDirect) {
      final peerId = senderId ?? directPeerUserId(room);
      if (peerId != null) {
        for (final m in members) {
          if (m.userId == peerId && (m.avatarUrl?.isNotEmpty ?? false)) {
            mxcUrl = m.avatarUrl;
            break;
          }
        }
      }
    }
    if (mxcUrl == null || mxcUrl.isEmpty) return null;
    final cached = cachedAvatarBytes(mxcUrl);
    if (cached != null) return cached;
    try {
      return await getAvatarBytes(mxcUrl).timeout(
        const Duration(milliseconds: 1200),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    }
  }

  String _messageNotificationPreview(ChatMessage message) {
    final text = message.body.trim();
    if (text.isNotEmpty) return text;
    return switch (message.mediaKind) {
      'image' => 'Photo',
      'video' => 'Video',
      'audio' || 'voice' => 'Audio',
      'file' => 'File',
      'sticker' => 'Sticker',
      _ => 'New message',
    };
  }

  Future<void> _notifyIncomingActiveRoomMessage({
    required RoomSummary room,
    required ChatMessage message,
  }) async {
    if (_notifiedEventIds.contains(message.id)) return;
    final preview = _messageNotificationPreview(message);
    if (_shouldSuppressAdminBotPreview(room, preview)) return;
    if (_consumeRecentCrossStreamNotif(_recentRoomStreamNotifs, room.id, preview)) {
      _rememberNotifiedEventId(message.id);
      return;
    }
    _rememberNotifiedEventId(message.id);
    _recentMsgStreamNotifs[room.id] = (preview: preview, at: DateTime.now());
    final senderLabel = message.senderName.trim().isNotEmpty
        ? message.senderName.trim()
        : message.senderId.split(':').first.replaceFirst('@', '');
    await _fireActiveAccountNotification(
      notifId: 'msg-${room.id}-${message.id}',
      room: room,
      preview: preview,
      senderId: message.senderId,
      senderName: senderLabel,
    );
  }

  Future<void> _fireActiveAccountNotification({
    required String notifId,
    required RoomSummary room,
    required String preview,
    String? senderId,
    String? senderName,
  }) async {
    final activeSession = session;
    if (activeSession == null || isSwitchingAccount) return;
    final maskNotification =
        appLockService.isLocked && appLockService.hideNotificationsWhenLocked;
    final avatarBytes = maskNotification
        ? null
        : await _resolveNotificationAvatarBytes(room: room, senderId: senderId);
    if (session?.userId != activeSession.userId || isSwitchingAccount) return;

    final isGroup = !room.isDirect;
    final cleanSender = senderName?.trim();
    final effectiveBody = maskNotification
        ? (strings.isRtl ? 'پیام جدید' : 'New message')
        : (isGroup && cleanSender != null && cleanSender.isNotEmpty
            ? '$cleanSender: $preview'
            : preview);
    await notificationService.showMessageNotification(
      id: notifId,
      title: maskNotification ? 'Brisk' : room.displayName,
      accountLabel: maskNotification ? '' : _accountDisplayLabel(activeSession),
      body: effectiveBody,
      sound: soundEnabled ? notifSound : BriskNotifSound.silent,
      avatarBytes: avatarBytes,
      isLocked: appLockService.isLocked,
      isGroup: isGroup,
      senderName: maskNotification ? null : cleanSender,
      roomId: room.id,
      accountUserId: activeSession.userId,
    );
    if (soundEnabled && notifSound != BriskNotifSound.silent) {
      unawaited(soundService.playNotification(notifSound));
    }
  }

  void _handleBackgroundAlert(BackgroundMessageAlert alert) {
    if (!notificationsEnabled || isMuted(alert.roomId)) return;
    if (session == null || isSwitchingAccount) return;
    if (alert.accountUserId == session?.userId) return;

    final maskNotification =
        appLockService.isLocked && appLockService.hideNotificationsWhenLocked;
    final displayName = alert.accountDisplayName?.trim();
    final accountIdent = (displayName != null && displayName.isNotEmpty)
        ? '$displayName (${alert.accountUserId})'
        : alert.accountUserId;
    final accountLabel = maskNotification
        ? ''
        : (strings.isRtl ? 'به $accountIdent' : 'To $accountIdent');
    final title = maskNotification
        ? 'Brisk'
        : (alert.isGroup ? alert.roomName : alert.senderName);
    final localizedBody = alert.body == 'Encrypted message' && strings.isRtl
        ? 'پیام رمزگذاری‌شده'
        : alert.body;
    final body = maskNotification
        ? (strings.isRtl ? 'پیام جدید' : 'New message')
        : (alert.isGroup ? '${alert.senderName}: $localizedBody' : localizedBody);

    unawaited(
      notificationService.showMessageNotification(
        id: 'bg-${alert.accountUserId}-${alert.eventId}',
        title: title,
        accountLabel: accountLabel,
        body: body,
        sound: soundEnabled ? notifSound : BriskNotifSound.silent,
        avatarBytes: maskNotification ? null : alert.avatarBytes,
        isLocked: appLockService.isLocked,
        isGroup: alert.isGroup,
        senderName: maskNotification ? null : alert.senderName,
        roomId: alert.roomId,
        accountUserId: alert.accountUserId,
      ),
    );
    if (soundEnabled && notifSound != BriskNotifSound.silent) {
      unawaited(soundService.playNotification(notifSound));
    }
  }

  void _notifyTypingOnly() {
    if (_disposed) return;
    // Emit on the base ChangeNotifier for existing listeners without waking
    // `themeNotifier` or `roomsNotifier` or `timelineNotifier`.
    _suppressScopedDispatch = true;
    try {
      super.notifyListeners();
    } finally {
      _suppressScopedDispatch = false;
    }
  }

  bool _disposed = false;
  bool _suppressScopedDispatch = false;

  void emitRoomsChanged() {
    if (_disposed) return;
    _roomsVersion++;
    notifyListeners();
  }

  void emitTimelineChanged() {
    if (_disposed) return;
    _timelineDirtyOnNotify = true;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
    if (_suppressScopedDispatch) return;

    final nextThemeSnap = (
      themePreset,
      accent,
      brightness,
      useSystemTheme,
      animationsEnabled,
      language,
      authPhase,
      showFirstLoginPreferences,
    );
    if (_lastThemeSnap != nextThemeSnap) {
      _lastThemeSnap = nextThemeSnap;
      themeNotifier.emit();
    }

    final nextRoomsSnap = (
      _roomsVersion,
      activeFolder,
      searchQuery,
      syncState,
      isSyncErrorBannerVisible,
      syncError,
      isUpdating,
      isSearchingUsers,
      userSearchResults.length,
      selectedRoomId,
      myProfile?.avatarUrl,
      myProfile?.displayName,
      themePreset,
      accent,
      language,
      compactRows,
      animationsEnabled,
      authPhase,
    );
    if (_lastRoomsSnap != nextRoomsSnap) {
      _lastRoomsSnap = nextRoomsSnap;
      roomsNotifier.emit();
    }

    if (_timelineDirtyOnNotify) {
      _timelineDirtyOnNotify = false;
      timelineNotifier.emit();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    presenceStore.removeListener(_onPresenceStoreChanged);
    _typingTimer?.cancel();
    _typingRoomId = null;
    _lastTypingSentAt = null;
    _syncErrorGraceTimer?.cancel();
    _syncErrorGraceTimer = null;
    _backgroundWatcher.dispose();
    _syncSub?.cancel();
    _roomsSub?.cancel();
    _msgSub?.cancel();
    _typingSub?.cancel();
    _presenceSub?.cancel();
    _sendQueueSub?.cancel();
    themeNotifier.dispose();
    roomsNotifier.dispose();
    timelineNotifier.dispose();
    typingNotifier.dispose();
    dragOverlayState.dispose();
    chatSearchFocusNode.dispose();
    updateService.dispose();
    unawaited(matrixService.dispose());
    super.dispose();
  }
}

class ScopedChangeNotifier extends ChangeNotifier {
  bool _disposed = false;

  void emit() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }
}

class _AccountCacheSnapshot {
  const _AccountCacheSnapshot({
    required this.rooms,
    required this.messagesByRoom,
    required this.membersByRoom,
    required this.loadedRooms,
    required this.selectedRoomId,
    required this.myProfile,
    required this.encryptionStatus,
    required this.serverCapabilities,
  });

  final List<RoomSummary> rooms;
  final Map<String, List<ChatMessage>> messagesByRoom;
  final Map<String, List<RoomMember>> membersByRoom;
  final Set<String> loadedRooms;
  final String? selectedRoomId;
  final MyProfile? myProfile;
  final EncryptionStatus? encryptionStatus;
  final ServerCapabilities serverCapabilities;
}
