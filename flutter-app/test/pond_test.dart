import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fishing/dashboard.dart';
import 'package:fishing/design.dart';
import 'package:fishing/ledger.dart';
import 'package:fishing/model.dart';
import 'package:fishing/monitor.dart';
import 'package:fishing/network.dart';
import 'package:fishing/notice.dart';
import 'package:fishing/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const day = '2026-12-13';
const sample = Space(
  id: 'test',
  keyId: 'one',
  token: 'sample',
  clientToken: 'fixture',
  label: '测试',
  site: defaultSite,
);
Json rawSession(int index, int n) => {
  'id': '$day-inland_lake-${index.toString().padLeft(10, '0')}',
  'mode': pondMode,
  'casts': n + 1,
  'catches': n,
  'duration_secs': 60,
  'started_at': '${day}T18:0$index:00+08:00',
  'ended_at': '${day}T18:0$index:50+08:00',
  'meta': {
    'route_end_mode': 'turnaround',
    'target_quality': 'all',
    'patrol_profile': 'line_contour_2d',
    'private': 'private-value',
  },
  'fish': {'水虎鱼': n},
  'last_catch': {
    'name': '水虎鱼',
    'time': '${day}T18:0$index:40+08:00',
    'cast_no': n,
  },
  'hourly': {
    '18': {'catches': n, 'active_secs': 60},
  },
};

Json sampleReport() => summarize(
  {
    'scope': 'fishing_stats',
    'days': {
      day: {
        'sessions': [rawSession(1, 2), rawSession(2, 3), rawSession(2, 3)],
      },
    },
  },
  {
    '水虎鱼': {
      'stars': [10, 12, 14],
      'cook': true,
      'quality': 'normal',
    },
  },
);

class Reports extends DashboardApi {
  final pending = <Completer<Json>>[];
  final filters = <String>[];
  @override
  Future<Json> snapshot(
    Space space,
    String date,
    String key,
    String logsTag, {
    String modeFilter = '',
  }) {
    filters.add(modeFilter);
    final reply = Completer<Json>();
    pending.add(reply);
    return reply.future;
  }
}

Json view({bool pond = true}) {
  final r = sampleReport();
  final today = r['days'][day];
  return {
    'day': day,
    'today': day,
    'keyId': 'one',
    'key': pond ? 'pond' : 'all',
    'report': {
      if (pond) 'filterMode': pondMode,
      'latestSession': today['sessions'].first,
      'daily': today,
      'totals': r['totals'],
      'days': [
        {'day': day, 'catches': 5},
      ],
      'insights': r['insights'],
    },
  };
}

void main() {
  test(
    'MaaPetit pond IDs survive redaction while repeat sessions deduplicate',
    () {
      final r = sampleReport();
      final s = rows(r['days'][day]['sessions']);
      expect(s, hasLength(2));
      expect(s[0]['id'], isNot(s[1]['id']));
      expect(s[0]['id'], matches(RegExp(r'^s-[a-f0-9]{24}$')));
      expect(pondStrategy(s[0]), '白线巡塘 · 终点折返 · 全部鱼影');
      expect(jsonEncode(r), isNot(contains(rawSession(2, 3)['id'])));
      expect(jsonEncode(r), isNot(contains('private-value')));
      expect(r['totals']['catches'], 5);
      expect(r['insights']['dates'][day]['revenue'], [50, 60, 70]);
      expect(fishingEvent('鱼塘白线到达尽头'), isNotEmpty);
      expect(fishingEvent('鱼塘账号列表'), isEmpty);
      final old = rawSession(1, 2)..['meta'] = {'route_end_mode': 'unknown'};
      expect(pondStrategy(cleanSession(old, 'x')), isEmpty);
      final scope = Scope(obj(view()['report']), day, day);
      expect(scope.digest, contains(pondLabel));
      expect(scope.pondCatches, 5);
      expect(scope.efficiency, 150);
      expect(scope.heat.last[18], 5);
      expect(Profit(scope, Profit.defaults).priced, 5);
    },
  );
  test(
    'Pond notification does not overwrite current live task when viewing history',
    () {
      final d = {...demoStatus, 'mode': pondMode, 'todayPondCatches': 19};
      final opts = NoticeOptions.read({
        'compact': ['mode', 'pondToday', 'task'],
        'details': ['mode', 'pondToday'],
      });
      final note = opts.render('房间', d);
      expect(note['brief'], contains('鱼塘河钓'));
      expect(note['brief'], contains('今日鱼塘 19 尾'));
      expect(opts.metric('pondToday', {})['value'], '—');
      expect(NoticeOptions.read(opts.toJson()).compact, opts.compact);
      expect(
        taskFromReport(
          sample,
          {'keyId': 'one', 'appOnline': true, 'serverTime': 100},
          obj(view()['report']),
          {},
        ),
        isNull,
      );
    },
  );
  test(
    'a slow pond response never replaces an all-modes report or another date',
    () async {
      final api = Reports();
      final s = DashboardStore(api: api, windows: true)
        ..ready = true
        ..spaces = [sample]
        ..activeId = 'test';
      s.filterPond(true);
      s.period('week');
      s.filterPond(false);
      expect(api.filters, [pondMode, pondMode, '']);
      expect(s.range, 'week');
      api.pending.last.complete(view(pond: false));
      await Future<void>.delayed(Duration.zero);
      api.pending.first.complete(view());
      api.pending[1].complete(view());
      await Future<void>.delayed(Duration.zero);
      expect(s.scope.pondOnly, isFalse);
      expect(s.reportError, isEmpty);
      s.dispose();
    },
  );
  testWidgets('pond task recovers when server rollout catches up', (
    tester,
  ) async {
    final api = Reports();
    final store = DashboardStore(api: api, windows: true)
      ..ready = true
      ..spaces = [sample]
      ..activeId = 'test'
      ..range = 'task';
    store.filterPond(true);
    // Simulate the old server ignoring the query until the update goes live.
    for (final delay in [450, 1000, 1800, 2800]) {
      api.pending.last.complete(view(pond: false));
      await tester.pump();
      expect(store.latestReport, isNull);
      expect(store.reportError, contains('不支持鱼塘筛选'));
      expect(store.reconnecting, isTrue);
      await tester.pump(Duration(milliseconds: delay));
    }
    expect(api.filters, List.filled(5, pondMode));
    api.pending.last.complete(view());
    await tester.pump();
    expect(store.reconnecting, isFalse);
    expect(store.reportError, isEmpty);
    expect(store.scope.pondOnly, isTrue);
    expect(store.scope.catches, 3);
    expect(store.range, 'task');
    store.dispose();
  });
  for (final windows in [true, false]) {
    testWidgets(
      'pond switch and all three views on ${windows ? "Windows" : "Android"}',
      (t) async {
        t.view.physicalSize = windows
            ? const Size(1280, 900)
            : const Size(360, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final api = Reports();
        final store = DashboardStore(windows: windows, api: api)
          ..ready = true
          ..spaces = [sample]
          ..activeId = 'test'
          ..snapshot = view(pond: false)
          ..latestReport = obj(view(pond: false)['report']);
        Widget layout(int section) => MaterialApp(
          theme: design(windows),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: store,
              builder: (_, _) =>
                  Dashboard(s: store, section: section, go: (_) {}),
            ),
          ),
        );
        await t.pumpWidget(layout(0));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('pond-filter')));
        await t.pump();
        expect(api.filters, [pondMode]);
        api.pending.single.complete(view());
        await t.pumpAndSettle();
        expect(store.scope.pondOnly, isTrue);
        expect(find.textContaining('白线巡塘'), findsWidgets);
        expect(find.textContaining('inland_lake'), findsNothing);
        expect(t.takeException(), isNull);
        for (final section in [1, 2]) {
          await t.pumpWidget(layout(section));
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey('pond-filter')), findsOneWidget);
          expect(t.takeException(), isNull);
        }
        await t.pumpWidget(const SizedBox.shrink());
        store.dispose();
      },
    );
  }
  final root = Platform.environment['VMP_LEDGER_TEST_ROOT'];
  if (root != null) {
    test(
      'active local ledger counts match the original MaaPetit pond sessions',
      () {
        final all = books(root);
        expect(all, isNotEmpty);
        final table = priceMap(
          readLocal(join(root, 'resource/data/material_prices.json')),
        );
        final raw = readLocal(all.first.file);
        final source = [
          for (final d in obj(raw['days']).values)
            ...rows(d['sessions']).where((s) => s['mode'] == pondMode),
        ];
        final report = summarize(raw, table);
        final output = [
          for (final d in obj(report['days']).values)
            ...rows(d['sessions']).where((s) => s['mode'] == pondMode),
        ];
        expect(output, isNotEmpty);
        expect(output.length, source.length);
        int catches(List<Json> s) =>
            s.fold<int>(0, (sum, v) => sum + amount(v['catches']));
        expect(catches(output), catches(source));
        expect(output.every((s) => pondStrategy(s).isNotEmpty), isTrue);
        debugPrint(
          'Pond sessions ${output.length}, catches ${catches(output)}',
        );
      },
    );
  }
}
