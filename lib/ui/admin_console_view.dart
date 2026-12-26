import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/admin_commands.dart';
import '../core/admin_response_parser.dart';
import '../core/localization.dart';
import '../core/theme.dart';
import '../services/models.dart';
import 'admin_bar.dart';
import 'widgets/admin_charts.dart';
import 'widgets/motion.dart';

const Color _kSuccessGreen = Color(0xFF2EA67D);
const Color _kWarningAmber = Color(0xFFE59738);
const Color _kDangerRed = Color(0xFFE0626E);
const Color _kIndigoAccent = Color(0xFF6B7FF2);
const Color _kCyanAccent = Color(0xFF2FB4C4);
const Color _kVioletAccent = Color(0xFF9472E8);
const Color _kSlateAccent = Color(0xFF6C8AA8);

const double _kCompactCardBreakpoint = 720.0;

bool _isDarkPalette(BuildContext context, BriskPalette p) =>
    Theme.of(context).brightness == Brightness.dark ||
    p.sidebarBg.computeLuminance() < 0.5;

Color _glassCardFill(BriskPalette p, bool isDark) => isDark
    ? p.surfaceElevated.withValues(alpha: 0.64)
    : Colors.white.withValues(alpha: 0.76);

Color _glassBarFill(BriskPalette p, bool isDark) => isDark
    ? p.surfaceElevated.withValues(alpha: 0.62)
    : Colors.white.withValues(alpha: 0.72);

Color _glassOverlayFill(BriskPalette p, bool isDark) => isDark
    ? p.surfaceElevated.withValues(alpha: 0.78)
    : Colors.white.withValues(alpha: 0.84);

Color _glassBorderColor(bool isDark) => isDark
    ? Colors.white.withValues(alpha: 0.12)
    : Colors.black.withValues(alpha: 0.08);

List<BoxShadow> _glassCardShadow(bool isDark) => <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.07),
        blurRadius: 18,
        offset: const Offset(0, 6),
      ),
    ];

Color _avatarAccentFor(String seed, BriskPalette p) {
  final palette = <Color>[
    p.accent,
    _kIndigoAccent,
    _kSuccessGreen,
    _kCyanAccent,
    _kVioletAccent,
    _kWarningAmber,
    _kSlateAccent,
  ];
  var hash = 0;
  for (final code in seed.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  return palette[hash % palette.length];
}

String _initialsFor(String raw) {
  final cleaned = raw.trim().replaceFirst(RegExp(r'^[@#!]'), '');
  if (cleaned.isEmpty) return '?';
  final parts = cleaned
      .split(RegExp(r'[\s._\-:]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length >= 2) {
    final first = String.fromCharCode(parts[0].runes.first);
    final second = String.fromCharCode(parts[1].runes.first);
    return '$first$second'.toUpperCase();
  }
  return String.fromCharCodes(parts.first.runes.take(2)).toUpperCase();
}

const List<String> _kMonoFallback = <String>[
  'Menlo',
  'Monaco',
  'Consolas',
  'Liberation Mono',
  'monospace',
];

const List<FontFeature> _kTabularFeatures = <FontFeature>[
  FontFeature.tabularFigures(),
];

const List<String> _kRefreshSequence = <String>[
  '--version',
  'memory-usage',
  'list-local-users',
  'list-rooms',
  'incoming-federation',
];

const List<String> _kStatsSequence = <String>[
  '--version',
  'memory-usage',
  'show-config',
];

enum _UserFilter {
  all('All', 'همه'),
  active('Active', 'فعال'),
  deactivated('Deactivated', 'غیرفعال'),
  admins('Admins', 'مدیران'),
  local('Local', 'محلی'),
  otherServers('Other Servers', 'سرورهای دیگر');

  const _UserFilter(this.label, this.faLabel);
  final String label;
  final String faLabel;

  String labelFor(bool fa) => fa ? faLabel : label;
}

enum _UserSort {
  usernameAsc('Username A–Z', 'نام کاربری آ-ی'),
  usernameDesc('Username Z–A', 'نام کاربری ی-آ');

  const _UserSort(this.label, this.faLabel);
  final String label;
  final String faLabel;

  String labelFor(bool fa) => fa ? faLabel : label;
}

enum _RoomFilter {
  all('All', 'همه'),
  empty('Empty (0)', 'خالی (۰)'),
  active('Active (1+)', 'فعال (۱+)'),
  groups('Groups (3+)', 'گروه‌ها (۳+)');

  const _RoomFilter(this.label, this.faLabel);
  final String label;
  final String faLabel;

  String labelFor(bool fa) => fa ? faLabel : label;
}

enum _AdminTab {
  overview('Overview', 'نمای کلی', Icons.dashboard_outlined, Icons.dashboard_rounded),
  users('Users', 'کاربران', Icons.people_outline_rounded, Icons.people_rounded),
  rooms('Rooms', 'اتاق‌ها', Icons.forum_outlined, Icons.forum_rounded),
  federation('Federation', 'فدراسیون', Icons.public_outlined, Icons.public_rounded),
  commands('Commands', 'دستورات', Icons.bolt_outlined, Icons.bolt_rounded),
  logs('Logs', 'گزارش‌ها', Icons.receipt_long_outlined, Icons.receipt_long_rounded);

  const _AdminTab(this.label, this.faLabel, this.icon, this.activeIcon);
  final String label;
  final String faLabel;
  final IconData icon;
  final IconData activeIcon;

  String labelFor(bool fa) => fa ? faLabel : label;
}

class AdminConsoleView extends StatefulWidget {
  const AdminConsoleView({
    super.key,
    required this.serverName,
    required this.messages,
    required this.strings,
    required this.onSendCommand,
    this.onOpenChat,
    this.animationsEnabled = true,
  });

  final String serverName;
  final List<ChatMessage> messages;
  final AppStrings strings;
  final Future<void> Function(String command) onSendCommand;
  final VoidCallback? onOpenChat;
  final bool animationsEnabled;

  @override
  State<AdminConsoleView> createState() => _AdminConsoleViewState();
}

class _AdminConsoleViewState extends State<AdminConsoleView> {
  _AdminTab _selectedTab = _AdminTab.overview;
  late AdminDashboardSnapshot _snapshot;
  String? _lastMessageSignature;

  String? _busyCommand;
  bool _refreshingAll = false;
  int _refreshStep = 0;
  int _refreshTotal = 0;

  // Last command result tracking
  String? _lastCmdSent;
  int? _lastCmdSentAtMs;
  String? _lastCmdBaselineMsgId;
  int _lastCmdBaselineReplyCount = 0;
  String? _lastCmdError;

  // Users tab state
  _UserFilter _userFilter = _UserFilter.all;
  _UserSort _userSort = _UserSort.usernameAsc;
  final TextEditingController _userSearchController = TextEditingController();
  String _userSearchQuery = '';

  // Rooms tab state
  _RoomFilter _roomFilter = _RoomFilter.all;
  final TextEditingController _roomSearchController = TextEditingController();
  String _roomSearchQuery = '';

  // Log tab state
  AdminReplyKind? _logKindFilter;
  final Set<String> _expandedLogIds = <String>{};
  final Set<String> _rawLogIds = <String>{};
  bool _seededInitialExpandedLog = false;

  bool get _fa => widget.strings.isRtl;
  String _tr(String en, String faText) => widget.strings.isRtl ? faText : en;

  Widget _ltrText(
    String text, {
    TextStyle? style,
    int maxLines = 1,
    TextOverflow overflow = TextOverflow.ellipsis,
    TextAlign? textAlign,
  }) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        text,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
        style: style,
      ),
    );
  }

  AdminParsedReply? _findLastCommandReply() {
    if (_lastCmdSent == null || _lastCmdSentAtMs == null) return null;
    final baselineId = _lastCmdBaselineMsgId;
    final sentAtMs = _lastCmdSentAtMs!;
    final hasNewCount = _snapshot.totalBotReplies > _lastCmdBaselineReplyCount;
    for (final reply in _snapshot.recentReplies) {
      final isAfterBaseline = baselineId == null || reply.messageId != baselineId;
      final isFreshTime = reply.timestamp.millisecondsSinceEpoch >= sentAtMs - 1000;
      if ((isAfterBaseline && isFreshTime) || (hasNewCount && isAfterBaseline)) {
        return reply;
      }
      if (baselineId != null && reply.messageId == baselineId) {
        break;
      }
    }
    return null;
  }

  void _dismissLastCommand() {
    setState(() {
      _lastCmdSent = null;
      _lastCmdSentAtMs = null;
      _lastCmdBaselineMsgId = null;
      _lastCmdBaselineReplyCount = 0;
      _lastCmdError = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _userSearchController.addListener(_onUserSearchChanged);
    _roomSearchController.addListener(_onRoomSearchChanged);
    _rebuildSnapshot();
  }

  void _onUserSearchChanged() {
    final next = _userSearchController.text;
    if (next == _userSearchQuery) return;
    setState(() => _userSearchQuery = next);
  }

  void _onRoomSearchChanged() {
    final next = _roomSearchController.text;
    if (next == _roomSearchQuery) return;
    setState(() => _roomSearchQuery = next);
  }

  @override
  void dispose() {
    _userSearchController.removeListener(_onUserSearchChanged);
    _userSearchController.dispose();
    _roomSearchController.removeListener(_onRoomSearchChanged);
    _roomSearchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AdminConsoleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSig = _computeMessageSignature(widget.messages, widget.serverName);
    if (nextSig != _lastMessageSignature ||
        !identical(oldWidget.messages, widget.messages) ||
        oldWidget.serverName != widget.serverName) {
      _rebuildSnapshot();
    }
  }

  String _computeMessageSignature(List<ChatMessage> msgs, String server) {
    if (msgs.isEmpty) return '$server|0';
    final first = msgs.first;
    final last = msgs.last;
    return '$server|${msgs.length}|${first.id}|${last.id}|${last.timestampMs}|${last.body.length}';
  }

  void _rebuildSnapshot() {
    _lastMessageSignature = _computeMessageSignature(widget.messages, widget.serverName);
    _snapshot = AdminResponseParser.buildSnapshot(
      widget.messages,
      serverName: widget.serverName,
    );
    if (!_seededInitialExpandedLog && _snapshot.recentReplies.isNotEmpty) {
      _expandedLogIds.add(_snapshot.recentReplies.first.messageId);
      _seededInitialExpandedLog = true;
    }
  }

  bool get _isBusy => _refreshingAll || _busyCommand != null;

  bool _isDark(BuildContext context, BriskPalette p) =>
      Theme.of(context).brightness == Brightness.dark ||
      p.sidebarBg.computeLuminance() < 0.5;

  Color _primaryFg(BuildContext context, BriskPalette p) =>
      _isDark(context, p) ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

  Color _secondaryFg(BuildContext context, BriskPalette p) =>
      Color.alphaBlend(_primaryFg(context, p).withValues(alpha: 0.25), p.mutedText);

  List<Color> _chartPalette(BriskPalette p) => <Color>[
        p.accent,
        _kIndigoAccent,
        _kSuccessGreen,
        _kWarningAmber,
        _kCyanAccent,
        _kVioletAccent,
        _kDangerRed,
        _kSlateAccent,
      ];

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final p = context.palette;
    final fg = _primaryFg(context, p);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: Duration(milliseconds: isError ? 3200 : 2000),
          backgroundColor: p.surfaceElevated,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: isError ? _kDangerRed.withValues(alpha: 0.5) : p.divider),
          ),
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isError ? Icons.error_outline_rounded : Icons.check_rounded,
                size: 16,
                color: isError ? _kDangerRed : p.accent,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: fg),
                ),
              ),
            ],
          ),
        ),
      );
  }

  void _copyText(String text, {String? label}) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    _showSnack(
      label == null
          ? _tr('Copied to clipboard', 'کپی شد')
          : _tr('Copied $label', '$label کپی شد'),
    );
  }

  Future<void> _sendBareCommand(String rawCommand, {bool checkDestructive = false}) async {
    final command = rawCommand.trim();
    if (command.isEmpty || _refreshingAll) return;

    if (checkDestructive) {
      final warning = AdminCommands.destructiveWarning(
        command,
        serverName: widget.serverName,
      );
      if (warning != null) {
        final confirmed = await confirmDestructiveAdminCommand(
          context: context,
          strings: widget.strings,
          command: AdminCommands.formatCommand(command, widget.serverName),
          warningReason: warning,
        );
        if (!confirmed || !mounted) return;
      }
    }

    final latestReply =
        _snapshot.recentReplies.isNotEmpty ? _snapshot.recentReplies.first : null;
    setState(() {
      _busyCommand = command;
      _lastCmdSent = command;
      _lastCmdSentAtMs = DateTime.now().millisecondsSinceEpoch;
      _lastCmdBaselineMsgId = latestReply?.messageId;
      _lastCmdBaselineReplyCount = _snapshot.totalBotReplies;
      _lastCmdError = null;
    });
    try {
      await widget.onSendCommand(command);
    } catch (err) {
      if (mounted) {
        final errText = err.toString();
        setState(() => _lastCmdError = errText);
        _showSnack(
          _tr('Failed to send command: $errText', 'ارسال دستور ناموفق بود: $errText'),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyCommand = null);
      }
    }
  }

  Future<void> _sendDestructiveCommand(
    String command, {
    required String warningReason,
  }) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty || _refreshingAll) return;
    final confirmed = await confirmDestructiveAdminCommand(
      context: context,
      strings: widget.strings,
      command: AdminCommands.formatCommand(trimmed, widget.serverName),
      warningReason: warningReason,
    );
    if (!confirmed || !mounted) return;
    await _sendBareCommand(trimmed);
  }

  Future<void> _runSequence(List<String> commands) async {
    if (_isBusy || commands.isEmpty) return;
    setState(() {
      _refreshingAll = true;
      _refreshStep = 0;
      _refreshTotal = commands.length;
    });
    try {
      for (var i = 0; i < commands.length; i++) {
        if (!mounted) return;
        setState(() {
          _refreshStep = i + 1;
          _busyCommand = commands[i];
        });
        await widget.onSendCommand(commands[i]);
        if (i < commands.length - 1 && mounted) {
          await Future<void>.delayed(const Duration(milliseconds: 140));
        }
      }
    } catch (err) {
      if (mounted) {
        _showSnack(
          _tr('Refresh interrupted: $err', 'بروزرسانی متوقف شد: $err'),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _refreshingAll = false;
          _busyCommand = null;
          _refreshStep = 0;
          _refreshTotal = 0;
        });
      }
    }
  }

  Future<void> _openCreateUserDialog() async {
    final result = await showDialog<({String username, String password})>(
      context: context,
      builder: (_) => _CreateUserDialog(strings: widget.strings),
    );
    if (result == null || !mounted) return;
    final cmd = result.password.isEmpty
        ? 'create-user ${result.username}'
        : 'create-user ${result.username} ${result.password}';
    await _sendBareCommand(cmd);
    if (mounted) {
      _showSnack(
        _tr(
          'Sent create-user request for ${result.username}',
          'درخواست ایجاد کاربر برای ${result.username} ارسال شد',
        ),
      );
    }
  }

  Future<void> _openResetPasswordDialog({String? initialUser}) async {
    final target = initialUser ??
        await showDialog<String>(
          context: context,
          builder: (_) => _SingleInputDialog(
            strings: widget.strings,
            title: _tr('Reset Password', 'بازنشانی رمز عبور'),
            description: _tr(
              'Conduit will generate and return a new password for this local username.',
              'Conduit یک رمز عبور جدید برای این نام کاربری محلی ایجاد و ارسال می‌کند.',
            ),
            fieldLabel: _tr('Username', 'نام کاربری'),
            hintText: 'alice',
            actionLabel: _tr('Continue', 'ادامه'),
            isDestructive: true,
            disallowWhitespace: true,
          ),
        );
    if (target == null || !mounted) return;
    final cleanUser = target.startsWith('@')
        ? target.split(':').first.replaceFirst('@', '')
        : target;
    await _sendDestructiveCommand(
      'reset-password $cleanUser',
      warningReason: _tr(
        'Generates a new password for "$cleanUser" immediately. Existing clients may need to sign in again.',
        'بلافاصله یک رمز عبور جدید برای «$cleanUser» تولید می‌شود. ممکن است دستگاه‌های فعلی نیاز به ورود مجدد داشته باشند.',
      ),
    );
  }

  Future<void> _openDeactivateUserDialog() async {
    final target = await showDialog<String>(
      context: context,
      builder: (_) => _SingleInputDialog(
        strings: widget.strings,
        title: _tr('Deactivate User', 'غیرفعال‌سازی کاربر'),
        description: _tr(
          'Enter the full Matrix user ID (e.g. @alice:${widget.serverName}) or localpart to deactivate.',
          'شناسه کامل ماتریکس (مثل @alice:${widget.serverName}) یا نام کاربری محلی را برای غیرفعال‌سازی وارد کنید.',
        ),
        fieldLabel: _tr('User ID or localpart', 'شناسه کاربر یا نام کاربری'),
        hintText: '@alice:${widget.serverName}',
        actionLabel: _tr('Continue', 'ادامه'),
        isDestructive: true,
        disallowWhitespace: true,
      ),
    );
    if (target == null || !mounted) return;
    await _confirmDeactivateUser(target);
  }

  Future<void> _confirmDeactivateUser(String userIdOrLocalpart) async {
    final fullUser = userIdOrLocalpart.startsWith('@')
        ? userIdOrLocalpart
        : '@$userIdOrLocalpart:${widget.serverName}';
    await _sendDestructiveCommand(
      'deactivate-user $fullUser',
      warningReason: _tr(
        'Permanently deactivates "$fullUser" and revokes active access tokens. This action cannot be undone.',
        'حساب «$fullUser» را برای همیشه غیرفعال کرده و نشست‌های فعال آن را لغو می‌کند. این عملیات قابل بازگشت نیست.',
      ),
    );
  }

  Future<void> _disableRoomFederation(AdminRoomEntry room) async {
    await _sendDestructiveCommand(
      'disable-room ${room.roomId}',
      warningReason: _tr(
        'Disables incoming federation handling for "${room.name}" (${room.roomId}) on this server.',
        'دریافت فدراسیون ورودی برای اتاق «${room.name}» (${room.roomId}) روی این سرور غیرفعال می‌شود.',
      ),
    );
  }

  Future<void> _enableRoomFederation(AdminRoomEntry room) async {
    await _sendBareCommand('enable-room ${room.roomId}');
  }

  Future<void> _openRoomActionDialog(AdminRoomEntry room) async {
    final action = await showDialog<String>(
      context: context,
      builder: (_) => _RoomActionDialog(
        strings: widget.strings,
        room: room,
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'ban') {
      await _disableRoomFederation(room);
    } else if (action == 'delete') {
      await _enableRoomFederation(room);
    }
  }

  Future<void> _openCheckServerDialog() async {
    final domain = await showDialog<String>(
      context: context,
      builder: (_) => _SingleInputDialog(
        strings: widget.strings,
        title: _tr('Check Remote Media', 'بررسی رسانه سرور'),
        description: _tr(
          'List cached remote media received from a Matrix server domain.',
          'فهرست رسانه‌های کش‌شده دریافتی از یک دامنه سرور ماتریکس.',
        ),
        fieldLabel: _tr('Server domain', 'دامنه سرور'),
        hintText: 'matrix.org',
        actionLabel: _tr('List Media', 'دریافت رسانه‌ها'),
        disallowWhitespace: true,
      ),
    );
    if (domain == null || !mounted) return;
    await _sendBareCommand('list-media --server $domain');
  }

  Future<void> _openPromptAndRun({
    required String title,
    required String description,
    required String fieldLabel,
    required String hintText,
    required String Function(String input) commandBuilder,
    String? actionLabel,
    bool isDestructive = false,
    String? destructiveReason,
  }) async {
    final resolvedAction = actionLabel ?? _tr('Run', 'اجرا');
    final input = await showDialog<String>(
      context: context,
      builder: (_) => _SingleInputDialog(
        strings: widget.strings,
        title: title,
        description: description,
        fieldLabel: fieldLabel,
        hintText: hintText,
        actionLabel: isDestructive ? _tr('Continue', 'ادامه') : resolvedAction,
        isDestructive: isDestructive,
        disallowWhitespace: false,
      ),
    );
    if (input == null || !mounted) return;
    final command = commandBuilder(input);
    if (isDestructive) {
      await _sendDestructiveCommand(
        command,
        warningReason: destructiveReason ??
            AdminCommands.destructiveWarning(command, serverName: widget.serverName) ??
            _tr(
              'This command modifies or removes server data.',
              'این دستور داده‌های سرور را تغییر داده یا حذف می‌کند.',
            ),
      );
    } else {
      await _sendBareCommand(command, checkDestructive: true);
    }
  }

  Future<void> _runHelpCommand(AdminHelpCommand helpCmd) async {
    var cmd = helpCmd.command.trim();
    if (cmd.isEmpty) return;

    if (cmd.contains('<') && cmd.contains('>')) {
      final completed = await showDialog<String>(
        context: context,
        builder: (_) => _SingleInputDialog(
          strings: widget.strings,
          title: _tr('Run Command', 'اجرای دستور'),
          description:
              '${helpCmd.description.isNotEmpty ? '${helpCmd.description}\n' : ''}${_tr('Edit the placeholders below before running.', 'پیش از اجرا، مقادیر داخل کروشه را تکمیل کنید.')}',
          fieldLabel: _tr('Command', 'دستور'),
          hintText: cmd,
          initialValue: cmd,
          actionLabel: _tr('Run', 'اجرا'),
          disallowWhitespace: false,
        ),
      );
      if (completed == null || !mounted) return;
      cmd = completed;
    }

    await _sendBareCommand(cmd, checkDestructive: true);
  }

  String _formatMb(double mb) {
    if (!mb.isFinite) return '—';
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    if (mb >= 100) return '${mb.toStringAsFixed(0)} MB';
    if (mb >= 10) return '${mb.toStringAsFixed(1)} MB';
    return '${mb.toStringAsFixed(2)} MB';
  }

  String _formatTimeShort(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _formatTimeFull(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  int? _tabCount(_AdminTab tab) {
    return switch (tab) {
      _AdminTab.users => _snapshot.users.isEmpty ? null : _snapshot.users.length,
      _AdminTab.rooms => _snapshot.rooms.isEmpty ? null : _snapshot.rooms.length,
      _AdminTab.federation =>
        _snapshot.servers.isEmpty ? null : _snapshot.servers.length,
      _AdminTab.logs =>
        _snapshot.totalBotReplies == 0 ? null : _snapshot.totalBotReplies,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDark(context, p);

    return Directionality(
      textDirection: widget.strings.direction,
      child: Container(
        color: isDark
            ? Colors.black.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildControlBar(context, p),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final hPad = width >= 900 ? 24.0 : (width >= 600 ? 20.0 : 14.0);
                  final tabContent = KeyedSubtree(
                    key: ValueKey<_AdminTab>(_selectedTab),
                    child: _buildSelectedTab(context, p),
                  );

                  return SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 28),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1280),
                        child: widget.animationsEnabled
                            ? AnimatedSwitcher(
                                duration: BriskDurations.normal,
                                switchInCurve: BriskCurves.easeOut,
                                switchOutCurve: Curves.easeIn,
                                transitionBuilder: (child, animation) =>
                                    FadeTransition(
                                  opacity: animation,
                                  child: child,
                                ),
                                child: tabContent,
                              )
                            : tabContent,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlBar(BuildContext context, BriskPalette p) {
    final isDark = _isDark(context, p);
    final latestReply =
        _snapshot.recentReplies.isNotEmpty ? _snapshot.recentReplies.first : null;
    final replyCount = _snapshot.totalBotReplies;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          decoration: BoxDecoration(
            color: _glassBarFill(p, isDark),
            border: Border(
              bottom: BorderSide(color: _glassBorderColor(isDark)),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final showStatusChip = width >= 880;
                    final compactRefresh = width < 680;
                    final iconOnlyRefresh = width < 480;

                    return Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.black.withValues(alpha: 0.22)
                                      : Colors.black.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(
                                    color: _glassBorderColor(isDark),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final tab in _AdminTab.values)
                                      _SegmentedTabButton(
                                        label: tab.labelFor(_fa),
                                        icon: _selectedTab == tab
                                            ? tab.activeIcon
                                            : tab.icon,
                                        count: _tabCount(tab),
                                        selected: _selectedTab == tab,
                                        animationsEnabled: widget.animationsEnabled,
                                        onTap: () {
                                          if (_selectedTab != tab) {
                                            setState(() => _selectedTab = tab);
                                          }
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (showStatusChip) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.black.withValues(alpha: 0.20)
                                  : Colors.white.withValues(alpha: 0.52),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: _glassBorderColor(isDark),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: replyCount > 0 ? _kSuccessGreen : p.mutedText,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  latestReply != null
                                      ? (_fa
                                          ? '$replyCount پاسخ · ${_formatTimeShort(latestReply.timestamp)}'
                                          : '$replyCount ${replyCount == 1 ? 'reply' : 'replies'} · ${_formatTimeShort(latestReply.timestamp)}')
                                      : _tr('No replies yet', 'هنوز پاسخی ثبت نشده'),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: _secondaryFg(context, p),
                                    fontFeatures: _kTabularFeatures,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Tooltip(
                          message: _tr(
                            'Fetch version, uptime, memory, users, rooms, and federation',
                            'دریافت نسخه، زمان فعالیت، حافظه، کاربران، اتاق‌ها و فدراسیون',
                          ),
                          child: FilledButton(
                            onPressed: _isBusy
                                ? null
                                : () => _runSequence(_kRefreshSequence),
                            style: FilledButton.styleFrom(
                              backgroundColor: p.accent,
                              disabledBackgroundColor: p.accent.withValues(alpha: 0.55),
                              foregroundColor: p.accent.computeLuminance() > 0.65
                                  ? const Color(0xFF141B22)
                                  : Colors.white,
                              disabledForegroundColor:
                                  (p.accent.computeLuminance() > 0.65
                                          ? const Color(0xFF141B22)
                                          : Colors.white)
                                      .withValues(alpha: 0.9),
                              elevation: 0,
                              minimumSize: Size(iconOnlyRefresh ? 34 : 0, 34),
                              padding: EdgeInsets.symmetric(
                                horizontal: iconOnlyRefresh ? 10 : 12,
                                vertical: 0,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_refreshingAll)
                                  SizedBox.square(
                                    dimension: 13,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        p.accent.computeLuminance() > 0.65
                                            ? const Color(0xFF141B22)
                                            : Colors.white,
                                      ),
                                    ),
                                  )
                                else
                                  const Icon(Icons.refresh_rounded, size: 16),
                                if (!iconOnlyRefresh) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    _refreshingAll
                                        ? '$_refreshStep/$_refreshTotal'
                                        : (compactRefresh
                                            ? _tr('Refresh', 'بروزرسانی')
                                            : _tr('Refresh All', 'بروزرسانی همه')),
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: _kTabularFeatures,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              SizedBox(
                height: 2,
                child: _isBusy
                    ? LinearProgressIndicator(
                        value: _refreshingAll && _refreshTotal > 0
                            ? (_refreshStep / _refreshTotal).clamp(0.05, 1.0)
                            : null,
                        backgroundColor: Colors.transparent,
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedTab(BuildContext context, BriskPalette p) {
    return switch (_selectedTab) {
      _AdminTab.overview => _buildOverviewTab(context, p),
      _AdminTab.users => _buildUsersTab(context, p),
      _AdminTab.rooms => _buildRoomsTab(context, p),
      _AdminTab.federation => _buildFederationTab(context, p),
      _AdminTab.commands => _buildCommandsTab(context, p),
      _AdminTab.logs => _buildLogsTab(context, p),
    };
  }

  // ---------------------------------------------------------------------------
  // Overview Tab
  // ---------------------------------------------------------------------------

  Widget _buildOverviewTab(BuildContext context, BriskPalette p) {
    final version = _snapshot.version;
    final uptime = _snapshot.uptime;
    final memory = _snapshot.memory;
    final userCount = _snapshot.users.length;
    final roomCount = _snapshot.rooms.length;
    final hasCounts = userCount > 0 || roomCount > 0;

    final kpiCards = <_KpiCardSpec>[
      _KpiCardSpec(
        icon: Icons.tag_rounded,
        label: _tr('Version', 'نسخه'),
        value: version ?? '—',
        subtitle: version != null
            ? widget.serverName
            : _tr('Click to fetch server version', 'برای دریافت نسخه سرور کلیک کنید'),
        badge: version != null ? 'Conduit' : _tr('Fetch', 'دریافت'),
        accentColor: p.accent,
        onTap: version == null
            ? () => _sendBareCommand('--version')
            : () => setState(() => _selectedTab = _AdminTab.logs),
      ),
      _KpiCardSpec(
        icon: uptime != null ? Icons.schedule_rounded : Icons.tune_rounded,
        label: uptime != null
            ? _tr('Uptime', 'زمان فعالیت')
            : _tr('Server', 'سرور'),
        value: uptime?.displayUptime ?? _tr('Settings', 'تنظیمات'),
        subtitle: uptime != null
            ? _tr(
                'Updated ${_formatTimeShort(uptime.timestamp)}',
                'بروزرسانی ${_formatTimeShort(uptime.timestamp)}',
              )
            : _tr('Tap to view', 'برای مشاهده کلیک کنید'),
        badge: uptime != null ? _tr('Live', 'زنده') : _tr('View', 'مشاهده'),
        accentColor: _kSuccessGreen,
        onTap: uptime == null
            ? () => _sendBareCommand('show-config')
            : () => setState(() => _selectedTab = _AdminTab.logs),
      ),
      _KpiCardSpec(
        icon: Icons.memory_rounded,
        label: _tr('Memory Usage', 'حافظه مصرفی'),
        value: memory != null ? _formatMb(memory.totalMb) : '—',
        subtitle: memory != null
            ? _tr(
                '${memory.buckets.length} ${memory.buckets.length == 1 ? 'category' : 'categories'}',
                '${memory.buckets.length} بخش',
              )
            : _tr('Tap to check memory', 'برای بررسی حافظه کلیک کنید'),
        badge: _snapshot.memoryHistory.length >= 2
            ? _tr(
                '${_snapshot.memoryHistory.length} pts',
                '${_snapshot.memoryHistory.length} نمونه',
              )
            : (memory != null ? _tr('Live', 'زنده') : _tr('Fetch', 'دریافت')),
        accentColor: _kIndigoAccent,
        onTap: memory == null
            ? () => _sendBareCommand('memory-usage')
            : () => setState(() => _selectedTab = _AdminTab.logs),
      ),
      _KpiCardSpec(
        icon: Icons.hub_rounded,
        label: _tr('Accounts & Rooms', 'حساب‌ها و اتاق‌ها'),
        value: hasCounts ? '$userCount / $roomCount' : '—',
        subtitle: hasCounts
            ? _tr(
                '$userCount ${userCount == 1 ? 'user' : 'users'} · $roomCount ${roomCount == 1 ? 'room' : 'rooms'}',
                '$userCount کاربر · $roomCount اتاق',
              )
            : _tr('Tap to load accounts & rooms', 'برای بارگذاری حساب‌ها و اتاق‌ها کلیک کنید'),
        badge: hasCounts
            ? (_snapshot.servers.isNotEmpty
                ? _tr(
                    '${_snapshot.servers.length} remote',
                    '${_snapshot.servers.length} دوردست',
                  )
                : _tr('Synced', 'همگام'))
            : _tr('Load', 'بارگذاری'),
        accentColor: _kWarningAmber,
        onTap: !hasCounts
            ? () => _runSequence(const ['list-local-users', 'list-rooms'])
            : () => setState(() => _selectedTab = _AdminTab.users),
      ),
    ];

    final roomsWithMembers = _snapshot.rooms
        .where((r) => r.memberCount != null && r.memberCount! > 0)
        .toList()
      ..sort((a, b) => (b.memberCount ?? 0).compareTo(a.memberCount ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. KPI Grid
        LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth;
            final gap = maxW < 480 ? 10.0 : 14.0;
            final cols = maxW >= 980 ? 4 : 2;
            final cardW = (maxW - gap * (cols - 1)) / cols;
            final compact = cardW < 190;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final card in kpiCards)
                  SizedBox(
                    width: cardW,
                    child: compact
                        ? _CompactKpiCard(spec: card)
                        : AdminStatCard(
                            icon: card.icon,
                            label: card.label,
                            value: card.value,
                            subtitle: card.subtitle,
                            badge: card.badge,
                            accentColor: card.accentColor,
                            onTap: card.onTap,
                          ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // 2. Quick Actions Strip
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.flash_on_rounded, size: 15, color: p.accent),
                  const SizedBox(width: 6),
                  Text(
                    _tr('QUICK ACTIONS', 'دسترسی سریع'),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: _fa ? 0 : 0.75,
                      color: p.mutedText,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _QuickActionPill(
                    icon: Icons.speed_rounded,
                    label: _tr('Refresh Stats', 'بروزرسانی آمار'),
                    busy: _refreshingAll &&
                        _refreshTotal == _kStatsSequence.length,
                    disabled: _isBusy,
                    onTap: () => _runSequence(_kStatsSequence),
                  ),
                  _QuickActionPill(
                    icon: Icons.people_outline_rounded,
                    label: _tr('List Users', 'لیست کاربران'),
                    busy: _busyCommand == 'list-local-users',
                    disabled: _isBusy && _busyCommand != 'list-local-users',
                    onTap: () => _sendBareCommand('list-local-users'),
                  ),
                  _QuickActionPill(
                    icon: Icons.forum_outlined,
                    label: _tr('List Rooms', 'لیست اتاق‌ها'),
                    busy: _busyCommand == 'list-rooms',
                    disabled: _isBusy && _busyCommand != 'list-rooms',
                    onTap: () => _sendBareCommand('list-rooms'),
                  ),
                  _QuickActionPill(
                    icon: Icons.public_rounded,
                    label: _tr('Federation', 'فدراسیون'),
                    busy: _busyCommand == 'incoming-federation',
                    disabled: _isBusy && _busyCommand != 'incoming-federation',
                    onTap: () => _sendBareCommand('incoming-federation'),
                  ),
                  _QuickActionPill(
                    icon: Icons.help_outline_rounded,
                    label: _tr('Show Help', 'راهنما'),
                    busy: _busyCommand == '--help',
                    disabled: _isBusy && _busyCommand != '--help',
                    onTap: () => _sendBareCommand('--help'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 3. Memory Breakdown Panel
        _buildMemoryBreakdownCard(context, p),
        const SizedBox(height: 16),

        // 4. Memory Trend + Top Rooms
        LayoutBuilder(
          builder: (context, constraints) {
            final sideBySide = constraints.maxWidth >= 880;
            final trendCard = _buildMemoryTrendCard(context, p);
            final topRoomsCard =
                _buildTopRoomsCard(context, p, roomsWithMembers);

            if (sideBySide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: trendCard),
                  const SizedBox(width: 16),
                  Expanded(child: topRoomsCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                trendCard,
                const SizedBox(height: 16),
                topRoomsCard,
              ],
            );
          },
        ),
      ],
    );
  }

  ({String label, String? subtitle}) _cleanMemoryBucketLabel(
    AdminMemoryBucket bucket,
  ) {
    final raw = bucket.label.trim();
    final lower = raw.toLowerCase();

    if (lower.startsWith('approximate memory usage')) {
      var short = raw
          .replaceFirst(
            RegExp(
              r'^approximate\s+memory\s+usage\s+(?:of\s+(?:all\s+(?:the\s+)?)?|for\s+(?:the\s+)?)?',
              caseSensitive: false,
            ),
            '',
          )
          .replaceFirst(RegExp(r'^all\s+(?:the\s+)?', caseSensitive: false), '')
          .trim();
      final shortLower = short.toLowerCase();
      if (shortLower.contains('active table') || shortLower.contains('live sst')) {
        return (
          label: _tr('Active Tables', 'جداول فعال'),
          subtitle: _tr('Active database tables', 'جداول فعال پایگاه داده'),
        );
      }
      if (shortLower.contains('unflushed')) {
        return (
          label: _tr('Unflushed Buffers', 'بافرهای معلق'),
          subtitle: _tr('Database buffers', 'بافرهای پایگاه داده'),
        );
      }
      if (shortLower.contains('read cache')) {
        return (
          label: _tr('Read Cache', 'حافظه کش'),
          subtitle: _tr('Read cache', 'کش خواندن'),
        );
      }
      if (shortLower.contains('index reader')) {
        return (
          label: _tr('Index Readers', 'خواننده‌های ایندکس'),
          subtitle: _tr('Indexes & filters', 'ایندکس‌ها و فیلترها'),
        );
      }
      if (shortLower.contains('mem-table') || shortLower.contains('memtable')) {
        return (
          label: _tr('Write Buffers', 'بافرهای نوشتن'),
          subtitle: _tr('Database memtables', 'مم‌تیبل‌های پایگاه داده'),
        );
      }
      if (shortLower.contains('block cache')) {
        return (
          label: _tr('Block Cache', 'کش بلوک'),
          subtitle: _tr('Read cache', 'کش خواندن'),
        );
      }
      if (shortLower.contains('table reader')) {
        return (
          label: _tr('Table Readers', 'خواننده‌های جدول'),
          subtitle: _tr('Indexes & filters', 'ایندکس‌ها و فیلترها'),
        );
      }
      if (shortLower.contains('pinned')) {
        return (
          label: _tr('Pinned Cache', 'کش سنجاق‌شده'),
          subtitle: _tr('Active blocks', 'بلوک‌های فعال'),
        );
      }
      if (short.isNotEmpty) {
        short = short[0].toUpperCase() + short.substring(1);
      } else {
        short = _tr('Usage', 'مصرف');
      }
      if (short.length > 26) {
        short = '${short.substring(0, 24).trimRight()}…';
      }
      return (label: short, subtitle: _shortMemoryCategory(bucket.category));
    }

    if (lower.contains('active table') || lower.contains('live sst')) {
      return (
        label: _tr('Active Tables', 'جداول فعال'),
        subtitle: _tr('Active database tables', 'جداول فعال پایگاه داده'),
      );
    }
    if (lower.contains('unflushed')) {
      return (
        label: _tr('Unflushed Buffers', 'بافرهای معلق'),
        subtitle: _tr('Database buffers', 'بافرهای پایگاه داده'),
      );
    }
    if (lower.contains('read cache')) {
      return (
        label: _tr('Read Cache', 'حافظه کش'),
        subtitle: _tr('Read cache', 'کش خواندن'),
      );
    }
    if (lower.contains('index reader')) {
      return (
        label: _tr('Index Readers', 'خواننده‌های ایندکس'),
        subtitle: _tr('Indexes & filters', 'ایندکس‌ها و فیلترها'),
      );
    }
    if (lower.contains('mem-table') || lower.contains('memtable')) {
      return (
        label: _tr('Write Buffers', 'بافرهای نوشتن'),
        subtitle: _tr('Database memtables', 'مم‌تیبل‌های پایگاه داده'),
      );
    }
    if (lower.contains('block_cache') || lower.contains('block cache')) {
      return (
        label: _tr('Block Cache', 'کش بلوک'),
        subtitle: _tr('Read cache', 'کش خواندن'),
      );
    }
    if (lower.contains('pdu_cache') || lower.contains('pdu cache')) {
      return (
        label: _tr('Message Cache', 'کش پیام‌ها'),
        subtitle: _tr('Recent events', 'رویدادهای اخیر'),
      );
    }
    if (lower.contains('auth_chain')) {
      return (
        label: _tr('Auth Cache', 'کش احراز هویت'),
        subtitle: _tr('Permission cache', 'کش دسترسی‌ها'),
      );
    }
    if (lower.contains('table reader') || lower.contains('table_reader')) {
      return (
        label: _tr('Table Readers', 'خواننده‌های جدول'),
        subtitle: _tr('Indexes & filters', 'ایندکس‌ها و فیلترها'),
      );
    }
    if (lower.contains('pinned')) {
      return (
        label: _tr('Pinned Cache', 'کش سنجاق‌شده'),
        subtitle: _tr('Active blocks', 'بلوک‌های فعال'),
      );
    }
    if (lower.contains('rss') || lower.contains('resident')) {
      return (
        label: _tr('App Memory', 'حافظه برنامه'),
        subtitle: _tr('Process RSS', 'حافظه فرآیند'),
      );
    }
    if (lower == 'total') {
      return (
        label: _tr('Total', 'مجموع'),
        subtitle: _shortMemoryCategory(bucket.category),
      );
    }

    final cleanLabel = raw.length > 28
        ? '${raw.substring(0, 26).trimRight()}…'
        : raw;
    return (label: cleanLabel, subtitle: _shortMemoryCategory(bucket.category));
  }

  String? _shortMemoryCategory(String? category) {
    if (category == null || category.trim().isEmpty) return null;
    final trimmed = category.trim();
    if (trimmed.length <= 22) return trimmed;
    return '${trimmed.substring(0, 20).trimRight()}…';
  }

  List<AdminChartSlice> _buildMemoryDonutSlices(
    BriskPalette p,
    AdminMemoryReport report,
  ) {
    final palette = _chartPalette(p);
    final totalPattern = RegExp(
      r'(^total$|^total\s+(memory|ram|usage|allocated|process)|^overall|^total_|_total$)',
      caseSensitive: false,
    );
    final nonTotal = report.buckets
        .where((b) => b.megabytes > 0 && !totalPattern.hasMatch(b.label.trim()))
        .toList();
    final source = (nonTotal.isNotEmpty
            ? nonTotal
            : report.buckets.where((b) => b.megabytes > 0).toList())
      ..sort((a, b) => b.megabytes.compareTo(a.megabytes));

    if (source.length <= 7) {
      return [
        for (var i = 0; i < source.length; i++)
          () {
            final clean = _cleanMemoryBucketLabel(source[i]);
            return AdminChartSlice(
              label: clean.label,
              value: source[i].megabytes,
              color: palette[i % palette.length],
              subtitle: clean.subtitle,
            );
          }(),
      ];
    }

    final head = source.take(6).toList();
    final tailSum =
        source.skip(6).fold<double>(0.0, (sum, b) => sum + b.megabytes);
    return [
      for (var i = 0; i < head.length; i++)
        () {
          final clean = _cleanMemoryBucketLabel(head[i]);
          return AdminChartSlice(
            label: clean.label,
            value: head[i].megabytes,
            color: palette[i % palette.length],
            subtitle: clean.subtitle,
          );
        }(),
      if (tailSum > 0)
        AdminChartSlice(
          label: _tr('Other (${source.length - 6})', 'سایر (${source.length - 6})'),
          value: tailSum,
          color: _kSlateAccent,
        ),
    ];
  }

  Widget _buildMemoryBreakdownCard(BuildContext context, BriskPalette p) {
    final memory = _snapshot.memory;
    if (memory == null || memory.buckets.isEmpty) {
      return _EmptyPromptCard(
        icon: Icons.donut_large_rounded,
        title: _tr('Server Memory', 'حافظه سرور'),
        description: _tr(
          'See live database and cache usage reported directly by your server.',
          'مشاهده مصرف زنده پایگاه داده و کش سرور.',
        ),
        actionLabel: _tr('Fetch Memory Usage', 'دریافت مصرف حافظه'),
        busy: _busyCommand == 'memory-usage',
        enabled: !_isBusy || _busyCommand == 'memory-usage',
        onAction: () => _sendBareCommand('memory-usage'),
      );
    }

    final palette = _chartPalette(p);
    final donutSlices = _buildMemoryDonutSlices(p, memory);
    final barSlices = [
      for (var i = 0; i < memory.buckets.length; i++)
        AdminChartSlice(
          label: _cleanMemoryBucketLabel(memory.buckets[i]).label,
          value: memory.buckets[i].megabytes,
          color: palette[i % palette.length],
          subtitle: memory.buckets[i].rawValue,
        ),
    ];

    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.memory_rounded,
            accentColor: _kIndigoAccent,
            title: _tr('Server Memory', 'حافظه سرور'),
            subtitle: _tr(
              'Live database & cache usage · Updated ${_formatTimeShort(memory.timestamp)}',
              'مصرف زنده پایگاه داده و کش · بروزرسانی ${_formatTimeShort(memory.timestamp)}',
            ),
            trailing: _SmallActionButton(
              icon: Icons.refresh_rounded,
              label: _tr('Refresh', 'بروزرسانی'),
              busy: _busyCommand == 'memory-usage',
              disabled: _isBusy && _busyCommand != 'memory-usage',
              onTap: () => _sendBareCommand('memory-usage'),
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 820;
              final donut = AdminMemoryDonutChart(
                slices: donutSlices,
                centerLabel: _tr('Total', 'مجموع'),
                centerValue: _formatMb(memory.totalMb),
                animate: widget.animationsEnabled,
                valueFormatter: _formatMb,
              );
              final bars = AdminHorizontalBarChart(
                items: barSlices,
                maxItems: 10,
                animate: widget.animationsEnabled,
                valueFormatter: _formatMb,
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 6, child: donut),
                    Container(
                      width: 1,
                      height: 190,
                      margin: const EdgeInsets.symmetric(horizontal: 20),
                      color: p.divider,
                    ),
                    Expanded(flex: 5, child: bars),
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  donut,
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Divider(height: 1, color: p.divider),
                  ),
                  bars,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMemoryTrendCard(BuildContext context, BriskPalette p) {
    final samples = _snapshot.memoryHistory;
    final values = samples.map((s) => s.totalMb).toList();
    final labels = samples.map((s) => _formatTimeShort(s.timestamp)).toList();

    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.show_chart_rounded,
            accentColor: p.accent,
            title: _tr('Memory Trend', 'روند حافظه'),
            subtitle: samples.isEmpty
                ? _tr('No samples collected yet', 'هنوز نمونه‌ای ثبت نشده')
                : _tr(
                    '${samples.length} ${samples.length == 1 ? 'sample' : 'samples'} in conversation history',
                    '${samples.length} نمونه در تاریخچه گفتگو',
                  ),
            trailing: _SmallActionButton(
              icon: Icons.add_chart_rounded,
              label: _tr('Sample', 'نمونه‌برداری'),
              busy: _busyCommand == 'memory-usage',
              disabled: _isBusy && _busyCommand != 'memory-usage',
              onTap: () => _sendBareCommand('memory-usage'),
            ),
          ),
          const SizedBox(height: 14),
          AdminSparklineChart(
            values: values,
            labels: labels,
            color: p.accent,
            unit: 'MB',
            height: 122,
            animate: widget.animationsEnabled,
            emptyMessage: _tr(
              'Fetch memory usage to start plotting',
              'برای رسم نمودار، حافظه را دریافت کنید',
            ),
          ),
          if (samples.length < 2) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.searchFill.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.divider),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 14, color: p.mutedText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      samples.isEmpty
                          ? _tr(
                              'Collect at least 2 memory reports to visualize trends over time.',
                              'برای نمایش روند در طول زمان، حداقل ۲ گزارش حافظه ثبت کنید.',
                            )
                          : _tr(
                              '1 sample captured. Run "Sample" again later to draw a trend curve.',
                              '۱ نمونه ثبت شد. برای رسم منحنی روند دوباره نمونه‌برداری کنید.',
                            ),
                      style: TextStyle(fontSize: 11.5, color: _secondaryFg(context, p)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTopRoomsCard(
    BuildContext context,
    BriskPalette p,
    List<AdminRoomEntry> roomsWithMembers,
  ) {
    if (roomsWithMembers.isEmpty) {
      return _SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _CardHeader(
              icon: Icons.bar_chart_rounded,
              accentColor: _kWarningAmber,
              title: _tr('Top Rooms by Members', 'پراعضاترین اتاق‌ها'),
              subtitle: _snapshot.rooms.isEmpty
                  ? _tr('No room list loaded yet', 'هنوز لیست اتاق‌ها بارگذاری نشده')
                  : _tr(
                      'Member counts were not reported in the reply',
                      'تعداد اعضا در پاسخ گزارش نشد',
                    ),
              trailing: _SmallActionButton(
                icon: Icons.refresh_rounded,
                label: _tr('Fetch', 'دریافت'),
                busy: _busyCommand == 'list-rooms',
                disabled: _isBusy && _busyCommand != 'list-rooms',
                onTap: () => _sendBareCommand('list-rooms'),
              ),
            ),
            const SizedBox(height: 22),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.forum_outlined,
                    size: 26,
                    color: p.mutedText.withValues(alpha: 0.65),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _tr(
                      'Run List Rooms to compare room sizes.',
                      'برای مقایسه اندازه اتاق‌ها، لیست اتاق‌ها را اجرا کنید.',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: p.mutedText),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],
        ),
      );
    }

    final palette = _chartPalette(p);
    final items = [
      for (var i = 0; i < math.min(6, roomsWithMembers.length); i++)
        AdminChartSlice(
          label: roomsWithMembers[i].name,
          value: (roomsWithMembers[i].memberCount ?? 0).toDouble(),
          color: palette[i % palette.length],
          subtitle: roomsWithMembers[i].alias,
        ),
    ];

    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.bar_chart_rounded,
            accentColor: _kWarningAmber,
            title: _tr('Top Rooms by Members', 'پراعضاترین اتاق‌ها'),
            subtitle: _tr(
              '${roomsWithMembers.length} rooms with counts',
              '${roomsWithMembers.length} اتاق دارای شمارش اعضا',
            ),
            trailing: _SmallActionButton(
              icon: Icons.open_in_new_rounded,
              label: _tr('View All', 'مشاهده همه'),
              onTap: () => setState(() => _selectedTab = _AdminTab.rooms),
            ),
          ),
          const SizedBox(height: 10),
          AdminHorizontalBarChart(
            items: items,
            maxItems: 6,
            valueSuffix: _tr(' members', ' نفر'),
            animate: widget.animationsEnabled,
            onTapItem: (_) => setState(() => _selectedTab = _AdminTab.rooms),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Users Tab
  // ---------------------------------------------------------------------------

  bool _isLocalUser(AdminUserEntry user) {
    final localServer = widget.serverName.trim().toLowerCase();
    if (localServer.isEmpty) return true;
    return user.server.trim().toLowerCase() == localServer;
  }

  bool _isDeactivatedUser(AdminUserEntry user) {
    final status = user.status.trim().toLowerCase();
    return status == 'deactivated' ||
        status == 'disabled' ||
        status == 'inactive' ||
        status == 'banned';
  }

  bool _isActiveUser(AdminUserEntry user) {
    final status = user.status.trim().toLowerCase();
    return status == 'active' || status == 'admin';
  }

  bool _isAdminUser(AdminUserEntry user) {
    final status = user.status.trim().toLowerCase();
    final note = (user.note ?? '').toLowerCase();
    return status.contains('admin') || RegExp(r'\badmin\b').hasMatch(note);
  }

  Widget _buildSearchField(
    BuildContext context,
    BriskPalette p, {
    required TextEditingController controller,
    required String query,
    required String hintText,
  }) {
    final isDark = _isDark(context, p);
    final fg = _primaryFg(context, p);
    return SizedBox(
      height: 36,
      child: TextField(
        controller: controller,
        style: TextStyle(fontSize: 12.5, color: fg),
        cursorColor: p.accent,
        decoration: InputDecoration(
          isDense: true,
          hintText: hintText,
          hintStyle: TextStyle(fontSize: 12.5, color: p.mutedText),
          filled: true,
          fillColor: isDark
              ? p.searchFill.withValues(alpha: 0.62)
              : Colors.white.withValues(alpha: 0.72),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 16,
            color: p.mutedText,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 34,
            minHeight: 34,
          ),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  tooltip: _tr('Clear search', 'پاک کردن جستجو'),
                  padding: EdgeInsets.zero,
                  iconSize: 15,
                  icon: Icon(Icons.close_rounded, color: p.mutedText),
                  onPressed: controller.clear,
                ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 30,
            minHeight: 30,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(color: _glassBorderColor(isDark)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(color: _glassBorderColor(isDark)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(
              color: p.accent.withValues(alpha: 0.55),
              width: 1.1,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserSearchField(BuildContext context, BriskPalette p) {
    return _buildSearchField(
      context,
      p,
      controller: _userSearchController,
      query: _userSearchQuery,
      hintText: _tr(
        'Search username, ID, or status…',
        'جستجوی نام کاربری، شناسه یا وضعیت…',
      ),
    );
  }

  Widget _buildRoomSearchField(BuildContext context, BriskPalette p) {
    return _buildSearchField(
      context,
      p,
      controller: _roomSearchController,
      query: _roomSearchQuery,
      hintText: _tr(
        'Search room name, ID, or alias…',
        'جستجوی نام، شناسه یا نام مستعار اتاق…',
      ),
    );
  }

  Future<void> _showUserActionSheet(
    BuildContext context,
    AdminUserEntry user,
  ) {
    final p = context.palette;
    final deactivated = _isDeactivatedUser(user);
    final accent = _avatarAccentFor(user.localpart, p);

    return _showFrostedActionSheet(
      context: context,
      strings: widget.strings,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.18),
          shape: BoxShape.circle,
          border: Border.all(color: accent.withValues(alpha: 0.34)),
        ),
        alignment: Alignment.center,
        child: Text(
          _initialsFor(user.localpart),
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: accent,
          ),
        ),
      ),
      title: user.localpart,
      subtitle: user.userId,
      titleLtr: true,
      subtitleLtr: true,
      trailingBadge: _StatusPill(status: user.status, isRtl: _fa),
      actions: [
        _FrostedSheetAction(
          icon: Icons.copy_rounded,
          label: _tr('Copy ID', 'کپی شناسه'),
          subtitle: _tr(
            'Copy full Matrix user ID',
            'کپی شناسه کامل کاربر',
          ),
          color: p.accent,
          onTap: () => _copyText(
            user.userId,
            label: _tr('user ID', 'شناسه کاربر'),
          ),
        ),
        _FrostedSheetAction(
          icon: Icons.key_rounded,
          label: _tr('Reset Password', 'بازنشانی رمز عبور'),
          subtitle: _tr(
            'Generate a new password for this user',
            'تولید رمز عبور جدید برای این کاربر',
          ),
          color: _kWarningAmber,
          disabled: _refreshingAll,
          onTap: () => _openResetPasswordDialog(initialUser: user.localpart),
        ),
        _FrostedSheetAction(
          icon: Icons.person_off_rounded,
          label: _tr('Deactivate User', 'غیرفعال‌سازی کاربر'),
          subtitle: deactivated
              ? _tr('Already deactivated', 'قبلاً غیرفعال شده')
              : _tr(
                  'Permanently deactivate and revoke tokens',
                  'غیرفعال‌سازی دائمی و لغو نشست‌ها',
                ),
          color: _kDangerRed,
          isDestructive: true,
          disabled: deactivated || _refreshingAll,
          onTap: () => _confirmDeactivateUser(user.userId),
        ),
      ],
    );
  }

  Future<void> _showRoomActionSheet(
    BuildContext context,
    AdminRoomEntry room,
  ) {
    final p = context.palette;
    final accent = _avatarAccentFor(room.roomId, p);

    return _showFrostedActionSheet(
      context: context,
      strings: widget.strings,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.30)),
        ),
        alignment: Alignment.center,
        child: Icon(Icons.forum_rounded, size: 19, color: accent),
      ),
      title: room.name,
      subtitle: room.roomId,
      subtitleLtr: true,
      trailingBadge: room.memberCount == null
          ? null
          : _RoomMembersPill(
              memberCount: room.memberCount,
              isRtl: _fa,
            ),
      actions: [
        _FrostedSheetAction(
          icon: Icons.copy_rounded,
          label: _tr('Copy Room ID', 'کپی شناسه اتاق'),
          subtitle: _tr(
            'Copy full Matrix room ID',
            'کپی شناسه کامل اتاق',
          ),
          color: p.accent,
          onTap: () => _copyText(
            room.roomId,
            label: _tr('room ID', 'شناسه اتاق'),
          ),
        ),
        _FrostedSheetAction(
          icon: Icons.block_rounded,
          label: _tr('Disable Federation', 'غیرفعال‌سازی فدراسیون'),
          subtitle: _tr(
            'Stop incoming federation for this room',
            'توقف فدراسیون ورودی برای این اتاق',
          ),
          color: _kDangerRed,
          isDestructive: true,
          disabled: _refreshingAll,
          onTap: () => _disableRoomFederation(room),
        ),
        _FrostedSheetAction(
          icon: Icons.check_circle_outline_rounded,
          label: _tr('Enable Federation', 'فعال‌سازی فدراسیون'),
          subtitle: _tr(
            'Resume incoming federation for this room',
            'ازسرگیری فدراسیون ورودی برای این اتاق',
          ),
          color: _kSuccessGreen,
          disabled: _refreshingAll,
          onTap: () => _enableRoomFederation(room),
        ),
      ],
    );
  }

  Widget _buildUserSortMenu(BuildContext context, BriskPalette p) {
    final isDark = _isDark(context, p);
    final fg = _primaryFg(context, p);

    return Tooltip(
      message: _tr('Sort users', 'مرتب‌سازی کاربران'),
      child: PopupMenuButton<_UserSort>(
        initialValue: _userSort,
        tooltip: '',
        color: p.surfaceElevated,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(color: p.divider),
        ),
        onSelected: (next) {
          if (next != _userSort) {
            setState(() => _userSort = next);
          }
        },
        itemBuilder: (context) => [
          for (final option in _UserSort.values)
            PopupMenuItem<_UserSort>(
              value: option,
              height: 36,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _userSort == option
                        ? Icons.check_rounded
                        : Icons.sort_by_alpha_rounded,
                    size: 15,
                    color: _userSort == option ? p.accent : p.mutedText,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    option.labelFor(_fa),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _userSort == option
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: _userSort == option ? p.accent : fg,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: p.searchFill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: p.divider.withValues(alpha: isDark ? 0.9 : 0.75),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.sort_by_alpha_rounded, size: 15, color: p.accent),
              const SizedBox(width: 5),
              Text(
                _userSort.labelFor(_fa),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: p.mutedText,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUsersTab(BuildContext context, BriskPalette p) {
    final allUsers = _snapshot.users;
    final activeCount = allUsers.where(_isActiveUser).length;
    final deactivatedCount = allUsers.where(_isDeactivatedUser).length;
    final adminCount = allUsers.where(_isAdminUser).length;
    final localCount = allUsers.where(_isLocalUser).length;
    final remoteCount = allUsers.length - localCount;

    final effectiveFilter = switch (_userFilter) {
      _UserFilter.deactivated when deactivatedCount == 0 => _UserFilter.all,
      _UserFilter.admins when adminCount == 0 => _UserFilter.all,
      _ => _userFilter,
    };

    final needle = _userSearchQuery.trim().toLowerCase();
    final filteredUsers = allUsers.where((u) {
      final matchesFilter = switch (effectiveFilter) {
        _UserFilter.all => true,
        _UserFilter.active => _isActiveUser(u),
        _UserFilter.deactivated => _isDeactivatedUser(u),
        _UserFilter.admins => _isAdminUser(u),
        _UserFilter.local => _isLocalUser(u),
        _UserFilter.otherServers => !_isLocalUser(u),
      };
      if (!matchesFilter) return false;
      if (needle.isEmpty) return true;
      return u.userId.toLowerCase().contains(needle) ||
          u.localpart.toLowerCase().contains(needle) ||
          u.server.toLowerCase().contains(needle) ||
          u.status.toLowerCase().contains(needle) ||
          (u.note?.toLowerCase().contains(needle) ?? false);
    }).toList()
      ..sort((a, b) {
        var cmp = a.localpart.toLowerCase().compareTo(b.localpart.toLowerCase());
        if (cmp == 0) {
          cmp = a.userId.toLowerCase().compareTo(b.userId.toLowerCase());
        }
        return _userSort == _UserSort.usernameAsc ? cmp : -cmp;
      });

    final emptyMessage = allUsers.isEmpty
        ? _tr('No local users found', 'کاربر محلی یافت نشد')
        : (needle.isNotEmpty
            ? _tr(
                'No users match "${_userSearchQuery.trim()}"',
                'کاربری با عبارت «${_userSearchQuery.trim()}» یافت نشد',
              )
            : _tr('No users match this filter', 'کاربری با این فیلتر یافت نشد'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeaderBar(
          icon: Icons.people_rounded,
          title: _tr('Users', 'کاربران'),
          subtitle: allUsers.isEmpty
              ? _tr('Fetch local accounts from Conduit', 'دریافت حساب‌های محلی از Conduit')
              : remoteCount > 0
                  ? _tr(
                      '$activeCount active · $localCount local · ${allUsers.length} total',
                      '$activeCount فعال · $localCount محلی · ${allUsers.length} مجموع',
                    )
                  : _tr(
                      '$activeCount active · ${allUsers.length} total',
                      '$activeCount فعال · ${allUsers.length} مجموع',
                    ),
          actions: [
            _SmallActionButton(
              icon: Icons.refresh_rounded,
              label: _tr('Refresh Users', 'بروزرسانی کاربران'),
              busy: _busyCommand == 'list-local-users',
              disabled: _isBusy && _busyCommand != 'list-local-users',
              onTap: () => _sendBareCommand('list-local-users'),
            ),
            _SmallActionButton(
              icon: Icons.person_add_alt_1_rounded,
              label: _tr('Create User', 'ایجاد کاربر'),
              primary: true,
              disabled: _refreshingAll,
              onTap: _openCreateUserDialog,
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (allUsers.isEmpty) ...[
          _EmptyPromptCard(
            icon: Icons.people_outline_rounded,
            title: _tr('No users loaded yet', 'هنوز کاربری بارگذاری نشده'),
            description: _tr(
              'Request the user directory from Conduit or create a new account directly.',
              'فهرست کاربران را از Conduit دریافت کنید یا یک حساب جدید بسازید.',
            ),
            actionLabel: _tr('Refresh Users', 'بروزرسانی کاربران'),
            busy: _busyCommand == 'list-local-users',
            enabled: !_isBusy || _busyCommand == 'list-local-users',
            onAction: () => _sendBareCommand('list-local-users'),
          ),
          const SizedBox(height: 14),
        ],
        if (allUsers.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _FilterCountChip(
                label: _UserFilter.all.labelFor(_fa),
                count: allUsers.length,
                selected: effectiveFilter == _UserFilter.all,
                color: p.accent,
                onTap: () => setState(() => _userFilter = _UserFilter.all),
              ),
              _FilterCountChip(
                label: _UserFilter.active.labelFor(_fa),
                count: activeCount,
                selected: effectiveFilter == _UserFilter.active,
                color: _kSuccessGreen,
                onTap: () => setState(() => _userFilter = _UserFilter.active),
              ),
              if (deactivatedCount > 0)
                _FilterCountChip(
                  label: _UserFilter.deactivated.labelFor(_fa),
                  count: deactivatedCount,
                  selected: effectiveFilter == _UserFilter.deactivated,
                  color: _kDangerRed,
                  onTap: () =>
                      setState(() => _userFilter = _UserFilter.deactivated),
                ),
              if (adminCount > 0)
                _FilterCountChip(
                  label: _UserFilter.admins.labelFor(_fa),
                  count: adminCount,
                  selected: effectiveFilter == _UserFilter.admins,
                  color: _kVioletAccent,
                  onTap: () => setState(() => _userFilter = _UserFilter.admins),
                ),
              _FilterCountChip(
                label: _UserFilter.local.labelFor(_fa),
                count: localCount,
                selected: effectiveFilter == _UserFilter.local,
                color: p.accent,
                onTap: () => setState(() => _userFilter = _UserFilter.local),
              ),
              _FilterCountChip(
                label: _UserFilter.otherServers.labelFor(_fa),
                count: remoteCount,
                selected: effectiveFilter == _UserFilter.otherServers,
                color: _kCyanAccent,
                onTap: () =>
                    setState(() => _userFilter = _UserFilter.otherServers),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final useCards = constraints.maxWidth < _kCompactCardBreakpoint;
            final searchField = _buildUserSearchField(context, p);
            final sortMenu = _buildUserSortMenu(context, p);

            if (useCards) {
              final stackControls = constraints.maxWidth < 430;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (stackControls) ...[
                    searchField,
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: sortMenu,
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(child: searchField),
                        const SizedBox(width: 8),
                        sortMenu,
                      ],
                    ),
                  const SizedBox(height: 12),
                  if (filteredUsers.isEmpty)
                    _SectionCard(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.people_outline_rounded,
                              size: 26,
                              color: p.mutedText.withValues(alpha: 0.7),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              emptyMessage,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: p.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < filteredUsers.length; i++) ...[
                          if (i > 0) const SizedBox(height: 10),
                          _ResponsiveUserCard(
                            user: filteredUsers[i],
                            isRtl: _fa,
                            deactivated: _isDeactivatedUser(filteredUsers[i]),
                            actionsDisabled: _refreshingAll,
                            onShowActions: () =>
                                _showUserActionSheet(context, filteredUsers[i]),
                            onCopyId: () => _copyText(
                              filteredUsers[i].userId,
                              label: _tr('user ID', 'شناسه کاربر'),
                            ),
                            onDeactivate: () =>
                                _confirmDeactivateUser(filteredUsers[i].userId),
                          ),
                        ],
                      ],
                    ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AdminDataTable<AdminUserEntry>(
                  key: ValueKey<_UserSort>(_userSort),
                  title: _tr('Accounts', 'حساب‌ها'),
                  searchable: false,
                  emptyMessage: emptyMessage,
                  rows: filteredUsers,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(width: 220, child: searchField),
                      const SizedBox(width: 8),
                      sortMenu,
                    ],
                  ),
                  columns: [
                    AdminTableColumn<AdminUserEntry>(
                      label: _tr('User ID', 'شناسه کاربر'),
                      flex: 3,
                      copyable: true,
                      monospace: true,
                      valueOf: (u) => u.userId,
                      sortKey: (u) => u.userId.toLowerCase(),
                      cellBuilder: (u) => _ltrText(
                        u.userId,
                        style: TextStyle(
                          fontSize: 12,
                          color: _primaryFg(context, p),
                          fontFamily: 'SF Mono',
                          fontFamilyFallback: _kMonoFallback,
                          fontFeatures: _kTabularFeatures,
                        ),
                      ),
                    ),
                    AdminTableColumn<AdminUserEntry>(
                      label: _tr('Localpart', 'نام کاربری'),
                      flex: 1,
                      valueOf: (u) => u.localpart,
                      sortKey: (u) => u.localpart.toLowerCase(),
                      cellBuilder: (u) => _ltrText(
                        u.localpart,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _primaryFg(context, p),
                          fontFeatures: _kTabularFeatures,
                        ),
                      ),
                    ),
                    AdminTableColumn<AdminUserEntry>(
                      label: _tr('Status', 'وضعیت'),
                      flex: 1,
                      valueOf: (u) => u.status,
                      sortKey: (u) => u.status.toLowerCase(),
                      cellBuilder: (u) => _StatusPill(status: u.status, isRtl: _fa),
                    ),
                    AdminTableColumn<AdminUserEntry>(
                      label: _tr('Actions', 'عملیات'),
                      flex: 3,
                      alignEnd: true,
                      valueOf: (u) => u.note ?? '',
                      sortKey: (u) => u.localpart.toLowerCase(),
                      cellBuilder: (u) {
                        final deactivated = _isDeactivatedUser(u);
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Tooltip(
                              message: _tr(
                                'Copy User ID (${u.userId})',
                                'کپی شناسه (${u.userId})',
                              ),
                              child: _InlineRowButton(
                                icon: Icons.copy_rounded,
                                label: _tr('Copy ID', 'کپی شناسه'),
                                color: p.accent,
                                onTap: () => _copyText(
                                  u.userId,
                                  label: _tr('user ID', 'شناسه کاربر'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Tooltip(
                              message: _tr(
                                'Reset password for ${u.localpart}',
                                'بازنشانی رمز عبور ${u.localpart}',
                              ),
                              child: _InlineRowButton(
                                icon: Icons.key_rounded,
                                label: _tr('Reset', 'بازنشانی رمز'),
                                color: _kWarningAmber,
                                disabled: _refreshingAll,
                                onTap: () => _openResetPasswordDialog(
                                  initialUser: u.localpart,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Tooltip(
                              message: deactivated
                                  ? _tr('Already deactivated', 'قبلاً غیرفعال شده')
                                  : _tr('Deactivate ${u.userId}', 'غیرفعال‌سازی ${u.userId}'),
                              child: _InlineRowButton(
                                icon: Icons.person_off_rounded,
                                label: _tr('Deactivate', 'غیرفعال‌سازی'),
                                color: _kDangerRed,
                                disabled: deactivated || _refreshingAll,
                                onTap: () => _confirmDeactivateUser(u.userId),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Rooms Tab
  // ---------------------------------------------------------------------------

  Widget _buildRoomsTab(BuildContext context, BriskPalette p) {
    final allRooms = _snapshot.rooms;
    final emptyCount = allRooms.where((r) => r.memberCount == 0).length;
    final activeCount =
        allRooms.where((r) => (r.memberCount ?? 0) >= 1).length;
    final groupCount =
        allRooms.where((r) => (r.memberCount ?? 0) >= 3).length;

    final filteredRooms = switch (_roomFilter) {
      _RoomFilter.all => allRooms,
      _RoomFilter.empty =>
        allRooms.where((r) => r.memberCount == 0).toList(),
      _RoomFilter.active =>
        allRooms.where((r) => (r.memberCount ?? 0) >= 1).toList(),
      _RoomFilter.groups =>
        allRooms.where((r) => (r.memberCount ?? 0) >= 3).toList(),
    };

    final roomsWithMembers = allRooms
        .where((r) => r.memberCount != null && r.memberCount! > 0)
        .toList()
      ..sort((a, b) => (b.memberCount ?? 0).compareTo(a.memberCount ?? 0));
    final totalMembers = roomsWithMembers.fold<int>(
      0,
      (sum, r) => sum + (r.memberCount ?? 0),
    );
    final palette = _chartPalette(p);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeaderBar(
          icon: Icons.forum_rounded,
          title: _tr('Rooms Directory', 'اتاق‌ها'),
          subtitle: allRooms.isEmpty
              ? _tr('Load rooms from your server', 'دریافت فهرست اتاق‌ها از سرور')
              : totalMembers > 0
                  ? _tr(
                      '${allRooms.length} rooms · $totalMembers total members',
                      '${allRooms.length} اتاق · $totalMembers عضو در مجموع',
                    )
                  : _tr('${allRooms.length} rooms listed', '${allRooms.length} اتاق ثبت شده'),
          actions: [
            _SmallActionButton(
              icon: Icons.refresh_rounded,
              label: _tr('Refresh Rooms', 'بروزرسانی اتاق‌ها'),
              busy: _busyCommand == 'list-rooms',
              disabled: _isBusy && _busyCommand != 'list-rooms',
              onTap: () => _sendBareCommand('list-rooms'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (allRooms.isEmpty) ...[
          _EmptyPromptCard(
            icon: Icons.forum_outlined,
            title: _tr('No rooms loaded yet', 'هنوز اتاقی بارگذاری نشده'),
            description: _tr(
              'Load the server room list to inspect room IDs, aliases, versions, and member counts.',
              'فهرست اتاق‌های سرور را بارگذاری کنید تا شناسه‌ها، نام‌های مستعار، نسخه‌ها و تعداد اعضا را ببینید.',
            ),
            actionLabel: _tr('Refresh Rooms', 'بروزرسانی اتاق‌ها'),
            busy: _busyCommand == 'list-rooms',
            enabled: !_isBusy || _busyCommand == 'list-rooms',
            onAction: () => _sendBareCommand('list-rooms'),
          ),
          const SizedBox(height: 14),
        ],
        if (roomsWithMembers.isNotEmpty) ...[
          _SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _CardHeader(
                  icon: Icons.bar_chart_rounded,
                  accentColor: p.accent,
                  title: _tr('Top Rooms by Members', 'پراعضاترین اتاق‌ها'),
                  subtitle: _tr('Showing up to top 8 rooms', 'نمایش تا ۸ اتاق برتر'),
                ),
                const SizedBox(height: 8),
                AdminHorizontalBarChart(
                  items: [
                    for (var i = 0; i < math.min(8, roomsWithMembers.length); i++)
                      AdminChartSlice(
                        label: roomsWithMembers[i].name,
                        value: (roomsWithMembers[i].memberCount ?? 0).toDouble(),
                        color: palette[i % palette.length],
                        subtitle: roomsWithMembers[i].alias,
                      ),
                  ],
                  maxItems: 8,
                  valueSuffix: _tr(' members', ' نفر'),
                  animate: widget.animationsEnabled,
                  onTapItem: (slice) {
                    final match = roomsWithMembers.firstWhere(
                      (r) => r.name == slice.label,
                      orElse: () => roomsWithMembers.first,
                    );
                    _copyText(
                      match.roomId,
                      label: _tr('room ID', 'شناسه اتاق'),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (allRooms.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _FilterCountChip(
                label: _RoomFilter.all.labelFor(_fa),
                count: allRooms.length,
                selected: _roomFilter == _RoomFilter.all,
                color: p.accent,
                onTap: () => setState(() => _roomFilter = _RoomFilter.all),
              ),
              _FilterCountChip(
                label: _RoomFilter.empty.labelFor(_fa),
                count: emptyCount,
                selected: _roomFilter == _RoomFilter.empty,
                color: _kWarningAmber,
                onTap: () => setState(() => _roomFilter = _RoomFilter.empty),
              ),
              _FilterCountChip(
                label: _RoomFilter.active.labelFor(_fa),
                count: activeCount,
                selected: _roomFilter == _RoomFilter.active,
                color: _kSuccessGreen,
                onTap: () => setState(() => _roomFilter = _RoomFilter.active),
              ),
              _FilterCountChip(
                label: _RoomFilter.groups.labelFor(_fa),
                count: groupCount,
                selected: _roomFilter == _RoomFilter.groups,
                color: _kIndigoAccent,
                onTap: () => setState(() => _roomFilter = _RoomFilter.groups),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final useCards = constraints.maxWidth < _kCompactCardBreakpoint;
            if (useCards) {
              final needle = _roomSearchQuery.trim().toLowerCase();
              final searchedRooms = needle.isEmpty
                  ? filteredRooms
                  : filteredRooms.where((r) {
                      return r.name.toLowerCase().contains(needle) ||
                          r.roomId.toLowerCase().contains(needle) ||
                          (r.alias?.toLowerCase().contains(needle) ?? false);
                    }).toList();
              final roomEmptyMessage = allRooms.isEmpty
                  ? _tr('No rooms found', 'اتاقی یافت نشد')
                  : (needle.isNotEmpty
                      ? _tr(
                          'No rooms match "${_roomSearchQuery.trim()}"',
                          'اتاقی با عبارت «${_roomSearchQuery.trim()}» یافت نشد',
                        )
                      : _tr(
                          'No rooms match this filter',
                          'اتاقی با این فیلتر یافت نشد',
                        ));

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildRoomSearchField(context, p),
                  const SizedBox(height: 12),
                  if (searchedRooms.isEmpty)
                    _SectionCard(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.forum_outlined,
                              size: 26,
                              color: p.mutedText.withValues(alpha: 0.7),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              roomEmptyMessage,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: p.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < searchedRooms.length; i++) ...[
                          if (i > 0) const SizedBox(height: 10),
                          _ResponsiveRoomCard(
                            room: searchedRooms[i],
                            isRtl: _fa,
                            actionsDisabled: _refreshingAll,
                            onShowActions: () =>
                                _showRoomActionSheet(context, searchedRooms[i]),
                            onCopyId: () => _copyText(
                              searchedRooms[i].roomId,
                              label: _tr('room ID', 'شناسه اتاق'),
                            ),
                            onDisableFederation: () =>
                                _disableRoomFederation(searchedRooms[i]),
                          ),
                        ],
                      ],
                    ),
                ],
              );
            }

            return AdminDataTable<AdminRoomEntry>(
              title: _tr('Known Rooms', 'اتاق‌های شناخته‌شده'),
              searchHint: _tr(
                'Search room name, ID, or alias…',
                'جستجوی نام، شناسه یا نام مستعار اتاق…',
              ),
              emptyMessage: allRooms.isEmpty
                  ? _tr('No rooms found', 'اتاقی یافت نشد')
                  : _tr('No rooms match this filter', 'اتاقی با این فیلتر یافت نشد'),
              rows: filteredRooms,
              columns: [
                AdminTableColumn<AdminRoomEntry>(
                  label: _tr('Room', 'اتاق'),
                  flex: 3,
                  valueOf: (r) => r.name,
                  sortKey: (r) => r.name.toLowerCase(),
                  cellBuilder: (r) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: _primaryFg(context, p),
                          ),
                        ),
                      ),
                      if (r.version != null && r.version!.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: p.searchFill,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: p.divider),
                          ),
                          child: _ltrText(
                            'v${r.version}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              fontFamilyFallback: _kMonoFallback,
                              color: p.mutedText,
                              fontFeatures: _kTabularFeatures,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                AdminTableColumn<AdminRoomEntry>(
                  label: _tr('Room ID', 'شناسه اتاق'),
                  flex: 3,
                  copyable: true,
                  monospace: true,
                  valueOf: (r) => r.roomId,
                  sortKey: (r) => r.roomId.toLowerCase(),
                  cellBuilder: (r) => _ltrText(
                    r.roomId,
                    style: TextStyle(
                      fontSize: 12,
                      color: _primaryFg(context, p),
                      fontFamily: 'SF Mono',
                      fontFamilyFallback: _kMonoFallback,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ),
                AdminTableColumn<AdminRoomEntry>(
                  label: _tr('Alias', 'نام مستعار'),
                  flex: 2,
                  copyable: true,
                  monospace: true,
                  valueOf: (r) => r.alias ?? '—',
                  sortKey: (r) => (r.alias ?? '').toLowerCase(),
                  cellBuilder: (r) => _ltrText(
                    r.alias ?? '—',
                    style: TextStyle(
                      fontSize: 12,
                      color: _primaryFg(context, p),
                      fontFamily: 'SF Mono',
                      fontFamilyFallback: _kMonoFallback,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ),
                AdminTableColumn<AdminRoomEntry>(
                  label: _tr('Members', 'اعضا'),
                  flex: 1,
                  alignEnd: true,
                  valueOf: (r) => r.memberCount?.toString() ?? '—',
                  sortKey: (r) => r.memberCount ?? -1,
                ),
                AdminTableColumn<AdminRoomEntry>(
                  label: _tr('Actions', 'عملیات'),
                  flex: 2,
                  alignEnd: true,
                  valueOf: (r) => r.roomId,
                  cellBuilder: (r) => _InlineRowButton(
                    icon: Icons.gavel_rounded,
                    label: _tr('Ban / Delete', 'مدیریت / مسدودسازی'),
                    color: _kDangerRed,
                    disabled: _refreshingAll,
                    onTap: () => _openRoomActionDialog(r),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Federation Tab
  // ---------------------------------------------------------------------------

  Widget _buildFederationTab(BuildContext context, BriskPalette p) {
    final serversWithCounts = _snapshot.servers
        .where((s) => s.roomCount != null && s.roomCount! > 0)
        .toList()
      ..sort((a, b) => (b.roomCount ?? 0).compareTo(a.roomCount ?? 0));
    final palette = _chartPalette(p);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeaderBar(
          icon: Icons.public_rounded,
          title: _tr('Federation', 'فدراسیون'),
          subtitle: _snapshot.servers.isEmpty
              ? _tr(
                  'Inspect remote servers and federated rooms',
                  'بررسی سرورهای دوردست و اتاق‌های فدراسیون',
                )
              : _tr(
                  '${_snapshot.servers.length} remote ${_snapshot.servers.length == 1 ? 'server' : 'servers'} observed',
                  '${_snapshot.servers.length} سرور دوردست شناسایی شده',
                ),
          actions: [
            _SmallActionButton(
              icon: Icons.network_check_rounded,
              label: _tr('Check Server', 'بررسی سرور'),
              disabled: _refreshingAll,
              onTap: _openCheckServerDialog,
            ),
            _SmallActionButton(
              icon: Icons.refresh_rounded,
              label: _tr('Refresh Federation', 'بروزرسانی فدراسیون'),
              primary: true,
              busy: _busyCommand == 'incoming-federation',
              disabled: _isBusy && _busyCommand != 'incoming-federation',
              onTap: () => _sendBareCommand('incoming-federation'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_snapshot.servers.isEmpty) ...[
          _EmptyPromptCard(
            icon: Icons.public_rounded,
            title: _tr('No federation data yet', 'هنوز اطلاعات فدراسیونی ثبت نشده'),
            description: _tr(
              'Fetch federated rooms to discover remote homeservers or run a targeted check on any domain.',
              'اتاق‌های فدراسیون را دریافت کنید تا سرورهای دوردست را ببینید یا یک دامنه خاص را بررسی کنید.',
            ),
            actionLabel: _tr('Refresh Federation', 'بروزرسانی فدراسیون'),
            busy: _busyCommand == 'incoming-federation',
            enabled: !_isBusy || _busyCommand == 'incoming-federation',
            onAction: () => _sendBareCommand('incoming-federation'),
          ),
          const SizedBox(height: 14),
        ],
        if (serversWithCounts.isNotEmpty) ...[
          _SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _CardHeader(
                  icon: Icons.hub_rounded,
                  accentColor: _kCyanAccent,
                  title: _tr(
                    'Federated Rooms by Remote Server',
                    'اتاق‌های فدراسیون بر اساس سرور دوردست',
                  ),
                  subtitle: _tr(
                    'Top ${math.min(10, serversWithCounts.length)} servers',
                    '${math.min(10, serversWithCounts.length)} سرور برتر',
                  ),
                ),
                const SizedBox(height: 8),
                AdminHorizontalBarChart(
                  items: [
                    for (var i = 0; i < math.min(10, serversWithCounts.length); i++)
                      AdminChartSlice(
                        label: serversWithCounts[i].serverName,
                        value: (serversWithCounts[i].roomCount ?? 0).toDouble(),
                        color: palette[i % palette.length],
                        subtitle: serversWithCounts[i].status,
                      ),
                  ],
                  maxItems: 10,
                  valueSuffix: _tr(' rooms', ' اتاق'),
                  animate: widget.animationsEnabled,
                  onTapItem: (slice) =>
                      _sendBareCommand('list-media --server ${slice.label}'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        AdminDataTable<AdminServerEntry>(
          title: _tr('Remote Servers', 'سرورهای دوردست'),
          searchHint: _tr('Search server domain…', 'جستجوی دامنه سرور…'),
          emptyMessage: _tr('No federated servers found', 'سرور فدراسیونی یافت نشد'),
          rows: _snapshot.servers,
          columns: [
            AdminTableColumn<AdminServerEntry>(
              label: _tr('Server', 'سرور'),
              flex: 3,
              copyable: true,
              monospace: true,
              valueOf: (s) => s.serverName,
              sortKey: (s) => s.serverName.toLowerCase(),
              cellBuilder: (s) => _ltrText(
                s.serverName,
                style: TextStyle(
                  fontSize: 12,
                  color: _primaryFg(context, p),
                  fontFamily: 'SF Mono',
                  fontFamilyFallback: _kMonoFallback,
                  fontFeatures: _kTabularFeatures,
                ),
              ),
            ),
            AdminTableColumn<AdminServerEntry>(
              label: _tr('Rooms', 'اتاق‌ها'),
              flex: 1,
              alignEnd: true,
              valueOf: (s) => s.roomCount?.toString() ?? '—',
              sortKey: (s) => s.roomCount ?? -1,
            ),
            AdminTableColumn<AdminServerEntry>(
              label: _tr('Status', 'وضعیت'),
              flex: 2,
              valueOf: (s) => s.status ?? 'Known',
              sortKey: (s) => (s.status ?? 'known').toLowerCase(),
              cellBuilder: (s) => _StatusPill(status: s.status ?? 'known', isRtl: _fa),
            ),
            AdminTableColumn<AdminServerEntry>(
              label: _tr('Action', 'عملیات'),
              flex: 1,
              alignEnd: true,
              valueOf: (s) => s.serverName,
              cellBuilder: (s) => _InlineRowButton(
                icon: Icons.network_check_rounded,
                label: _tr('Check', 'بررسی'),
                color: p.accent,
                disabled: _isBusy,
                onTap: () =>
                    _sendBareCommand('list-media --server ${s.serverName}'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Commands Tab
  // ---------------------------------------------------------------------------

  Widget _buildCommandsTab(BuildContext context, BriskPalette p) {
    final lastReply = _findLastCommandReply();
    final runLabel = _tr('Run', 'اجرا');
    final copyCmdTooltip = _tr('Click to copy command', 'برای کپی دستور کلیک کنید');
    final groups = <({String title, IconData icon, List<Widget> cards})>[
      (
        title: _tr('SERVER', 'سرور'),
        icon: Icons.dns_rounded,
        cards: [
          _CommandActionCard(
            icon: Icons.tag_rounded,
            title: _tr('Server Version', 'نسخه سرور'),
            description: _tr(
              'Query the running Conduit version and build details.',
              'دریافت نسخه فعلی Conduit و جزئیات بیلد.',
            ),
            commandPreview: '--version',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == '--version',
            enabled: !_isBusy || _busyCommand == '--version',
            onRun: () => _sendBareCommand('--version'),
          ),
          _CommandActionCard(
            icon: Icons.memory_rounded,
            title: _tr('Memory Usage', 'مصرف حافظه'),
            description: _tr(
              'Inspect RocksDB caches and allocator memory usage.',
              'بررسی مصرف حافظه کش‌های RocksDB و تخصیص‌دهنده حافظه.',
            ),
            commandPreview: 'memory-usage',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'memory-usage',
            enabled: !_isBusy || _busyCommand == 'memory-usage',
            onRun: () => _sendBareCommand('memory-usage'),
          ),
          _CommandActionCard(
            icon: Icons.help_outline_rounded,
            title: _tr('Show Bot Help', 'راهنمای ربات'),
            description: _tr(
              'Request the live list of supported admin commands from Conduit.',
              'دریافت فهرست زنده دستورات ادمین پشتیبانی‌شده از Conduit.',
            ),
            commandPreview: '--help',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == '--help',
            enabled: !_isBusy || _busyCommand == '--help',
            onRun: () => _sendBareCommand('--help'),
          ),
          _CommandActionCard(
            icon: Icons.tune_rounded,
            title: _tr('Show Configuration', 'نمایش تنظیمات'),
            description: _tr(
              'Display active server configuration values.',
              'نمایش مقادیر فعال پیکربندی سرور.',
            ),
            commandPreview: 'show-config',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'show-config',
            enabled: !_isBusy || _busyCommand == 'show-config',
            onRun: () => _sendBareCommand('show-config'),
          ),
          _CommandActionCard(
            icon: Icons.extension_outlined,
            title: _tr('List Appservices', 'فهرست سرویس‌های متصل'),
            description: _tr(
              'List currently registered application services & bridges.',
              'نمایش اپلیکیشن‌سرویس‌ها و پل‌های ثبت‌شده.',
            ),
            commandPreview: 'list-appservices',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'list-appservices',
            enabled: !_isBusy || _busyCommand == 'list-appservices',
            onRun: () => _sendBareCommand('list-appservices'),
          ),
          _CommandActionCard(
            icon: Icons.cleaning_services_rounded,
            title: _tr('Clear Service Caches', 'پاک‌سازی کش سرویس‌ها'),
            description: _tr(
              'Flush Conduit service caches. May briefly increase database reads.',
              'خالی کردن کش سرویس‌های Conduit. ممکن است موقتاً خواندن از پایگاه داده را افزایش دهد.',
            ),
            commandPreview: 'clear-service-caches 1',
            actionLabel: _tr('Clear', 'پاک‌سازی'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            isDestructive: true,
            busy: _busyCommand == 'clear-service-caches 1',
            enabled: !_isBusy || _busyCommand == 'clear-service-caches 1',
            onRun: () => _sendDestructiveCommand(
              'clear-service-caches 1',
              warningReason: _tr(
                'Clears Conduit service caches. Subsequent lookups may temporarily be slower.',
                'کش سرویس‌های Conduit پاک می‌شود. جستجوهای بعدی ممکن است موقتاً کندتر باشند.',
              ),
            ),
          ),
        ],
      ),
      (
        title: _tr('USERS', 'کاربران'),
        icon: Icons.people_rounded,
        cards: [
          _CommandActionCard(
            icon: Icons.people_outline_rounded,
            title: _tr('List Local Users', 'لیست کاربران محلی'),
            description: _tr(
              'Fetch all accounts registered on ${widget.serverName}.',
              'دریافت همه حساب‌های ثبت‌شده روی ${widget.serverName}.',
            ),
            commandPreview: 'list-local-users',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'list-local-users',
            enabled: !_isBusy || _busyCommand == 'list-local-users',
            onRun: () => _sendBareCommand('list-local-users'),
          ),
          _CommandActionCard(
            icon: Icons.person_add_alt_1_rounded,
            title: _tr('Create User', 'ایجاد کاربر'),
            description: _tr(
              'Open a form to register a new local account.',
              'باز کردن فرم برای ثبت یک حساب محلی جدید.',
            ),
            commandPreview: 'create-user <name> [password]',
            actionLabel: _tr('Open Form', 'باز کردن فرم'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            enabled: !_refreshingAll,
            onRun: _openCreateUserDialog,
          ),
          _CommandActionCard(
            icon: Icons.key_rounded,
            title: _tr('Reset Password', 'بازنشانی رمز عبور'),
            description: _tr(
              'Generate a new password for a local user account after confirmation.',
              'تولید رمز عبور جدید برای یک کاربر محلی پس از تأیید.',
            ),
            commandPreview: 'reset-password <username>',
            actionLabel: _tr('Reset', 'بازنشانی'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            isDestructive: true,
            enabled: !_refreshingAll,
            onRun: () => _openResetPasswordDialog(),
          ),
          _CommandActionCard(
            icon: Icons.person_off_rounded,
            title: _tr('Deactivate User', 'غیرفعال‌سازی کاربر'),
            description: _tr(
              'Permanently deactivate an account and revoke its sessions.',
              'غیرفعال‌سازی دائمی حساب و لغو همه نشست‌های فعال آن.',
            ),
            commandPreview: 'deactivate-user <user_id>',
            actionLabel: _tr('Deactivate', 'غیرفعال‌سازی'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            isDestructive: true,
            enabled: !_refreshingAll,
            onRun: _openDeactivateUserDialog,
          ),
        ],
      ),
      (
        title: _tr('ROOMS', 'اتاق‌ها'),
        icon: Icons.forum_rounded,
        cards: [
          _CommandActionCard(
            icon: Icons.forum_outlined,
            title: _tr('List Rooms', 'لیست اتاق‌ها'),
            description: _tr(
              'Retrieve all rooms known to this homeserver.',
              'دریافت همه اتاق‌های شناخته‌شده توسط این سرور.',
            ),
            commandPreview: 'list-rooms',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'list-rooms',
            enabled: !_isBusy || _busyCommand == 'list-rooms',
            onRun: () => _sendBareCommand('list-rooms'),
          ),
          _CommandActionCard(
            icon: Icons.block_rounded,
            title: _tr('Disable Room Federation', 'غیرفعال‌سازی فدراسیون اتاق'),
            description: _tr(
              'Disable incoming federation handling for a room ID on this server.',
              'غیرفعال کردن فدراسیون ورودی برای شناسه یک اتاق روی این سرور.',
            ),
            commandPreview: 'disable-room <room_id>',
            actionLabel: _tr('Disable', 'غیرفعال‌سازی'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            isDestructive: true,
            enabled: !_refreshingAll,
            onRun: () => _openPromptAndRun(
              title: _tr('Disable Room Federation', 'غیرفعال‌سازی فدراسیون اتاق'),
              description: _tr(
                'Enter the Matrix room ID to disable on this server.',
                'شناسه اتاق ماتریکس را برای غیرفعال‌سازی وارد کنید.',
              ),
              fieldLabel: _tr('Room ID', 'شناسه اتاق'),
              hintText: '!roomid:${widget.serverName}',
              commandBuilder: (id) => 'disable-room $id',
              isDestructive: true,
              destructiveReason: _tr(
                'Disables incoming federation handling for the specified room on ${widget.serverName}.',
                'فدراسیون ورودی برای اتاق انتخاب‌شده روی ${widget.serverName} غیرفعال می‌شود.',
              ),
            ),
          ),
          _CommandActionCard(
            icon: Icons.check_circle_outline_rounded,
            title: _tr('Enable Room Federation', 'فعال‌سازی فدراسیون اتاق'),
            description: _tr(
              'Re-enable incoming federation handling for a disabled room.',
              'فعال‌سازی مجدد فدراسیون ورودی برای یک اتاق غیرفعال.',
            ),
            commandPreview: 'enable-room <room_id>',
            actionLabel: _tr('Open Form', 'باز کردن فرم'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            enabled: !_refreshingAll,
            onRun: () => _openPromptAndRun(
              title: _tr('Enable Room Federation', 'فعال‌سازی فدراسیون اتاق'),
              description: _tr(
                'Enter the Matrix room ID to re-enable.',
                'شناسه اتاق ماتریکس را برای فعال‌سازی مجدد وارد کنید.',
              ),
              fieldLabel: _tr('Room ID', 'شناسه اتاق'),
              hintText: '!roomid:${widget.serverName}',
              commandBuilder: (id) => 'enable-room $id',
            ),
          ),
        ],
      ),
      (
        title: _tr('FEDERATION', 'فدراسیون'),
        icon: Icons.public_rounded,
        cards: [
          _CommandActionCard(
            icon: Icons.public_outlined,
            title: _tr('Incoming Federation', 'فدراسیون ورودی'),
            description: _tr(
              'List rooms currently handling incoming federation PDUs.',
              'نمایش اتاق‌هایی که هم‌اکنون پیام‌های فدراسیون ورودی دریافت می‌کنند.',
            ),
            commandPreview: 'incoming-federation',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'incoming-federation',
            enabled: !_isBusy || _busyCommand == 'incoming-federation',
            onRun: () => _sendBareCommand('incoming-federation'),
          ),
          _CommandActionCard(
            icon: Icons.perm_media_outlined,
            title: _tr('List Server Media', 'رسانه سرور'),
            description: _tr(
              'List cached media received from a specific remote server domain.',
              'نمایش رسانه‌های کش‌شده دریافتی از یک سرور دوردست.',
            ),
            commandPreview: 'list-media --server <domain>',
            actionLabel: _tr('Open Form', 'باز کردن فرم'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            enabled: !_refreshingAll,
            onRun: _openCheckServerDialog,
          ),
        ],
      ),
      (
        title: _tr('MEDIA', 'رسانه'),
        icon: Icons.perm_media_rounded,
        cards: [
          _CommandActionCard(
            icon: Icons.image_search_rounded,
            title: _tr('List Local Media', 'رسانه‌های محلی'),
            description: _tr(
              'List media stored on ${widget.serverName}.',
              'فهرست رسانه‌های ذخیره‌شده روی ${widget.serverName}.',
            ),
            commandPreview: 'list-media --server ${widget.serverName}',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'list-media --server ${widget.serverName}',
            enabled: !_isBusy || _busyCommand == 'list-media --server ${widget.serverName}',
            onRun: () => _sendBareCommand('list-media --server ${widget.serverName}'),
          ),
          _CommandActionCard(
            icon: Icons.shield_outlined,
            title: _tr('List Blocked Media', 'رسانه‌های مسدودشده'),
            description: _tr(
              'Show all MXC media URIs currently blocked on this server.',
              'نمایش همه نشانی‌های MXC مسدودشده روی این سرور.',
            ),
            commandPreview: 'list-blocked-media',
            actionLabel: runLabel,
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            busy: _busyCommand == 'list-blocked-media',
            enabled: !_isBusy || _busyCommand == 'list-blocked-media',
            onRun: () => _sendBareCommand('list-blocked-media'),
          ),
          _CommandActionCard(
            icon: Icons.auto_delete_rounded,
            title: _tr('Purge Server Media', 'پاک‌سازی رسانه سرور'),
            description: _tr(
              'Purge all cached media from a remote server domain.',
              'حذف کامل همه رسانه‌های کش‌شده از یک دامنه سرور دوردست.',
            ),
            commandPreview: 'purge-media-from-server <domain>',
            actionLabel: _tr('Purge', 'پاک‌سازی'),
            copyTooltip: copyCmdTooltip,
            onCopyCommand: (cmd) => _copyText(cmd, label: _tr('command', 'دستور')),
            isDestructive: true,
            enabled: !_refreshingAll,
            onRun: () => _openPromptAndRun(
              title: _tr('Purge Server Media', 'پاک‌سازی رسانه سرور'),
              description: _tr(
                'Enter the remote server domain whose cached media should be purged.',
                'دامنه سرور دوردستی را وارد کنید که رسانه‌های کش‌شده آن باید پاک شوند.',
              ),
              fieldLabel: _tr('Server domain', 'دامنه سرور'),
              hintText: 'example.org',
              commandBuilder: (dom) => 'purge-media-from-server $dom',
              isDestructive: true,
              destructiveReason: _tr(
                'Purges cached media from the specified server permanently.',
                'رسانه‌های کش‌شده سرور مشخص‌شده برای همیشه پاک می‌شوند.',
              ),
            ),
          ),
        ],
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeaderBar(
          icon: Icons.bolt_rounded,
          title: _tr('Admin Commands', 'دستورات ادمین'),
          subtitle: _tr(
            'Form-driven actions — destructive operations always require confirmation',
            'اجرای دستورات با فرم — عملیات حساس همیشه نیاز به تأیید دارند',
          ),
          actions: [
            _SmallActionButton(
              icon: Icons.help_outline_rounded,
              label: _tr('Fetch Bot Help', 'دریافت راهنمای ربات'),
              busy: _busyCommand == '--help',
              disabled: _isBusy && _busyCommand != '--help',
              onTap: () => _sendBareCommand('--help'),
            ),
          ],
        ),
        if (_lastCmdSent != null) ...[
          const SizedBox(height: 14),
          _LastCommandResultCard(
            command: _lastCmdSent!,
            reply: lastReply,
            errorText: _lastCmdError,
            isRtl: _fa,
            timestampText: lastReply != null ? _formatTimeFull(lastReply.timestamp) : null,
            memoryLabelFormatter: (bucket) => _cleanMemoryBucketLabel(bucket).label,
            onCopy: (text) => _copyText(text, label: _tr('result', 'نتیجه')),
            onCopyValue: (val, label) => _copyText(val, label: label),
            onOpenLogs: () {
              setState(() {
                if (lastReply != null) {
                  _expandedLogIds.add(lastReply.messageId);
                }
                _selectedTab = _AdminTab.logs;
              });
            },
            onDismiss: _dismissLastCommand,
          ),
        ],
        const SizedBox(height: 16),
        for (final group in groups) ...[
          Row(
            children: [
              Icon(group.icon, size: 15, color: p.accent),
              const SizedBox(width: 7),
              Text(
                group.title,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: _fa ? 0 : 0.75,
                  color: p.mutedText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final maxW = constraints.maxWidth;
              const gap = 12.0;
              final cols = maxW >= 860 ? 2 : 1;
              final cardW = (maxW - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final card in group.cards)
                    SizedBox(width: cardW, child: card),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
        ],
        if (_snapshot.helpCommands.isNotEmpty) ...[
          const SizedBox(height: 4),
          AdminDataTable<AdminHelpCommand>(
            title: _tr('Bot Help Commands', 'دستورات راهنمای ربات'),
            searchHint: _tr('Search parsed commands…', 'جستجوی دستورات…'),
            emptyMessage: _tr('No matching help commands', 'دستور منطبقی یافت نشد'),
            rows: _snapshot.helpCommands,
            columns: [
              AdminTableColumn<AdminHelpCommand>(
                label: _tr('Category', 'دسته'),
                flex: 1,
                valueOf: (c) => c.category,
                sortKey: (c) => c.category.toLowerCase(),
                cellBuilder: (c) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: p.searchFill,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: p.divider),
                  ),
                  child: Text(
                    c.category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: _secondaryFg(context, p),
                    ),
                  ),
                ),
              ),
              AdminTableColumn<AdminHelpCommand>(
                label: _tr('Command', 'دستور'),
                flex: 2,
                copyable: true,
                monospace: true,
                valueOf: (c) => c.command,
                sortKey: (c) => c.command.toLowerCase(),
                cellBuilder: (c) => _ltrText(
                  c.command,
                  style: TextStyle(
                    fontSize: 12,
                    color: _primaryFg(context, p),
                    fontFamily: 'SF Mono',
                    fontFamilyFallback: _kMonoFallback,
                    fontFeatures: _kTabularFeatures,
                  ),
                ),
              ),
              AdminTableColumn<AdminHelpCommand>(
                label: _tr('Description', 'توضیحات'),
                flex: 3,
                valueOf: (c) => c.description,
                sortKey: (c) => c.description.toLowerCase(),
              ),
              AdminTableColumn<AdminHelpCommand>(
                label: _tr('Run', 'اجرا'),
                flex: 1,
                alignEnd: true,
                valueOf: (c) => c.command,
                cellBuilder: (c) {
                  final destructive = AdminCommands.destructiveWarning(
                        c.command,
                        serverName: widget.serverName,
                      ) !=
                      null;
                  return _InlineRowButton(
                    icon: Icons.play_arrow_rounded,
                    label: runLabel,
                    color: destructive ? _kDangerRed : p.accent,
                    disabled: _refreshingAll,
                    onTap: () => _runHelpCommand(c),
                  );
                },
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Logs Tab
  // ---------------------------------------------------------------------------

  Widget _buildLogsTab(BuildContext context, BriskPalette p) {
    final allReplies = _snapshot.recentReplies;
    final availableKinds = <AdminReplyKind>{
      for (final r in allReplies) r.kind,
    }.toList();

    final filtered = _logKindFilter == null
        ? allReplies
        : allReplies.where((r) => r.kind == _logKindFilter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeaderBar(
          icon: Icons.receipt_long_rounded,
          title: _tr('Bot Response Logs', 'گزارش‌ها'),
          subtitle: allReplies.isEmpty
              ? _tr(
                  'Parsed Conduit bot messages will appear here',
                  'پاسخ‌های تحلیل‌شده ربات Conduit اینجا نمایش داده می‌شوند',
                )
              : _snapshot.totalBotReplies > allReplies.length
                  ? _tr(
                      'Showing latest ${allReplies.length} of ${_snapshot.totalBotReplies} bot replies',
                      'نمایش ${allReplies.length} پاسخ اخیر از ${_snapshot.totalBotReplies} پاسخ',
                    )
                  : _tr(
                      '${_snapshot.totalBotReplies} ${_snapshot.totalBotReplies == 1 ? 'reply' : 'replies'} parsed',
                      '${_snapshot.totalBotReplies} پاسخ تحلیل‌شده',
                    ),
          actions: [
            if (filtered.isNotEmpty)
              _SmallActionButton(
                icon: _expandedLogIds.length >= filtered.length
                    ? Icons.unfold_less_rounded
                    : Icons.unfold_more_rounded,
                label: _expandedLogIds.length >= filtered.length
                    ? _tr('Collapse All', 'بستن همه')
                    : _tr('Expand All', 'باز کردن همه'),
                onTap: () {
                  setState(() {
                    if (_expandedLogIds.length >= filtered.length) {
                      _expandedLogIds.clear();
                    } else {
                      _expandedLogIds.addAll(filtered.map((r) => r.messageId));
                    }
                  });
                },
              ),
          ],
        ),
        if (availableKinds.length > 1) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _KindFilterChip(
                label: _tr('ALL (${allReplies.length})', 'همه (${allReplies.length})'),
                selected: _logKindFilter == null,
                color: p.accent,
                isRtl: _fa,
                onTap: () => setState(() => _logKindFilter = null),
              ),
              for (final kind in availableKinds)
                _KindFilterChip(
                  label: _kindLabel(kind),
                  selected: _logKindFilter == kind,
                  color: _kindColor(kind, p),
                  isRtl: _fa,
                  onTap: () => setState(
                    () => _logKindFilter = _logKindFilter == kind ? null : kind,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          _EmptyPromptCard(
            icon: Icons.receipt_long_outlined,
            title: _tr('No bot replies logged yet', 'هنوز پاسخی از ربات ثبت نشده'),
            description: _tr(
              'Send any command or click Refresh All to capture structured Conduit responses.',
              'هر دستوری را اجرا کنید یا روی «بروزرسانی همه» بزنید تا پاسخ‌های ساختاریافته Conduit ثبت شوند.',
            ),
            actionLabel: _tr('Refresh All', 'بروزرسانی همه'),
            busy: _refreshingAll,
            enabled: !_isBusy,
            onAction: () => _runSequence(_kRefreshSequence),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final reply in filtered) ...[
                _LogReplyCard(
                  reply: reply,
                  kindLabel: _kindLabel(reply.kind),
                  kindColor: _kindColor(reply.kind, p),
                  timestampText: _formatTimeFull(reply.timestamp),
                  expanded: _expandedLogIds.contains(reply.messageId),
                  showRaw: _rawLogIds.contains(reply.messageId),
                  animationsEnabled: widget.animationsEnabled,
                  isRtl: _fa,
                  memoryLabelFormatter: (b) => _cleanMemoryBucketLabel(b).label,
                  onToggleExpand: () {
                    setState(() {
                      if (!_expandedLogIds.remove(reply.messageId)) {
                        _expandedLogIds.add(reply.messageId);
                      }
                    });
                  },
                  onToggleRaw: () {
                    setState(() {
                      if (!_rawLogIds.remove(reply.messageId)) {
                        _rawLogIds.add(reply.messageId);
                        _expandedLogIds.add(reply.messageId);
                      }
                    });
                  },
                  onCopy: () => _copyText(reply.rawText, label: _tr('reply', 'پاسخ')),
                  onCopyValue: (val, label) => _copyText(val, label: label),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
      ],
    );
  }

  String _kindLabel(AdminReplyKind kind) => switch (kind) {
        AdminReplyKind.version => _tr('VERSION', 'نسخه'),
        AdminReplyKind.uptime => _tr('UPTIME', 'زمان فعالیت'),
        AdminReplyKind.memory => _tr('MEMORY', 'حافظه'),
        AdminReplyKind.users => _tr('USERS', 'کاربران'),
        AdminReplyKind.rooms => _tr('ROOMS', 'اتاق‌ها'),
        AdminReplyKind.federation => _tr('FEDERATION', 'فدراسیون'),
        AdminReplyKind.help => _tr('HELP', 'راهنما'),
        AdminReplyKind.keyValue => _tr('KEY-VALUE', 'کلید-مقدار'),
        AdminReplyKind.table => _tr('TABLE', 'جدول'),
        AdminReplyKind.raw => _tr('RAW', 'خام'),
      };

  Color _kindColor(AdminReplyKind kind, BriskPalette p) => switch (kind) {
        AdminReplyKind.version => p.accent,
        AdminReplyKind.uptime => _kSuccessGreen,
        AdminReplyKind.memory => _kIndigoAccent,
        AdminReplyKind.users => _kWarningAmber,
        AdminReplyKind.rooms => _kCyanAccent,
        AdminReplyKind.federation => _kVioletAccent,
        AdminReplyKind.help => p.accent,
        AdminReplyKind.keyValue => _kSlateAccent,
        AdminReplyKind.table => _kSuccessGreen,
        AdminReplyKind.raw => p.mutedText,
      };
}

// =============================================================================
// Supporting UI Primitives
// =============================================================================

class _SegmentedTabButton extends StatefulWidget {
  const _SegmentedTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.animationsEnabled,
    required this.onTap,
    this.count,
  });

  final String label;
  final IconData icon;
  final int? count;
  final bool selected;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_SegmentedTabButton> createState() => _SegmentedTabButtonState();
}

class _SegmentedTabButtonState extends State<_SegmentedTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
          curve: BriskCurves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: widget.selected
                ? (isDark
                    ? p.surfaceElevated.withValues(alpha: 0.82)
                    : Colors.white.withValues(alpha: 0.88))
                : (_hovered
                    ? (isDark
                        ? Colors.white.withValues(alpha: 0.06)
                        : Colors.black.withValues(alpha: 0.04))
                    : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: widget.selected
                  ? _glassBorderColor(isDark)
                  : Colors.transparent,
            ),
            boxShadow: widget.selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.07),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 14.5,
                color: widget.selected ? p.accent : p.mutedText,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight:
                      widget.selected ? FontWeight.w600 : FontWeight.w500,
                  color: widget.selected ? fg : p.mutedText,
                ),
              ),
              if (widget.count != null) ...[
                const SizedBox(width: 5),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? p.accent.withValues(alpha: isDark ? 0.20 : 0.14)
                        : p.sidebarBg.withValues(alpha: isDark ? 0.6 : 0.9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${widget.count}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: widget.selected ? p.accent : p.mutedText,
                      fontFeatures: _kTabularFeatures,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDarkPalette(context, p);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: _glassCardShadow(isDark),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _glassCardFill(p, isDark),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _glassBorderColor(isDark)),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.icon,
    required this.accentColor,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final Color accentColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: isDark ? 0.16 : 0.12),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: accentColor.withValues(alpha: isDark ? 0.25 : 0.18),
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 15.5, color: accentColor),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: p.mutedText),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 10),
          trailing!,
        ],
      ],
    );
  }
}

class _TabHeaderBar extends StatelessWidget {
  const _TabHeaderBar({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actions = const <Widget>[],
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 540;
        final heading = Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: isDark ? 0.16 : 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: p.accent.withValues(alpha: isDark ? 0.26 : 0.18),
                ),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: p.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: fg,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.mutedText),
                  ),
                ],
              ),
            ),
          ],
        );

        if (actions.isEmpty) return heading;

        final actionWrap = Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: compact ? WrapAlignment.start : WrapAlignment.end,
          children: actions,
        );

        if (compact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading,
              const SizedBox(height: 10),
              actionWrap,
            ],
          );
        }

        return Row(
          children: [
            Expanded(child: heading),
            const SizedBox(width: 12),
            actionWrap,
          ],
        );
      },
    );
  }
}

class _QuickActionPill extends StatefulWidget {
  const _QuickActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool busy;
  final bool disabled;

  @override
  State<_QuickActionPill> createState() => _QuickActionPillState();
}

class _QuickActionPillState extends State<_QuickActionPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFE6EDF5) : const Color(0xFF1A222C);
    final enabled = !widget.disabled && !widget.busy;

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Opacity(
        opacity: widget.disabled ? 0.52 : 1.0,
        child: Material(
          color: _hovered && enabled
              ? p.accent.withValues(alpha: isDark ? 0.16 : 0.11)
              : p.searchFill,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: enabled ? widget.onTap : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _hovered && enabled
                      ? p.accent.withValues(alpha: 0.55)
                      : p.divider,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.busy)
                    SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      ),
                    )
                  else
                    Icon(
                      widget.icon,
                      size: 14.5,
                      color: _hovered && enabled ? p.accent : p.mutedText,
                    ),
                  const SizedBox(width: 6),
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SmallActionButton extends StatelessWidget {
  const _SmallActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.busy = false,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool busy;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = primary
        ? (p.accent.computeLuminance() > 0.65
            ? const Color(0xFF141B22)
            : Colors.white)
        : (isDark ? const Color(0xFFE6EDF5) : const Color(0xFF1A222C));
    final enabled = !disabled && !busy;

    return Opacity(
      opacity: disabled ? 0.52 : 1.0,
      child: Material(
        color: primary ? p.accent : p.searchFill,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: primary ? null : Border.all(color: p.divider),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      valueColor: AlwaysStoppedAnimation<Color>(fg),
                    ),
                  )
                else
                  Icon(icon, size: 14.5, color: primary ? fg : p.accent),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InlineRowButton extends StatelessWidget {
  const _InlineRowButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final tint = disabled ? p.mutedText : color;

    return Opacity(
      opacity: disabled ? 0.48 : 1.0,
      child: Material(
        color: tint.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: disabled ? null : onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: tint.withValues(alpha: isDark ? 0.28 : 0.22),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12.5, color: tint),
                const SizedBox(width: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: tint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.status,
    this.isRtl = false,
  });

  final String status;
  final bool isRtl;

  String _displayLabel() {
    final trimmed = status.trim();
    if (trimmed.isEmpty) return isRtl ? 'نامشخص' : 'unknown';
    if (!isRtl) return trimmed;
    return switch (trimmed.toLowerCase()) {
      'active' => 'فعال',
      'deactivated' || 'disabled' || 'inactive' => 'غیرفعال',
      'admin' => 'مدیر',
      'online' => 'آنلاین',
      'offline' => 'آفلاین',
      'reachable' => 'در دسترس',
      'unreachable' => 'غیرقابل دسترس',
      'ok' => 'موفق',
      'healthy' => 'سالم',
      'banned' => 'مسدود',
      'suspended' => 'معلق',
      'error' => 'خطا',
      'pending' => 'در انتظار',
      'locked' => 'قفل‌شده',
      'degraded' => 'کاهش عملکرد',
      'warning' => 'هشدار',
      'known' => 'شناخته‌شده',
      'unknown' => 'نامشخص',
      _ => trimmed,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final lower = status.trim().toLowerCase();

    final color = switch (lower) {
      'active' || 'online' || 'reachable' || 'ok' || 'healthy' =>
        _kSuccessGreen,
      'deactivated' || 'disabled' || 'banned' || 'suspended' || 'error' ||
      'unreachable' || 'offline' =>
        _kDangerRed,
      'pending' || 'locked' || 'degraded' || 'warning' => _kWarningAmber,
      _ => p.mutedText,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.17 : 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5.5,
            height: 5.5,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              _displayLabel(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterCountChip extends StatelessWidget {
  const _FilterCountChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFE6EDF5) : const Color(0xFF1A222C);

    return Material(
      color: selected
          ? color.withValues(alpha: isDark ? 0.20 : 0.14)
          : _glassCardFill(p, isDark),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(11, 5, 6, 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.55)
                  : _glassBorderColor(isDark),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? color : fg,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? color.withValues(alpha: isDark ? 0.24 : 0.18)
                      : p.searchFill,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? color : p.mutedText,
                    fontFeatures: _kTabularFeatures,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KindFilterChip extends StatelessWidget {
  const _KindFilterChip({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.isRtl = false,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;

    return Material(
      color: selected
          ? color.withValues(alpha: isDark ? 0.22 : 0.16)
          : _glassCardFill(p, isDark),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.55)
                  : _glassBorderColor(isDark),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: isRtl ? 0 : 0.4,
              color: selected ? color : p.mutedText,
              fontFeatures: _kTabularFeatures,
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyPromptCard extends StatelessWidget {
  const _EmptyPromptCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.onAction,
    this.busy = false,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String description;
  final String actionLabel;
  final VoidCallback onAction;
  final bool busy;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

    return _SectionCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: isDark ? 0.14 : 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: p.accent.withValues(alpha: isDark ? 0.25 : 0.18),
                ),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 22, color: p.accent),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
            const SizedBox(height: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                description,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: p.mutedText,
                ),
              ),
            ),
            const SizedBox(height: 14),
            _SmallActionButton(
              icon: Icons.download_rounded,
              label: actionLabel,
              primary: true,
              busy: busy,
              disabled: !enabled,
              onTap: onAction,
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Command Action Card (LTR-safe command preview pill)
// =============================================================================

class _CommandActionCard extends StatefulWidget {
  const _CommandActionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onRun,
    required this.onCopyCommand,
    this.commandPreview,
    this.actionLabel = 'Run',
    this.copyTooltip = 'Click to copy command',
    this.isDestructive = false,
    this.busy = false,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? commandPreview;
  final String actionLabel;
  final String copyTooltip;
  final ValueChanged<String> onCopyCommand;
  final bool isDestructive;
  final bool busy;
  final bool enabled;
  final VoidCallback onRun;

  @override
  State<_CommandActionCard> createState() => _CommandActionCardState();
}

class _CommandActionCardState extends State<_CommandActionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
    final secondaryFg = Color.alphaBlend(fg.withValues(alpha: 0.25), p.mutedText);
    final accent = widget.isDestructive ? _kDangerRed : p.accent;
    final canRun = widget.enabled && !widget.busy;

    final borderColor = _hovered && canRun
        ? accent.withValues(alpha: isDark ? 0.50 : 0.42)
        : (widget.isDestructive
            ? accent.withValues(alpha: isDark ? 0.26 : 0.22)
            : _glassBorderColor(isDark));

    final runBg = widget.isDestructive
        ? accent.withValues(alpha: canRun ? (isDark ? 0.20 : 0.14) : 0.08)
        : accent.withValues(alpha: canRun ? 1.0 : 0.45);
    final runFg = widget.isDestructive
        ? accent
        : (accent.computeLuminance() > 0.65
            ? const Color(0xFF141B22)
            : Colors.white);

    Widget buildActionButton() {
      return Material(
        color: runBg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: canRun ? widget.onRun : null,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            constraints: const BoxConstraints(minWidth: 74, minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: widget.isDestructive
                  ? Border.all(
                      color: accent.withValues(alpha: canRun ? 0.45 : 0.20),
                    )
                  : null,
            ),
            alignment: Alignment.center,
            child: widget.busy
                ? SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(runFg),
                    ),
                  )
                : Text(
                    widget.actionLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: runFg,
                    ),
                  ),
          ),
        ),
      );
    }

    Widget buildBody() {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            widget.description,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.38,
              color: secondaryFg,
            ),
          ),
          if (widget.commandPreview != null &&
              widget.commandPreview!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Tooltip(
              message: widget.copyTooltip,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => widget.onCopyCommand(widget.commandPreview!),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.divider),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            widget.commandPreview!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontFamily: 'SF Mono',
                              fontFamilyFallback: _kMonoFallback,
                              color: widget.isDestructive ? accent : fg,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.copy_rounded,
                        size: 12,
                        color: p.mutedText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: BriskDurations.fast,
        curve: BriskCurves.easeOut,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _glassCardFill(p, isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
          boxShadow: _glassCardShadow(isDark),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 340;
            final iconBadge = Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.16 : 0.11),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: accent.withValues(alpha: isDark ? 0.25 : 0.18),
                ),
              ),
              alignment: Alignment.center,
              child: Icon(widget.icon, size: 18, color: accent),
            );

            if (compact) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      iconBadge,
                      const SizedBox(width: 12),
                      Expanded(child: buildBody()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: buildActionButton(),
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                iconBadge,
                const SizedBox(width: 12),
                Expanded(child: buildBody()),
                const SizedBox(width: 12),
                buildActionButton(),
              ],
            );
          },
        ),
      ),
    );
  }
}

// =============================================================================
// Latest Command Result Card
// =============================================================================

class _LastCommandResultCard extends StatelessWidget {
  const _LastCommandResultCard({
    required this.command,
    required this.reply,
    required this.errorText,
    required this.isRtl,
    required this.memoryLabelFormatter,
    required this.onCopy,
    required this.onCopyValue,
    required this.onOpenLogs,
    required this.onDismiss,
    this.timestampText,
  });

  final String command;
  final AdminParsedReply? reply;
  final String? errorText;
  final bool isRtl;
  final String? timestampText;
  final String Function(AdminMemoryBucket bucket) memoryLabelFormatter;
  final ValueChanged<String> onCopy;
  final void Function(String value, String label) onCopyValue;
  final VoidCallback onOpenLogs;
  final VoidCallback onDismiss;

  String _tr(String en, String fa) => isRtl ? fa : en;

  bool get _isRunning => reply == null && errorText == null;

  bool get _isError {
    if (errorText != null) return true;
    final raw = reply?.rawText.trim().toLowerCase() ?? '';
    return raw.startsWith('error:') || raw.startsWith('usage:');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
    final statusColor = _isRunning
        ? p.accent
        : (_isError ? _kDangerRed : _kSuccessGreen);
    final statusLabel = _isRunning
        ? _tr('Running…', 'در حال اجرا…')
        : (_isError ? _tr('Error', 'خطا') : _tr('OK', 'موفق'));
    final copyPayload = reply?.rawText ?? errorText ?? command;

    return Container(
      decoration: BoxDecoration(
        color: _glassCardFill(p, isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: statusColor.withValues(alpha: isDark ? 0.42 : 0.34),
        ),
        boxShadow: [
          ..._glassCardShadow(isDark),
          BoxShadow(
            color: statusColor.withValues(alpha: isDark ? 0.12 : 0.06),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 600;
                final headerLeft = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isRunning
                          ? Icons.terminal_rounded
                          : (_isError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded),
                      size: 16,
                      color: statusColor,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        _tr('Latest Command Result', 'نتیجه آخرین دستور'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: p.codeBg,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: p.divider),
                        ),
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            command,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'SF Mono',
                              fontFamilyFallback: _kMonoFallback,
                              color: fg,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );

                final statusPill = Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: statusColor.withValues(alpha: isDark ? 0.34 : 0.26),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isRunning)
                        SizedBox.square(
                          dimension: 10.5,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.7,
                            valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                          ),
                        )
                      else
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: statusColor,
                          ),
                        ),
                      const SizedBox(width: 5),
                      Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                );

                final controlItems = <Widget>[
                  statusPill,
                  if (timestampText != null)
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        timestampText!,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamilyFallback: _kMonoFallback,
                          color: p.mutedText,
                          fontFeatures: _kTabularFeatures,
                        ),
                      ),
                    ),
                  _InlineRowButton(
                    icon: Icons.copy_rounded,
                    label: _tr('Copy', 'کپی'),
                    color: p.accent,
                    onTap: () => onCopy(copyPayload),
                  ),
                  _InlineRowButton(
                    icon: Icons.receipt_long_rounded,
                    label: _tr('Logs', 'گزارش‌ها'),
                    color: _kSlateAccent,
                    onTap: onOpenLogs,
                  ),
                  Tooltip(
                    message: _tr('Dismiss', 'بستن'),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(7),
                      onTap: onDismiss,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: p.mutedText,
                        ),
                      ),
                    ),
                  ),
                ];

                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerLeft,
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: controlItems,
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: headerLeft),
                    const SizedBox(width: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < controlItems.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          controlItems[i],
                        ],
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          Divider(height: 1, color: p.divider),
          Padding(
            padding: const EdgeInsets.all(14),
            child: _buildResultBody(context, p, fg, isDark),
          ),
        ],
      ),
    );
  }

  Widget _buildResultBody(
    BuildContext context,
    BriskPalette p,
    Color fg,
    bool isDark,
  ) {
    if (_isRunning) {
      return Row(
        children: [
          SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(p.accent),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _tr(
                'Waiting for bot response…',
                'در انتظار دریافت پاسخ از ربات…',
              ),
              style: TextStyle(fontSize: 12.5, color: p.mutedText),
            ),
          ),
        ],
      );
    }

    if (errorText != null && reply == null) {
      return _monoBox(p, _kDangerRed, errorText!);
    }

    final r = reply!;
    if (r.table != null && r.table!.headers.isNotEmpty) {
      final table = r.table!;
      return AdminDataTable<List<String>>(
        searchable: table.rows.length > 6,
        searchHint: _tr('Search…', 'جستجو…'),
        emptyMessage: _tr('No matching entries', 'موردی یافت نشد'),
        pageSize: 8,
        rows: table.rows,
        columns: [
          for (var i = 0; i < table.headers.length; i++)
            AdminTableColumn<List<String>>(
              label: table.headers[i],
              flex: i == 0 ? 2 : 1,
              copyable: i == 0,
              valueOf: (row) => i < row.length ? row[i] : '',
            ),
        ],
      );
    }

    if (r.keyValues.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          const gap = 8.0;
          final cols = constraints.maxWidth >= 620 ? 2 : 1;
          final cellW = (constraints.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final kv in r.keyValues)
                SizedBox(
                  width: cellW,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: p.searchFill.withValues(alpha: isDark ? 0.7 : 0.8),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: p.divider),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: Text(
                            kv.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: SelectableText(
                              kv.value,
                              style: TextStyle(
                                fontSize: 12,
                                fontFamilyFallback: _kMonoFallback,
                                color: fg,
                              ),
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => onCopyValue(kv.value, kv.key),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Icon(
                              Icons.copy_rounded,
                              size: 12.5,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
    }

    if (r.memory != null && r.memory!.buckets.isNotEmpty) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final b in r.memory!.buckets)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.searchFill,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.divider),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${memoryLabelFormatter(b)}: ',
                    style: TextStyle(fontSize: 11.5, color: p.mutedText),
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      b.rawValue,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: fg,
                        fontFeatures: _kTabularFeatures,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    if (r.users.isNotEmpty) {
      final preview = r.users.take(24).toList();
      final remaining = r.users.length - preview.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _tr(
              '${r.users.length} ${r.users.length == 1 ? 'user' : 'users'} returned',
              '${r.users.length} کاربر دریافت شد',
            ),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final u in preview)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.searchFill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.divider),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      u.userId,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontFamily: 'SF Mono',
                        fontFamilyFallback: _kMonoFallback,
                        color: fg,
                      ),
                    ),
                  ),
                ),
              if (remaining > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: isDark ? 0.16 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _tr('+$remaining more', '+$remaining مورد دیگر'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    }

    if (r.rooms.isNotEmpty && r.kind == AdminReplyKind.rooms) {
      final preview = r.rooms.take(20).toList();
      final remaining = r.rooms.length - preview.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _tr(
              '${r.rooms.length} ${r.rooms.length == 1 ? 'room' : 'rooms'} returned',
              '${r.rooms.length} اتاق دریافت شد',
            ),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final room in preview)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.searchFill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.divider),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          room.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: fg,
                          ),
                        ),
                      ),
                      if (room.memberCount != null) ...[
                        const SizedBox(width: 5),
                        Text(
                          '(${room.memberCount})',
                          style: TextStyle(
                            fontSize: 11,
                            color: p.mutedText,
                            fontFeatures: _kTabularFeatures,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (remaining > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: isDark ? 0.16 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _tr('+$remaining more', '+$remaining مورد دیگر'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    }

    return _monoBox(p, _isError ? _kDangerRed : fg, r.rawText);
  }

  Widget _monoBox(BriskPalette p, Color fg, String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.divider),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SelectableText(
          text,
          style: TextStyle(
            fontSize: 12,
            height: 1.48,
            fontFamily: 'Menlo',
            fontFamilyFallback: _kMonoFallback,
            color: fg,
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Log Reply Card
// =============================================================================

class _LogReplyCard extends StatelessWidget {
  const _LogReplyCard({
    required this.reply,
    required this.kindLabel,
    required this.kindColor,
    required this.timestampText,
    required this.expanded,
    required this.showRaw,
    required this.animationsEnabled,
    required this.onToggleExpand,
    required this.onToggleRaw,
    required this.onCopy,
    required this.onCopyValue,
    this.isRtl = false,
    this.memoryLabelFormatter,
  });

  final AdminParsedReply reply;
  final String kindLabel;
  final Color kindColor;
  final String timestampText;
  final bool expanded;
  final bool showRaw;
  final bool animationsEnabled;
  final bool isRtl;
  final String Function(AdminMemoryBucket bucket)? memoryLabelFormatter;
  final VoidCallback onToggleExpand;
  final VoidCallback onToggleRaw;
  final VoidCallback onCopy;
  final void Function(String value, String label) onCopyValue;

  String _tr(String en, String fa) => isRtl ? fa : en;

  String _previewLine() {
    if (reply.memory != null) {
      final mb = reply.memory!.totalMb;
      final formatted = mb >= 1024
          ? '${(mb / 1024).toStringAsFixed(2)} GB'
          : '${mb.toStringAsFixed(1)} MB';
      return _tr(
        'Total $formatted · ${reply.memory!.buckets.length} ${reply.memory!.buckets.length == 1 ? 'category' : 'categories'}',
        'مجموع $formatted · ${reply.memory!.buckets.length} بخش',
      );
    }
    if (reply.version != null) return 'Conduit ${reply.version}';
    if (reply.uptime != null) return reply.uptime!.displayUptime;
    if (reply.users.isNotEmpty) {
      return _tr(
        '${reply.users.length} ${reply.users.length == 1 ? 'user' : 'users'}',
        '${reply.users.length} کاربر',
      );
    }
    if (reply.rooms.isNotEmpty && reply.kind == AdminReplyKind.rooms) {
      return _tr(
        '${reply.rooms.length} ${reply.rooms.length == 1 ? 'room' : 'rooms'}',
        '${reply.rooms.length} اتاق',
      );
    }
    if (reply.servers.isNotEmpty) {
      return _tr(
        '${reply.servers.length} remote ${reply.servers.length == 1 ? 'server' : 'servers'}',
        '${reply.servers.length} سرور دوردست',
      );
    }
    if (reply.helpCommands.isNotEmpty) {
      return _tr(
        '${reply.helpCommands.length} commands',
        '${reply.helpCommands.length} دستور',
      );
    }
    if (reply.table != null) {
      return _tr(
        '${reply.table!.rows.length} rows × ${reply.table!.headers.length} columns',
        '${reply.table!.rows.length} سطر × ${reply.table!.headers.length} ستون',
      );
    }
    if (reply.keyValues.isNotEmpty) {
      return _tr(
        '${reply.keyValues.length} key-value entries',
        '${reply.keyValues.length} مورد کلید-مقدار',
      );
    }
    final first = reply.rawText
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => _tr('(empty)', '(خالی)'));
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
    final previewIsTechnical = reply.version != null ||
        reply.uptime != null ||
        (reply.memory == null &&
            reply.users.isEmpty &&
            !(reply.rooms.isNotEmpty && reply.kind == AdminReplyKind.rooms) &&
            reply.servers.isEmpty &&
            reply.helpCommands.isEmpty &&
            reply.table == null &&
            reply.keyValues.isEmpty);

    return Container(
      decoration: BoxDecoration(
        color: _glassCardFill(p, isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: expanded
              ? kindColor.withValues(alpha: 0.35)
              : _glassBorderColor(isDark),
        ),
        boxShadow: _glassCardShadow(isDark),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: kindColor.withValues(alpha: isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: kindColor.withValues(alpha: isDark ? 0.30 : 0.24),
                      ),
                    ),
                    child: Text(
                      kindLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: isRtl ? 0 : 0.5,
                        color: kindColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Directionality(
                      textDirection: previewIsTechnical
                          ? TextDirection.ltr
                          : (isRtl ? TextDirection.rtl : TextDirection.ltr),
                      child: Text(
                        _previewLine(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      timestampText,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamilyFallback: _kMonoFallback,
                        color: p.mutedText,
                        fontFeatures: _kTabularFeatures,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: showRaw
                        ? _tr('Show parsed view', 'نمایش تحلیل‌شده')
                        : _tr('Show raw monospace', 'نمایش خام'),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: onToggleRaw,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: showRaw
                              ? p.accent.withValues(alpha: isDark ? 0.20 : 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: showRaw
                                ? p.accent.withValues(alpha: 0.35)
                                : p.divider.withValues(alpha: 0.7),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.code_rounded,
                              size: 13.5,
                              color: showRaw ? p.accent : p.mutedText,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              showRaw
                                  ? _tr('Raw', 'خام')
                                  : _tr('Parsed', 'تحلیل‌شده'),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: showRaw ? p.accent : p.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Tooltip(
                    message: _tr('Copy raw reply', 'کپی پاسخ خام'),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: onCopy,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color: p.mutedText,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: p.mutedText,
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration:
                animationsEnabled ? BriskDurations.normal : Duration.zero,
            curve: BriskCurves.easeOut,
            alignment: Alignment.topCenter,
            child: expanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 1, color: p.divider),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: _buildExpandedBody(context, p, fg, isDark),
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedBody(
    BuildContext context,
    BriskPalette p,
    Color fg,
    bool isDark,
  ) {
    if (showRaw) {
      return _rawBox(p, fg);
    }

    if (reply.table != null && reply.table!.headers.isNotEmpty) {
      final table = reply.table!;
      return AdminDataTable<List<String>>(
        searchable: table.rows.length > 6,
        searchHint: _tr('Search…', 'جستجو…'),
        emptyMessage: _tr('No matching entries', 'موردی یافت نشد'),
        pageSize: 10,
        rows: table.rows,
        columns: [
          for (var i = 0; i < table.headers.length; i++)
            AdminTableColumn<List<String>>(
              label: table.headers[i],
              flex: i == 0 ? 2 : 1,
              copyable: i == 0,
              valueOf: (row) => i < row.length ? row[i] : '',
            ),
        ],
      );
    }

    if (reply.keyValues.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          const gap = 8.0;
          final cols = constraints.maxWidth >= 620 ? 2 : 1;
          final cellW = (constraints.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final kv in reply.keyValues)
                SizedBox(
                  width: cellW,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: p.searchFill.withValues(alpha: isDark ? 0.7 : 0.8),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: p.divider),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: Text(
                            kv.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: SelectableText(
                              kv.value,
                              style: TextStyle(
                                fontSize: 12,
                                fontFamilyFallback: _kMonoFallback,
                                color: fg,
                              ),
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => onCopyValue(kv.value, kv.key),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Icon(
                              Icons.copy_rounded,
                              size: 12.5,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
    }

    if (reply.memory != null && reply.memory!.buckets.isNotEmpty) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final b in reply.memory!.buckets)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.searchFill,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.divider),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${memoryLabelFormatter != null ? memoryLabelFormatter!(b) : b.label}: ',
                    style: TextStyle(fontSize: 11.5, color: p.mutedText),
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      b.rawValue,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: fg,
                        fontFeatures: _kTabularFeatures,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return _rawBox(p, fg);
  }

  Widget _rawBox(BriskPalette p, Color fg) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.divider),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SelectableText(
          reply.rawText,
          style: TextStyle(
            fontSize: 12,
            height: 1.48,
            fontFamily: 'Menlo',
            fontFamilyFallback: _kMonoFallback,
            color: fg,
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Form Dialogs
// =============================================================================

class _DialogFrame extends StatelessWidget {
  const _DialogFrame({
    required this.strings,
    required this.icon,
    required this.title,
    required this.accent,
    required this.child,
  });

  final AppStrings strings;
  final IconData icon;
  final String title;
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

    return Directionality(
      textDirection: strings.direction,
      child: Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: _glassOverlayFill(p, isDark),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: _glassBorderColor(isDark)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: Icon(icon, size: 18, color: accent),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: fg,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      child,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateUserDialog extends StatefulWidget {
  const _CreateUserDialog({required this.strings});

  final AppStrings strings;

  @override
  State<_CreateUserDialog> createState() => _CreateUserDialogState();
}

class _CreateUserDialogState extends State<_CreateUserDialog> {
  final TextEditingController _usernameCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  String _tr(String en, String fa) => widget.strings.isRtl ? fa : en;

  void _submit() {
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    if (username.isEmpty) {
      setState(() => _error = _tr('Username is required.', 'نام کاربری الزامی است.'));
      return;
    }
    if (RegExp(r'\s').hasMatch(username)) {
      setState(
        () => _error = _tr(
          'Username cannot contain spaces.',
          'نام کاربری نمی‌تواند فاصله داشته باشد.',
        ),
      );
      return;
    }
    if (password.isNotEmpty && RegExp(r'\s').hasMatch(password)) {
      setState(
        () => _error = _tr(
          'Password cannot contain spaces in bot commands.',
          'رمز عبور در دستورات ربات نمی‌تواند فاصله داشته باشد.',
        ),
      );
      return;
    }
    Navigator.of(context).pop((username: username, password: password));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _DialogFrame(
      strings: widget.strings,
      icon: Icons.person_add_alt_1_rounded,
      title: _tr('Create Local User', 'ایجاد کاربر محلی'),
      accent: p.accent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _tr(
              'Leave the password blank to let Conduit generate a temporary password.',
              'برای تولید خودکار رمز عبور موقت توسط Conduit، فیلد رمز را خالی بگذارید.',
            ),
            style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mutedText),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _usernameCtrl,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: _tr('Username', 'نام کاربری'),
              hintText: 'alice',
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: _tr('Password (optional)', 'رمز عبور (اختیاری)'),
              hintText: _tr('Auto-generated if empty', 'در صورت خالی بودن خودکار تولید می‌شود'),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                  color: p.mutedText,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(fontSize: 12, color: _kDangerRed),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(widget.strings.cancel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: p.accent.computeLuminance() > 0.65
                      ? const Color(0xFF141B22)
                      : Colors.white,
                  elevation: 0,
                ),
                onPressed: _submit,
                child: Text(_tr('Create User', 'ایجاد کاربر')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog({
    required this.strings,
  });

  final AppStrings strings;

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final TextEditingController _usernameCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscure = true;
  String? _error;

  String _tr(String en, String fa) => widget.strings.isRtl ? fa : en;

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    if (username.isEmpty) {
      setState(() => _error = _tr('Username is required.', 'نام کاربری الزامی است.'));
      return;
    }
    if (RegExp(r'\s').hasMatch(username)) {
      setState(
        () => _error = _tr(
          'Username cannot contain spaces.',
          'نام کاربری نمی‌تواند فاصله داشته باشد.',
        ),
      );
      return;
    }
    if (password.isEmpty) {
      setState(
        () => _error = _tr('New password is required.', 'رمز عبور جدید الزامی است.'),
      );
      return;
    }
    if (RegExp(r'\s').hasMatch(password)) {
      setState(
        () => _error = _tr(
          'Password cannot contain spaces in bot commands.',
          'رمز عبور در دستورات ربات نمی‌تواند فاصله داشته باشد.',
        ),
      );
      return;
    }
    Navigator.of(context).pop((username: username, password: password));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _DialogFrame(
      strings: widget.strings,
      icon: Icons.key_rounded,
      title: _tr('Reset User Password', 'بازنشانی رمز عبور کاربر'),
      accent: _kWarningAmber,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _tr(
              'You will confirm the command before it is sent to the admin bot.',
              'پیش از ارسال دستور به ربات ادمین، باید آن را تأیید کنید.',
            ),
            style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mutedText),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _usernameCtrl,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: _tr('Username', 'نام کاربری'),
              hintText: 'alice',
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: _tr('New password', 'رمز عبور جدید'),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                  color: p.mutedText,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(fontSize: 12, color: _kDangerRed),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(widget.strings.cancel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _kWarningAmber,
                  foregroundColor: const Color(0xFF141B22),
                  elevation: 0,
                ),
                onPressed: _submit,
                child: Text(_tr('Continue', 'ادامه')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SingleInputDialog extends StatefulWidget {
  const _SingleInputDialog({
    required this.strings,
    required this.title,
    required this.description,
    required this.fieldLabel,
    required this.hintText,
    required this.actionLabel,
    this.initialValue,
    this.isDestructive = false,
    this.disallowWhitespace = true,
  });

  final AppStrings strings;
  final String title;
  final String description;
  final String fieldLabel;
  final String hintText;
  final String actionLabel;
  final String? initialValue;
  final bool isDestructive;
  final bool disallowWhitespace;

  @override
  State<_SingleInputDialog> createState() => _SingleInputDialogState();
}

class _SingleInputDialogState extends State<_SingleInputDialog> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _tr(String en, String fa) => widget.strings.isRtl ? fa : en;

  void _submit() {
    final value = _ctrl.text.trim();
    if (value.isEmpty) {
      setState(
        () => _error = _tr(
          '${widget.fieldLabel} is required.',
          '${widget.fieldLabel} الزامی است.',
        ),
      );
      return;
    }
    if (widget.disallowWhitespace && RegExp(r'\s').hasMatch(value)) {
      setState(
        () => _error = _tr(
          '${widget.fieldLabel} cannot contain spaces.',
          '${widget.fieldLabel} نمی‌تواند فاصله داشته باشد.',
        ),
      );
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accent = widget.isDestructive ? _kDangerRed : p.accent;
    return _DialogFrame(
      strings: widget.strings,
      icon: widget.isDestructive
          ? Icons.warning_amber_rounded
          : Icons.tune_rounded,
      title: widget.title,
      accent: accent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.description,
            style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mutedText),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _ctrl,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: widget.fieldLabel,
              hintText: widget.hintText,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(fontSize: 12, color: _kDangerRed),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(widget.strings.cancel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: accent.computeLuminance() > 0.65
                      ? const Color(0xFF141B22)
                      : Colors.white,
                  elevation: 0,
                ),
                onPressed: _submit,
                child: Text(widget.actionLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoomActionDialog extends StatefulWidget {
  const _RoomActionDialog({
    required this.strings,
    required this.room,
  });

  final AppStrings strings;
  final AdminRoomEntry room;

  @override
  State<_RoomActionDialog> createState() => _RoomActionDialogState();
}

class _RoomActionDialogState extends State<_RoomActionDialog> {
  String _selectedAction = 'ban';

  String _tr(String en, String fa) => widget.strings.isRtl ? fa : en;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        p.sidebarBg.computeLuminance() < 0.5;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);

    Widget choiceTile({
      required String id,
      required IconData icon,
      required String title,
      required String subtitle,
      required String command,
    }) {
      final selected = _selectedAction == id;
      return InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: () => setState(() => _selectedAction = id),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected
                ? _kDangerRed.withValues(alpha: isDark ? 0.14 : 0.10)
                : p.searchFill,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? _kDangerRed.withValues(alpha: 0.55) : p.divider,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: selected ? _kDangerRed : p.mutedText),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                    ),
                    const SizedBox(height: 5),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        command,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamilyFallback: _kMonoFallback,
                          color: selected ? _kDangerRed : p.mutedText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
                color: selected ? _kDangerRed : p.mutedText,
              ),
            ],
          ),
        ),
      );
    }

    return _DialogFrame(
      strings: widget.strings,
      icon: Icons.gavel_rounded,
      title: _tr('Moderate Room', 'مدیریت اتاق'),
      accent: _kDangerRed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.room.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
          const SizedBox(height: 2),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              widget.room.roomId,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontFamilyFallback: _kMonoFallback,
                color: p.mutedText,
              ),
            ),
          ),
          const SizedBox(height: 14),
          choiceTile(
            id: 'ban',
            icon: Icons.block_rounded,
            title: _tr('Disable room federation', 'غیرفعال‌سازی فدراسیون اتاق'),
            subtitle: _tr(
              'Stops incoming federation handling for this room.',
              'دریافت فدراسیون ورودی برای این اتاق متوقف می‌شود.',
            ),
            command: 'disable-room ${widget.room.roomId}',
          ),
          const SizedBox(height: 10),
          choiceTile(
            id: 'delete',
            icon: Icons.check_circle_outline_rounded,
            title: _tr('Enable room federation', 'فعال‌سازی فدراسیون اتاق'),
            subtitle: _tr(
              'Re-enables incoming federation handling for this room.',
              'دریافت فدراسیون ورودی برای این اتاق دوباره فعال می‌شود.',
            ),
            command: 'enable-room ${widget.room.roomId}',
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(widget.strings.cancel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _kDangerRed,
                  foregroundColor: Colors.white,
                  elevation: 0,
                ),
                onPressed: () => Navigator.of(context).pop(_selectedAction),
                child: Text(_tr('Continue', 'ادامه')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Responsive Mobile & Narrow Desktop Cards (< 720px) + Frosted Action Sheet
// =============================================================================

class _RoomMembersPill extends StatelessWidget {
  const _RoomMembersPill({
    required this.memberCount,
    required this.isRtl,
  });

  final int? memberCount;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDarkPalette(context, p);
    final hasCount = memberCount != null;
    final color = hasCount && memberCount! > 0 ? p.accent : p.mutedText;
    final label = hasCount
        ? (isRtl
            ? '$memberCount عضو'
            : '$memberCount ${memberCount == 1 ? 'member' : 'members'}')
        : (isRtl ? 'نامشخص' : 'Unknown');

    return Tooltip(
      message: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.16 : 0.11),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: color.withValues(alpha: isDark ? 0.28 : 0.22),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.people_outline_rounded, size: 12, color: color),
            const SizedBox(width: 4),
            Text(
              hasCount ? '$memberCount' : '—',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
                fontFeatures: _kTabularFeatures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResponsiveSwipeBackground extends StatelessWidget {
  const _ResponsiveSwipeBackground({
    required this.icon,
    required this.label,
    required this.color,
    required this.isStartToEnd,
    required this.enabled,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool isStartToEnd;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDarkPalette(context, p);
    final effectiveColor = enabled ? color : p.mutedText;

    final children = <Widget>[
      Icon(icon, size: 18, color: effectiveColor),
      const SizedBox(width: 7),
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: effectiveColor,
        ),
      ),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      alignment: isStartToEnd
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      decoration: BoxDecoration(
        color: effectiveColor.withValues(
          alpha: enabled ? (isDark ? 0.26 : 0.16) : (isDark ? 0.12 : 0.08),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: isStartToEnd ? children : children.reversed.toList(),
      ),
    );
  }
}

class _ResponsiveUserCard extends StatelessWidget {
  const _ResponsiveUserCard({
    required this.user,
    required this.isRtl,
    required this.deactivated,
    required this.actionsDisabled,
    required this.onShowActions,
    required this.onCopyId,
    required this.onDeactivate,
  });

  final AdminUserEntry user;
  final bool isRtl;
  final bool deactivated;
  final bool actionsDisabled;
  final VoidCallback onShowActions;
  final VoidCallback onCopyId;
  final VoidCallback onDeactivate;

  String _tr(String en, String fa) => isRtl ? fa : en;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDarkPalette(context, p);
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
    final secondaryFg = Color.alphaBlend(fg.withValues(alpha: 0.25), p.mutedText);
    final accent = _avatarAccentFor(user.localpart, p);
    final canDeactivate = !deactivated && !actionsDisabled;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: _glassCardShadow(isDark),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Dismissible(
          key: ValueKey<String>('responsive-user-${user.userId}'),
          direction: DismissDirection.horizontal,
          dismissThresholds: const <DismissDirection, double>{
            DismissDirection.startToEnd: 0.28,
            DismissDirection.endToStart: 0.28,
          },
          background: _ResponsiveSwipeBackground(
            icon: Icons.copy_rounded,
            label: _tr('Copy ID', 'کپی شناسه'),
            color: p.accent,
            isStartToEnd: true,
            enabled: true,
          ),
          secondaryBackground: _ResponsiveSwipeBackground(
            icon: Icons.person_off_rounded,
            label: deactivated
                ? _tr('Deactivated', 'غیرفعال')
                : _tr('Deactivate', 'غیرفعال‌سازی'),
            color: _kDangerRed,
            isStartToEnd: false,
            enabled: canDeactivate,
          ),
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              HapticFeedback.selectionClick();
              onCopyId();
            } else if (direction == DismissDirection.endToStart && canDeactivate) {
              HapticFeedback.lightImpact();
              WidgetsBinding.instance.addPostFrameCallback((_) => onDeactivate());
            }
            return false;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () {
              HapticFeedback.lightImpact();
              onShowActions();
            },
            child: Container(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 8, 12),
              decoration: BoxDecoration(
                color: _glassCardFill(p, isDark),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _glassBorderColor(isDark)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: isDark ? 0.20 : 0.14),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: accent.withValues(alpha: isDark ? 0.34 : 0.26),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _initialsFor(user.localpart),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: accent,
                        fontFeatures: _kTabularFeatures,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: Text(
                                  user.localpart,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: fg,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _StatusPill(status: user.status, isRtl: isRtl),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            user.userId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: secondaryFg,
                              fontFamily: 'SF Mono',
                              fontFamilyFallback: _kMonoFallback,
                              fontFeatures: _kTabularFeatures,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: _tr('Actions', 'عملیات'),
                    visualDensity: VisualDensity.compact,
                    onPressed: onShowActions,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: p.mutedText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResponsiveRoomCard extends StatelessWidget {
  const _ResponsiveRoomCard({
    required this.room,
    required this.isRtl,
    required this.actionsDisabled,
    required this.onShowActions,
    required this.onCopyId,
    required this.onDisableFederation,
  });

  final AdminRoomEntry room;
  final bool isRtl;
  final bool actionsDisabled;
  final VoidCallback onShowActions;
  final VoidCallback onCopyId;
  final VoidCallback onDisableFederation;

  String _tr(String en, String fa) => isRtl ? fa : en;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDarkPalette(context, p);
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
    final secondaryFg = Color.alphaBlend(fg.withValues(alpha: 0.25), p.mutedText);
    final accent = _avatarAccentFor(room.roomId, p);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: _glassCardShadow(isDark),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Dismissible(
          key: ValueKey<String>('responsive-room-${room.roomId}'),
          direction: DismissDirection.horizontal,
          dismissThresholds: const <DismissDirection, double>{
            DismissDirection.startToEnd: 0.28,
            DismissDirection.endToStart: 0.28,
          },
          background: _ResponsiveSwipeBackground(
            icon: Icons.copy_rounded,
            label: _tr('Copy Room ID', 'کپی شناسه اتاق'),
            color: p.accent,
            isStartToEnd: true,
            enabled: true,
          ),
          secondaryBackground: _ResponsiveSwipeBackground(
            icon: Icons.block_rounded,
            label: _tr('Disable', 'غیرفعال‌سازی'),
            color: _kDangerRed,
            isStartToEnd: false,
            enabled: !actionsDisabled,
          ),
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              HapticFeedback.selectionClick();
              onCopyId();
            } else if (direction == DismissDirection.endToStart &&
                !actionsDisabled) {
              HapticFeedback.lightImpact();
              WidgetsBinding.instance
                  .addPostFrameCallback((_) => onDisableFederation());
            }
            return false;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () {
              HapticFeedback.lightImpact();
              onShowActions();
            },
            child: Container(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 8, 12),
              decoration: BoxDecoration(
                color: _glassCardFill(p, isDark),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _glassBorderColor(isDark)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: isDark ? 0.18 : 0.13),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: accent.withValues(alpha: isDark ? 0.32 : 0.24),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.forum_rounded, size: 19, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                room.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: fg,
                                ),
                              ),
                            ),
                            if (room.version != null &&
                                room.version!.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: _glassBorderColor(isDark),
                                  ),
                                ),
                                child: Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(
                                    'v${room.version}',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      fontFamilyFallback: _kMonoFallback,
                                      color: p.mutedText,
                                      fontFeatures: _kTabularFeatures,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 8),
                            _RoomMembersPill(
                              memberCount: room.memberCount,
                              isRtl: isRtl,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            room.roomId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: secondaryFg,
                              fontFamily: 'SF Mono',
                              fontFamilyFallback: _kMonoFallback,
                              fontFeatures: _kTabularFeatures,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: _tr('Actions', 'عملیات'),
                    visualDensity: VisualDensity.compact,
                    onPressed: onShowActions,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: p.mutedText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FrostedSheetAction {
  const _FrostedSheetAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.subtitle,
    this.disabled = false,
    this.isDestructive = false,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final Color color;
  final bool disabled;
  final bool isDestructive;
  final VoidCallback onTap;
}

Future<void> _showFrostedActionSheet({
  required BuildContext context,
  required AppStrings strings,
  required Widget leading,
  required String title,
  required String subtitle,
  required List<_FrostedSheetAction> actions,
  Widget? trailingBadge,
  bool titleLtr = false,
  bool subtitleLtr = false,
}) {
  final p = context.palette;
  final isDark = _isDarkPalette(context, p);
  final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
  final secondaryFg = Color.alphaBlend(fg.withValues(alpha: 0.25), p.mutedText);

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.44 : 0.26),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final titleText = Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      );
      final subtitleText = Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          color: secondaryFg,
          fontFamily: 'SF Mono',
          fontFamilyFallback: _kMonoFallback,
          fontFeatures: _kTabularFeatures,
        ),
      );

      return Directionality(
        textDirection: strings.direction,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Container(
                      decoration: BoxDecoration(
                        color: _glassOverlayFill(p, isDark),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.black.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 10),
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.24)
                                    : Colors.black.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                            child: Row(
                              children: [
                                leading,
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      titleLtr
                                          ? Directionality(
                                              textDirection: TextDirection.ltr,
                                              child: titleText,
                                            )
                                          : titleText,
                                      const SizedBox(height: 2),
                                      subtitleLtr
                                          ? Directionality(
                                              textDirection: TextDirection.ltr,
                                              child: subtitleText,
                                            )
                                          : subtitleText,
                                    ],
                                  ),
                                ),
                                if (trailingBadge != null) ...[
                                  const SizedBox(width: 8),
                                  trailingBadge,
                                ],
                              ],
                            ),
                          ),
                          Divider(
                            height: 1,
                            thickness: 1,
                            color: _glassBorderColor(isDark),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final action in actions)
                                  Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(13),
                                      onTap: action.disabled
                                          ? null
                                          : () {
                                              Navigator.of(sheetContext).pop();
                                              action.onTap();
                                            },
                                      child: Opacity(
                                        opacity: action.disabled ? 0.48 : 1,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 10,
                                          ),
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 34,
                                                height: 34,
                                                decoration: BoxDecoration(
                                                  color: action.color.withValues(
                                                    alpha: isDark ? 0.18 : 0.12,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  border: Border.all(
                                                    color: action.color.withValues(
                                                      alpha: isDark ? 0.28 : 0.20,
                                                    ),
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Icon(
                                                  action.icon,
                                                  size: 17,
                                                  color: action.color,
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  mainAxisSize: MainAxisSize.min,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      action.label,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 13.5,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: action.isDestructive
                                                            ? action.color
                                                            : fg,
                                                      ),
                                                    ),
                                                    if (action.subtitle != null)
                                                      Text(
                                                        action.subtitle!,
                                                        maxLines: 1,
                                                        overflow:
                                                            TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          color: p.mutedText,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              Icon(
                                                strings.isRtl
                                                    ? Icons.chevron_left_rounded
                                                    : Icons.chevron_right_rounded,
                                                size: 18,
                                                color: p.mutedText,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: TextButton(
                              style: TextButton.styleFrom(
                                backgroundColor: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.05),
                                foregroundColor: fg,
                                minimumSize: const Size.fromHeight(42),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: BorderSide(
                                    color: _glassBorderColor(isDark),
                                  ),
                                ),
                              ),
                              onPressed: () => Navigator.of(sheetContext).pop(),
                              child: Text(
                                strings.cancel,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _KpiCardSpec {
  const _KpiCardSpec({
    required this.icon,
    required this.label,
    required this.value,
    this.subtitle,
    this.badge,
    this.accentColor,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? subtitle;
  final String? badge;
  final Color? accentColor;
  final VoidCallback? onTap;
}

class _CompactKpiCard extends StatelessWidget {
  const _CompactKpiCard({required this.spec});

  final _KpiCardSpec spec;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = _isDarkPalette(context, p);
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141B22);
    final secondaryFg = Color.alphaBlend(
      fg.withValues(alpha: 0.25),
      p.mutedText,
    );
    final accent = spec.accentColor ?? p.accent;
    final interactive = spec.onTap != null;

    Widget card = Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: accent.withValues(alpha: isDark ? 0.24 : 0.18),
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(spec.icon, size: 14, color: accent),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  spec.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.35,
                    color: p.mutedText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              spec.value,
              maxLines: 1,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1.08,
                letterSpacing: -0.35,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if ((spec.subtitle != null && spec.subtitle!.isNotEmpty) ||
              (spec.badge != null && spec.badge!.isNotEmpty)) ...[
            const SizedBox(height: 5),
            Row(
              children: [
                if (spec.subtitle != null && spec.subtitle!.isNotEmpty)
                  Expanded(
                    child: Text(
                      spec.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: secondaryFg,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (spec.badge != null && spec.badge!.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        spec.badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    if (interactive) {
      card = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: spec.onTap,
          child: card,
        ),
      );
    }

    return card;
  }
}
