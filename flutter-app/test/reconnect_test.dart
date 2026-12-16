import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:fishing/model.dart';
import 'package:fishing/network.dart';
import 'package:fishing/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'data_test.dart' show FakeHost;

Future<void> waitFor(bool Function() ok, {int ms = 6500}) async {
  final elapsed = Stopwatch()..start();
  while (!ok() && elapsed.elapsedMilliseconds < ms) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  expect(ok(), isTrue);
}

class ReportApi extends DashboardApi {
  ReportApi()
    : super(
        snapshotTimeout: const Duration(milliseconds: 220),
        uploadTimeout: const Duration(milliseconds: 200),
      );
  @override
  Future<Json> status(Space s) async => {
    'keyId': s.keyId,
    'online': true,
    'running': true,
  };
}

Space viewer(HttpServer http) => Space(
  id: 'local',
  keyId: 'one',
  label: '临时测试',
  token: 'not-for-network',
  clientToken: 'test-session',
  canSync: true,
  site: 'http://127.0.0.1:${http.port}/fishing',
);

Future<DashboardStore> start(ReportApi api, Space space) async {
  final host = FakeHost(
    jsonEncode({
      'active': space.id,
      'spaces': [space.encode()],
    }),
  );
  final store = DashboardStore(windows: false, bridge: host, api: api);
  addTearDown(store.dispose);
  await store.init();
  return store;
}

Json report(int n) => {
  'keyId': 'one',
  'key': 'rev-$n',
  'logsTag': 'logs-$n',
  'report': {
    'totals': {'catches': n},
  },
  'logs': [
    {'text': 'catch-$n'},
  ],
};

void main() {
  test(
    'TLS handshake interruptions and verified certificate errors are distinguished',
    () {
      expect(
        friendly(
          const HandshakeException('Connection terminated during handshake'),
        ),
        isNot(contains('证书')),
      );
      expect(
        friendly(const HandshakeException('CERTIFICATE_VERIFY_FAILED')),
        contains('证书'),
      );
    },
  );
  test(
    'Snapshot hangs, returns a 503, then recovers without tapping retry and retains cached data',
    () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var calls = 0;
      final records = <String?>[];
      http.listen((req) async {
        calls++;
        expect(req.headers.value('Authorization'), 'Bearer test-session');
        records.add(req.uri.queryParameters['key']);
        final r = req.response;
        r.headers.contentType = ContentType.json;
        if (calls == 2) {
          r.write('{"partial":');
          await r.flush();
          return;
        }
        if (calls == 3) {
          r.statusCode = 503;
          r.write('{"error":"storage_unavailable"}');
        } else {
          r.write(jsonEncode(report(calls)));
        }
        await r.close();
      });
      final store = await start(ReportApi(), viewer(http));
      await waitFor(() => store.latestReport != null);
      store.refresh();
      await waitFor(() => store.reportRetryCount == 1);
      expect(store.reconnecting, isTrue);
      expect(store.logs.single['text'], 'catch-1');
      expect(store.reportError, contains('超时'));
      await waitFor(() => store.reportRetryCount == 2);
      expect(store.canRead, isTrue);
      expect(store.logs.single['text'], 'catch-1');
      await waitFor(
        () => !store.reconnecting && store.logs.single['text'] == 'catch-4',
      );
      expect(records.take(4), [null, 'rev-1', 'rev-1', 'rev-1']);
      expect(store.reportError, isEmpty);
      expect(store.canRead, isTrue);
    },
  );
  test(
    'Aborted header waits cannot fill the socket pool; upload and reads recover separately',
    () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      final api = ReportApi();
      addTearDown(api.close);
      final account = viewer(http);
      var count = 0, posts = 0;
      http.listen((req) async {
        final r = req.response;
        r.headers.contentType = ContentType.json;
        if (req.method == 'POST') {
          await req.drain<void>();
          if (++posts == 1) return;
          r.write('{"keyId":"one","reportVersion":"ok"}');
        } else {
          if (++count <= 7) return;
          r.write(jsonEncode(report(count)));
        }
        await r.close();
      });
      for (var i = 0; i < 7; i++) {
        await expectLater(
          api.snapshot(account, '', '', ''),
          throwsA(isA<TimeoutException>()),
        );
      }
      final upload = api.upload(account, {'online': true});
      final failure = expectLater(upload, throwsA(isA<TimeoutException>()));
      expect((await api.snapshot(account, '', '', ''))['key'], 'rev-8');
      await failure;
      expect(await api.upload(account, {'online': true}), 'ok');
    },
  );
  test(
    'Compression starts after an acknowledgement; incompatible server rolls back to JSON',
    () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      final api = ReportApi();
      addTearDown(api.close);
      final account = viewer(http);
      final encodings = <bool>[];
      final body = <String, dynamic>{
        'logs': [
          {'text': '鱼' * 5000},
        ],
      };
      http.listen((req) async {
        final compressed = req.headers.value('Content-Encoding') == 'gzip';
        encodings.add(compressed);
        final bytes = await req.fold<List<int>>(
          [],
          (old, chunk) => old..addAll(chunk),
        );
        expect(
          jsonDecode(utf8.decode(compressed ? gzip.decode(bytes) : bytes)),
          body,
        );
        req.response.headers.contentType = ContentType.json;
        if (encodings.length == 2) {
          req.response.statusCode = 415;
          req.response.write('{"error":"unsupported_encoding"}');
        } else {
          req.response.write(
            '{"keyId":"one","reportVersion":"abc","acceptGzip":true}',
          );
        }
        await req.response.close();
      });
      await api.upload(account, body);
      await expectLater(api.upload(account, body), throwsA(isA<AppError>()));
      await api.upload(account, body);
      expect(encodings, [false, true, false]);
    },
  );
  test(
    'Gateway failure retries but a real revoked session is locked',
    () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      int hits = 0;
      http.listen((req) async {
        final r = req.response;
        r.statusCode = 403;
        if (++hits == 1) {
          r.headers.contentType = ContentType.html;
          r.write('<html>Gateway</html>');
        } else {
          r.headers.contentType = ContentType.json;
          r.write('{"error":"key_disabled"}');
        }
        await r.close();
      });
      final store = await start(ReportApi(), viewer(http));
      await waitFor(() => store.reconnecting);
      expect(store.canRead, isTrue);
      await waitFor(() => !store.canRead);
      await Future<void>.delayed(const Duration(milliseconds: 640));
      expect(store.reconnecting, isFalse);
      expect(hits, 2);
    },
  );
}
