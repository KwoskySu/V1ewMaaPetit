import 'dart:async';
import 'dart:convert';
import 'package:fishing/ledger.dart';
import 'package:fishing/model.dart';
import 'package:fishing/network.dart';
import 'package:fishing/notice.dart';
import 'package:fishing/store.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeHost extends Bridge {
  late Future<void> Function(String) event;
  final String initial;
  String? saved;
  FakeHost(this.initial);
  @override
  Future<T?> call<T>(String method, [Object? value]) async {
    if (method == 'load') return initial as T;
    if (method == 'isMonitoring' || method == 'startup') return false as T;
    if (method == 'save') saved = value as String;
    return null;
  }

  @override
  void onCommand(Future<void> Function(String) fn) {
    event = fn;
  }
}

class StubApi extends DashboardApi {
  final pending = <Completer<Json>>[];
  final tags = <String>[];
  @override
  Future<Json> status(Space s) async => {'label': s.label, 'keyId': s.keyId};
  @override
  Future<Json> snapshot(
    Space s,
    String day,
    String key,
    String tag, {
    String modeFilter = '',
  }) {
    tags.add(tag);
    final r = Completer<Json>();
    pending.add(r);
    return r.future;
  }
}

void main() {
  test('Beijing midnight, duplicates, inactive hours', () {
    final one = {
      'id': '1',
      'casts': 14,
      'catches': 11,
      'duration_secs': 670,
      'started_at': '2026-12-12T15:55:00Z',
      'ended_at': '2026-12-12T16:06:00Z',
      'mode': 'coastal',
      'hourly': {
        '23': {'catches': 11, 'active_secs': 300},
        '0': {'catches': 0, 'active_secs': 360},
      },
      'fish': {'草鱼': 9, '金球鲀': 2},
      'radiant_fish': {'金球鲀': 1},
    };
    final report = summarize({
      'scope': 'fishing_stats',
      'days': {
        '2026-12-13': {
          'sessions': [one, one],
        },
      },
    }, {});
    expect(report['totals']['catches'], 11);
    expect(report['days']['2026-12-12']['summary']['sessions'], 1);
    expect(report['insights']['calendar']['2026-12-13']['hours']['0'], [
      0,
      360,
    ]);
    expect(shiftDay('2024-03-01', -1), '2024-02-29');
    expect(timeText('2026-12-12T16:00:01Z', withDay: true), '12/13 00:00:01');
    expect(
      () => summarize({'scope': 'fishing_stats', 'days': {}}, {}),
      throwsA(isA<AppError>()),
    );
  });
  test('Default values, rare variant and odd cooking pair', () {
    final scope = Scope(
      {
        'daily': {
          'summary': {'catches': 6},
          'fish': [
            {'name': '草鱼', 'count': 4, 'radiant': 1},
            {'name': '太阳鱼', 'count': 2},
          ],
        },
        'insights': {
          'prices': {
            '草鱼': {
              'quality': 'normal',
              'stars': [100, 100, 100],
              'cook': true,
            },
            '太阳鱼': {
              'quality': 'gold',
              'stars': [200, 200, 200],
              'cook': true,
            },
          },
        },
      },
      '',
      '2026-12-13',
    );
    final p = Profit(scope, {});
    expect([p.priced, p.kept, p.pots, p.direct, p.soup], [5, 1, 1, 700, 740]);
    expect(
      Profit(scope, {'sellRadiant': true, 'cookAll': true}).soup.round(),
      920,
    );
  });
  test('No bearer over remote HTTP, credential URLs, query or redirection', () {
    expect(normalizeSite('fish.example.org'), 'https://fish.example.org/fishing');
    expect(normalizeSite('https://fish.example.org/fishing/'), 'https://fish.example.org/fishing');
    expect(normalizeSite('http://127.0.0.1:8787'), 'http://127.0.0.1:8787/fishing');
    for (final url in [
      'http://example.org',
      'https://guest@example.org',
      'https://a.com/?p=1',
    ]) {
      expect(() => normalizeSite(url), throwsA(isA<AppError>()));
    }
  });
  test('Redaction and process source names', () {
    const stamp = '2026-12-13T05:22:33.456Z';
    final logs = publicLogs({
      'private-account': [
        {'message': '上鱼 api_key: sensitive', 'timestamp': stamp},
        {'message': '第 8 竿收竿 C:\\Users\\private\\name', 'timestamp': stamp},
        {'message': '钓鱼 127.0.0.1 mail@site.test 12345678', 'timestamp': stamp},
        {'message': '已完成第 9 轮烹饪', 'timestamp': stamp},
        {'message': '钓鱼任务 账号：private-user', 'timestamp': stamp},
        {'message': '常驻辅助已启动：自动提竿、自动捕虫', 'timestamp': stamp},
        {'message': '好友消息：钓鱼', 'timestamp': stamp},
        {'message': '成功上鱼', 'timestamp': 'private'},
      ],
    });
    expect(logs, hasLength(3));
    expect(logs.map((x) => x['text']), contains('常驻辅助已启动（自动提竿）'));
    final text = jsonEncode(logs);
    for (final s in [
      'private',
      'sensitive',
      '127.0',
      'mail@',
      '12345678',
      '捕虫',
      '烹饪',
      '好友',
    ]) {
      expect(text, isNot(contains(s)));
    }
  });
  test(
    'Notification rows rotate, switch with opaque handles and respect hidden names',
    () async {
      final host = FakeHost(
        jsonEncode({
          'active': 'id-1',
          'spaces': [
            for (int i = 1; i <= 6; i++)
              {
                'id': 'id-$i',
                'label': '私有名$i',
                'keyId': 'private-$i',
                'token': 'secret-$i',
                'clientToken': 'vmp2.demo-$i',
                'site': defaultSite,
                'canView': i != 6,
              },
          ],
        }),
      );
      final s = DashboardStore(bridge: host, api: StubApi(), windows: false);
      await s.init();
      addTearDown(s.dispose);
      s.monitoring = true;
      s.notice = const NoticeOptions(showName: false);
      s.status['id-1'] = {...demoStatus};
      s.status['id-2'] = {
        ...demoStatus,
        'lastFish': '草鱼',
        'todayCatches': 73,
        'taskCatches': 13,
        'taskCatchesPerHour': 26,
        'durationSecs': 1800,
      };
      final n = s.notification();
      expect(n['position'], '1/5');
      expect(n['fishIndex'], 9);
      final others = rows(n['spaces']);
      expect(others, hasLength(2));
      expect(others.first['name'], '空间 2');
      expect(others.first['task'], '13 尾');
      expect(others.first['taskRate'], '26 尾/时');
      expect(n['body'], contains('本次 13 尾 · 26 尾/时'));
      expect(n['body'], isNot(contains('73 尾')));
      expect(others.first['fishIndex'], 6);
      expect(noticeFish({'lastFish': '未知品种'})['fishIndex'], -1);
      for (final needle in ['私有名', 'secret-', 'private-', '"id-', 'https:']) {
        expect(jsonEncode(n), isNot(contains(needle)));
      }
      await host.event('space:${others.last['handle']}');
      expect(s.activeId, 'id-3');
      expect(rows(s.notification()['spaces']).last['name'], '空间 5');
      await host.event('next');
      await host.event('next');
      expect(s.notification()['position'], '5/5');
      expect(rows(s.notification()['spaces']).first['name'], '空间 1');
      s.notice = const NoticeOptions(multi: false, showName: false);
      expect(s.notification()['spaces'], isEmpty);
      expect(s.notification()['position'], '');
      await host.event('space:${others.first['handle']}');
      expect(s.activeId, 'id-5');
      await host.event('next');
      expect(s.activeId, 'id-1');
    },
  );
  test('New defaults include exactly four expanded metrics in order', () {
    const opts = NoticeOptions();
    expect(opts.compact, ['task', 'taskRate', 'fish']);
    expect(opts.details, ['state', 'taskRate', 'fish', 'duration']);
    final n = opts.render('星海', demoStatus);
    expect(rows(n['details']).map((f) => f['label']), [
      '运行状态',
      '本次效率',
      '最近上鱼',
      '任务时长',
    ]);
    expect(n['expandedLine'], '本次任务 93 尾');
    expect(n['showExpandedState'], isFalse);
    expect(n['brief'], contains('金球鲀'));
    expect(n['cardLine'], '本次93尾 · 28.5尾/时 · 金球鲀');
    expect(rows(n['details'])[1]['value'], '28.5 尾/时');
    expect(n['body'], contains('28.5 尾/时'));
    expect(n['body'], isNot(contains('238')));
    expect(n['body'], isNot(contains('72.6')));
    expect(n['body'], isNot(contains('直卖')));
    expect(n['body'], isNot(contains('鱼汤')));
    expect(n['body'], isNot(contains('累计')));
    final offline = opts.render('星海', {}, error: '连接失败');
    expect(offline['showExpandedState'], isTrue);
    expect(offline['expandedLine'], '连接失败');
  });
  test(
    'Migrate only the old six-item preset; preserve manual order, empty and saved overrides',
    () {
      const legacy = ['duration', 'total', 'gap', 'cast', 'direct', 'soup'];
      final old = NoticeOptions.read({
        'details': legacy,
        'compact': ['fish', 'rate'],
        'title': '测试',
        'multi': false,
        'interval': 30,
      });
      expect(old.details, NoticeOptions.moreDefault);
      expect(old.compact, ['fish', 'taskRate']);
      expect(old.title, '测试');
      expect(old.multi, isFalse);
      expect(old.interval, 30);
      final reordered = legacy.reversed.toList();
      expect(NoticeOptions.read({'details': reordered}).details, reordered);
      expect(NoticeOptions.read({'details': []}).details, isEmpty);
      expect(
        NoticeOptions.read(
          const NoticeOptions(details: legacy).toJson(),
        ).details,
        legacy,
      );
      expect(NoticeOptions.read({}).details, NoticeOptions.moreDefault);
    },
  );
  test(
    'Saved 2.1.2 choices migrate to task fields in place, including reordered details',
    () {
      final opts = NoticeOptions.read({
        'detailsVersion': 2,
        'compact': ['fish', 'rate', 'today'],
        'details': ['duration', 'today', 'rate', 'total'],
      });
      expect(opts.compact, ['fish', 'taskRate', 'task']);
      expect(opts.details, ['duration', 'task', 'taskRate', 'total']);
      final restored = NoticeOptions.read(opts.toJson());
      expect(restored.compact, opts.compact);
      expect(restored.details, opts.details);
      final card = restored.render('星海', {...demoStatus, 'running': false});
      expect(card['cardLine'], '金球鲀 · 28.5尾/时 · 本次93尾');
      expect(card['expandedLine'], '金色·金球鲀');
      expect(rows(card['details'])[1]['value'], '93 尾');
      expect(rows(card['details'])[2]['value'], '28.5 尾/时');
    },
  );
  test('No daily fallback on a new task, zero seconds, or a legacy server', () {
    const opts = NoticeOptions();
    final data = <String, dynamic>{'todayCatches': 282, 'catchesPerHour': 86.1};
    expect(opts.render('星海', data)['cardLine'], '本次— · — · 暂无');
    expect(noticeSpace('小屋', data, null, 'test')['taskRate'], '—');
    data['taskCatches'] = 0;
    expect(opts.render('星海', data)['cardLine'], '本次0尾 · — · 暂无');
    data['taskCatchesPerHour'] = 0;
    expect(opts.render('星海', data)['cardLine'], '本次0尾 · 0尾/时 · 暂无');
    expect(opts.render('星海', data)['expandedLine'], '本次任务 0 尾');
  });
  test('Compact and expanded field order and privacy', () {
    final opts = NoticeOptions.read({
      'title': '海风',
      'showName': false,
      'multi': false,
      'compact': ['fish', 'rate'],
      'details': ['soup', 'gap'],
      'interval': 15,
    });
    final note = opts.render(
      '私人空间',
      demoStatus,
      others: [noticeSpace('private', demoStatus, null, 'test')],
    );
    expect(note['title'], '海风 · 挂机中');
    expect(note['brief'], startsWith('金色·金球鲀'));
    expect(note['body'], contains('鱼汤'));
    expect(note['body'], isNot(contains('private')));
    expect(note['brief'], isNot(contains('今日')));
    expect(NoticeOptions.read(opts.toJson()).interval, 15);
    expect(
      NoticeOptions.read({
        'compact': ['bad'],
      }).compact,
      NoticeOptions.miniDefault,
    );
  });
  test(
    'idle and task outcomes use the fishing ledger, not helper activity',
    () {
      for (final state in [
        'completed',
        'stopped',
        'cancelled',
        'aborted',
        'failed',
        'interrupted',
      ]) {
        expect(runState({...demoStatus, 'taskStatus': state}), '待机中');
      }
      expect(
        runState({...demoStatus, 'taskStatus': 'running', 'mode': 'assist'}),
        '待机中',
      );
      expect(runState({...demoStatus, 'running': false}), '待机中');
      expect(runState({...demoStatus, 'online': false}), '离线');
      expect(runState({...demoStatus, 'taskStatus': 'running'}), '挂机中');
      expect(
        ledgerFishing({
          'days': {
            '2026-12-13': {
              'sessions': [
                {'status': 'completed', 'mode': pondMode},
              ],
            },
          },
        }),
        isFalse,
      );
      expect(
        ledgerFishing({
          'days': {
            '2026-12-13': {
              'sessions': [
                {'status': 'running', 'mode': pondMode},
              ],
            },
          },
        }),
        isTrue,
      );
      expect(
        ledgerFishing({
          'days': {
            '2026-12-13': {
              'sessions': [
                {'status': 'running', 'mode': 'assist'},
              ],
            },
          },
        }),
        isFalse,
      );
    },
  );
  test(
    'end alerts are scoped to a single run, even with gaps and an immediate new run',
    () {
      final tracker = AlertTracker();
      const opt = NoticeOptions();
      Json run(String key, String state) => {
        ...demoStatus,
        'taskId': key,
        'taskStatus': state,
        'running': state == 'running',
        'taskCatches': 9,
      };
      final finished = run('old', 'completed');
      expect(tracker.update('a', finished, opt), isEmpty);
      for (final id in ['a', 'b']) {
        expect(tracker.update(id, run('same', 'running'), opt), isEmpty);
        expect(tracker.update(id, null, opt), isEmpty);
        expect(
          tracker.update(id, {
            ...run('same', 'running'),
            'running': false,
          }, opt),
          isEmpty,
        );
        final stop = {...run('same', 'stopped'), 'taskStopReason': '手动停止'};
        final event = tracker.update(id, stop, opt).single;
        expect(event, contains('钓鱼任务已结束'));
        expect(event, contains('手动停止'));
        expect(event, contains('9 尾'));
        expect(tracker.update(id, stop, opt), isEmpty);
        expect(
          tracker.update(id, finished, opt).where((e) => e.contains('任务已')),
          isEmpty,
        );
      }
      tracker.update('a', run('one', 'running'), opt);
      final two = {
        ...run('two', 'running'),
        'lastFinishedTask': {
          'id': 'one',
          'mode': 'coastal',
          'status': 'completed',
          'catches': 16,
        },
      };
      expect(tracker.update('a', two, opt).single, contains('已完成'));
      expect(tracker.update('a', two, opt), isEmpty);
      expect(
        tracker.update('a', run('two', 'completed'), opt).single,
        contains('已完成'),
      );
      expect(tracker.update('a', run('two', 'completed'), opt), isEmpty);
      final old = NoticeOptions.read({
        'alerts': ['gold'],
      });
      expect(old.alerts, containsAll(['gold', 'completed', 'ended']));
      const muted = NoticeOptions(alerts: {'gold'});
      expect(NoticeOptions.read(muted.toJson()).alerts, {'gold'});
      tracker.update('a', run('three', 'running'), muted);
      expect(tracker.update('a', run('three', 'completed'), muted), isEmpty);
      expect(tracker.update('a', run('three', 'completed'), opt), isEmpty);
    },
  );
  test('Alerts baseline, deduplication and opting out', () {
    final tracker = AlertTracker();
    const opts = NoticeOptions();
    final first = {...demoStatus, 'lastFishTime': '1'};
    final next = {...first, 'lastFishTime': '2', 'lastFishRadiant': true};
    expect(tracker.update('k', first, opts), isEmpty);
    expect(tracker.update('k', next, opts), hasLength(1));
    expect(tracker.update('k', next, opts), isEmpty);
    expect(tracker.update('k', {...next, 'online': false}, opts), hasLength(1));
    expect(tracker.update('k', null, const NoticeOptions(alerts: {})), isEmpty);
  });
  test(
    'Late replies cannot cross spaces; pause retains logs until resumed',
    () async {
      final api = StubApi();
      final host = FakeHost(
        jsonEncode({
          'spaces': [
            for (final k in ['a', 'b'])
              {
                'id': k,
                'keyId': k,
                'token': 'demo',
                'clientToken': 'vmp2.demo',
                'label': k,
                'site': defaultSite,
              },
          ],
          'active': 'a',
        }),
      );
      final s = DashboardStore(windows: false, bridge: host, api: api);
      await s.init();
      await s.select(s.spaces.last);
      api.pending[1].complete({
        'report': {
          'totals': {'catches': 23},
        },
        'logs': [
          {'text': 'b'},
        ],
        'logsTag': 'v2',
      });
      api.pending[0].complete({
        'logs': [
          {'text': 'a'},
        ],
      });
      await Future<void>.delayed(Duration.zero);
      expect(s.logs.single['text'], 'b');
      s.toggleLogs();
      s.refresh();
      api.pending.last.complete({
        'logs': [
          {'text': 'c'},
        ],
        'logsTag': 'v3',
      });
      await Future<void>.delayed(Duration.zero);
      expect(s.logs.single['text'], 'b');
      s.toggleLogs();
      expect(api.tags.last, 'v2');
      api.pending.last.complete({
        'logs': [
          {'text': 'c'},
        ],
        'logsTag': 'v3',
      });
      await Future<void>.delayed(Duration.zero);
      expect(s.logs.single['text'], 'c');
      expect(jsonDecode(host.saved!)['active'], 'b');
      s.dispose();
    },
  );
  test('V1 Windows profiles keep active credential and mapping', () async {
    final api = StubApi();
    final host = FakeHost(
      jsonEncode({
        'profiles': [
          {
            'id': 'legacy',
            'keyId': 'test',
            'label': 'test',
            'secret': 'old',
            'site': defaultSite,
            'canView': true,
            'canSync': true,
          },
        ],
        'capture': {'id': 'legacy', 'enabled': false, 'account_key': 'foo'},
      }),
    );
    final s = DashboardStore(windows: true, bridge: host, api: api);
    await s.init();
    expect(s.current?.token, 'old');
    expect(s.canRead, isFalse);
    expect(s.viewable, isEmpty);
    expect(s.syncTarget, isNull);
    expect(api.pending, isEmpty);
    expect(s.timeLabel(s.current!), '需验证二次密码');
    await s.save();
    final saved = jsonDecode(host.saved!);
    expect(saved['profiles'][0]['secret'], 'old');
    expect(saved['capture']['account_key'], 'foo');
    s.dispose();
  });
}
