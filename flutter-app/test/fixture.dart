import 'package:fishing/model.dart';
import 'package:fishing/notice.dart';
import 'package:fishing/store.dart';
import 'package:fishing/ledger.dart';

DashboardStore demo({
  bool windows = false,
  bool empty = false,
  DashboardStore? store,
}) {
  final s = (store ?? DashboardStore(windows: windows, preview: true))
    ..ready = true
    ..theme = 'night';
  if (empty) return s;
  const today = '2026-12-13';
  final now = DateTime.now().millisecondsSinceEpoch;
  s.spaces = [
    const Space(
      id: 'a',
      site: defaultSite,
      token: '',
      keyId: 'default',
      label: '星海小屋 · 主账本',
      canSync: true,
    ),
    const Space(
      id: 'b',
      site: defaultSite,
      token: '',
      keyId: 'b',
      label: '晴空草甸',
    ),
    const Space(
      id: 'c',
      site: defaultSite,
      token: '',
      keyId: 'c',
      label: '笔记本',
    ),
  ];
  s.activeId = 'a';
  s.status = {
    'a': {...demoStatus, 'syncedAt': now},
    'b': {
      ...demoStatus,
      'todayCatches': 49,
      'taskCatches': 12,
      'taskCatchesPerHour': 24,
      'durationSecs': 1800,
      'running': false,
      'lastFish': '草鱼',
      'lastFishRarity': 'normal',
      'catchesPerHour': 45.1,
    },
    'c': {
      ...demoStatus,
      'online': false,
      'running': false,
      'todayCatches': 0,
      'taskCatches': 38,
      'taskCatchesPerHour': 76,
      'durationSecs': 1800,
      'lastFish': '三色锦鲤',
      'lastFishRarity': 'purple',
      'catchesPerHour': 0,
    },
  };
  final raw = <String, dynamic>{
    'catches': 1167,
    'casts': 1208,
    'duration_secs': 58991,
    'sessions': 15,
    'escaped': 24,
    'timeouts': 17,
    'gold_rarity_catches': 51,
    'purple_catches': 257,
    'radiant_catches': 2,
  };
  final fish = [
    for (final (i, name) in [
      '草鱼',
      '红月雷龙',
      '金黄突额隆头鱼',
      '三色锦鲤',
      '虹鳟',
      '金球鲀',
      '暴君银板',
      '黄鳍金枪鱼',
      '彩虹鲷',
    ].indexed)
      {
        'name': name,
        'count': 174 - i * 15,
        'rarity': i % 3 == 1
            ? 'purple'
            : i % 3 == 2
            ? 'gold'
            : 'normal',
        'radiant': i == 5 ? 1 : 0,
      },
  ];
  final session = <String, dynamic>{
    ...raw,
    'catches': 407,
    'casts': 410,
    'mode': 'coastal',
    'duration_secs': 8132,
    'lastCatch': {
      'name': '金球鲀',
      'cast': 410,
      'rarity': 'gold',
      'time': now - 18000,
    },
    'startedAt': '2026-12-13T06:23:00+08:00',
    'status': 'running',
    'turnarounds': 7,
    'eats': 4,
    'pier_bypasses': 1,
    'fish': fish,
  };
  final list = List.generate(
    15,
    (i) => {...session, 'id': '$i', if (i > 0) 'status': 'completed'},
  );
  final slots = {
    for (int hour = 0; hour < 24; hour++)
      if (hour > 2 && hour != 10) '$hour': [(hour * 31) % 86, 2680],
  };
  final dates = {
    for (int i = 0; i < 40; i++)
      shiftDay(today, -i): {'hours': i == 3 ? {} : slots},
  };
  s.latestReport = {
    'latestSession': list.first,
    'totals': {...raw, 'catches': 31605},
    'daily': {
      'summary': raw,
      'fish': fish,
      'sessions': list,
      'modes': {'coastal': session},
    },
    'days': [
      for (int i = 0; i < 40; i++)
        {
          'day': shiftDay(today, -i),
          'catches': i == 0 ? 1167 : 238 + i * 147 % 1500,
        },
    ],
    'insights': {
      'prices': {
        for (final f in fish)
          f['name']: {
            'name': f['name'],
            'quality': f['rarity'],
            'stars': [210, 420, 630],
            'cook': true,
          },
      },
      'dates': dates,
      'calendar': dates,
    },
  };
  s.snapshot = {
    'today': today,
    'day': today,
    'syncedAt': now,
    'recent': {'seconds': 1800, 'catches': 38},
  };
  s.logs = List.generate(
    60,
    (i) => {
      'time': now - i * 23000,
      'level': ['focus', 'success', 'warning', 'info'][i % 4],
      'source': '自动钓鱼',
      'text': [
        '海岸巡逻，正在前往下一处钓点',
        '成功上鱼 [金] 金球鲀 ×1 · 第 410 竿',
        '没有合适的落点，等待重试',
        '检测到鱼群，准备抛竿',
      ][i % 4],
    },
  );
  s.source = const FoundSource('C:\\MaaPetit', 12701, [
    Book('a', '', 7, '', true, label: '星海渔场'),
  ], true);
  s.bookId = 'a';
  s.targetId = 'a';
  return s;
}
