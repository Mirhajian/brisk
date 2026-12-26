import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;
import 'dart:math';
import 'dart:typed_data';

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
import '../services/app_lock_service.dart';
import '../services/background_account_watcher.dart';
import '../services/call_history_store.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../services/presence_store.dart';
import '../services/saved_messages_store.dart';

enum AuthPhase { checking, loggedOut, loggingIn, loggedIn }

class AppController extends ChangeNotifier {
  AppController({
    required this.matrixService,
    required this.secureStorage,
    SoundService? soundService,
    NotificationService? notificationService,
    AppLockService? appLockService,
    SavedMessagesStore? savedMessagesStore,
    CallHistoryStore? callHistoryStore,
    PresenceStore? presenceStore,
    this.defaultHomeserverUrl = 'https://example.com',
    Future<String> Function()? storePathResolver,
  })  : soundService = soundService ?? SoundService(),
        notificationService = notificationService ?? NotificationService(),
        appLockService = appLockService ?? AppLockService(),
        savedMessagesStore = savedMessagesStore ?? SavedMessagesStore(),
        callHistoryStore = callHistoryStore ?? CallHistoryStore(),
        presenceStore = presenceStore ?? PresenceStore(),
        _storePathResolver = storePathResolver {
    _backgroundWatcher = BackgroundAccountWatcher(onAlert: _handleBackgroundAlert);
  }

  late final BackgroundAccountWatcher _backgroundWatcher;

  final MatrixService matrixService;
  final SecureStorage secureStorage;
  final SoundService soundService;
  final NotificationService notificationService;
  final AppLockService appLockService;
  final SavedMessagesStore savedMessagesStore;
  final CallHistoryStore callHistoryStore;
  final PresenceStore presenceStore;
  final String defaultHomeserverUrl;
  final Future<String> Function()? _storePathResolver;

  /// Optional UI callback wired by Settings to open Privacy & Security →
  /// Encryption & Chat History directly.
  VoidCallback? onOpenEncryptionSettings;

  AuthPhase authPhase = AuthPhase.checking;
  SessionInfo? session;
  List<SessionInfo> accounts = const [];
  bool isAddingAccount = false;
  String? authError;

  final Map<String, int> _lastUnreadByRoom = {};
  final Map<String, String> _lastMarkedEventByRoom = {};
  final Map<String, bool> _scrolledUpByRoom = {};
  final Set<String> _notifiedEventIds = {};
  final Map<String, ({String preview, DateTime at})> _recentRoomStreamNotifs = {};
  final Map<String, ({String preview, DateTime at})> _recentMsgStreamNotifs = {};
  static const int _maxNotifiedEventIds = 200;
  bool isWindowFocused = true;
  bool showingSavedMessages = false;
  BriskNotifSound notifSound = BriskNotifSound.chime;
  BriskRingtone callRingtone = BriskRingtone.warmMarimba;
  String appIconStyle = 'glass_light';

  static const MethodChannel _nativeAppChannel = MethodChannel('io.github.mirhajian.brisk/native');

  Future<void> setAppIconStyle(String style) async {
    if (appIconStyle == style) return;
    appIconStyle = style;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('app_icon_style', style)));
    try {
      await _nativeAppChannel.invokeMethod<bool>('setAppIcon', {'style': style});
    } catch (_) {}
  }

  SyncConnectionState syncState = SyncConnectionState.disconnected;
  String? get syncError => matrixService.lastSyncError;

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

  Brightness brightness = Brightness.dark;
  BriskThemePreset themePreset = BriskThemePreset.nightBlue;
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

  void clearMediaCache() {
    if (_mediaCache.isEmpty && _failedMediaAt.isEmpty) return;
    _mediaCache.clear();
    _failedMediaAt.clear();
    notifyListeners();
  }

  final FocusNode chatSearchFocusNode = FocusNode();

  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()]+');

  void _invalidateRoomDerivedCaches() {
    _filteredRoomsCache = null;
    _roomsByIdCache = null;
    _unreadByFolderCache = null;
    _totalUnreadCache = null;
    _hasAdminRoomCache = null;
  }

  void _setAllRooms(List<RoomSummary> rooms) {
    _allRooms = rooms;
    _invalidateRoomDerivedCaches();
  }

  void _onMessagesMutated() {
    if (searchQuery.trim().isNotEmpty) {
      _filteredRoomsCache = null;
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
  Timer? _typingTimer;
  String? _typingRoomId;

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
    final combined = optimistic.isEmpty
        ? server
        : <ChatMessage>[...server, ...optimistic];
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

  bool isRoomPinned(RoomSummary room) => room.isPinned || _pinnedRoomIds.contains(room.id);

  Future<void> togglePinRoom(String roomId) async {
    if (_pinnedRoomIds.contains(roomId)) {
      _pinnedRoomIds.remove(roomId);
    } else {
      _pinnedRoomIds.add(roomId);
    }
    _filteredRoomsCache = null;
    notifyListeners();
    unawaited(_savePref((p) => p.setStringList('pinned_rooms', _pinnedRoomIds.toList())));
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
      sidebarSection == AppSidebarSection.chats &&
      !showingSavedMessages &&
      selectedRoomId == roomId &&
      !isTimelineScrolledUp(roomId);

  void setWindowFocused(bool focused) {
    if (isWindowFocused == focused) return;
    isWindowFocused = focused;
    notifyListeners();
    if (focused) {
      markSelectedRoomReadIfVisible();
    }
  }

  void setShowingSavedMessages(bool value) {
    if (showingSavedMessages == value) return;
    showingSavedMessages = value;
    notifyListeners();
    if (!value) {
      markSelectedRoomReadIfVisible();
    }
  }

  void markSelectedRoomReadIfVisible() {
    final roomId = selectedRoomId;
    if (roomId == null || !isRoomActivelyVisible(roomId)) return;
    final msgs = _messagesByRoom[roomId];
    if (msgs == null || msgs.isEmpty) return;
    final lastEvent = msgs.lastWhere(
      (m) => !m.id.startsWith('local-'),
      orElse: () => msgs.last,
    );
    if (lastEvent.id.startsWith('local-')) return;
    if (_lastMarkedEventByRoom[roomId] == lastEvent.id) return;
    _lastMarkedEventByRoom[roomId] = lastEvent.id;
    unawaited(matrixService.markRead(roomId: roomId, eventId: lastEvent.id).catchError((_) {}));
  }

  void _markLatestReadIfVisible(String roomId, List<ChatMessage> msgs) {
    if (msgs.isEmpty || !isRoomActivelyVisible(roomId)) return;
    final lastEvent = msgs.lastWhere(
      (m) => !m.id.startsWith('local-'),
      orElse: () => msgs.last,
    );
    if (lastEvent.id.startsWith('local-')) return;
    if (_lastMarkedEventByRoom[roomId] == lastEvent.id) return;
    _lastMarkedEventByRoom[roomId] = lastEvent.id;
    unawaited(matrixService.markRead(roomId: roomId, eventId: lastEvent.id).catchError((_) {}));
  }

  Future<void> markRoomRead(String roomId) async {
    final msgs = _messagesByRoom[roomId];
    if (msgs != null && msgs.isNotEmpty) {
      await matrixService.markRead(roomId: roomId, eventId: msgs.last.id).catchError((_) {});
    } else {
      final loaded = await matrixService.loadMessages(roomId, limit: 1).catchError((_) => <ChatMessage>[]);
      if (loaded.isNotEmpty) {
        await matrixService.markRead(roomId: roomId, eventId: loaded.last.id).catchError((_) {});
      }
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
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('muted_rooms', _mutedRoomIds.toList());
    } catch (_) {}
  }

  String draftFor(String roomId) => _draftsByRoom[roomId] ?? '';

  void updateDraft(String roomId, String text) {
    _draftsByRoom[roomId] = text;
    if (text.trim().isNotEmpty) {
      final alreadyTyping = _typingRoomId == roomId && (_typingTimer?.isActive ?? false);
      _typingTimer?.cancel();
      _typingRoomId = roomId;
      if (!alreadyTyping) {
        unawaited(matrixService.sendTyping(roomId: roomId, typing: true).catchError((_) {}));
      }
      _typingTimer = Timer(const Duration(seconds: 4), () {
        if (_typingRoomId == roomId) _typingRoomId = null;
        unawaited(matrixService.sendTyping(roomId: roomId, typing: false).catchError((_) {}));
      });
    } else if (_typingRoomId == roomId) {
      _typingTimer?.cancel();
      _typingRoomId = null;
      unawaited(matrixService.sendTyping(roomId: roomId, typing: false).catchError((_) {}));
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
      if (saved == null) {
        _backgroundWatcher.stop();
        unawaited(savedMessagesStore.switchAccount(null));
        unawaited(callHistoryStore.switchAccount(null));
        unawaited(presenceStore.switchAccount(null));
        authPhase = AuthPhase.loggedOut;
        notifyListeners();
        return;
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
      unawaited(savedMessagesStore.switchAccount(saved.userId));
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
      if (isDark != null) {
        brightness = isDark ? Brightness.dark : Brightness.light;
        themePreset = isDark ? BriskThemePreset.nightBlue : BriskThemePreset.dayCrisp;
      }
      final presetName = prefs.getString('theme_preset');
      if (presetName != null) {
        for (final pr in BriskThemePreset.values) {
          if (pr.name == presetName) {
            themePreset = pr;
            brightness = pr.brightness;
          }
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
      useSystemTheme = prefs.getBool('use_system_theme') ?? false;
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
      final muted = prefs.getStringList('muted_rooms');
      if (muted != null) _mutedRoomIds.addAll(muted);
      final pinned = prefs.getStringList('pinned_rooms');
      if (pinned != null) _pinnedRoomIds.addAll(pinned);
      if (muted != null || pinned != null) _invalidateRoomDerivedCaches();
      final savedFolders = prefs.getStringList('visible_folders');
      if (savedFolders != null && savedFolders.isNotEmpty) {
        visibleFolders
          ..clear()
          ..add(ChatFolder.all);
        for (final name in savedFolders) {
          for (final f in ChatFolder.values) {
            if (f.name == name) visibleFolders.add(f);
          }
        }
      }
      final lang = prefs.getString('lang');
      if (lang == 'fa') language = AppLanguage.fa;
      final savedIcon = prefs.getString('app_icon_style');
      if (savedIcon != null && savedIcon.isNotEmpty) {
        appIconStyle = savedIcon;
        unawaited(
          _nativeAppChannel
              .invokeMethod<bool>('setAppIcon', {'style': savedIcon})
              .catchError((_) => false),
        );
      }
    } catch (_) {
      // Tests without platform channel ignore preferences safely.
    }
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
    authPhase = AuthPhase.loggingIn;
    authError = null;
    notifyListeners();

    try {
      final fullHint = username.trim().startsWith('@')
          ? username.trim()
          : '@${username.trim()}:${Uri.tryParse(homeserverUrl.trim())?.host ?? 'example.com'}';
      final storePath = await _resolveStorePath(userHint: fullHint);
      final passphrase = await _resolvePassphrase();
      final info = await matrixService.loginPassword(
        homeserverUrl: homeserverUrl.trim(),
        username: username.trim(),
        password: password,
        storePath: storePath,
        storePassphrase: passphrase,
      );
      _recordStoreOwner(storePath, info.userId);
      await secureStorage.saveAccount(info);
      accounts = await secureStorage.readAccounts();
      session = info;
      _invalidateRoomDerivedCaches();
      isAddingAccount = false;
      _clearRoomState();
      unawaited(savedMessagesStore.switchAccount(info.userId));
      unawaited(callHistoryStore.switchAccount(info.userId));
      unawaited(presenceStore.switchAccount(info.userId));
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
      await _afterLogin();
    } catch (e) {
      authError = _friendlyError(e, action: 'sign in');
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
    }
  }

  Future<void> register({
    required String homeserverUrl,
    required String username,
    required String password,
    String? registrationToken,
  }) async {
    authPhase = AuthPhase.loggingIn;
    authError = null;
    notifyListeners();

    try {
      final fullHint = username.trim().startsWith('@')
          ? username.trim()
          : '@${username.trim()}:${Uri.tryParse(homeserverUrl.trim())?.host ?? 'example.com'}';
      final storePath = await _resolveStorePath(userHint: fullHint);
      final passphrase = await _resolvePassphrase();
      final info = await matrixService.registerAccount(
        homeserverUrl: homeserverUrl.trim(),
        username: username.trim(),
        password: password,
        registrationToken: registrationToken,
        storePath: storePath,
        storePassphrase: passphrase,
      );
      _recordStoreOwner(storePath, info.userId);
      await secureStorage.saveAccount(info);
      accounts = await secureStorage.readAccounts();
      session = info;
      _invalidateRoomDerivedCaches();
      isAddingAccount = false;
      _clearRoomState();
      unawaited(savedMessagesStore.switchAccount(info.userId));
      unawaited(callHistoryStore.switchAccount(info.userId));
      unawaited(presenceStore.switchAccount(info.userId));
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
      await _afterLogin();
    } catch (e) {
      authError = _friendlyError(e, action: 'create account');
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
    }
  }

  Future<void> _afterLogin() async {
    await matrixService.startSync();
    final rooms = await matrixService.loadRooms();
    _setAllRooms(rooms);
    sendError = null;
    unawaited(refreshEncryptionStatus());
    unawaited(refreshMyProfile());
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

  Future<Uint8List?> getAvatarBytes(String mxcUrl) {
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
        final bytes = await matrixService.downloadAvatarBytes(mxcUrl);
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
    unawaited(
      _savePref((p) => p.setStringList('visible_folders', visibleFolders.map((f) => f.name).toList())),
    );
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
          prev.isCrossSigningReady != next.isCrossSigningReady;
      encryptionStatus = next;
      if (changed) notifyListeners();
    } catch (_) {}
  }

  Future<String> enableKeyBackup({String? passphrase}) async {
    final recoveryKey = await matrixService.enableKeyBackup(passphrase: passphrase);
    unawaited(refreshEncryptionStatus());
    return recoveryKey;
  }

  Future<bool> restoreKeyBackup(String recoveryKey) async {
    final ok = await matrixService.restoreKeyBackup(recoveryKey);
    unawaited(refreshEncryptionStatus());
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
    final gen = ++_selectRoomGen;
    selectedRoomId = roomId;
    replyingTo = null;
    editingMessage = null;
    sendError = null;
    if (!_loadedRooms.contains(roomId)) {
      _loadingRooms.add(roomId);
    }
    notifyListeners();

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
    _typingTimer?.cancel();
    _typingRoomId = null;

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
      if (editing != null) {
        await matrixService.editMessage(
          roomId: room.id,
          eventId: editing.id,
          newBody: outgoingBody,
        );
      } else if (replying != null) {
        await matrixService.sendReplyMessage(
          roomId: room.id,
          replyToEventId: replying.id,
          body: outgoingBody,
        );
      } else {
        await matrixService.sendTextMessage(roomId: room.id, body: outgoingBody);
      }
      // Remove optimistic placeholder after server send (and refresh) completes.
      if (editing == null) {
        final current = List<ChatMessage>.from(_optimisticByRoom[room.id] ?? const []);
        current.removeWhere((m) => m.id == localId);
        if (current.isEmpty) {
          _optimisticByRoom.remove(room.id);
        } else {
          _optimisticByRoom[room.id] = current;
        }
        notifyListeners();
      }
    } catch (e) {
      if (editing == null) {
        final current = List<ChatMessage>.from(_optimisticByRoom[room.id] ?? const []);
        final idx = current.indexWhere((m) => m.id == localId);
        if (idx != -1) {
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
            replyToEventId: old.replyToEventId,
          );
          _optimisticByRoom[room.id] = current;
        }
        _pendingQueue.add(
          PendingOutgoing(
            localId: DateTime.now().microsecondsSinceEpoch.toString(),
            roomId: room.id,
            body: outgoingBody,
            replyToEventId: replying?.id,
            error: _friendlyError(e),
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
    final isAuth = action == 'sign in' || action == 'create account';
    if (isAuth) {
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
        return fa
            ? 'نام کاربری یا رمز عبور اشتباه است.'
            : 'Incorrect username or password.';
      }
      if (raw.contains('invalid url') ||
          raw.contains('missing scheme') ||
          raw.contains('relativeurl')) {
        return fa
            ? 'امکان اتصال به سرور وجود ندارد. اینترنت و نشانی سرور را بررسی کنید.'
            : 'Could not reach the server. Check your connection and URL.';
      }
    }
    if (raw.contains('timed out') || raw.contains('timeout')) {
      if (isAuth) {
        return fa
            ? 'امکان اتصال به سرور وجود ندارد. اینترنت و نشانی سرور را بررسی کنید.'
            : 'Could not reach the server. Check your connection and URL.';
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
            : 'Could not reach the server. Check your connection and URL.';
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

  Future<void> retryPending(PendingOutgoing item) async {
    _pendingQueue.removeWhere((p) => p.localId == item.localId);
    notifyListeners();
    try {
      if (item.replyToEventId != null) {
        await matrixService.sendReplyMessage(
          roomId: item.roomId,
          replyToEventId: item.replyToEventId!,
          body: item.body,
        );
      } else {
        await matrixService.sendTextMessage(roomId: item.roomId, body: item.body);
      }
    } catch (e) {
      _pendingQueue.add(
        PendingOutgoing(
          localId: item.localId,
          roomId: item.roomId,
          body: item.body,
          replyToEventId: item.replyToEventId,
          error: e.toString(),
        ),
      );
      notifyListeners();
    }
  }

  void dismissPending(String localId) {
    _pendingQueue.removeWhere((p) => p.localId == localId);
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

  Future<Uint8List?> getMediaBytes(String mediaSourceJson) {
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

    final gen = _accountGen;
    late final Future<Uint8List?> future;
    future = () async {
      try {
        final bytes = await matrixService.downloadMediaBytes(mediaSourceJson);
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
    return true;
  }

  Future<void> switchAccount(String userId) async {
    if (session?.userId == userId) return;
    SessionInfo? target;
    for (final a in accounts) {
      if (a.userId == userId) target = a;
    }
    if (target == null) return;

    final gen = ++_accountGen;
    isSwitchingAccount = true;
    isUpdating = true;
    _backgroundWatcher.stop();
    _saveCurrentAccountCache();
    final hasCache = _restoreAccountCache(target.userId);
    _lastUnreadByRoom.clear();
    _lastMarkedEventByRoom.clear();
    _scrolledUpByRoom.clear();
    _notifiedEventIds.clear();
    _recentRoomStreamNotifs.clear();
    _recentMsgStreamNotifs.clear();
    _avatarCache.clear();
    _inFlightAvatars.clear();
    _failedAvatarAt.clear();
    _mediaCache.clear();
    _inFlightMedia.clear();
    _failedMediaAt.clear();
    userSearchResults = const [];
    isSearchingUsers = false;
    session = target;
    _invalidateRoomDerivedCaches();
    authPhase = hasCache ? AuthPhase.loggedIn : AuthPhase.checking;
    // Isolate Saved Messages, Call History & Presence spaces immediately before any UI frame.
    unawaited(savedMessagesStore.switchAccount(target.userId));
    unawaited(callHistoryStore.switchAccount(target.userId));
    unawaited(presenceStore.switchAccount(target.userId));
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
      isSwitchingAccount = false;
      authPhase = AuthPhase.loggedIn;
      notifyListeners();
      await _afterLogin();
    } catch (e) {
      if (gen != _accountGen) return;
      isSwitchingAccount = false;
      authError = e.toString();
      authPhase = AuthPhase.loggedOut;
      notifyListeners();
    } finally {
      if (gen == _accountGen) {
        isSwitchingAccount = false;
        isUpdating = false;
        notifyListeners();
      }
    }
  }

  Future<void> removeAccount(String userId) async {
    final wasActive = session?.userId == userId;
    await secureStorage.removeAccount(userId);
    accounts = await secureStorage.readAccounts();
    if (wasActive) {
      if (accounts.isNotEmpty) {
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
    _scrolledUpByRoom.clear();
    _notifiedEventIds.clear();
    _recentRoomStreamNotifs.clear();
    _recentMsgStreamNotifs.clear();
    myProfile = null;
    _pendingQueue.clear();
    selectedRoomId = null;
    showingSavedMessages = false;
    replyingTo = null;
    editingMessage = null;
  }

  Future<void> logout() async {
    _typingTimer?.cancel();
    _typingRoomId = null;
    _backgroundWatcher.stop();
    await _msgSub?.cancel();
    _msgSub = null;
    await matrixService.stopSync();
    await matrixService.logout();
    final oldUserId = session?.userId;
    await secureStorage.clearSession();
    accounts = await secureStorage.readAccounts();
    _clearRoomState();
    session = null;
    _invalidateRoomDerivedCaches();
    encryptionStatus = null;
    syncState = SyncConnectionState.disconnected;
    if (oldUserId != null && accounts.isNotEmpty) {
      await switchAccount(accounts.first.userId);
      return;
    }
    unawaited(savedMessagesStore.switchAccount(null));
    unawaited(callHistoryStore.switchAccount(null));
    unawaited(presenceStore.switchAccount(null));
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

  void deselectRoom() {
    selectedRoomId = null;
    notifyListeners();
  }

  void setThemePreset(BriskThemePreset next) {
    useSystemTheme = false;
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

  void toggleLanguage() {
    language = language == AppLanguage.en ? AppLanguage.fa : AppLanguage.en;
    notifyListeners();
    unawaited(_savePref((p) => p.setString('lang', language.name)));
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
          x.isAdminRoom != y.isAdminRoom ||
          x.isPinned != y.isPinned ||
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
    if (nextStatusMsg != null && prev.statusText != nextStatusMsg) return true;
    if (nextState != OnlineState.online && nextLastActiveAt != null) {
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
      if (syncState == state && isUpdating == nextUpdating) return;
      syncState = state;
      isUpdating = nextUpdating;
      notifyListeners();
    });

    _roomsSub?.cancel();
    _roomsSub = matrixService.roomsStream.listen((rooms) {
      if (isSwitchingAccount) return;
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
      } else if (roomsChanged) {
        notifyListeners();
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
      if (changed) notifyListeners();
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
        statusText: event.statusMsg,
      );
      notifyListeners();
    });
  }

  /// Normalizes `@username` or `@username:domain.com` into a full Matrix user ID.
  String normalizeMentionToUserId(String raw) {
    final trimmed = raw.trim().replaceFirst(RegExp(r'^@+'), '');
    if (trimmed.isEmpty) return '';
    if (trimmed.contains(':')) return '@$trimmed';
    final server = session?.serverName ?? 'example.com';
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

    if (includeSavedMessages) {
      if (hideSender) {
        await savedMessagesStore.addNote(
          message.body.isNotEmpty ? message.body : (message.mediaFilename ?? 'Forwarded item'),
        );
      } else {
        await savedMessagesStore.addForwarded(
          text: message.body.isNotEmpty ? message.body : (message.mediaFilename ?? 'Forwarded item'),
          sourceSender: senderLabel,
          sourceRoom: sourceRoom?.displayName,
        );
      }
      if (comment.trim().isNotEmpty) {
        await savedMessagesStore.addNote(comment.trim());
      }
    }

    for (final targetId in targetRoomIds) {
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
    final p = await matrixService.getUserPresence(userId);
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
      statusText: p.statusMsg,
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
      // Legacy store without an owner marker: only reuse for the single/first account.
      if (legacyOwner == null && (accounts.isEmpty || accounts.first.userId == userHint)) {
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
    showingSavedMessages = false;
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

  @override
  void dispose() {
    _typingTimer?.cancel();
    _typingRoomId = null;
    _backgroundWatcher.dispose();
    _syncSub?.cancel();
    _roomsSub?.cancel();
    _msgSub?.cancel();
    _typingSub?.cancel();
    _presenceSub?.cancel();
    dragOverlayState.dispose();
    chatSearchFocusNode.dispose();
    unawaited(matrixService.dispose());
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
  });

  final List<RoomSummary> rooms;
  final Map<String, List<ChatMessage>> messagesByRoom;
  final Map<String, List<RoomMember>> membersByRoom;
  final Set<String> loadedRooms;
  final String? selectedRoomId;
  final MyProfile? myProfile;
  final EncryptionStatus? encryptionStatus;
}
