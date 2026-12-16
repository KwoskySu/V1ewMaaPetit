import 'guide.dart';
import 'model.dart';

const noticeFields = <String, String>{
  'state': '运行状态',
  'task': '本次上鱼',
  'taskRate': '每小时效率',
  'fish': '最近上鱼',
  'duration': '任务时长',
  'total': '累计渔获',
  'gap': '上鱼间隔',
  'cast': '最近竿数',
  'direct': '直卖估价',
  'soup': '鱼汤估价',
  'mode': '钓鱼模式',
  'pondToday': '今日鱼塘',
  'time': '同步时间',
};

const demoStatus = <String, dynamic>{
  'online': true,
  'running': true,
  'mode': 'coastal',
  'todayCatches': 238,
  'todayPondCatches': 19,
  'taskCatches': 93,
  'taskCatchesPerHour': 28.5,
  'totalCatches': 4821,
  'catchesPerHour': 72.6,
  'lastFish': '金球鲀',
  'lastFishRarity': 'gold',
  'lastCastNo': 247,
  'durationSecs': 11764,
  'secondsSinceLastCatch': 32,
  'estimatedIncomeDirect': 51860,
  'estimatedIncomeSoup': 55910,
};

Json noticeFish(Json data) {
  final name = str(data['lastFish']);
  final quality = data['lastFishRadiant'] == true
      ? 'radiant'
      : str(data['lastFishRarity'], 'normal');
  return {
    'fishName': name,
    'fishIndex': guideNames.indexOf(name),
    'quality': qualityNames.containsKey(quality) ? quality : 'normal',
    'fishCaption': name.isEmpty ? '' : fishName(data),
  };
}

// Older servers only supplied today's total and a mixed-scope rate. Missing
// session data must stay unknown, never be relabelled as this run.
String _taskCount(Json data) =>
    data['taskCatches'] == null ? '—' : '${numText(data['taskCatches'])} 尾';
String _pondCount(Json data) => data['todayPondCatches'] == null
    ? '—'
    : '${numText(data['todayPondCatches'])} 尾';
String _taskRate(Json data) => data['taskCatchesPerHour'] == null
    ? '—'
    : '${rate(data['taskCatchesPerHour'])} 尾/时';

Json noticeSpace(String name, Json data, String? error, String handle) => {
  'name': name.charactersSafe(12),
  'handle': handle,
  'state': error == null ? runState(data) : '重连中',
  'task': _taskCount(data),
  'taskRate': _taskRate(data),
  ...noticeFish(data),
};

class NoticeOptions {
  static const miniDefault = ['task', 'taskRate', 'fish'];
  static const moreDefault = ['state', 'taskRate', 'fish', 'duration'];
  static const _legacyDetails = [
    'duration',
    'total',
    'gap',
    'cast',
    'direct',
    'soup',
  ];
  final List<String> compact;
  final List<String> details;
  final bool multi, showName, realtime;
  final int interval;
  String get refreshLabel => realtime ? '全账号实时监听' : '每 $interval 秒刷新';
  final Set<String> alerts;
  final String title;
  const NoticeOptions({
    this.compact = miniDefault,
    this.details = moreDefault,
    this.multi = true,
    this.showName = true,
    this.realtime = true,
    this.interval = 10,
    this.alerts = const {
      'gold',
      'radiant',
      'offline',
      'error',
      'completed',
      'ended',
    },
    this.title = '',
  });
  factory NoticeOptions.read(Json d) {
    List<String> fields(String key, List<String> fallback, int cap) {
      final raw = d[key];
      if (raw is! List) return fallback;
      final chosen = raw
          .whereType<String>()
          .map(
            (field) => switch (field) {
              'today' => 'task',
              'rate' => 'taskRate',
              _ => field,
            },
          )
          .where(noticeFields.containsKey)
          .toSet()
          .take(cap)
          .toList();
      return chosen.isEmpty && key == 'compact' ? fallback : chosen;
    }

    final details = fields('details', moreDefault, 8);
    final alerts = d['alerts'] is List
        ? (d['alerts'] as List).whereType<String>().toSet()
        : {...const NoticeOptions().alerts};
    // Opt in existing monitors once, preserving a deliberately muted setup.
    if (d['alertsVersion'] == null && alerts.isNotEmpty) {
      alerts.addAll({'completed', 'ended'});
    }
    // Only migrate the exact pre-2.1.2 preset. Once edited on the new build,
    // a deliberate choice of the old six fields must survive future loads.
    final previousDefault =
        d['detailsVersion'] == null &&
        details.length == _legacyDetails.length &&
        details.indexed.every((e) => e.$2 == _legacyDetails[e.$1]);
    return NoticeOptions(
      compact: fields('compact', miniDefault, 3),
      details: previousDefault ? moreDefault : details,
      multi: d['multi'] != false,
      showName: d['showName'] != false,
      realtime: d['realtime'] != false,
      interval: [5, 10, 15, 30, 60].contains(d['interval'])
          ? amount(d['interval'])
          : 10,
      alerts: alerts,
      title: str(d['title']).charactersSafe(18),
    );
  }
  Json toJson() => {
    'compact': compact,
    'detailsVersion': 3,
    'details': details,
    'multi': multi,
    'showName': showName,
    'realtime': realtime,
    'interval': interval,
    'alertsVersion': 2,
    'alerts': alerts.toList(),
    'title': title,
  };
  String field(String code, Json d) {
    final fish = fishName(d);
    return switch (code) {
      'state' => runState(d),
      'task' => '本次任务 ${_taskCount(d)}',
      'taskRate' => _taskRate(d),
      'fish' => fish,
      'duration' => '时长 ${shortDuration(d['durationSecs'])}',
      'total' => '累计 ${numText(d['totalCatches'])} 尾',
      'gap' => '距上鱼 ${shortDuration(d['secondsSinceLastCatch'])}',
      'cast' =>
        d['lastCastNo'] == null ? '暂无竿数' : '第 ${numText(d['lastCastNo'])} 竿',
      'direct' => '直卖 ${numText(d['estimatedIncomeDirect'])}',
      'soup' => '鱼汤 ${numText(d['estimatedIncomeSoup'])}',
      'mode' => mode(d['mode']),
      'pondToday' => '今日鱼塘 ${_pondCount(d)}',
      'time' => '同步 ${timeText(d['syncedAt'])}',
      _ => '',
    };
  }

  // Compact labels fit in the Android notification template. The complete
  // text is retained in extras for accessibility and platform fallbacks.
  String cardField(String code, Json data) {
    final cell = metric(code, data);
    final value = str(cell['value']).replaceAll(' ', '');
    return switch (code) {
      'state' || 'mode' || 'cast' || 'taskRate' || 'duration' => value,
      'fish' => data['lastFishRadiant'] == true ? '✦$value' : value,
      'time' => value.length == 8 ? value.substring(0, 5) : value,
      _ => '${cell['label']}$value',
    };
  }

  Json metric(String code, Json d) {
    final value = switch (code) {
      'state' => ('运行状态', runState(d)),
      'task' => ('本次', _taskCount(d)),
      'taskRate' => ('本次效率', _taskRate(d)),
      'fish' => ('最近上鱼', str(d['lastFish'], '暂无')),
      'duration' => ('任务时长', shortDuration(d['durationSecs'])),
      'total' => ('累计', '${numText(d['totalCatches'])} 尾'),
      'gap' => ('间隔', shortDuration(d['secondsSinceLastCatch'])),
      'cast' => (
        '竿数',
        d['lastCastNo'] == null ? '—' : '第 ${numText(d['lastCastNo'])} 竿',
      ),
      'direct' => ('直卖', numText(d['estimatedIncomeDirect'])),
      'soup' => ('鱼汤', numText(d['estimatedIncomeSoup'])),
      'mode' => ('模式', mode(d['mode'])),
      'pondToday' => ('今日鱼塘', _pondCount(d)),
      'time' => ('同步', timeText(d['syncedAt'])),
      _ => ('', ''),
    };
    return {'code': code, 'label': value.$1, 'value': value.$2};
  }

  Json render(
    String name,
    Json data, {
    String? error,
    List<Json> others = const [],
    int position = 1,
    int total = 1,
  }) {
    final prefix = title.isNotEmpty
        ? title
        : showName
        ? name.charactersSafe(12)
        : multi && total > 1
        ? '空间 $position'
        : appName;
    if (error != null && data.isNotEmpty) {
      data = {...data, 'connectionLabel': '重连中'};
    }
    final state = error == null ? runState(data) : '重连中';
    final heading = '$prefix · $state';
    final line = data.isEmpty
        ? error ?? '正在获取渔获数据'
        : compact.map((key) => field(key, data)).join('  ·  ');
    final summaryKeys = compact
        .where((code) => !details.contains(code))
        .toList();
    final expandedLine = data.isEmpty
        ? line
        : summaryKeys.map((key) => field(key, data)).join('  ·  ');
    final lines = <String>[if (expandedLine.isNotEmpty) expandedLine];
    if (data.isNotEmpty) {
      for (int i = 0; i < details.length; i += 2) {
        lines.add(
          details.skip(i).take(2).map((key) => field(key, data)).join('  ·  '),
        );
      }
    }
    final companions = multi ? others.take(2).toList() : <Json>[];
    for (final row in companions) {
      lines.add(
        '${row['name']} · ${row['state']} · 本次 ${row['task']} · ${row['taskRate']}',
      );
    }
    if (multi && total > 3) lines.add('另有 ${total - 3} 个空间，点「切换秘钥」查看');
    return {
      'title': heading,
      'brief': line,
      'expandedLine': expandedLine,
      'showExpandedState': data.isEmpty || !details.contains('state'),
      'cardLine': data.isEmpty || compact.length < 3
          ? line
          : compact.map((key) => cardField(key, data)).join(' · '),
      'body': lines.join('\n'),
      'heading': prefix,
      'state': state,
      'position': multi && total > 1 ? '$position/$total' : '',
      ...noticeFish(data),
      'details': [
        if (data.isNotEmpty)
          for (final key in details) metric(key, data),
      ],
      'spaces': companions,
    };
  }
}

extension ShortString on String {
  String charactersSafe(int length) => runes.length <= length
      ? this
      : '${String.fromCharCodes(runes.take(length - 1))}…';
}

// Each account has its own task lifecycle. HTTP status and snapshots can
// deliver the same end in either order. Only a ledger event can finish a run.
class _TaskAlerts {
  String active = '';
  final finished = <String>{};
  int? startedMonitoring;

  String identity(dynamic mode, dynamic started, dynamic id) {
    final ref = str(started, str(id));
    if (ref.isEmpty || !fishingModes.contains(mode)) return '';
    return '$mode/$ref';
  }

  String? observe(Json data, NoticeOptions options) {
    final now = amount(data['serverTime']);
    final first = startedMonitoring == null;
    startedMonitoring ??= now;
    final current = identity(
      data['mode'],
      data['taskStartedAt'],
      data['taskId'],
    );
    final wasActive = active;
    if (isFishing(data) && current.isNotEmpty) active = current;
    final completed =
        finishedStates.contains(data['taskStatus']) && current.isNotEmpty
        ? <String, dynamic>{
            'id': data['taskId'],
            'mode': data['mode'],
            'status': data['taskStatus'],
            'startedAt': data['taskStartedAt'],
            'endedAt': data['taskEndedAt'],
            'durationSecs': data['durationSecs'],
            'catches': data['taskCatches'],
            'reason': data['taskStopReason'],
          }
        : obj(data['lastFinishedTask']);
    final key = identity(
      completed['mode'],
      completed['startedAt'],
      completed['id'],
    );
    final status = str(completed['status']);
    if (key.isEmpty ||
        !finishedStates.contains(status) ||
        finished.contains(key)) {
      return null;
    }
    if (!first && data['syncState'] == 'stale') return null;
    if (active == key) active = '';
    finished.add(key);
    if (finished.length > 24) finished.remove(finished.first);
    // Ignore history on initial login or a full ledger resync. For a short
    // task between polls, require its end to fall after monitoring began.
    final end = beijing(completed['endedAt']);
    final began = beijing(startedMonitoring);
    final recent =
        end != null &&
        began != null &&
        startedMonitoring! > 0 &&
        !end.isBefore(began) &&
        now > 0 &&
        end.difference(beijing(now)!).inSeconds <= 10;
    if (first || (key != wasActive && !recent)) return null;
    final done = status == 'completed';
    if (!options.alerts.contains(done ? 'completed' : 'ended')) return null;
    final reason = str(completed['reason']);
    final fallback = {
      'failed': '任务失败',
      'interrupted': '任务中断',
      'aborted': '任务中止',
      'cancelled': '已取消',
      'stopped': '已停止',
    }[status];
    return [
      done ? '钓鱼任务已完成' : '钓鱼任务已结束',
      mode(completed['mode']),
      ?(reason.isNotEmpty && reason != '任务已结束' ? reason : fallback),
      if (completed['catches'] != null) '${numText(completed['catches'])} 尾',
      if (completed['durationSecs'] != null)
        shortDuration(completed['durationSecs']),
    ].join(' · ');
  }
}

class AlertTracker {
  final _old = <String, Json>{};
  final _tasks = <String, _TaskAlerts>{};
  final _networkLost = <String, int>{};
  final _lastAlert = <String, int>{};
  final Stopwatch _uptime = Stopwatch()..start();
  void forget(String id) {
    _old.remove(id);
    _tasks.remove(id);
    _networkLost.remove(id);
    _lastAlert.remove(id);
  }

  void retain(Set<String> ids) {
    _old.removeWhere((k, _) => !ids.contains(k));
    _tasks.removeWhere((k, _) => !ids.contains(k));
    _networkLost.removeWhere((k, _) => !ids.contains(k));
    _lastAlert.removeWhere((k, _) => !ids.contains(k));
  }

  List<String> update(
    String id,
    Json? data,
    NoticeOptions options, {
    int? elapsedMs,
  }) {
    final result = <String>[];
    final now = elapsedMs ?? _uptime.elapsedMilliseconds;
    bool canWarn() =>
        options.alerts.contains('offline') &&
        (!_lastAlert.containsKey(id) || now - _lastAlert[id]! >= 120000);
    if (data == null) {
      final since = _networkLost.putIfAbsent(id, () => now);
      if (since >= 0 && now - since >= 30000 && canWarn()) {
        _lastAlert[id] = now;
        _networkLost[id] = -1;
        result.add('暂时无法连接看板，正在重试');
      }
      return result;
    }
    _networkLost.remove(id);
    final before = _old[id];
    // The feed already rejects out-of-order server snapshots. Offline
    // confirmation and cooldowns use the local monotonic clock.
    final endMessage = _tasks
        .putIfAbsent(id, _TaskAlerts.new)
        .observe(data, options);
    if (endMessage != null) result.add(endMessage);
    final pending = data['connectionLabel'] != null;
    _old[id] = pending ? {...data, 'online': before?['online']} : data;
    if (before == null) return result;
    if (data['lastFishTime'] != null &&
        (before['lastFishTime'] != data['lastFishTime'] ||
            before['lastCastNo'] != data['lastCastNo'])) {
      final kind = data['lastFishRadiant'] == true
          ? 'radiant'
          : str(data['lastFishRarity']);
      if (['radiant', 'gold'].contains(kind) && options.alerts.contains(kind)) {
        result.add('稀有上鱼 · ${fishName(data)}');
      }
    }
    if (!pending &&
        data['online'] == false &&
        before['online'] == true &&
        canWarn()) {
      _lastAlert[id] = now;
      result.add('同步离线，请检查采集电脑');
    } else if (data['lastErrorId'] != null &&
        data['lastErrorId'] != before['lastErrorId'] &&
        options.alerts.contains('error')) {
      result.add('运行异常，请查看实时日志');
    }
    return result;
  }
}
