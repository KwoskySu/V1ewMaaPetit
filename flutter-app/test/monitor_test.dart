import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fishing/model.dart';
import 'package:fishing/monitor.dart';
import 'package:fishing/network.dart';
import 'package:fishing/notice.dart';
import 'package:fishing/store.dart';
import 'package:flutter_test/flutter_test.dart';

Json sample(String id, int n) => {
  'keyId': id,
  'online': true,
  'running': true,
  'syncState': 'online',
  'serverTime': DateTime.now().millisecondsSinceEpoch,
  'syncedAt': 49000 + n,
  'taskCatches': n,
  'taskCatchesPerHour': n * 2,
  'statusTag': 'tag-$id-$n',
  'lastFish': '草鱼',
};

class TestHost extends Bridge {
  TestHost({this.tray = false});
  final bool tray;
  late Future<void> Function(String) event;
  final notices = <Json>[];
  final alerts = <Json>[];
  @override
  void onCommand(Future<void> Function(String) fn) {
    event = fn;
  }

  @override
  Future<T?> call<T>(String op, [Object? arg]) async {
    if (op == 'load') {
      return jsonEncode({
            tray ? 'profiles' : 'spaces': [
              for (final id in ['a', 'b', 'c', 'd', 'writeOnly'])
                {
                  'id': id,
                  'token': 'test-$id',
                  'clientToken': 'vmp2.test-$id',
                  'keyId': id,
                  'site': 'http://127.0.0.1:1/fishing',
                  'label': id,
                  'canView': id != 'writeOnly',
                },
            ],
            'active': 'a',
            'notice': {'interval': 60},
          })
          as T;
    }
    if (op == 'background') return tray as T;
    if (op == 'isMonitoring' || op == 'startMonitor' || op == 'stopMonitor') {
      return true as T;
    }
    if (op == 'updateNotice') notices.add(obj(arg));
    if (op == 'alert') alerts.add(obj(arg));
    if (op == 'roots') throw const AppError('no local collector in this test');
    return null;
  }
}

class TestStatus extends DashboardApi {
  final pending = <String, Completer<Json>>{};
  final reads = <String, int>{};
  int snapshots = 0;
  @override
  Future<Json> snapshot(
    Space space,
    String date,
    String key,
    String logsTag, {
    String modeFilter = '',
  }) async {
    snapshots++;
    return {};
  }

  @override
  Future<Json> status(Space space) async {
    final n = reads.update(space.id, (a) => a + 1, ifAbsent: () => 1);
    return sample(space.id, n);
  }

  @override
  Future<Json> waitStatus(Space space, String tag) {
    final c = Completer<Json>();
    pending[space.id] = c;
    return c.future;
  }
}

class BackgroundApi extends TestStatus {
  @override
  Future<Json> snapshot(
    Space space,
    String day,
    String key,
    String logsTag, {
    String modeFilter = '',
  }) async {
    snapshots++;
    if (snapshots == 2) throw TimeoutException('network down');
    return {
      'keyId': space.keyId,
      'key': 'v$snapshots',
      'logsTag': 't$snapshots',
      'report': {
        'totals': {'catches': snapshots},
      },
      'logs': [
        {'text': 'event-$snapshots'},
      ],
      'liveStatus': {
        ...sample(space.keyId, snapshots),
        'serverTime': DateTime.now().millisecondsSinceEpoch + 1,
      },
    };
  }
}

class ResumeHost extends TestHost {
  bool restore = true;
  int starts = 0;
  @override
  Future<T?> call<T>(String op, [Object? arg]) async {
    if (op == 'isMonitoring') return false as T;
    if (op == 'resumeMonitor') return restore as T;
    if (op == 'startMonitor') starts++;
    if (op == 'stopMonitor') restore = false;
    return super.call<T>(op, arg);
  }
}

Future<void> until(bool Function() ready) async {
  final sw = Stopwatch()..start();
  while (!ready() && sw.elapsedMilliseconds < 3000) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  expect(ready(), isTrue);
}

void main() {
  test(
    'An old server snapshot can refresh the mobile card without a live status connection',
    () {
      const account = Space(
        id: 'a',
        keyId: 'one',
        site: defaultSite,
        token: 'demo',
        label: 'A',
      );
      final data = <String, dynamic>{
        'keyId': 'one',
        'syncedAt': 100000,
        'serverTime': 101000,
        'appOnline': true,
        'running': true,
        'day': 'old',
        'today': 'new',
      };
      final report = <String, dynamic>{
        'latestSession': {
          'catches': 2,
          'duration_secs': 989,
          'lastCatch': {'name': '黄脚立', 'cast': 2, 'time': 99000},
        },
        'totals': {'catches': 9125},
        'daily': {
          'summary': {'catches': 888},
        },
      };
      final before = <String, dynamic>{
        'keyId': 'one',
        'todayCatches': 282,
        'syncedAt': 99990,
      };
      final live = taskFromReport(account, data, report, before)!;
      expect(live['todayCatches'], 282);
      expect(live['secondsSinceLastCatch'], 2);
      expect(live['totalCatches'], 9125);
      expect(
        const NoticeOptions().render('A', live)['cardLine'],
        '本次2尾 · 7.3尾/时 · 黄脚立',
      );
      expect(
        taskFromReport(account, {...data, 'keyId': 'two'}, report, before),
        isNull,
      );
      expect(
        taskFromReport(account, {...data, 'syncedAt': 1}, report, before),
        isNull,
      );
      report['latestSession'] = {'catches': 0, 'duration_secs': 0};
      expect(
        taskFromReport(account, data, report, before)!['lastFish'],
        isNull,
      );
    },
  );
  test(
    'Screen off: report, logs and notification recover even with the status stream stalled',
    () async {
      final host = TestHost();
      final api = BackgroundApi();
      final store = DashboardStore(windows: false, bridge: host, api: api);
      addTearDown(store.dispose);
      await store.init();
      await until(() => store.logs.isNotEmpty && api.pending.length == 4);
      store.setVisible(false);
      await Future<void>.delayed(const Duration(milliseconds: 2880));
      expect(store.reconnecting, isTrue);
      expect(store.logs.single['text'], 'event-1');
      await until(() => api.snapshots >= 3 && !store.reconnecting);
      expect(store.latestReport?['totals']['catches'], 3);
      expect(store.logs.single['text'], 'event-3');
      expect(store.live['taskCatches'], 3);
      await until(
        () => host.notices.any((n) => str(n['brief']).contains('本次任务 3 尾')),
      );
      expect(store.visible, isFalse);
      // A response sent before the snapshot arrived cannot overwrite it.
      api.pending['a']!.complete({...sample('a', 1), 'serverTime': 1000});
      await Future<void>.delayed(Duration.zero);
      expect(store.live['taskCatches'], 3);
      await host.event('stopped');
      final stoppedAt = api.snapshots;
      await Future<void>.delayed(const Duration(milliseconds: 2900));
      expect(api.snapshots, stoppedAt);
    },
  );

  test('Opening the app restores only a previously enabled monitor', () async {
    final host = ResumeHost();
    final store = DashboardStore(
      windows: false,
      bridge: host,
      api: TestStatus(),
    );
    addTearDown(store.dispose);
    await store.init();
    await until(() => host.starts == 1 && store.monitoring);
    await store.setMonitoring(false);
    store.setVisible(false);
    store.setVisible(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(host.starts, 1);
    expect(store.monitoring, isFalse);
  });
  test(
    'Older mobile settings start real-time, intentional intervals round-trip',
    () {
      final old = NoticeOptions.read({
        'interval': 60,
        'multi': false,
        'title': '我的',
      });
      expect(old.realtime, isTrue);
      expect(old.multi, isFalse);
      expect(old.title, '我的');
      final periodic = NoticeOptions.read(
        const NoticeOptions(realtime: false, interval: 30).toJson(),
      );
      expect(periodic.realtime, isFalse);
      expect(periodic.refreshLabel, '每 30 秒刷新');
    },
  );

  for (final windows in [false, true]) {
    test(
      '${windows ? "Windows tray" : "Android background"} listens to all accounts and survives a slow first account',
      () async {
        final host = TestHost(tray: windows);
        final api = TestStatus();
        final store = DashboardStore(windows: windows, bridge: host, api: api);
        addTearDown(store.dispose);
        await store.init();
        if (!windows) store.setVisible(false);
        await until(() => api.pending.length == 4);
        expect(api.reads.containsKey('writeOnly'), isFalse);
        final before = api.snapshots;
        final waiting = api.pending['a'];
        api.pending['d']!.complete(sample('d', 24));
        api.pending['b']!.complete(sample('b', 17));
        await until(
          () =>
              store.status['b']?['taskCatches'] == 17 &&
              store.status['d']?['taskCatches'] == 24,
        );
        expect(store.activeId, 'a');
        expect(api.snapshots, before);
        if (!windows) {
          await until(
            () => host.notices.any((n) => str(n['body']).contains('本次 17 尾')),
          );
          expect(rows(host.notices.last['spaces']).length, 2);
        }
        await store.select(store.spaces[1]);
        expect(store.live['taskCatches'], 17);
        expect(api.pending['a'], same(waiting));
        waiting!.complete(sample('a', 25));
        await until(() => store.status['a']?['taskCatches'] == 25);
        expect(api.snapshots, windows ? before : before + 1);
        await host.event('refresh');
        await until(() => api.reads['d'] == 2);
        expect(api.reads.values, everyElement(2));
        final stale = api.pending['c']!;
        stale.complete(sample('c', 999));
        await Future<void>.delayed(Duration.zero);
        expect(store.status['c']?['taskCatches'], 2);
        await host.event('networkChanged');
        await until(() => api.reads['c'] == 3);
        expect(store.live['taskCatches'], 3);
        if (!windows) {
          await until(() => !api.pending['b']!.isCompleted);
          final last = api.pending['b']!;
          await store.setMonitoring(false);
          final oldReads = Map.of(api.reads);
          last.complete(sample('b', 999));
          await Future<void>.delayed(const Duration(milliseconds: 190));
          expect(api.reads, oldReads);
          expect(api.pending['b'], same(last));
          expect(store.live['taskCatches'], 3);
        }
      },
    );
  }

  test(
    'Transport loss retains numbers, recovers and isolates revoked profile',
    () async {
      final host = TestHost();
      final api = TestStatus();
      final store = DashboardStore(windows: false, bridge: host, api: api);
      addTearDown(store.dispose);
      await store.init();
      store.setVisible(false);
      await until(() => api.pending.length == 4);
      api.pending['b']!.completeError(const SocketException('test'));
      api.pending['c']!.completeError(
        const AppError('已到期', 403, 'key_expired'),
      );
      await until(
        () => store.failures.containsKey('b') && store.viewable.length == 3,
      );
      expect(store.status['b']?['taskCatches'], 1);
      expect(store.status.containsKey('c'), isFalse);
      expect(store.activeId, 'a');
      final row = rows(store.notification()['spaces']).first;
      expect(row['state'], '重连中');
      expect(row['task'], '1 尾');
      expect(host.alerts, isEmpty);
      await until(() => store.status['b']?['taskCatches'] == 2);
      expect(store.failures.containsKey('b'), isFalse);
      expect(api.reads['c'], 1);
      expect(host.alerts, isEmpty);
    },
  );

  test(
    'Two distinct failed uploads or sustained loss confirm an outage, with per-key cooldown',
    () {
      final health = SyncHealth();
      final tracker = AlertTracker();
      const options = NoticeOptions();
      Json failed(int stamp, int now, {String state = 'unavailable'}) =>
          health.observe({
            'syncedAt': stamp,
            'serverTime': now,
            'online': false,
            'syncState': state,
          });
      final good = sample('a', 4);
      tracker.update('a', good, options, elapsedMs: 0);
      final first = failed(60000, 60000);
      expect(runState(first), '待确认');
      expect(tracker.update('a', first, options, elapsedMs: 100), isEmpty);
      expect(runState(failed(60000, 66000)), '待确认');
      expect(
        tracker.update('a', health.observe(good), options, elapsedMs: 500),
        isEmpty,
      );
      final delayed = failed(60000, 96000, state: 'stale');
      expect(runState(delayed), '同步延迟');
      expect(tracker.update('a', delayed, options, elapsedMs: 36000), isEmpty);
      final offline = failed(60000, 121000, state: 'stale');
      expect(runState(offline), '离线');
      expect(
        tracker.update('a', offline, options, elapsedMs: 61000),
        hasLength(1),
      );
      tracker.update('a', health.observe(good), options, elapsedMs: 64000);
      tracker.update('a', failed(126000, 126000), options, elapsedMs: 66000);
      final second = failed(128000, 128000);
      expect(runState(second), '离线');
      expect(tracker.update('a', second, options, elapsedMs: 68000), isEmpty);
      tracker.update('b', good, options, elapsedMs: 68100);
      expect(
        tracker.update('b', second, options, elapsedMs: 69000),
        hasLength(1),
      );
      expect(tracker.update('c', null, options, elapsedMs: 0), isEmpty);
      expect(tracker.update('c', null, options, elapsedMs: 20000), isEmpty);
      expect(
        tracker.update('c', null, options, elapsedMs: 31000),
        hasLength(1),
      );
      expect(tracker.update('c', null, options, elapsedMs: 380000), isEmpty);
    },
  );

  test(
    'Nine simultaneous long waits never starve snapshots or the refresh button',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final api = DashboardApi();
      final held = <String, HttpResponse>{};
      final site = 'http://127.0.0.1:${server.port}/fishing';
      Space space(int i) => Space(
        id: '$i',
        site: site,
        token: 'unused',
        clientToken: 'token-$i',
        keyId: '$i',
        label: '$i',
      );
      server.listen((req) async {
        final id = req.headers
            .value(HttpHeaders.authorizationHeader)!
            .split('-')
            .last;
        expect(req.uri.toString().contains('token-'), isFalse);
        req.response.headers.contentType = ContentType.json;
        if (req.uri.queryParameters['wait'] == '9') {
          held[id] = req.response;
        } else {
          req.response.write(jsonEncode(sample(id, 50)));
          await req.response.close();
        }
      });
      try {
        final pending = [
          for (var i = 0; i < 9; i++)
            api
                .waitStatus(space(i), 'cursor')
                .catchError((e) => <String, dynamic>{}),
        ];
        await until(() => held.length == 9);
        final snapshot = await api
            .snapshot(space(1), '', '', '')
            .timeout(const Duration(seconds: 2));
        expect(snapshot['taskCatches'], 50);
        api.cancelStatus('3');
        final refreshed = await api
            .status(space(3))
            .timeout(const Duration(seconds: 2));
        expect(refreshed['keyId'], '3');
        for (final entry in held.entries) {
          entry.value.write(jsonEncode(sample(entry.key, 10)));
          await entry.value.close();
        }
        final results = await Future.wait(pending);
        expect(results[8]['keyId'], '8');
        expect(results[3], isEmpty);
      } finally {
        api.close();
        await server.close(force: true);
      }
    },
  );
}
