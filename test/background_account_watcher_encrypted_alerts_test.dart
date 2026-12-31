import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brisk/services/background_account_watcher.dart';
import 'package:brisk/services/models.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScriptedSyncHttpClient implements HttpClient {
  _ScriptedSyncHttpClient(this._responses, this._onSyncServed);

  final List<Map<String, dynamic>> _responses;
  final void Function(Uri uri, int index) _onSyncServed;
  int _nextIndex = 0;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _ScriptedHttpClientRequest(url, () {
      if (_nextIndex < _responses.length) {
        final idx = _nextIndex++;
        _onSyncServed(url, idx);
        return _ScriptedHttpClientResponse(
          HttpStatus.ok,
          jsonEncode(_responses[idx]),
        );
      }
      // Keep the watcher idle once scripted sync batches are exhausted.
      return null;
    });
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ScriptedHttpClientRequest implements HttpClientRequest {
  _ScriptedHttpClientRequest(this.uri, this._respond);

  @override
  final Uri uri;
  final _ScriptedHttpClientResponse? Function() _respond;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async {
    final res = _respond();
    if (res != null) return res;
    // Block until cancelled by watcher.dispose()/stop().
    return Completer<HttpClientResponse>().future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ScriptedHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _ScriptedHttpClientResponse(this.statusCode, String body)
      : _bytes = utf8.encode(body);

  @override
  final int statusCode;
  final List<int> _bytes;

  @override
  int get contentLength => _bytes.length;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_bytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = [value.toString()];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _activeAccount = SessionInfo(
  userId: '@active:example.org',
  deviceId: 'ACT1',
  homeserverUrl: 'https://example.org',
  serverName: 'example.org',
  accessToken: 'active-tok',
);

const _bgAccount = SessionInfo(
  userId: '@bg:example.org',
  deviceId: 'BG1',
  homeserverUrl: 'https://example.org',
  serverName: 'example.org',
  accessToken: 'bg-tok',
);

Map<String, dynamic> _syncBatch({
  required String nextBatch,
  required Map<String, dynamic> joinedRooms,
  Map<String, dynamic>? leftRooms,
}) =>
    {
      'next_batch': nextBatch,
      'rooms': {
        'join': joinedRooms,
        'leave': ?leftRooms,
      },
    };

Map<String, dynamic> _roomPayload({
  int? notificationCount,
  int? highlightCount,
  bool includeUnreadBlock = true,
  List<Map<String, dynamic>> stateEvents = const [],
  List<Map<String, dynamic>> timelineEvents = const [],
}) =>
    {
      if (includeUnreadBlock)
        'unread_notifications': {
          'notification_count': ?notificationCount,
          'highlight_count': ?highlightCount,
        },
      'summary': {
        'm.joined_member_count': 2,
        'm.heroes': ['@alice:example.org'],
      },
      'state': {
        'events': [
          {
            'type': 'm.room.member',
            'state_key': '@alice:example.org',
            'content': {'displayname': 'Alice'},
          },
          ...stateEvents,
        ],
      },
      'timeline': {'events': timelineEvents},
    };

Map<String, dynamic> _encryptedEvent(
  String eventId, {
  String sender = '@alice:example.org',
}) =>
    {
      'event_id': eventId,
      'type': 'm.room.encrypted',
      'sender': sender,
      'content': {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'ciphertext': 'opaque-$eventId',
      },
    };

Future<List<BackgroundMessageAlert>> _runScriptedSyncs(
  List<Map<String, dynamic>> batches,
) async {
  final alerts = <BackgroundMessageAlert>[];
  final allServed = Completer<void>();
  final client = _ScriptedSyncHttpClient(batches, (uri, idx) {
    if (idx == batches.length - 1 && !allServed.isCompleted) {
      allServed.complete();
    }
  });

  final watcher = BackgroundAccountWatcher(
    onAlert: alerts.add,
    httpClientFactory: () => client,
    backoffBuilder: (_) => const Duration(milliseconds: 20),
    syncTimeoutMs: 1000,
  );
  addTearDown(watcher.dispose);

  watcher.updateAccounts(
    accounts: const [_activeAccount, _bgAccount],
    activeUserId: _activeAccount.userId,
    displayNames: const {'@bg:example.org': 'BG'},
  );

  await allServed.future.timeout(const Duration(seconds: 5));
  // Allow the final sync response's alert processing microtasks to complete.
  await Future<void>.delayed(const Duration(milliseconds: 120));
  watcher.stop();
  return alerts;
}

void main() {
  group('BUG-A2-13: BackgroundAccountWatcher encrypted alert gating', () {
    test(
      'suppresses m.room.encrypted alerts when notification_count does not increase (reactions, edits, redactions, calls)',
      () async {
        final alerts = await _runScriptedSyncs([
          // Initial sync (since == null): baseline notification_count = 2.
          _syncBatch(
            nextBatch: 's1',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 2,
                highlightCount: 0,
                timelineEvents: [_encryptedEvent(r'$init1')],
              ),
            },
          ),
          // Next sync: encrypted reaction/edit/redaction/call arrives,
          // notification_count stays at 2 (no increase).
          _syncBatch(
            nextBatch: 's2',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 2,
                highlightCount: 0,
                timelineEvents: [_encryptedEvent(r'$reaction1')],
              ),
            },
          ),
          // Next sync: unread_notifications omitted completely with an
          // encrypted event -> still no notification_count increase.
          _syncBatch(
            nextBatch: 's3',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                includeUnreadBlock: false,
                timelineEvents: [_encryptedEvent(r'$call_evt1')],
              ),
            },
          ),
        ]);

        expect(alerts, isEmpty);
      },
    );

    test(
      'tracks decreasing notification_count across syncs and alerts when a real encrypted message bumps it again',
      () async {
        final alerts = await _runScriptedSyncs([
          // Initial sync: baseline notification_count = 3.
          _syncBatch(
            nextBatch: 's1',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 3,
                highlightCount: 0,
                timelineEvents: [_encryptedEvent(r'$init1')],
              ),
            },
          ),
          // Sync 2: user read on another device (3 -> 0) while an encrypted
          // non-message event arrived -> must NOT alert.
          _syncBatch(
            nextBatch: 's2',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 0,
                highlightCount: 0,
                timelineEvents: [_encryptedEvent(r'$edit1')],
              ),
            },
          ),
          // Sync 3: legitimate encrypted message bumps count (0 -> 1) -> MUST alert!
          _syncBatch(
            nextBatch: 's3',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 1,
                highlightCount: 0,
                timelineEvents: [_encryptedEvent(r'$real_msg1')],
              ),
            },
          ),
        ]);

        expect(alerts, hasLength(1));
        expect(alerts.single.eventId, r'$real_msg1');
        expect(alerts.single.body, 'Encrypted message');
        expect(alerts.single.isEncrypted, isTrue);
      },
    );

    test(
      'caps encrypted alerts to notification_count delta in a batch (message + reaction in same sync emits at most 1 alert)',
      () async {
        final alerts = await _runScriptedSyncs([
          // Initial sync: baseline notification_count = 0.
          _syncBatch(
            nextBatch: 's1',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 0,
                highlightCount: 0,
              ),
            },
          ),
          // Sync 2: notification_count rises by 1 (0 -> 1), while own encrypted
          // event + peer message + peer reaction all arrive in one batch.
          _syncBatch(
            nextBatch: 's2',
            joinedRooms: {
              '!room1:example.org': _roomPayload(
                notificationCount: 1,
                highlightCount: 0,
                timelineEvents: [
                  _encryptedEvent(r'$own_msg', sender: _bgAccount.userId),
                  _encryptedEvent(r'$peer_msg'),
                  _encryptedEvent(r'$peer_reaction'),
                ],
              ),
            },
          ),
        ]);

        expect(alerts, hasLength(1));
        expect(alerts.single.eventId, r'$peer_msg');
        expect(alerts.single.body, 'Encrypted message');
      },
    );

    test(
      'emits encrypted alert when highlight_count increases and preserves plaintext/call-ended filtering',
      () async {
        final alerts = await _runScriptedSyncs([
          // Initial sync.
          _syncBatch(
            nextBatch: 's1',
            joinedRooms: {
              '!enc:example.org': _roomPayload(
                notificationCount: 1,
                highlightCount: 0,
              ),
              '!plain:example.org': _roomPayload(
                notificationCount: 0,
                highlightCount: 0,
              ),
            },
          ),
          // Sync 2: highlight_count increases (0 -> 1) on encrypted room;
          // plaintext room gets a call-ended notice (suppressed) + real message (allowed).
          _syncBatch(
            nextBatch: 's2',
            joinedRooms: {
              '!enc:example.org': _roomPayload(
                notificationCount: 1,
                highlightCount: 1,
                timelineEvents: [_encryptedEvent(r'$mention_enc')],
              ),
              '!plain:example.org': _roomPayload(
                notificationCount: 1,
                highlightCount: 0,
                timelineEvents: [
                  {
                    'event_id': r'$call_ended',
                    'type': 'm.room.message',
                    'sender': '@alice:example.org',
                    'content': {
                      'msgtype': 'm.notice',
                      'body': 'Voice call ended (01:12)',
                    },
                  },
                  {
                    'event_id': r'$plain_msg',
                    'type': 'm.room.message',
                    'sender': '@alice:example.org',
                    'content': {
                      'msgtype': 'm.text',
                      'body': 'Hello from plaintext',
                    },
                  },
                ],
              ),
            },
          ),
        ]);

        expect(alerts.map((a) => a.eventId).toList(), [
          r'$mention_enc',
          r'$plain_msg',
        ]);
      },
    );
  });
}
