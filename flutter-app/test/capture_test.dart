import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:fishing/model.dart';
import 'package:fishing/network.dart';
import 'package:fishing/ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Collector verifies the ledger, redacts logs and uploads a typed report',
    () async {
      final folder = await Directory.systemTemp.createTemp('v1ew-capture-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = DashboardApi(
        uploadTimeout: const Duration(milliseconds: 250),
      );
      var sends = 0;
      final event = Completer<Json>();
      final changed = Completer<Json>();
      const day = '2026-12-13';
      final data = <String, dynamic>{
        'account_key': 'demo-ledger',
        'scope': 'fishing_stats',
        'updated_at': '2026-12-13T06:11:00+08:00',
        'days': {
          day: {
            'sessions': [
              {
                'status': 'running',
                'mode': 'fixed',
                'started_at': '2026-12-13T06:00:00+08:00',
                'casts': 18,
                'catches': 17,
                'duration_secs': 660,
              },
            ],
          },
        },
      };
      final site = 'http://127.0.0.1:${server.port}/fishing';
      final ledger = File(
        join(folder.path, 'config/fishing_stats/sample.json'),
      );
      await ledger.create(recursive: true);
      await ledger.writeAsString(jsonEncode(data));
      await File(join(folder.path, 'config/mxu-MaaPetit.json')).writeAsString(
        jsonEncode({
          'settings': {'webServerPort': server.port},
        }),
      );
      server.listen((req) async {
        dynamic out;
        switch (req.uri.path) {
          case '/api/heartbeat':
            out = {'ok': true};
          case '/api/fishing-stats':
            out = {
              'selected_key': 'demo-ledger',
              'accounts': [
                {'label': '本机测试', 'key': 'demo-ledger'},
              ],
              'stats': data,
            };
          case '/api/logs':
            out = {
              'private': [
                {
                  'message': '成功上鱼',
                  'timestamp': '2026-12-13T06:02:00+08:00',
                  'type': 'success',
                },
                {
                  'message': '密码=secret',
                  'timestamp': '2026-12-13T06:02:01+08:00',
                  'type': 'info',
                },
                {
                  'message': '完成第 2 轮烹饪',
                  'timestamp': '2026-12-13T06:02:02+08:00',
                  'type': 'success',
                },
              ],
            };
          case '/api/maa/state':
            out = {
              'instances': {
                'app': {'is_running': true},
              },
            };
          case '/fishing/api/auth/challenge':
            out = {'step': 'setup'};
          case '/fishing/api/auth/verify':
            final login =
                jsonDecode(await utf8.decoder.bind(req).join()) as Json;
            expect(login['setup'], true);
            expect(login['secondary'], login['confirmation']);
            out = {
              'clientToken': 'vmp2.fake',
              'valid': true,
              'canView': true,
              'canSync': true,
              'keyId': 'one',
              'label': '采集空间',
            };
          case '/fishing/api/sync':
            expect(req.headers.value('Authorization'), 'Bearer vmp2.fake');
            final content =
                jsonDecode(await utf8.decoder.bind(req).join()) as Json;
            if (++sends == 1) return;
            if (!event.isCompleted) event.complete(content);
            if (!changed.isCompleted &&
                content['report']?['totals']?['catches'] == 18) {
              changed.complete(content);
            }
            out = {
              'keyId': 'one',
              'reportVersion': content['report']?['version'],
            };
          default:
            out = {};
        }
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(out));
        await req.response.close();
      });
      Collector? collector;
      try {
        expect(await api.needsSetup(site, 'temporary', viewer: false), isTrue);
        final s = await api.verify(
          site,
          'temporary',
          '',
          secondary: 'temporary-test-pwd',
          confirmation: 'temporary-test-pwd',
        );
        expect(jsonEncode(s.encode()), isNot(contains('temporary-test-pwd')));
        final source = await discover(api, [folder.path]);
        expect(source.port, server.port);
        expect(source.available.first.active, isTrue);
        final messages = <String>[];
        collector = Collector(
          api,
          s,
          folder.path,
          'demo-ledger',
          server.port,
          (m, _) => messages.add(m),
        )..start();
        final result = await event.future.timeout(
          const Duration(seconds: 8),
          onTimeout: () => throw StateError(messages.join(';')),
        );
        expect(result['report']['totals']['catches'], 17);
        expect(
          result.keys,
          unorderedEquals(['report', 'running', 'online', 'logs']),
        );
        expect(result['logs'].single['text'], '成功上鱼');
        expect(jsonEncode(result), isNot(contains('烹饪')));
        expect(result['running'], isTrue);
        expect(jsonEncode(result), isNot(contains('secret')));
        expect(jsonEncode(result), isNot(contains('demo-ledger')));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(messages.first, contains('自动重连'));
        expect(messages.last, startsWith('同步正常'));
        final session = rows(obj(obj(data['days'])[day])['sessions']).single;
        session['catches'] = 18;
        data['updated_at'] = '2026-12-13T06:11:01+08:00';
        final timer = Stopwatch()..start();
        await ledger.writeAsString(jsonEncode(data), flush: true);
        final next = await changed.future.timeout(const Duration(seconds: 3));
        expect(next['report']['totals']['catches'], 18);
        expect(timer.elapsedMilliseconds, lessThan(1800));
        debugPrint('Updated ledger to upload: ${timer.elapsedMilliseconds} ms');
      } finally {
        collector?.stop();
        api.close();
        await server.close(force: true);
        await folder.delete(recursive: true);
      }
    },
  );
}
