import 'dart:convert';
import 'dart:math';

typedef Json = Map<String, dynamic>;
const appName = 'V1ewMaaPetit';
const maaGithub = 'https://github.com/architect9331/MaaPetit';
const appVersion = '2.2.7';
const buildNumber = 18;
const androidVersion = '2.2.6';
const androidBuild = 17;
// No account or remote service is bundled with a community build.
const defaultSite = String.fromEnvironment('VMP_SITE', defaultValue:'http://127.0.0.1:8787');
const sourceRepository = String.fromEnvironment('VMP_SOURCE_URL', defaultValue:'https://github.com/KwoskySu/V1ewMaaPetit');
const pondMode = 'inland_lake';
const pondLabel = '鱼塘河钓';
const pondOptions = {
  'patrol_profile': {'line_contour_2d': '白线巡塘'},
  'route_end_mode': {'turnaround': '终点折返', 'stop': '终点停止'},
  'target_quality': {
    'all': '全部鱼影',
    'gold_priority': '金边优先',
    'gold_only': '仅钓金边',
  },
};
String pondStrategy(Json row) => row['mode'] != pondMode
    ? ''
    : pondOptions.entries
          .map((e) => e.value[row[e.key]])
          .whereType<String>()
          .join(' · ');

const modeNames = {
  pondMode: pondLabel,
  'fixed': '定点钓鱼',
  'coastal': '海岸巡逻',
  'bazaar': '星空街市',
  'bazaar_bridge': '星空街市',
  'assist': '常驻辅助',
};
const states = {
  'running': '进行中',
  'completed': '已完成',
  'cancelled': '已取消',
  'aborted': '已中止',
  'failed': '失败',
  'interrupted': '已中断',
  'stopped': '已停止',
};
const qualityNames = {
  'radiant': '焕彩',
  'gold': '金色',
  'purple': '紫色',
  'normal': '常规',
};
const logLevels = {
  'info': '信息',
  'success': '成功',
  'error': '错误',
  'warning': '警告',
  'focus': '任务',
  'agent': 'Agent',
  'debug': '调试',
  'system': '系统',
};

Json obj(dynamic v) => v is Json
    ? v
    : v is Map
    ? Map<String, dynamic>.from(v)
    : {};
List<Json> rows(dynamic v) =>
    v is List ? v.whereType<Map>().map(obj).toList() : [];
int amount(dynamic v) => v is num && v.isFinite ? v.toInt() : 0;
double number(dynamic v) => v is num && v.isFinite ? v.toDouble() : 0;
String str(dynamic v, [String or = '']) =>
    v is String && v.trim().isNotEmpty ? v.trim() : or;
String numText(dynamic value) {
  if (value == null) return '—';
  return amount(value).toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
}

String digits(int n) => n.toString().padLeft(2, '0');
String percent(num n, num total) =>
    total == 0 ? '—' : '${(100 * n / total).toStringAsFixed(1)}%';
String rate(num? n) =>
    n == null ? '—' : n.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
double? hourly(Json r) => amount(r['duration_secs']) == 0
    ? null
    : amount(r['catches']) * 3600 / amount(r['duration_secs']);
String durationText(dynamic input) {
  if (input == null || amount(input) < 0) return '—';
  final s = amount(input);
  if (s < 60) return '$s 秒';
  if (s < 3600) return '${s ~/ 60} 分 ${s % 60} 秒';
  return '${s ~/ 3600} 小时 ${s ~/ 60 % 60} 分';
}

String shortDuration(dynamic input) {
  if (input == null || amount(input) < 0) return '—';
  final s = amount(input);
  return s >= 3600
      ? '${s ~/ 3600}时${digits(s ~/ 60 % 60)}分'
      : s >= 60
      ? '${s ~/ 60}分${s % 60}秒'
      : '$s秒';
}

DateTime? beijing(dynamic input) {
  if (input == null) return null;
  final stamp = input is int
      ? DateTime.fromMillisecondsSinceEpoch(input, isUtc: true)
      : DateTime.tryParse(input.toString());
  if (stamp == null) return null;
  if (!stamp.isUtc) {
    return DateTime.utc(
      stamp.year,
      stamp.month,
      stamp.day,
      stamp.hour,
      stamp.minute,
      stamp.second,
      stamp.millisecond,
    );
  }
  return stamp.add(const Duration(hours: 8));
}

String dayText(DateTime stamp) =>
    '${stamp.year}-${digits(stamp.month)}-${digits(stamp.day)}';
String chinaToday() =>
    dayText(DateTime.now().toUtc().add(const Duration(hours: 8)));
String shiftDay(String day, int delta) =>
    dayText(DateTime.parse('${day}T00:00:00Z').add(Duration(days: delta)));
String timeText(dynamic input, {bool withDay = false}) {
  final d = beijing(input);
  if (d == null) return '—';
  return '${withDay ? '${digits(d.month)}/${digits(d.day)} ' : ''}${digits(d.hour)}:${digits(d.minute)}:${digits(d.second)}';
}

String mode(dynamic v) => modeNames[v] ?? str(v, '未知模式');
String rarity(Json item) =>
    item['radiant'] == true || amount(item['radiant']) > 0
    ? 'radiant'
    : ['purple', 'gold'].contains(item['rarity'])
    ? item['rarity']
    : 'normal';
String rareName(Json d) => d['lastFishRadiant'] == true
    ? '焕彩'
    : qualityNames[d['lastFishRarity']] ?? '';
String fishName(Json d) => [
  if (['金色', '紫色', '焕彩'].contains(rareName(d))) rareName(d),
  str(d['lastFish'], '暂无上鱼'),
].join('·');
const fishingModes = {'fixed', 'coastal', 'bazaar', 'bazaar_bridge', pondMode};
const finishedStates = {
  'completed',
  'stopped',
  'cancelled',
  'aborted',
  'failed',
  'interrupted',
};

bool isFishing(Json data) {
  if (data['online'] != true || data['running'] != true) return false;
  if (data['mode'] == 'assist') return false;
  // New servers distinguish the fishing ledger from process-wide activity.
  // Legacy status responses do not have the taskStatus field.
  if (!data.containsKey('taskStatus')) return true;
  return fishingModes.contains(data['mode']) && data['taskStatus'] == 'running';
}

String runState(Json d) => d['connectionLabel'] is String
    ? d['connectionLabel'] as String
    : d.isEmpty
    ? '连接中'
    : d['online'] != true
    ? '离线'
    : isFishing(d)
    ? '挂机中'
    : '待机中';
String uid() {
  final random = Random.secure();
  return base64UrlEncode(
    List.generate(16, (_) => random.nextInt(256)),
  ).replaceAll('=', '');
}

String accessTime(String text, int? expiry, int now) {
  if (expiry == null) {
    return (text.isEmpty ? '长期有效' : text).replaceAll('{剩余}', '长期有效');
  }
  if (now >= expiry) return '已到期';
  final seconds = ((expiry - now) + 999) ~/ 1000;
  final days = seconds ~/ 86400;
  final remaining =
      '${days > 0 ? "$days 天 " : ""}${digits(seconds ~/ 3600 % 24)}:${digits(seconds ~/ 60 % 60)}:${digits(seconds % 60)}';
  return text.contains('{剩余}')
      ? text.replaceAll('{剩余}', remaining)
      : '${text.isEmpty ? "" : "$text · "}剩余 $remaining';
}

class ClientRelease {
  final String version, notes, digest, file, origin;
  final int bytes, build;
  ClientRelease._(
    this.version,
    this.notes,
    this.digest,
    this.file,
    this.origin,
    this.bytes,
    this.build,
  );
  factory ClientRelease.read(Json data, {required bool windows, String site=defaultSite}) {
    final url=Uri.parse(site);
    if(url.host.isEmpty || url.userInfo.isNotEmpty || url.hasFragment || url.hasQuery ||
       (url.scheme!='https' && !(url.scheme=='http' && url.host=='127.0.0.1'))){
      throw const FormatException('更新地址无效');
    }
    final item = obj(data[windows ? 'windows' : 'android']);
    final version = str(item['version']), digest = str(item['sha256']);
    final filename = windows ? 'V1ewMaaPetit.exe' : 'V1ewMaaPetit.apk';
    if (!RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$').hasMatch(version) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        amount(item['bytes']) <= 0 ||
        item['filename'] != filename ||
        item['url'] != '/fishing/downloads/$filename') {
      throw const FormatException('版本信息无效');
    }
    return ClientRelease._(
      version,
      str(item['releaseNotes']),
      digest,
      filename,
      url.origin,
      amount(item['bytes']),
      amount(item['build']),
    );
  }
  String get link =>
      '$origin/fishing/downloads/$file?v=${digest.substring(0, 20)}';
  bool get newer {
    final latest = version.split('.').map(int.parse).toList();
    final android = file.endsWith('.apk');
    final here = (android ? androidVersion : appVersion)
        .split('.')
        .map(int.parse)
        .toList();
    for (int i = 0; i < 3; i++) {
      if (latest[i] != here[i]) return latest[i] > here[i];
    }
    return build > (android ? androidBuild : buildNumber);
  }
}

class Space {
  final String id,
      site,
      token,
      keyId,
      label,
      alias,
      clientToken,
      keyType,
      timeText;
  final int? expiresAt;
  final int clockOffset;
  final bool canView, canSync;
  const Space({
    required this.id,
    required this.site,
    required this.token,
    required this.keyId,
    required this.label,
    this.alias = '',
    this.clientToken = '',
    this.keyType = 'regular',
    this.timeText = '',
    this.expiresAt,
    this.clockOffset = 0,
    this.canView = true,
    this.canSync = false,
  });
  factory Space.fromJson(Json d) => Space(
    id: str(d['id'], uid()),
    site: str(d['site'], defaultSite),
    token: str(d['token'], str(d['secret'])),
    label: str(d['label'], '未命名空间'),
    alias: str(d['alias']),
    clientToken: str(d['clientToken']),
    keyType: str(d['keyType'], 'unknown'),
    timeText: str(d['timeText']),
    expiresAt: d['expiresAt'] is int ? d['expiresAt'] as int : null,
    clockOffset: d['serverTime'] is int
        ? amount(d['serverTime']) - DateTime.now().millisecondsSinceEpoch
        : amount(d['clockOffset']),
    keyId: str(d['keyId']),
    canView: d['canView'] != false,
    canSync: d['canSync'] == true,
  );
  String get title => alias.isEmpty ? label : alias;
  String get rights => canView ? (canSync ? '查看 · 上报' : '仅查看') : '仅上报';
  Json encode({bool windows = false}) => {
    'id': id,
    'site': site,
    if (windows) 'secret': token else 'token': token,
    'keyId': keyId,
    'label': label,
    'alias': alias,
    if (clientToken.isNotEmpty) 'clientToken': clientToken,
    'keyType': keyType,
    'timeText': timeText,
    'expiresAt': expiresAt,
    'clockOffset': clockOffset,
    'canView': canView,
    'canSync': canSync,
  };
}

class Scope {
  final Json report;
  final String day, today;
  final Json? session;
  Scope(this.report, this.day, this.today, {this.session});
  Json get daily => obj(report['daily']);
  Json get totals => obj(report['totals']);
  Json get summary => session ?? obj(daily['summary']);
  Json get latest => obj(report['latestSession']);
  List<Json> get fish => rows((session ?? daily)['fish']);
  List<Json> get sessions => rows(daily['sessions']);
  Json get prices => obj(obj(report['insights'])['prices']);
  List<Json> get days => rows(report['days']);
  bool get pondOnly => report['filterMode'] == pondMode;
  String get periodText => day == 'all'
      ? '全部记录'
      : day == 'week'
      ? '近 7 日'
      : day == today
      ? '今日'
      : day;
  String get name => session != null
      ? '${mode(session!['mode'])} · ${timeText(session!['startedAt'], withDay: true)}'
      : pondOnly
      ? '$pondLabel · $periodText'
      : periodText;
  int? get pondCatches {
    if (session != null) return session!['mode'] == pondMode ? catches : null;
    final pond = obj(obj(daily['modes'])[pondMode]);
    return pond.containsKey('catches') ? amount(pond['catches']) : null;
  }

  int get catches => amount(summary['catches']);
  int get casts => amount(summary['casts']);
  int get seconds => amount(summary['duration_secs']);
  int get count => session != null ? 1 : amount(summary['sessions']);
  double? get efficiency => hourly(summary);
  String get success => percent(catches, casts);
  List<int?> get week {
    final map = {for (final d in days) d['day']: amount(d['catches'])};
    return List.generate(7, (i) => map[shiftDay(today, i - 6)]);
  }

  List<Hour?> get hours {
    final result = List<Hour?>.filled(24, null);
    void merge(Json slots) {
      slots.forEach((key, v) {
        final i = int.tryParse(key);
        if (i == null || i < 0 || i >= 24 || v is! List || v.length < 2) return;
        result[i] = Hour(
          (result[i]?.count ?? 0) + amount(v.first),
          (result[i]?.seconds ?? 0) + amount(v[1]),
        );
      });
    }

    if (session != null) {
      merge(obj(session!['hours']));
    } else {
      final first = shiftDay(today, -6);
      obj(obj(report['insights'])['dates']).forEach((date, value) {
        if (day == 'all' ||
            day == date ||
            (day == 'week' &&
                date.compareTo(first) >= 0 &&
                date.compareTo(today) <= 0)) {
          merge(obj(obj(value)['hours']));
        }
      });
    }
    return result;
  }

  List<List<int?>> get heat {
    final calendar = obj(obj(report['insights'])['calendar']);
    return List.generate(7, (i) {
      final slots = obj(obj(calendar[shiftDay(today, i - 6)])['hours']);
      return List.generate(24, (h) {
        final pair = slots['$h'];
        return pair is List && pair.isNotEmpty ? amount(pair.first) : null;
      });
    });
  }

  String get digest => [
    '【星布谷地 · $name】',
    if (session != null && pondStrategy(session!).isNotEmpty)
      pondStrategy(session!),
    '上鱼 ${numText(catches)} 尾  ·  抛竿 ${numText(casts)} 次  ·  上鱼率 $success',
    '效率 ${rate(efficiency)} 尾/小时  ·  ${durationText(seconds)}',
    '焕彩 ${amount(summary['radiant_catches'])}  ·  金色 ${amount(summary['gold_rarity_catches'])}  ·  紫色 ${amount(summary['purple_catches'])}',
    if (fish.isNotEmpty)
      '鱼种 ${fish.take(5).map((r) => "${r['name']} × ${r['count']}").join('、')}',
  ].join('\n');
}

class Hour {
  final int count, seconds;
  const Hour(this.count, this.seconds);
  double? get rate => seconds == 0 ? null : count * 3600 / seconds;
}

class Profit {
  final List<Json> items = [];
  int priced = 0, kept = 0, unpriced = 0, pots = 0;
  double direct = 0, gain = 0;
  double get soup => direct + gain;
  static const defaults = <String, dynamic>{
    'one': 65,
    'two': 30,
    'three': 5,
    'multiplier': 1.2,
    'cookAll': false,
    'sellRadiant': false,
  };
  Profit(Scope scope, Json options) {
    final config = {...defaults, ...options};
    final weights = [
      'one',
      'two',
      'three',
    ].map((k) => number(config[k])).toList();
    final total = weights.reduce((a, b) => a + b);
    final prices = scope.prices;
    double base = 0, lowest = double.infinity;
    int kitchen = 0;
    final byName = <String, Json>{};
    for (final f in scope.fish) {
      final name = str(f['name']);
      final price = obj(prices[name]);
      final raw = price['stars'];
      final count = amount(f['count']);
      final radiant = min(count, amount(f['radiant']));
      final sold = config['sellRadiant'] == true ? radiant : 0;
      final normal = count - radiant;
      kept += radiant - sold;
      if (raw is! List || raw.length != 3 || normal + sold == 0 || total <= 0) {
        continue;
      }
      double unit = 0;
      for (int i = 0; i < 3; i++) {
        unit += number(raw[i]) * weights[i];
      }
      unit /= total;
      final value = unit * normal + sold * number(raw[2]);
      direct += value;
      priced += normal + sold;
      if (normal > 0 &&
          price['cook'] == true &&
          (price['quality'] == 'normal' || config['cookAll'] == true)) {
        kitchen += normal;
        base += unit * normal;
        lowest = min(lowest, unit);
      }
      final id = str(price['name'], name);
      final entry = byName.putIfAbsent(
        id,
        () => {'name': id, 'rarity': price['quality']},
      );
      entry['value'] = number(entry['value']) + value;
      entry['count'] = amount(entry['count']) + normal + sold;
    }
    if (kitchen.isOdd) base -= lowest;
    pots = kitchen ~/ 2;
    gain = base * (number(config['multiplier']) - 1);
    unpriced = max(0, scope.catches - priced - kept);
    items.addAll(byName.values);
    items.sort((a, b) => number(b['value']).compareTo(number(a['value'])));
  }
}
