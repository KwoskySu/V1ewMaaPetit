import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'model.dart';
import 'network.dart';
import 'monitor.dart';
import 'ledger.dart';
import 'notice.dart';
import 'update.dart';

class Bridge {
  static const channel = MethodChannel('petit/host');
  Future<T?> call<T>(String method, [Object? value]) =>
      channel.invokeMethod<T>(method, value);
  void onCommand(Future<void> Function(String) fn) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'event') await fn(call.arguments as String);
      return null;
    });
  }
}

class DashboardStore extends ChangeNotifier {
  final DashboardApi api;
  final Bridge host;
  final bool windows;
  String get releaseVersion => windows ? appVersion : androidVersion;
  String get platformLabel => windows ? 'Windows' : 'Android';
  final bool preview;
  late final updates = UpdateTransfer(
    windows: windows,
    directory: () async =>
        await host.call<String>('updateFolder') ??
        (throw const AppError('无法打开下载目录')),
  );
  DashboardStore({
    DashboardApi? api,
    Bridge? bridge,
    bool? windows,
    this.preview = false,
  }) : api = api ?? DashboardApi(),
       host = bridge ?? Bridge(),
       windows = windows ?? Platform.isWindows;
  bool ready = false,
      locked = false,
      monitoring = false,
      autoStart = false,
      paused = false,
      visible = true;
  String theme = 'auto',
      activeId = '',
      range = '',
      modeFilter = '',
      sessionId = '',
      message = '',
      reportError = '',
      captureMessage = '';
  List<Space> spaces = [];
  Json _stored = {};
  Map<String, Json> status = {};
  Map<String, String> failures = {};
  NoticeOptions notice = const NoticeOptions();
  Json profit = {...Profit.defaults};
  Json? latestReport;
  Json snapshot = {};
  List<Json> logs = [];
  DateTime? refreshed;
  int _generation = 0, unread = 0;
  bool _fetchQueued = false;
  int? _request;
  String _logsTag = '', _reportKey = '';
  Timer? _ticker;
  Timer? _reportRetry;
  String? _snapshotSpace;
  int _reportFailures = 0;
  bool get reconnecting => _reportFailures > 0 && canRead;
  int get reportRetryCount => _reportFailures;
  final _feeds = <String, AccountFeed>{};
  Timer? _publishTimer;
  AlertTracker _alerts = AlertTracker();
  bool _disposed = false;
  String _lastNote = '';
  final _noticeHandles = <String, String>{};
  Future<void> _writes = Future.value();
  final _received = <String, Stopwatch>{};
  Json captureConfig = {};
  Collector? collector;
  FoundSource? source;
  bool detecting = false;
  String bookId = '', targetId = '', discoveryMessage = '';
  VoidCallback? showSource;
  bool get capturing => collector != null;
  bool powerLoaded = false,
      batteryExempt = false,
      backgroundRestricted = false,
      notificationsAllowed = true,
      monitorWanted = false,
      powerGuideSeen = false;
  int _powerGeneration = 0;
  bool get showPowerHint =>
      !windows &&
      powerLoaded &&
      visible &&
      canRead &&
      (monitoring || monitorWanted) &&
      !powerGuideSeen &&
      (!batteryExempt || backgroundRestricted || !notificationsAllowed);
  Future<void> refreshPower() async {
    if (windows || preview || _disposed || !visible) return;
    final generation = ++_powerGeneration;
    try {
      final p = await host.call<Map<dynamic, dynamic>>('backgroundPolicy');
      if (p == null || _disposed || generation != _powerGeneration) return;
      powerLoaded = true;
      batteryExempt = p['ignoring'] == true;
      backgroundRestricted = p['restricted'] == true;
      notificationsAllowed = p['notifications'] != false;
      monitorWanted = p['wanted'] == true;
      powerGuideSeen = p['seen'] == true;
      notifyListeners();
    } on Exception {
      // An unsupported power panel must not affect the data stream.
    }
  }

  Future<void> dismissPower() async {
    ++_powerGeneration;
    powerGuideSeen = true;
    notifyListeners();
    if (!preview && !windows) await host.call<void>('dismissPowerGuide');
  }

  Future<void> powerSettings({bool list = false}) async {
    if (windows || preview) return;
    if (await host.call<bool>('batterySettings', list) != true) {
      throw const AppError('请在系统设置中搜索「后台耗电管理」，找到 V1ewMaaPetit');
    }
  }

  final _access = <String, Json>{};
  final _needsLogin = <String>{};
  Timer? _deadline;
  int serverNow(Space p) =>
      DateTime.now().millisecondsSinceEpoch +
      (_access[p.id]?['clockOffset'] as int? ?? p.clockOffset);
  int? expires(Space p) => _access.containsKey(p.id)
      ? _access[p.id]!['expiresAt'] as int?
      : p.expiresAt;
  bool expired(Space p) => (expires(p) ?? 9007199254740991) <= serverNow(p);
  bool canUse(Space p) =>
      (preview || p.clientToken.isNotEmpty) &&
      !_needsLogin.contains(p.id) &&
      !expired(p);
  bool get currentAllowed => current != null && canUse(current!);
  // Older profiles cached their original rights. Refresh only missing
  // grants from the authenticated session, never from a raw saved key.
  bool _refreshingRights = false;
  Future<void> _refreshMissingRights() async {
    if (!windows ||
        preview ||
        locked ||
        !ready ||
        _disposed ||
        _refreshingRights) {
      return;
    }
    _refreshingRights = true;
    try {
      for (final p in spaces.toList()) {
        if (_disposed) return;
        if (!canUse(p) ||
            p.keyId.isEmpty ||
            (p.canView && p.canSync && p.keyType != 'unknown')) {
          continue;
        }
        try {
          final data = await api.desktopAccess(p);
          final idx = spaces.indexOf(p);
          if (idx < 0 ||
              _disposed ||
              !canUse(p) ||
              data['keyId'] != p.keyId ||
              data['enabled'] != true ||
              !{'regular', 'trial'}.contains(data['keyType']) ||
              data['canView'] is! bool ||
              data['canSync'] is! bool) {
            continue;
          }
          _metadata(p, data, data['serverTime']);
          if (p.canView == data['canView'] &&
              p.canSync == data['canSync'] &&
              p.keyType == data['keyType']) {
            continue;
          }
          final item = Space.fromJson({
            ...p.encode(),
            'canView': data['canView'],
            'canSync': data['canSync'],
            'keyType': data['keyType'],
            'expiresAt': data['expiresAt'],
            'serverTime': data['serverTime'],
          });
          spaces[idx] = item;
          if (targetId.isEmpty && item.canSync && !capturing) {
            targetId = item.id;
          }
          _listen();
          if (activeId == item.id &&
              item.canView &&
              !p.canView &&
              _keepSnapshot) {
            unawaited(_fetch());
          }
          notifyListeners();
          await save();
        } catch (e) {
          if (!_disposed && spaces.contains(p)) _denied(p, e);
        }
      }
    } finally {
      _refreshingRights = false;
    }
  }

  bool get canRead => currentAllowed && current!.canView;
  bool get _keepSnapshot => visible || (!windows && monitoring && canRead);
  bool _resumingMonitor = false;
  final _snapshotHealth = <String, Stopwatch>{};
  String timeLabel(Space p) {
    if (expired(p)) return '已到期';
    if (!canUse(p)) return '需验证二次密码';
    final data = _access[p.id];
    final text = data == null ? p.timeText : str(data['timeText']);
    final label = accessTime(text, expires(p), serverNow(p));
    return p.keyType == 'trial' ? '试用 · $label' : label;
  }

  void _metadata(Space p, Json data, dynamic clock) {
    if (data['keyId'] != p.keyId || !data.containsKey('expiresAt')) return;
    final until = data['expiresAt'];
    if (until != null && until is! int) return;
    _access[p.id] = {
      'expiresAt': until,
      'timeText': str(data['timeText']),
      if (data['keyType'] is String) 'keyType': data['keyType'],
      if (data['enabled'] is bool) 'enabled': data['enabled'],
      'clockOffset': clock is int
          ? clock - DateTime.now().millisecondsSinceEpoch
          : p.clockOffset,
    };
  }

  void _lockSpace(Space p, String reason) {
    if (_disposed || !spaces.contains(p) || !_needsLogin.add(p.id)) return;
    _dropFeed(p.id);
    failures[p.id] = reason;
    status.remove(p.id);
    if (activeId == p.id) {
      _reset();
      if (monitoring && viewable.isNotEmpty) {
        activeId = viewable.first.id;
        unawaited(save());
        refresh();
      }
    }
    if (capturing && targetId == p.id) unawaited(stopCapture());
    if (monitoring) {
      if (!canRead) {
        monitoring = false;
        if (!preview) unawaited(host.call('stopMonitor'));
        _schedule();
      } else {
        _postNotification();
      }
    }
    notifyListeners();
  }

  void _expire() {
    if (_disposed) return;
    bool countdown = false;
    for (final p in spaces.toList()) {
      if (expires(p) == null || _needsLogin.contains(p.id)) continue;
      if (expired(p)) {
        _lockSpace(p, '秘钥已到期');
      } else {
        countdown = true;
      }
    }
    if (countdown && visible) notifyListeners();
  }

  void _denied(Space p, Object error) {
    if (error is! AppError || ![401, 403].contains(error.code)) return;
    if (error.reason == 'key_expired') _access[p.id] = {'expiresAt': 0};
    _lockSpace(p, friendly(error));
  }

  Book? get syncBook =>
      source?.available.where((b) => b.key == bookId).firstOrNull;
  Space? get syncTarget => spaces
      .where((p) => p.canSync && canUse(p) && p.id == targetId)
      .firstOrNull;
  bool get canStartSync =>
      !capturing && !detecting && syncBook != null && syncTarget != null;

  Space? get current => spaces.where((v) => v.id == activeId).firstOrNull;
  Json get live => status[activeId] ?? {};
  List<Space> get viewable =>
      spaces.where((s) => s.canView && canUse(s)).toList();
  String get today => str(snapshot['today'], chinaToday());
  Scope get scope {
    final report = latestReport ?? <String, dynamic>{};
    final list = rows(obj(report['daily'])['sessions']);
    final session = range == 'task' && report['latestSession'] is Map
        ? obj(report['latestSession'])
        : sessionId.isNotEmpty
        ? list.where((v) => v['id'] == sessionId).firstOrNull
        : null;
    return Scope(report, str(snapshot['day'], today), today, session: session);
  }

  String get dateParam => range == 'task' ? '' : range;
  String get syncLabel {
    final reportStamp = amount(snapshot['syncedAt']);
    final liveStamp = amount(live['syncedAt']);
    final stamp = liveStamp > reportStamp ? liveStamp : reportStamp;
    if (stamp == 0) return '等待同步';
    final age = (DateTime.now().millisecondsSinceEpoch - stamp) ~/ 1000;
    return age < 5 ? '刚刚同步' : '${shortDuration(age)}前';
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void chooseAccount(String id) {
    if (!capturing) {
      bookId = id;
      notifyListeners();
    }
  }

  void chooseTarget(String id) {
    if (!capturing) {
      targetId = id;
      notifyListeners();
    }
  }

  void flash(String value) {
    message = value;
    notifyListeners();
  }

  Future<void> init() async {
    if (preview) {
      ready = true;
      notifyListeners();
      return;
    }
    host.onCommand(_command);
    try {
      final raw = await host.call<String>('load');
      _stored = raw == null || raw.isEmpty ? {} : obj(jsonDecode(raw));
      final saved = rows(_stored[windows ? 'profiles' : 'spaces']);
      spaces = saved
          .map(Space.fromJson)
          .where(
            (s) => s.id.isNotEmpty && s.token.isNotEmpty && s.site.isNotEmpty,
          )
          .toList();
      activeId = str(_stored['active']);
      if (current == null) {
        activeId = viewable.firstOrNull?.id ?? spaces.firstOrNull?.id ?? '';
      }
      captureConfig = obj(_stored['capture']);
      notice = NoticeOptions.read(obj(_stored['notice']));
      profit = {...Profit.defaults, ...obj(_stored['profit'])};
      theme = str(_stored['theme'], 'auto');
    } catch (_) {
      locked = true;
      message = '无法解密已有配置。已保留本机原文件，请确认当前用户和设备。';
    }
    if (!locked) {
      try {
        if (windows) {
          autoStart = await host.call<bool>('startup') ?? false;
          if (await host.call<bool>('background') == true) visible = false;
        } else {
          monitoring = await host.call<bool>('isMonitoring') ?? false;
          if (await host.call<bool>('background') == true) visible = false;
        }
      } catch (_) {}
    }
    ready = true;
    notifyListeners();
    if (!windows && (locked || (monitoring && viewable.isEmpty))) {
      monitoring = false;
      unawaited(host.call(locked ? 'suspendMonitor' : 'stopMonitor'));
    }
    if (monitoring && !canRead && viewable.isNotEmpty) {
      activeId = viewable.first.id;
    }
    if (locked) return;
    _expire();
    _deadline = Timer.periodic(const Duration(seconds: 1), (_) {
      _expire();
      if (monitoring &&
          (notice.compact.contains('gap') || notice.details.contains('gap'))) {
        _postNotification();
      }
    });
    if (windows) {
      unawaited(
        detect(
          manual: str(captureConfig['maa_root']),
          restore: captureConfig['enabled'] == true,
        ),
      );
    }
    _schedule();
    refresh(force: false);
    unawaited(_refreshMissingRights());
    unawaited(_restoreMonitor());
    unawaited(refreshPower());
  }

  Future<void> save() {
    if (locked) return Future.error(const AppError('未解密，无法保存'));
    if (preview) return Future.value();
    final encoded = jsonEncode({
      ..._stored,
      if (windows)
        'profiles': spaces.map((s) => s.encode(windows: true)).toList()
      else
        'spaces': spaces.map((s) => s.encode()).toList(),
      'active': activeId,
      'profit': profit,
      'theme': theme,
      'notice': notice.toJson(),
      'capture': captureConfig,
    });
    final writing = _writes.then((_) => host.call<void>('save', encoded));
    _writes = writing.catchError((Object e) {
      flash('加密配置保存失败');
    });
    return writing;
  }

  Future<void> changeTheme(String value) async {
    theme = value;
    notifyListeners();
    await save();
  }

  Future<void> connect(
    String site,
    String token,
    String alias, {
    required String secondary,
    String? confirmation,
    Space? replacing,
  }) async {
    if (normalizeSite(site) != replacing?.site && token.trim().isEmpty) {
      throw const AppError('请为当前服务器输入秘钥');
    }
    if (replacing?.id == targetId && capturing) {
      throw const AppError('请先停止当前空间的采集');
    }
    final checked = await api.verify(
      site,
      token.trim().isEmpty ? replacing!.token : token,
      alias,
      secondary: secondary,
      confirmation: confirmation,
      viewer: !windows,
    );
    if (replacing != null && !spaces.contains(replacing)) return;
    final duplicate = spaces
        .where((s) => s.site == checked.site && s.token == checked.token)
        .firstOrNull;
    final item = Space.fromJson({
      ...checked.encode(),
      'id': duplicate?.id ?? replacing?.id ?? checked.id,
    });
    if (duplicate != null &&
        replacing != null &&
        replacing.id != duplicate.id) {
      throw const AppError('这把秘钥已添加到其他空间');
    }
    if (duplicate != null && duplicate.id == targetId && capturing) {
      await api.logout(checked);
      throw const AppError('该秘钥正在采集，请先停止同步');
    }
    final prev = List<Space>.of(spaces);
    final previousId = activeId;
    final pos = spaces.indexWhere((s) => s.id == item.id);
    if (pos < 0) {
      spaces.add(item);
    } else {
      spaces[pos] = item;
    }
    activeId = item.id;
    final oldCapture = captureConfig;
    if (captureConfig['id'] == item.id &&
        replacing != null &&
        (replacing.site != item.site ||
            replacing.keyId != item.keyId ||
            !item.canSync)) {
      captureConfig = {};
    }
    try {
      await save();
    } catch (_) {
      spaces = prev;
      activeId = previousId;
      captureConfig = oldCapture;
      rethrow;
    }
    _dropFeed(item.id);
    _needsLogin.remove(item.id);
    _access.remove(item.id);
    final previous = duplicate ?? replacing;
    if (previous != null && previous.clientToken != item.clientToken) {
      unawaited(api.logout(previous));
    }
    if (item.canSync && !capturing) targetId = item.id;
    if (!item.canSync && targetId == item.id) targetId = '';
    status.remove(item.id);
    failures.remove(item.id);
    _reset();
    refresh();
    if (windows &&
        captureConfig['enabled'] == true &&
        captureConfig['id'] == item.id &&
        item.canSync &&
        !capturing &&
        !detecting) {
      await detect(manual: str(captureConfig['maa_root']), restore: true);
    }
  }

  Future<void> rename(Space s, String alias) async {
    final pos = spaces.indexOf(s);
    if (pos < 0) return;
    spaces[pos] = Space.fromJson({...s.encode(), 'alias': alias.trim()});
    await save();
    _listen();
    _postNotification();
    notifyListeners();
  }

  Future<void> select(Space s) async {
    if (!spaces.contains(s) || s.id == activeId) return;
    activeId = s.id;
    _reset();
    await save();
    refresh(force: false);
    _postNotification();
  }

  Future<void> remove(Space s) async {
    if (capturing && targetId == s.id) throw const AppError('请先停止当前空间的采集');
    spaces.remove(s);
    _dropFeed(s.id);
    _access.remove(s.id);
    _needsLogin.remove(s.id);
    unawaited(api.logout(s));
    status.remove(s.id);
    failures.remove(s.id);
    _alerts.retain(spaces.map((s) => s.id).toSet());
    _noticeHandles.remove(s.id);
    if (s.id == targetId) {
      targetId = '';
      captureConfig = {};
    }
    if (activeId == s.id) {
      activeId = viewable.firstOrNull?.id ?? spaces.firstOrNull?.id ?? '';
      _reset();
    }
    if (viewable.isEmpty && monitoring) await setMonitoring(false);
    await save();
    refresh();
    _postNotification();
  }

  Future<void> openBrowser(Space s) async {
    if (!canUse(s)) throw AppError(timeLabel(s));
    final link = await api.browserLink(s);
    if (spaces.contains(s)) await host.call('open', link);
  }

  void _reset() {
    range = '';
    modeFilter = '';
    paused = false;
    unread = 0;
    logs = [];
    _logsTag = '';
    refreshed = null;
    _clearScope();
  }

  void _resetRequest() {
    _generation++;
    _reportRetry?.cancel();
    _reportRetry = null;
    _request = null;
    _fetchQueued = false;
    if (_snapshotSpace != null) api.cancelSnapshot(_snapshotSpace!);
    _snapshotSpace = null;
  }

  void _clearScope() {
    _resetRequest();
    _reportFailures = 0;
    sessionId = '';
    latestReport = null;
    _reportKey = '';
    reportError = '';
    snapshot = {};
    notifyListeners();
  }

  void filterPond(bool enabled) {
    final value = enabled ? pondMode : '';
    if (modeFilter == value || preview) return;
    modeFilter = value;
    _clearScope();
    unawaited(_fetch());
  }

  void period(String value) {
    if (range == value && sessionId.isEmpty) return;
    final from = dateParam;
    range = value;
    sessionId = '';
    if (from != dateParam) {
      _clearScope();
      unawaited(_fetch());
    } else {
      notifyListeners();
    }
  }

  void drill(String id) {
    sessionId = id;
    notifyListeners();
  }

  void toggleLogs() {
    paused = !paused;
    if (!paused) {
      unread = 0;
      unawaited(_fetch());
    }
    notifyListeners();
  }

  void setVisible(bool shown) {
    if (shown == visible) return;
    visible = shown;
    if (shown) _expire();
    if (!ready || locked || preview) return;
    _schedule();
    if (shown) {
      refresh();
      unawaited(_restoreMonitor());
      unawaited(refreshPower());
    }
  }

  void _schedule() {
    _ticker?.cancel();
    if (!_keepSnapshot && (_request != null || _reportRetry != null)) {
      _resetRequest();
    }
    _listen();
    // Large reports and logs stay on their original cadence. The independent
    // feeds keep running with the Windows window hidden or Android detached.
    if (preview || locked || _disposed || !_keepSnapshot) return;
    _ticker = Timer.periodic(const Duration(milliseconds: 2800), (_) {
      if (_reportRetry == null) unawaited(_fetch());
    });
  }

  void _dropFeed(String id) {
    _feeds.remove(id)?.close();
    _received.remove(id);
    _snapshotHealth.remove(id);
    _alerts.forget(id);
  }

  void _listen({bool force = false}) {
    if (locked || preview || _disposed || !ready) return;
    final enabled = windows || visible || monitoring;
    final wanted = {
      if (enabled)
        for (final item in viewable) item.id: item,
    };
    final interval = !windows && monitoring && !notice.realtime
        ? notice.interval
        : 0;
    for (final id in _feeds.keys.toList()) {
      final feed = _feeds[id]!;
      if (!identical(wanted[id], feed.space) || feed.interval != interval) {
        _dropFeed(id);
      }
    }
    for (final item in wanted.values) {
      final existing = _feeds[item.id];
      if (existing != null) {
        if (force) existing.refresh();
        continue;
      }
      final feed = AccountFeed(
        api,
        item,
        interval,
        _receivedStatus,
        _statusFailure,
      );
      _feeds[item.id] = feed;
      feed.refresh();
    }
  }

  void refresh({bool force = true}) {
    if (locked || preview || _disposed) return;
    if (force) unawaited(_refreshMissingRights());
    if (force && (_request != null || _reportRetry != null)) _resetRequest();
    if (_keepSnapshot) unawaited(_fetch());
    _listen(force: force);
    notifyListeners();
  }

  void _retrySnapshot(int generation) {
    if (_disposed || !_keepSnapshot || !canRead || generation != _generation) {
      return;
    }
    _reportFailures++;
    // Do not wait for the next regular log tick after a transient failure.
    final ms = switch (_reportFailures) {
      1 => 450,
      2 => 1000,
      3 => 1800,
      _ => 2800,
    };
    _reportRetry?.cancel();
    _reportRetry = Timer(Duration(milliseconds: ms), () {
      _reportRetry = null;
      if (!_disposed && _keepSnapshot && generation == _generation) {
        unawaited(_fetch());
      }
    });
  }

  Future<void> _fetch() async {
    final item = current;
    if (preview ||
        item == null ||
        !item.canView ||
        !canUse(item) ||
        _request == _generation ||
        _disposed) {
      return;
    }
    final generation = _generation;
    _reportRetry?.cancel();
    _reportRetry = null;
    _snapshotSpace = item.id;
    _request = generation;
    try {
      final data = await api
          .snapshot(
            item,
            dateParam,
            _reportKey,
            _logsTag,
            modeFilter: modeFilter,
          )
          .timeout(
            api.snapshotTimeout + const Duration(seconds: 1),
            onTimeout: () {
              if (!_disposed && generation == _generation) {
                api.cancelSnapshot(item.id);
              }
              throw TimeoutException('Snapshot deadline');
            },
          );
      if (generation != _generation || _disposed) return;
      _metadata(item, obj(data['access']), data['serverTime']);
      if (!canUse(item)) {
        _expire();
        return;
      }
      if (data['report'] is Map) {
        final report = obj(data['report']);
        if (str(report['filterMode']) != modeFilter) {
          throw const AppError('当前服务器不支持鱼塘筛选，请切回全部模式或更新服务器');
        }
        latestReport = report;
        _reportKey = str(data['key']);
        if (sessionId.isNotEmpty &&
            !rows(
              obj(latestReport?['daily'])['sessions'],
            ).any((s) => s['id'] == sessionId)) {
          sessionId = '';
        }
      }
      if (data['logs'] is List && !paused) {
        logs = rows(data['logs']);
        _logsTag = str(data['logsTag']);
        unread = 0;
      } else if (paused && data['logs'] is List) {
        final incoming = rows(data['logs']);
        final last = logs.lastOrNull;
        final pos = last == null
            ? -1
            : incoming.lastIndexWhere(
                (e) => e['time'] == last['time'] && e['text'] == last['text'],
              );
        unread = incoming.length - pos - 1;
      }
      snapshot = {...data}
        ..remove('logs')
        ..remove('liveStatus')
        ..remove('report');
      refreshed = DateTime.now();
      reportError = '';
      _reportFailures = 0;
      var liveCopy = obj(data['liveStatus']);
      if (!windows &&
          liveCopy.isEmpty &&
          (live.isEmpty ||
              failures.containsKey(item.id) ||
              amount(data['syncedAt']) > amount(live['syncedAt']))) {
        liveCopy = taskFromReport(item, data, latestReport, live) ?? {};
      }
      if (!windows &&
          liveCopy['keyId'] == item.keyId &&
          liveCopy['online'] is bool) {
        _snapshotHealth[item.id] = Stopwatch()..start();
        final merged = _feeds[item.id]?.fromSnapshot(liveCopy);
        if (merged != null) _receivedStatus(item, merged, fromSnapshot: true);
      }
    } catch (e) {
      if (generation != _generation || _disposed) return;
      reportError = friendly(e);
      _denied(item, e);
      if (e is AppError && [401, 403].contains(e.code)) {
        _reportFailures = 0;
        _reportKey = _logsTag = '';
        latestReport = null;
        snapshot = {};
        logs = [];
      } else {
        _fetchQueued = false;
        _retrySnapshot(generation);
      }
    } finally {
      if (_request == generation) _request = null;
      if (generation == _generation) {
        notifyListeners();
        if (_fetchQueued && !_disposed && _keepSnapshot) {
          _fetchQueued = false;
          unawaited(_fetch());
        }
      }
    }
  }

  void _receivedStatus(Space space, Json data, {bool fromSnapshot = false}) {
    if (_disposed || !spaces.contains(space)) return;
    if (amount(data['serverTime']) < amount(status[space.id]?['serverTime'])) {
      return;
    }
    _metadata(space, data, data['serverTime']);
    if (!canUse(space)) {
      _expire();
      return;
    }
    final old = status[space.id];
    status[space.id] = data;
    _received[space.id] = Stopwatch()..start();
    final recovered = failures.remove(space.id) != null;
    // A new catch can arrive while a large snapshot is downloading. Queue one
    // trailing read in that case, without losing the independent log tick.
    if (!fromSnapshot &&
        space.id == activeId &&
        _keepSnapshot &&
        (recovered && reconnecting ||
            old != null &&
                (data['taskCatches'] != old['taskCatches'] ||
                    data['lastFishTime'] != old['lastFishTime'] ||
                    data['running'] != old['running'] ||
                    data['taskId'] != old['taskId'] ||
                    data['taskStatus'] != old['taskStatus']))) {
      if (_request == _generation) {
        _fetchQueued = true;
      } else {
        unawaited(_fetch());
      }
    }
    _statusChanged(space, data);
  }

  void _statusFailure(Space space, Object error) {
    if (_disposed || !spaces.contains(space)) return;
    _denied(space, error);
    if (!canUse(space)) return;
    if (space.id == activeId &&
        !windows &&
        (_snapshotHealth[space.id]?.elapsedMilliseconds ?? 6000) < 5000) {
      // The snapshot contains its own authenticated live summary. Use it
      // while only the long-poll request is reconnecting.
      return;
    }
    // Transient phone/network issues do not erase the last confirmed catch.
    failures[space.id] = '重连中 · ${friendly(error)}';
    _statusChanged(space, null);
  }

  void _statusChanged(Space space, Json? data) {
    if (monitoring) {
      for (final msg in _alerts.update(space.id, data, notice)) {
        final label = notice.showName ? space.title : appName;
        final taskEvent = msg.startsWith('钓鱼任务已');
        final parts = msg.split(' · ');
        unawaited(
          host.call<void>('alert', {
            'title': taskEvent ? '${parts.first} · $label' : label,
            'text': taskEvent ? parts.skip(1).join(' · ') : msg,
            if (msg.startsWith('稀有上鱼') && data != null) ...noticeFish(data),
          }),
        );
      }
      // Coalesce nearly simultaneous account replies into one Android binder update.
      _publishTimer ??= Timer(const Duration(milliseconds: 90), () {
        _publishTimer = null;
        _postNotification();
      });
    }
    notifyListeners();
  }

  Json notification({NoticeOptions? options, bool demo = false}) {
    final prefs = options ?? notice;
    final selected = current;
    var data = live.isEmpty && demo ? demoStatus : live;
    final seconds = _received[activeId]?.elapsed.inSeconds ?? 0;
    if (seconds > 0 && data['secondsSinceLastCatch'] is int) {
      data = {
        ...data,
        'secondsSinceLastCatch':
            amount(data['secondsSinceLastCatch']) + seconds,
      };
    }
    final all = viewable;
    final active = all.indexWhere((v) => v.id == activeId);
    final others = <Json>[];
    if (prefs.multi) {
      // Rotating rows keep every space reachable, even beyond the visible page.
      for (int offset = 1; offset < all.length && others.length < 2; offset++) {
        final index = (active + offset) % all.length;
        final other = all[index];
        final handle = _noticeHandles.putIfAbsent(other.id, uid);
        final label = prefs.showName ? other.title : '空间 ${index + 1}';
        others.add(
          noticeSpace(
            label,
            status[other.id] ?? {},
            failures[other.id],
            handle,
          ),
        );
      }
      if (demo && data == demoStatus && others.isEmpty) {
        others.add(
          noticeSpace(
            prefs.showName ? '晴空草甸' : '空间 2',
            {
              ...demoStatus,
              'taskCatches': 32,
              'taskCatchesPerHour': 64,
              'durationSecs': 1800,
              'lastFish': '草鱼',
              'lastFishRarity': 'normal',
              'running': false,
            },
            null,
            '',
          ),
        );
      }
    }
    return prefs.render(
      selected?.title ?? '星海小屋',
      data,
      error: demo ? null : failures[activeId],
      others: others,
      total: all.length > others.length ? all.length : others.length + 1,
      position: active < 0 ? 1 : active + 1,
    );
  }

  void _postNotification() {
    if (_disposed || !monitoring || windows || preview || current == null) {
      return;
    }
    final note = notification();
    note['syncedAt'] = live['syncedAt'];
    note['realtime'] = notice.realtime;
    note['activeSync'] = viewable.any(
      (s) =>
          isFishing(status[s.id] ?? {}) &&
          (_received[s.id]?.elapsed.inSeconds ?? 60) < 35 &&
          !failures.containsKey(s.id),
    );
    note['newestSync'] = viewable.fold<int>(0, (time, s) {
      final stamp = amount(status[s.id]?['syncedAt']);
      return stamp > time ? stamp : time;
    });
    final encoded = jsonEncode(note);
    if (encoded == _lastNote) return;
    _lastNote = encoded;
    unawaited(host.call<void>('updateNotice', note));
  }

  void _startAlerts() {
    _alerts = AlertTracker();
    for (final p in viewable) {
      final data = status[p.id];
      if (data != null) _alerts.update(p.id, data, notice);
    }
  }

  Future<void> _restoreMonitor() async {
    if (preview ||
        windows ||
        !visible ||
        !ready ||
        locked ||
        monitoring ||
        !canRead ||
        _disposed ||
        _resumingMonitor) {
      return;
    }
    _resumingMonitor = true;
    try {
      final wanted = await host.call<bool>('resumeMonitor') == true;
      if (wanted && visible && !monitoring && canRead && !_disposed) {
        await setMonitoring(true);
      }
    } on PlatformException {
      // Older bridges do not persist the foreground-service preference.
    } on AppError catch (e) {
      if (!_disposed) flash(e.message);
    } finally {
      _resumingMonitor = false;
    }
  }

  Future<void> setMonitoring(bool enabled) async {
    if (enabled && !canRead) throw const AppError('请先添加可查看的秘钥');
    if (!preview) {
      final result = await host.call<bool>(
        enabled ? 'startMonitor' : 'stopMonitor',
        enabled ? notification() : null,
      );
      if (result != true) throw const AppError('请允许通知权限，并开启渔获常驻监控通知类别');
    }
    monitoring = enabled;
    monitorWanted = enabled;
    unawaited(refreshPower());
    _lastNote = '';
    if (enabled) _startAlerts();
    _schedule();
    if (enabled) refresh(force: false);
    notifyListeners();
  }

  Future<void> setNotice(NoticeOptions options) async {
    notice = options;
    await save();
    _schedule();
    _lastNote = '';
    _postNotification();
    notifyListeners();
  }

  Future<void> setProfit(Json options) async {
    profit = {...options};
    await save();
    notifyListeners();
  }

  Future<void> _command(String action) async {
    if (action.startsWith('space:')) {
      if (!monitoring || !notice.multi) return;
      final handle = action.substring(6);
      final chosen = viewable
          .where((p) => _noticeHandles[p.id] == handle)
          .firstOrNull;
      if (chosen != null) await select(chosen);
      return;
    }
    switch (action) {
      case 'next':
        final all = viewable;
        if (all.length > 1) {
          await select(all[(all.indexOf(current!) + 1) % all.length]);
        }
      case 'refresh':
        _lastNote = '';
        collector?.refresh();
        refresh();
      case 'networkChanged':
        if (!ready || locked || _disposed) return;
        _lastNote = '';
        api.resetRoutes();
        _resetRequest();
        collector?.reconnect();
        refresh();
      case 'started':
        if (!ready) return;
        if (!canRead) {
          await host.call('stopMonitor');
          return;
        }
        if (!monitoring) _startAlerts();
        monitoring = true;
        monitorWanted = true;
        unawaited(refreshPower());
        _schedule();
        _postNotification();
        refresh();
      case 'stopped':
        monitoring = false;
        unawaited(refreshPower());
        _schedule();
        notifyListeners();
      case 'source':
        showSource?.call();
      case 'shown':
        setVisible(true);
      case 'hidden':
        setVisible(false);
      case 'toggleCapture':
        if (capturing) {
          await stopCapture();
        } else {
          if (targetId.isEmpty || bookId.isEmpty) {
            await host.call('show');
            flash('请先选择账号账本和上报空间');
          } else {
            await startCapture();
          }
        }
    }
  }

  Future<void> startup(bool enabled) async {
    autoStart = await host.call<bool>('startup', enabled) ?? false;
    notifyListeners();
  }

  Future<void> pickRoot() async {
    final path = await host.call<String>('chooseFolder');
    if (path != null && path.isNotEmpty) await detect(manual: path);
  }

  Timer? _retry;
  Future<void> detect({String manual = '', bool restore = false}) async {
    if (!windows || detecting || capturing || preview) return;
    detecting = true;
    _retry?.cancel();
    discoveryMessage = '';
    notifyListeners();
    try {
      final roots = await host.call<List<dynamic>>('roots') ?? [];
      source = await discover(
        api,
        roots.cast<String>(),
        manual: manual.isEmpty ? null : manual,
        preferred: amount(captureConfig['maa_port']),
      );
      if (_disposed) return;
      final books = source!.available;
      final book = books
          .where((v) => v.key == captureConfig['account_key'])
          .firstOrNull;
      final allow = spaces.where((v) => v.canSync && canUse(v));
      final target = allow
          .where((v) => v.id == captureConfig['id'])
          .firstOrNull;
      bookId = book?.key ?? books.first.key;
      targetId = target?.id ?? allow.firstOrNull?.id ?? '';
      if (restore) {
        if (book != null && target != null) {
          await startCapture();
        } else {
          captureMessage = '原账本或秘钥未找到，未自动改用其他空间';
        }
      }
    } catch (e) {
      source = null;
      discoveryMessage = friendly(e);
      if (restore && !_disposed) {
        _retry = Timer(
          const Duration(seconds: 15),
          () => detect(manual: manual, restore: true),
        );
      }
    } finally {
      detecting = false;
      notifyListeners();
    }
  }

  Future<void> startCapture() async {
    final target = syncTarget;
    final found = source;
    if (capturing) return;
    if (found == null || target == null || syncBook == null) {
      throw const AppError('请指定账本和允许上报的空间');
    }
    captureConfig = {
      'enabled': true,
      'id': targetId,
      'account_key': bookId,
      'maa_port': found.port,
      'maa_root': found.root,
    };
    await save();
    if (_disposed || capturing) return;
    captureMessage = '正在连接…';
    collector = Collector(api, target, found.root, bookId, found.port, (
      msg,
      stopped,
    ) {
      captureMessage = msg;
      if (stopped) {
        collector = null;
        captureConfig['enabled'] = false;
        unawaited(save());
        unawaited(host.call('captureState', false));
      }
      notifyListeners();
    })..start();
    unawaited(host.call('captureState', true));
    notifyListeners();
  }

  Future<void> stopCapture() async {
    collector?.stop();
    collector = null;
    captureConfig['enabled'] = false;
    captureMessage = '同步已停止';
    await save();
    unawaited(host.call('captureState', false));
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _resetRequest();
    _deadline?.cancel();
    _retry?.cancel();
    _ticker?.cancel();
    _publishTimer?.cancel();
    for (final feed in _feeds.values) {
      feed.close();
    }
    _feeds.clear();
    collector?.stop();
    updates.dispose();
    api.close();
    super.dispose();
  }
}
