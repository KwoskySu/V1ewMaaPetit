import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'model.dart';
import 'network.dart';

const fields = [
  'casts',
  'catches',
  'sessions',
  'duration_secs',
  'purple_catches',
  'gold_rarity_catches',
  'radiant_catches',
  'new_catches',
  'unidentified_catches',
  'escaped',
  'timeouts',
];
const byMode = [
  'casts',
  'catches',
  'sessions',
  'duration_secs',
  'purple_catches',
  'gold_rarity_catches',
  'radiant_catches',
];
const qualities = ['blue', 'purple', 'gold', 'radiant'];
final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _sensitive = RegExp(
  r'(?:api[ _-]?key|authorization|cookie|bearer|password|secret|token|webhook|\bcdk\b|凭据|密钥|秘钥|口令|密码|令牌)\s*(?:[=：:]|\s+bearer|\s+[\w-]{6})',
  caseSensitive: false,
);
final _redactions = <RegExp, String>{
  RegExp(
    r'''\b[a-z][a-z0-9+.-]{1,15}://[^\s<>'"，。；）\])]+''',
    caseSensitive: false,
  ): '[链接]',
  RegExp(
    r'(?<![\w.])(?:[a-z]:[\\/]|\\\\)[^\r\n<>"|，。；）]+',
    caseSensitive: false,
  ): '[本机路径]',
  RegExp(
    r'(?:/(?:home|users|opt|tmp|private|var|mnt|etc)/)[^\s<>"，。；）]+',
    caseSensitive: false,
  ): '[本机路径]',
  RegExp(r'\b[\w.+-]+@[\w.-]+\.[a-z]{2,}\b', caseSensitive: false): '[邮箱]',
  RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b'): '[IP]',
  RegExp(r'\b(?:[a-f0-9]{1,4}:){3,}[a-f0-9:]+\b', caseSensitive: false): '[IP]',
  RegExp(r'(?<!\d)\d{7,}(?!\d)'): '[编号]',
  RegExp(r'\b[A-Z0-9_-]{32,}\b', caseSensitive: false): '[标识]',
};
String redact(dynamic value, int limit) {
  var text = str(value);
  if (_sensitive.hasMatch(text)) return '[已隐藏包含凭据的日志]';
  _redactions.forEach((pattern, replace) {
    text = text.replaceAll(pattern, replace);
  });
  return String.fromCharCodes(text.trim().runes.take(limit));
}

// The local log endpoint includes all MaaPetit tasks. Select fishing messages
// here, before building the request, and never forward an instance name.
final _fishingEvent = RegExp(
  r'钓鱼|垂钓|渔获|鱼获|鱼竿|鱼群|鱼影|鱼饵|钓具|钓点|钓获|上鱼|跑鱼|抛竿|提竿|收竿|咬钩|脱钩|收线|控线|海岸巡逻|海岸尽头|鱼塘|河钓|白线巡塘|第\s*\d+\s*竿',
);
final _privateEvent = RegExp(
  r'[\r\n]|账号|帐号|账户|用户|昵称|好友|聊天|登录|密码|口令|凭据|秘钥|密钥|令牌|验证码|手机|邮箱|设备名|电脑名|路径|配置文件|截图|做菜|烹饪|捕虫|赶海|\b(?:uid|openid|token|cookie|secret|password|authorization)\b',
  caseSensitive: false,
);
final _logTime = RegExp(
  r'^(?:\d{4}-\d\d-\d\d[T ])?\d\d:\d\d:\d\d(?:\.\d{1,9})?(?:Z|[+-]\d\d:?\d\d)?$',
);

String fishingEvent(dynamic input) {
  if (input is! String || input.length > 4096 || _sensitive.hasMatch(input)) {
    return '';
  }
  if (input.startsWith('常驻辅助已启动') && input.contains('自动提竿')) {
    return '常驻辅助已启动（自动提竿）';
  }
  if (_privateEvent.hasMatch(input) || !_fishingEvent.hasMatch(input)) {
    return '';
  }
  return redact(input, 650);
}

List<Json> publicLogs(Json instances) {
  final result = <Json>[];
  final names = instances.keys.toList()..sort();
  for (final (i, name) in names.indexed) {
    final raw = rows(instances[name]);
    for (final item in raw.skip(max(0, raw.length - 300))) {
      final text = fishingEvent(item['message']);
      final ts = str(item['timestamp']);
      if (text.isEmpty || !_logTime.hasMatch(ts)) continue;
      result.add({
        'time': ts.substring(0, min(40, ts.length)),
        'level': logLevels.containsKey(item['type']) ? item['type'] : 'info',
        'source': name == 'maapetit-exploration' ? '常驻辅助' : '运行实例 ${i + 1}',
        'text': text,
      });
    }
  }
  result.sort((a, b) => str(a['time']).compareTo(str(b['time'])));
  return result.skip(max(0, result.length - 300)).toList();
}

int count(dynamic v) => v is int && v >= 0 && v < 9007199254740992 ? v : 0;
Json counters(Json v) => {for (final k in fields) k: count(v[k])};
void addCounts(Json dest, Json src, List<String> keys) {
  for (final k in keys) {
    dest[k] = count(dest[k]) + count(src[k]);
  }
}

List<Json> fishList(Json raw) {
  final fish = obj(raw['fish']),
      shiny = obj(raw['radiant_fish']),
      rare = obj(raw['fish_rarity']);
  final out = <Json>[];
  for (final name in {...fish.keys, ...shiny.keys}) {
    final n = max(count(fish[name]), count(shiny[name]));
    if (n == 0) continue;
    out.add({
      'name': redact(name, 60),
      'count': n,
      'radiant': count(shiny[name]),
      'rarity': qualities.contains(rare[name]) ? rare[name] : null,
    });
  }
  out.sort((a, b) {
    final cmp = count(b['radiant']).compareTo(count(a['radiant']));
    return cmp == 0 ? compareFish(a, b) : cmp;
  });
  return out;
}

int compareFish(Json a, Json b) {
  final cmp = count(b['count']).compareTo(count(a['count']));
  return cmp == 0 ? str(a['name']).compareTo(str(b['name'])) : cmp;
}

Json slot(Json map, String k) =>
    map.putIfAbsent(k, () => <String, dynamic>{}) as Json;

void addPair(Json buckets, String k, List pair) {
  final prev = buckets[k] ?? [0, 0];
  buckets[k] = [
    count(prev[0]) + count(pair[0]),
    count(prev[1]) + count(pair[1]),
  ];
}

// Keep stable references without sending the raw MaaPetit identifier.
// Applying log redaction first merged every 33-character pond ID.
String sessionRef(Json raw, String day, int index) {
  final id = raw['id']?.toString().trim() ?? '';
  final alt = raw['session_id']?.toString().trim() ?? '';
  final source = id.isNotEmpty
      ? id
      : alt.isNotEmpty
      ? alt
      : '$day-$index';
  final hash = sha256.convert(utf8.encode('maapetit-session-v1:$source'));
  return 's-${hash.toString().substring(0, 24)}';
}

Json cleanSession(Json raw, String id) {
  final meta = obj(raw['meta']);
  final most = obj(raw['last_catch']);
  final hours = <String, dynamic>{};
  obj(raw['hourly']).forEach((h, v) {
    final i = int.tryParse(h);
    if (i != null && i >= 0 && i < 24 && v is Map) {
      hours['$i'] = [count(v['catches']), count(v['active_secs'])];
    }
  });
  final reasons = [
    '手动停止',
    '切换账号',
    '背包已满',
    '食物耗尽',
    '失焦',
    '超时',
    '断线',
    '达到目标',
    '丢失白线',
    '到达终点',
  ];
  final reason = str(raw['stop_reason']);
  return {
    'id': id,
    'startedAt': raw['started_at'],
    'endedAt': raw['ended_at'] ?? raw['updated_at'],
    'mode': redact(raw['mode'], 32),
    'status': redact(raw['status'], 32),
    ...counters(raw),
    for (final k in ['turnarounds', 'pier_bypasses', 'no_catch_stop_minutes'])
      if (meta[k] is int) k: count(meta[k]),
    if (['center_recheck', 'classic'].contains(meta['cast_strategy']))
      'cast_strategy': meta['cast_strategy'],
    if (raw['mode'] == pondMode)
      for (final field in pondOptions.entries)
        if (field.value.containsKey(meta[field.key]))
          field.key: meta[field.key],
    if (raw['eats'] is int) 'eats': count(raw['eats']),
    if (reason.isNotEmpty)
      'stopReason': RegExp(r'^连续\s*\d+\s*分钟未有鱼获$').hasMatch(reason)
          ? reason
          : reasons.firstWhere(reason.contains, orElse: () => '任务已结束'),
    if (most['time'] != null)
      'lastCatch': {
        'time': most['time'],
        'name': redact(most['name'], 60),
        'cast': count(most['cast_no']),
        'radiant': most['radiant'] == true,
        'rarity': qualities.contains(most['rarity'])
            ? most['rarity']
            : 'normal',
      },
    if (hours.isNotEmpty) 'hours': hours,
    'fish': fishList(raw),
  };
}

bool ledgerFishing(Json? report) {
  final days = obj(report?['days']);
  for (final date in days.keys.toList()..sort((a, b) => b.compareTo(a))) {
    final latest = rows(obj(days[date])['sessions']).firstOrNull;
    if (latest != null) {
      return latest['status'] == 'running' &&
          fishingModes.contains(latest['mode']);
    }
  }
  return false;
}

Json aggregate(List<Json> sessions) {
  sessions.sort((a, b) => str(b['startedAt']).compareTo(str(a['startedAt'])));
  final summary = counters({}), modes = <String, dynamic>{};
  final merged = <String, Json>{};
  for (final s in sessions) {
    addCounts(summary, s, fields);
    final m = slot(modes, str(s['mode'], 'unknown'));
    addCounts(m, s, byMode);
    m['sessions'] = count(m['sessions']) + 1;
    for (final fish in rows(s['fish'])) {
      final name = str(fish['name']);
      final v = merged.putIfAbsent(
        name,
        () => {'name': name, 'rarity': null, 'count': 0, 'radiant': 0},
      );
      addCounts(v, fish, ['count', 'radiant']);
      if (qualities.indexOf(str(fish['rarity'])) >
          qualities.indexOf(str(v['rarity']))) {
        v['rarity'] = fish['rarity'];
      }
    }
  }
  summary['sessions'] = sessions.length;
  return {
    'summary': summary,
    'sessions': sessions,
    'fish': merged.values.toList()..sort(compareFish),
    'modes': modes,
  };
}

Json priceMap(Json catalog) {
  final out = <String, dynamic>{};
  for (final row in rows(catalog['items'])) {
    final prices = row['sellPrices'];
    if (row['category'] != 'aquatic' ||
        prices is! List ||
        ![1, 3].contains(prices.length) ||
        prices.any((v) => v is! num || v < 0)) {
      continue;
    }
    out[str(row['name'])] = {
      'stars': prices.length == 1
          ? [prices.first, prices.first, prices.first]
          : prices,
      'cook':
          row['cookingTags'] is List &&
          (row['cookingTags'] as List).contains('any_fish'),
      'quality': const {2: 'purple', 3: 'gold'}[row['quality']] ?? 'normal',
    };
  }
  return out;
}

Json assignPrices(Json days, Json all) {
  const aliases = {
    '赤红': '赤魟',
    '赤钉': '赤魟',
    '赤杠': '赤魟',
    '赤缸': '赤魟',
    '彩石鳑皱': '彩石鳑鲏',
    '彩石旁鲏': '彩石鳑鲏',
    '彩石螃鲏': '彩石鳑鲏',
    '彩石鎊鲏': '彩石鳑鲏',
    '黄金突额隆头鱼': '金黄突额隆头鱼',
    '云果的草鱼': '草鱼',
    '松球鱼': '松毬鱼',
    '红杉鱼': '红衫鱼',
    '翻车豚': '翻车鲀',
    '虎河豚': '虎河鲀',
  };
  const old = '魚鮭鯧銀紅皺黃藍龍帶雲紋', simplified = '鱼鲑鲳银红皱黄蓝龙带云纹';
  final out = <String, dynamic>{};
  for (final day in days.values) {
    for (final fish in rows(day['fish'])) {
      final name = str(fish['name']);
      final norm = all.containsKey(name)
          ? name
          : name
                .split('')
                .map((c) => old.contains(c) ? simplified[old.indexOf(c)] : c)
                .join();
      final key = aliases[norm] ?? norm;
      if (all.containsKey(key)) out[name] = {...obj(all[key]), 'name': key};
    }
  }
  return out;
}

Json insights(Json days, Json prices) {
  final dates = <String, dynamic>{}, calendar = <String, dynamic>{};
  days.forEach((day, value) {
    final hours = <String, dynamic>{};
    var covered = 0;
    final revenue = <num>[0, 0, 0];
    num radiantSale = 0;
    for (final s in rows(value['sessions'])) {
      final buckets = obj(s['hours']);
      if (buckets.isNotEmpty) covered++;
      buckets.forEach((h, p) => addPair(hours, h, p));
      final start = beijing(s['startedAt']), end = beijing(s['endedAt']);
      if (start == null || end == null) continue;
      final first = DateTime.utc(
        start.year,
        start.month,
        start.day,
        start.hour,
      );
      if (buckets.isEmpty ||
          end.isBefore(start) ||
          end.difference(first).inHours >= 24) {
        for (final d in [start, end]) {
          final item = slot(calendar, dayText(d));
          item['partial'] = true;
          slot(item, 'hours');
        }
        continue;
      }
      buckets.forEach((h, pair) {
        final at = first.add(Duration(hours: (int.parse(h) - start.hour) % 24));
        if (!at.isAfter(end)) {
          addPair(slot(slot(calendar, dayText(at)), 'hours'), h, pair);
        }
      });
    }
    for (final f in rows(value['fish'])) {
      final stars = obj(prices[f['name']])['stars'];
      if (stars is! List || stars.length != 3) continue;
      final c = count(f['count']), r = min(c, count(f['radiant']));
      radiantSale += (stars[2] as num) * r;
      for (var i = 0; i < 3; i++) {
        revenue[i] += (stars[i] as num) * (c - r);
      }
    }
    dates[day] = {
      'hours': hours,
      'covered': covered,
      'sessions': value['summary']['sessions'],
      'duration': value['summary']['duration_secs'],
      'revenue': revenue,
      'radiantSale': radiantSale,
    };
  });
  return {'prices': prices, 'dates': dates, 'calendar': calendar};
}

Json summarize(Json raw, Json priceTable) {
  if (raw['scope'] != 'fishing_stats' || obj(raw['days']).isEmpty) {
    throw const AppError('未读取到有效账本');
  }
  final days = <String, dynamic>{};
  final byDay = <String, List<Json>>{};
  final ids = <String>{};
  obj(raw['days']).forEach((day, value) {
    if (!_date.hasMatch(day)) return;
    final sessions = rows(value['sessions']);
    if (sessions.isEmpty) {
      final stats = obj(value['summary']);
      if (!stats.containsKey('catches')) {
        throw const AppError('账本字段发生变化，已保护原有历史');
      }
      final modes = <String, dynamic>{};
      obj(stats['by_mode']).forEach((k, v) {
        modes[redact(k, 32)] = counters(obj(v));
      });
      days[day] = {
        'summary': counters(stats),
        'fish': fishList(obj(value)),
        'sessions': [],
        'modes': modes,
      };
    }
    for (final (i, s) in sessions.indexed) {
      if (s['catches'] is! int || s['casts'] is! int) {
        throw const AppError('账本字段发生变化，暂停同步');
      }
      final id = sessionRef(s, day, i);
      if (!ids.add(id)) continue;
      final start = beijing(s['started_at']);
      byDay
          .putIfAbsent(start == null ? day : dayText(start), () => [])
          .add(cleanSession(s, id));
    }
  });
  byDay.forEach((date, sessions) {
    days[date] = aggregate(sessions);
  });
  if (days.isEmpty || days.length > 400) {
    throw const AppError('账本日期范围异常，已保留原报表');
  }
  final totals = counters({})..['active_days'] = days.length;
  for (final day in days.values) {
    addCounts(totals, day['summary'], fields);
  }
  final report = <String, dynamic>{
    'updatedAt': raw['updated_at'],
    'totals': totals,
    'days': days,
    'insights': insights(days, assignPrices(days, priceTable)),
  };
  report['version'] = sha256
      .convert(utf8.encode(jsonEncode(report)))
      .toString();
  return report;
}

Json readLocal(String path) =>
    obj(jsonDecode(File(path).readAsStringSync().replaceFirst('\uFEFF', '')));
String join(String root, String p) =>
    '$root${Platform.pathSeparator}${p.replaceAll('/', Platform.pathSeparator)}';

class Book {
  final String key, file, updated;
  final String label;
  final int days;
  final bool active;
  const Book(
    this.key,
    this.file,
    this.days,
    this.updated,
    this.active, {
    this.label = '',
  });
  String get name => label.isEmpty ? key : label;
  Book named(String n) => Book(key, file, days, updated, active, label: n);
  String get description => '${active ? '运行中 · ' : ''}$name · $days 天';
}

bool _ledgerFile(File file) {
  final name = file.path.toLowerCase();
  return name.endsWith('.json') &&
      !name.contains('.new-catches-backup-') &&
      !name.contains('.migrated-');
}

List<Book> books(String root) {
  final dir = Directory(join(root, 'config/fishing_stats'));
  if (!dir.existsSync()) return [];
  final byId = <String, Book>{};
  for (final f
      in dir.listSync(recursive: true, followLinks: false).whereType<File>()) {
    if (!_ledgerFile(f)) continue;
    try {
      final raw = readLocal(f.path), key = str(raw['account_key']);
      if (key.isEmpty || raw['scope'] != 'fishing_stats') continue;
      final days = obj(raw['days']);
      Json latest = {};
      for (final day in days.values) {
        for (final s in rows(day['sessions'])) {
          if (str(s['started_at']).compareTo(str(latest['started_at'])) > 0) {
            latest = s;
          }
        }
      }
      final v = Book(
        key,
        f.path,
        days.length,
        str(raw['updated_at']),
        latest['status'] == 'running',
      );
      if (!byId.containsKey(key) ||
          v.updated.compareTo(byId[key]!.updated) > 0) {
        byId[key] = v;
      }
    } catch (_) {
      continue;
    }
  }
  return byId.values.toList()..sort((a, b) {
    if (a.active != b.active) return a.active ? -1 : 1;
    final n = b.updated.compareTo(a.updated);
    return n == 0 ? b.days.compareTo(a.days) : n;
  });
}

// Keep isolate entry closures free of HTTP clients, platform handles and UI state.
Future<List<Book>> _bookIndex(String root) => Isolate.run(() => books(root));
Future<String> _fileStamp(String root) => Isolate.run(() => _stamp(root));
Future<Json> _parseReport(String root, String id, Json? data) =>
    Isolate.run(() => _reportFor(root, id, data));

class FoundSource {
  final String root;
  final int port;
  final List<Book> available;
  final bool online;
  const FoundSource(this.root, this.port, this.available, this.online);
}

Future<FoundSource> discover(
  DashboardApi api,
  List<String> candidates, {
  String? manual,
  int? preferred,
}) async {
  final roots = manual != null ? [manual] : candidates;
  final root = roots.firstWhere(
    (p) =>
        File(join(p, 'config/mxu-MaaPetit.json')).existsSync() ||
        Directory(join(p, 'config/fishing_stats')).existsSync(),
    orElse: () => '',
  );
  if (root.isEmpty) throw const AppError('未找到 MaaPetit，请选择含 config 目录的安装根目录');
  int hint = 12701;
  try {
    final raw = readLocal(join(root, 'config/mxu-MaaPetit.json'));
    hint = amount(obj(raw['settings'])['webServerPort']);
  } catch (_) {}
  final installed = await _bookIndex(root);
  final ports = {
    ?preferred,
    hint,
    for (int i = 12701; i <= 12708; i++) i,
  }.where((n) => n > 0 && n < 65536);
  final services = await Future.wait(
    ports.map((p) async {
      try {
        if ((await api.local(p, 'heartbeat', timeoutMs: 550))['ok'] != true) {
          return null;
        }
        final data = await api.local(p, 'fishing-stats');
        return obj(data['stats'])['scope'] == 'fishing_stats'
            ? (p, data)
            : null;
      } catch (_) {
        return null;
      }
    }),
  );
  int port = ports.first;
  int best = -1;
  List<Book> ledgers = [];
  for (final (p, data) in services.nonNulls) {
    final accounts = rows(data['accounts']);
    final list = <Book>[];
    for (final account in accounts) {
      final key = str(account['key']);
      if (key.isEmpty) continue;
      final match = installed.where((v) => v.key == key).firstOrNull;
      if (match == null && installed.isNotEmpty) continue;
      list.add(
        (match ??
                Book(
                  key,
                  '',
                  amount(account['days_count']),
                  str(account['updated_at']),
                  false,
                ))
            .named(str(account['label'])),
      );
    }
    if (list.length > best && list.isNotEmpty) {
      best = list.length;
      port = p;
      ledgers = list;
    }
  }
  if (ledgers.isEmpty) ledgers = installed;
  ledgers.sort((a, b) {
    if (a.active != b.active) return a.active ? -1 : 1;
    final cmp = b.updated.compareTo(a.updated);
    return cmp == 0 ? b.days.compareTo(a.days) : cmp;
  });
  if (ledgers.isEmpty) throw const AppError('尚未发现有效账本，请先完成一次钓鱼任务');
  return FoundSource(root, port, ledgers, best > 0);
}

String _stamp(String root) {
  final dir = Directory(join(root, 'config/fishing_stats'));
  if (!dir.existsSync()) return '';
  final stamps =
      dir
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where(_ledgerFile)
          .map((f) {
            final info = f.statSync();
            return '${f.path} ${info.modified.microsecondsSinceEpoch} ${info.size}';
          })
          .toList()
        ..sort();
  return stamps.join('|');
}

Json _reportFor(String root, String id, Json? fromLocal) {
  final all = books(root);
  final active = all.where((x) => x.active).toList();
  final owner = active.length > 1 ? null : all.firstOrNull?.key;
  final book = all.where((b) => b.key == id).firstOrNull;
  if (fromLocal == null && (book == null || book.file.isEmpty)) {
    throw const AppError('指定账本暂不可用');
  }
  final raw = fromLocal ?? readLocal(book!.file);
  if (raw['account_key'] != id) throw const AppError('账本不匹配，未覆盖历史数据');
  Json prices = {};
  try {
    prices = priceMap(
      readLocal(join(root, 'resource/data/material_prices.json')),
    );
  } catch (_) {}
  return {'report': summarize(raw, prices), 'owner': owner == id};
}

class Collector {
  final DashboardApi api;
  final Space space;
  final String root, account;
  int port;
  final void Function(String, bool) notify;
  Collector(
    this.api,
    this.space,
    this.root,
    this.account,
    this.port,
    this.notify,
  );
  Timer? _timer;
  StreamSubscription<FileSystemEvent>? _watch;
  bool _busy = false, _dirty = false;
  bool _cancelled = false;
  DateTime? _lastReport, _lastSend;
  String _version = '', _published = '', _lastLive = '';
  bool _owner = false, _wasOnline = false;
  Json? _report;
  int _failures = 0;

  void stop() {
    _cancelled = true;
    _timer?.cancel();
    api.cancelUpload(space.id);
    unawaited(_watch?.cancel());
    _watch = null;
  }

  void start() {
    _watchLedger();
    unawaited(_step());
  }

  void _watchLedger() {
    if (_cancelled || _watch != null) return;
    final directory = Directory(join(root, 'config/fishing_stats'));
    try {
      if (!directory.existsSync()) return;
      _watch = directory
          .watch(recursive: true)
          .listen(
            (event) {
              final moved = event is FileSystemMoveEvent
                  ? event.destination
                  : null;
              if (event.path.toLowerCase().endsWith('.json') ||
                  (moved?.toLowerCase().endsWith('.json') ?? false)) {
                refresh();
              }
            },
            onError: (Object _) {
              _watch = null;
            },
            onDone: () {
              _watch = null;
            },
            cancelOnError: true,
          );
    } on Exception {
      // Some mounted filesystems lack change events. The timed check remains.
      _watch = null;
    }
  }

  void refresh() {
    if (_cancelled || _dirty) return;
    _dirty = true;
    if (_busy || _failures > 0) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 100), _step);
  }

  void reconnect() {
    if (_cancelled) return;
    api.cancelUpload(space.id);
    _failures = 0;
    _lastSend = null;
    _dirty = true;
    _timer?.cancel();
    if (!_busy) _timer = Timer(const Duration(milliseconds: 100), _step);
  }

  Future<void> _step() async {
    if (_cancelled || _busy) return;
    _busy = true;
    final event = _dirty;
    _dirty = false;
    final started = DateTime.now();
    try {
      if (_watch == null) _watchLedger();
      Json? logs;
      try {
        logs = await api.local(port, 'logs', timeoutMs: 1600);
      } catch (_) {}
      if (logs == null &&
          (_wasOnline ||
              _lastReport == null ||
              started.difference(_lastReport!).inSeconds >= 12)) {
        try {
          final found = await discover(
            api,
            [root],
            manual: root,
            preferred: port,
          );
          if (found.online && found.available.any((b) => b.key == account)) {
            port = found.port;
            logs = await api.local(port, 'logs');
          }
        } catch (_) {}
      }
      final online = logs != null;
      bool? running;
      if (online) {
        try {
          final instances = obj(
            (await api.local(port, 'maa/state'))['instances'],
          );
          running = instances.values.any(
            (row) => obj(row)['is_running'] == true,
          );
        } catch (_) {}
      }
      if (_cancelled) return;
      final folder = root, selected = account;
      final stamp = await _fileStamp(folder);
      if (event ||
          _lastReport == null ||
          _wasOnline != online ||
          stamp != _version ||
          started.difference(_lastReport!).inSeconds >= 6) {
        Json? raw;
        if (online) {
          final reply = await api.local(
            port,
            'fishing-stats',
            account: account,
            timeoutMs: 4600,
          );
          if (reply['selected_key'] != account) {
            throw const AppError('MaaPetit 返回了其他账本');
          }
          raw = obj(reply['stats']);
        }
        final checked = await _parseReport(folder, selected, raw);
        _owner = checked['owner'] == true;
        _report = obj(checked['report']);
        _lastReport = started;
        _wasOnline = online;
        _version = stamp;
      }
      final live = <String, dynamic>{
        'online': online,
        'running': online
            ? (_owner && running == true && ledgerFishing(_report))
            : null,
        'logs': logs == null
            ? null
            : _owner
            ? publicLogs(logs)
            : [],
      };
      final mark = sha256.convert(utf8.encode(jsonEncode(live))).toString();
      final sendReport = _report != null && _report!['version'] != _published;
      if (_cancelled) return;
      if (_failures > 0 ||
          sendReport ||
          mark != _lastLive ||
          _lastSend == null ||
          started.difference(_lastSend!).inSeconds >= 6) {
        if (sendReport) live['report'] = _report;
        _published = await api.upload(space, live);
        if (sendReport && _published != _report!['version']) {
          throw const AppError('服务器暂未确认报表版本');
        }
        _lastSend = started;
        _lastLive = mark;
        if (!_cancelled) {
          notify(
            '${!online
                ? "离线账本 · 等待重连"
                : _owner
                ? "同步正常"
                : "仅同步历史账本"}  ·  ${timeText(started.millisecondsSinceEpoch)}',
            false,
          );
        }
      }
      _failures = 0;
    } catch (e) {
      if (_cancelled) return;
      if (e is AppError && [401, 403].contains(e.code)) {
        stop();
        notify('上报授权失效，请重新验证', true);
        return;
      }
      _failures++;
      notify('${friendly(e)} · 正在自动重连（第 $_failures 次）', false);
    } finally {
      _busy = false;
    }
    if (!_cancelled) {
      final ms = _failures > 0
          ? min(5000, 500 * _failures)
          : _dirty
          ? 100
          : max(120, 1000 - DateTime.now().difference(started).inMilliseconds);
      _timer = Timer(Duration(milliseconds: ms), _step);
    }
  }
}
