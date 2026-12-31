import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/link_launcher.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/services/link_preview_service.dart';
import 'package:brisk/ui/widgets/link_preview_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

Widget _wrap(
  Widget child, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Center(child: child),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BriskLinkLauncher.urlLauncherOverride = null;
  });

  tearDown(() {
    BriskLinkLauncher.urlLauncherOverride = null;
  });

  group('LinkPreviewService opt-in & encrypted room gate', () {
    test('is OFF by default and never fetches without explicit opt-in',
        () async {
      var networkCalls = 0;
      final service = LinkPreviewService(
        dnsResolver: (_) async => <InternetAddress>[
          InternetAddress('93.184.216.34'),
        ],
        fetcher: (uri, {required maxBytes, required timeout, required headers}) async {
          networkCalls++;
          return LinkPreviewHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode('<html><head><title>Example</title></head></html>'),
            ),
            contentType: 'text/html',
          );
        },
      );

      await service.loadForAccount('@alice:example.org');
      expect(service.enabled, isFalse);
      expect(service.allowInEncryptedRooms, isFalse);
      expect(service.canFetchForRoom(isEncrypted: false), isFalse);
      expect(service.canFetchForRoom(isEncrypted: true), isFalse);

      final result = await service.fetchPreview(
        'https://example.com/article',
        isEncryptedRoom: false,
      );
      expect(result, isNull);
      expect(networkCalls, 0);
    });

    test(
        'encrypted rooms stay blocked when general toggle is ON until explicitly acknowledged',
        () async {
      var networkCalls = 0;
      final service = LinkPreviewService(
        dnsResolver: (_) async => <InternetAddress>[
          InternetAddress('93.184.216.34'),
        ],
        fetcher: (uri, {required maxBytes, required timeout, required headers}) async {
          networkCalls++;
          return LinkPreviewHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                '<html><head><meta property="og:title" content="Matrix Spec"/></head></html>',
              ),
            ),
            contentType: 'text/html',
          );
        },
      );

      await service.loadForAccount('@alice:example.org');
      await service.setEnabled(true);

      // Unencrypted rooms allowed; encrypted rooms still blocked.
      expect(service.canFetchForRoom(isEncrypted: false), isTrue);
      expect(service.canFetchForRoom(isEncrypted: true), isFalse);

      final blockedInE2ee = await service.fetchPreview(
        'https://spec.matrix.org/latest',
        isEncryptedRoom: true,
      );
      expect(blockedInE2ee, isNull);
      expect(networkCalls, 0);

      // Explicit acknowledgement unlocks encrypted rooms.
      await service.setAllowInEncryptedRooms(true);
      expect(service.canFetchForRoom(isEncrypted: true), isTrue);

      final allowedInE2ee = await service.fetchPreview(
        'https://spec.matrix.org/latest',
        isEncryptedRoom: true,
      );
      expect(allowedInE2ee, isNotNull);
      expect(allowedInE2ee!.title, 'Matrix Spec');
      expect(networkCalls, 1);

      // Verify preview content is NEVER written to SharedPreferences (memory-only).
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        final raw = prefs.get(key);
        expect(raw.toString(), isNot(contains('spec.matrix.org')));
        expect(raw.toString(), isNot(contains('Matrix Spec')));
      }
    });

    test('persists preferences per account with strict isolation', () async {
      final service = LinkPreviewService();
      await service.loadForAccount('@alice:example.org');
      await service.setEnabled(true);
      await service.setAllowInEncryptedRooms(true);

      await service.loadForAccount('@bob:example.org');
      expect(service.enabled, isFalse);
      expect(service.allowInEncryptedRooms, isFalse);

      await service.loadForAccount('@alice:example.org');
      expect(service.enabled, isTrue);
      expect(service.allowInEncryptedRooms, isTrue);
    });
  });

  group('SSRF protection', () {
    test('blocks localhost, private IPv4/IPv6, link-local, CGNAT, and unsafe schemes', () {
      const blockedUrls = <String>[
        'http://localhost/admin',
        'https://sub.localhost/test',
        'http://printer.local/status',
        'https://metadata.internal/token',
        'http://127.0.0.1/secret',
        'http://127.255.0.1/',
        'http://10.0.0.1/',
        'http://172.16.0.1/',
        'http://172.31.255.255/',
        'http://192.168.1.1/',
        'http://169.254.169.254/latest/meta-data/',
        'http://100.64.0.1/',
        'http://0.0.0.0/',
        'http://[::1]/',
        'http://[::]/',
        'http://[fc00::1]/',
        'http://[fd12:3456::1]/',
        'http://[fe80::1]/',
        'http://[::ffff:127.0.0.1]/',
        'http://[::ffff:10.0.0.1]/',
        'file:///etc/passwd',
        'javascript:alert(1)',
        'ftp://example.com/file',
        'https://user:pass@example.com/private',
      ];

      for (final raw in blockedUrls) {
        final uri = Uri.tryParse(raw);
        expect(
          uri == null ? false : isSafePublicPreviewUri(uri),
          isFalse,
          reason: 'Expected SSRF guard to block $raw',
        );
      }

      expect(
        isSafePublicPreviewUri(Uri.parse('https://example.com/path')),
        isTrue,
      );
      expect(
        isSafePublicPreviewUri(Uri.parse('http://matrix.org')),
        isTrue,
      );
      expect(
        isSafePublicPreviewUri(Uri.parse('https://93.184.216.34/doc')),
        isTrue,
      );
    });

    test('isPrivateOrReservedHost rejects DNS resolving to private IPs', () {
      expect(
        isPrivateOrReservedHost('public.example.com', <InternetAddress>[
          InternetAddress('93.184.216.34'),
          InternetAddress('10.0.0.5'),
        ]),
        isTrue,
      );
      expect(
        isPrivateOrReservedHost('public.example.com', <InternetAddress>[
          InternetAddress('fe80::1'),
        ]),
        isTrue,
      );
      expect(
        isPrivateOrReservedHost('public.example.com', <InternetAddress>[
          InternetAddress('93.184.216.34'),
          InternetAddress('2606:2800:220:1:248:1893:25c8:1946'),
        ]),
        isFalse,
      );
    });

    test('re-checks SSRF on redirects and enforces max 3 redirects', () async {
      var hops = 0;
      final service = LinkPreviewService(
        dnsResolver: (_) async => <InternetAddress>[
          InternetAddress('93.184.216.34'),
        ],
        fetcher: (uri, {required maxBytes, required timeout, required headers}) async {
          hops++;
          if (uri.path == '/to-private') {
            return LinkPreviewHttpResponse(
              statusCode: 302,
              bodyBytes: Uint8List(0),
              locationHeader: 'http://169.254.169.254/latest/meta-data/',
            );
          }
          return LinkPreviewHttpResponse(
            statusCode: 302,
            bodyBytes: Uint8List(0),
            locationHeader: 'https://example.com/loop/$hops',
          );
        },
      );
      await service.loadForAccount('@alice:example.org');
      await service.setEnabled(true);

      // Redirect to private IP must be blocked without fetching the private target.
      final blockedRedirect = await service.fetchPreview(
        'https://example.com/to-private',
        isEncryptedRoom: false,
      );
      expect(blockedRedirect, isNull);
      expect(hops, 1);

      // Exceeding 3 redirects must terminate safely.
      hops = 0;
      final tooManyRedirects = await service.fetchPreview(
        'https://example.com/loop/0',
        isEncryptedRoom: false,
      );
      expect(tooManyRedirects, isNull);
      expect(hops, LinkPreviewService.maxRedirects + 1);
    });
  });

  group('OpenGraph HTML parsing & 256 KB cap', () {
    test('parses OG tags, falls back to title/meta description, and strips unsafe og:image',
        () {
      const ogHtml = '''
      <!doctype html>
      <html>
        <head>
          <title>Fallback Title</title>
          <meta property="og:title" content="Brisk &amp; Matrix" />
          <meta property="og:description" content="Fast, private messaging." />
          <meta property="og:site_name" content="Brisk" />
          <meta property="og:image" content="https://cdn.example.com/og.png" />
        </head>
      </html>
      ''';

      final parsed = LinkPreviewService.parseHtmlPreview(
        ogHtml,
        pageUri: Uri.parse('https://www.example.com/post'),
      );
      expect(parsed, isNotNull);
      expect(parsed!.domain, 'example.com');
      expect(parsed.siteName, 'Brisk');
      expect(parsed.title, 'Brisk & Matrix');
      expect(parsed.description, 'Fast, private messaging.');
      expect(parsed.imageUrl, 'https://cdn.example.com/og.png');

      const fallbackHtml = '''
      <html>
        <head>
          <title>Plain HTML Page</title>
          <meta name="description" content="Standard meta description." />
          <meta property="og:image" content="http://127.0.0.1/evil.png" />
        </head>
      </html>
      ''';

      final fallback = LinkPreviewService.parseHtmlPreview(
        fallbackHtml,
        pageUri: Uri.parse('https://example.org/about'),
      );
      expect(fallback, isNotNull);
      expect(fallback!.title, 'Plain HTML Page');
      expect(fallback.description, 'Standard meta description.');
      expect(fallback.imageUrl, isNull);
    });

    test('caps response body at 256 KB and caches in memory only', () async {
      int? requestedMaxBytes;
      var fetchCount = 0;
      final oversized = StringBuffer(
        '<html><head><title>Bounded Preview</title>'
        '<meta name="description" content="Within first 256KB"/>'
        '</head><body>',
      );
      oversized.write('A' * (300 * 1024));
      oversized.write('</body></html>');

      final service = LinkPreviewService(
        dnsResolver: (_) async => <InternetAddress>[
          InternetAddress('93.184.216.34'),
        ],
        fetcher: (uri, {required maxBytes, required timeout, required headers}) async {
          fetchCount++;
          requestedMaxBytes = maxBytes;
          expect(headers.containsKey('Cookie'), isFalse);
          expect(headers.containsKey('Authorization'), isFalse);
          return LinkPreviewHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(utf8.encode(oversized.toString())),
            contentType: 'text/html; charset=utf-8',
          );
        },
      );

      await service.loadForAccount('@alice:example.org');
      await service.setEnabled(true);

      final first = await service.fetchPreview(
        'https://example.com/large',
        isEncryptedRoom: false,
      );
      expect(requestedMaxBytes, LinkPreviewService.maxBodyBytes);
      expect(first, isNotNull);
      expect(first!.title, 'Bounded Preview');
      expect(first.description, 'Within first 256KB');
      expect(fetchCount, 1);

      // Second fetch hits in-memory LRU cache.
      final second = await service.fetchPreview(
        'https://example.com/large',
        isEncryptedRoom: false,
      );
      expect(second, first);
      expect(fetchCount, 1);
    });
  });

  group('BriskLinkPreviewCard & encrypted warning dialog widgets', () {
    testWidgets('renders card in EN and FA with zero BackdropFilter and opens safely on tap',
        (tester) async {
      Uri? launchedUri;
      LaunchMode? launchedMode;
      BriskLinkLauncher.urlLauncherOverride = (uri, mode) async {
        launchedUri = uri;
        launchedMode = mode;
        return true;
      };

      const preview = LinkPreviewData(
        url: 'https://matrix.org/docs/',
        domain: 'matrix.org',
        siteName: 'Matrix',
        title: 'Matrix Documentation',
        description: 'Open standard for interoperable, decentralized communication.',
      );

      await tester.pumpWidget(
        _wrap(const BriskLinkPreviewCard(preview: preview)),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Matrix Documentation'), findsOneWidget);
      expect(find.textContaining('matrix.org'), findsOneWidget);

      await tester.tap(find.byType(BriskLinkPreviewCard));
      await tester.pump();
      expect(launchedUri, Uri.parse('https://matrix.org/docs/'));
      expect(launchedMode, LaunchMode.externalApplication);

      // Persian RTL rendering check
      const faPreview = LinkPreviewData(
        url: 'https://example.ir/news',
        domain: 'example.ir',
        title: 'مستندات ماتریکس',
        description: 'توضیح کوتاه برای پیش‌نمایش پیوند.',
      );
      await tester.pumpWidget(
        _wrap(
          const BriskLinkPreviewCard(
            preview: faPreview,
            isPersian: true,
            isOutgoing: true,
          ),
          direction: TextDirection.rtl,
          brightness: Brightness.dark,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('مستندات ماتریکس'), findsOneWidget);
    });

    testWidgets(
        'showEncryptedLinkPreviewWarningDialog explains IP/URL exposure in EN & FA with zero BackdropFilter',
        (tester) async {
      bool? dialogResult;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showEncryptedLinkPreviewWarningDialog(
                  context,
                  isPersian: false,
                );
              },
              child: const Text('Open EN'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open EN'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.textContaining('IP address'), findsOneWidget);
      expect(find.textContaining('E2EE'), findsOneWidget);

      await tester.tap(find.text('Keep disabled'));
      await tester.pumpAndSettle();
      expect(dialogResult, isFalse);

      // Accept flow in Persian RTL
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showEncryptedLinkPreviewWarningDialog(
                  context,
                  isPersian: true,
                );
              },
              child: const Text('Open FA'),
            ),
          ),
          direction: TextDirection.rtl,
        ),
      );

      await tester.tap(find.text('Open FA'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.textContaining('IP'), findsOneWidget);
      expect(find.textContaining('E2EE'), findsOneWidget);

      await tester.tap(find.text('می‌پذیرم و فعال کن'));
      await tester.pumpAndSettle();
      expect(dialogResult, isTrue);
    });
  });
}
