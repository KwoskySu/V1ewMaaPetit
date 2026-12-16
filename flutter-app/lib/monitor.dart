import 'dart:async';
import 'dart:math';
import 'model.dart';
import 'network.dart';

/// Servers through 2.1.4 return the latest task in the report, separately
/// from the live status endpoint. Reuse only this account's authenticated
/// report while a status request is stalled, even on a historical date.
Json? taskFromReport(Space space, Json snapshot, Json? report, Json previous) {
  if (snapshot['keyId'] != space.keyId ||
      report == null ||
      str(report['filterMode']).isNotEmpty ||
      snapshot['appOnline'] is! bool ||
      snapshot['serverTime'] is! int) {
    return null;
  }
  final prior = previous['keyId'] == space.keyId
      ? previous
      : <String, dynamic>{};
  final sync = amount(snapshot['syncedAt']);
  final now = amount(snapshot['serverTime']);
  if (sync < amount(prior['syncedAt']) || now < amount(prior['serverTime'])) {
    return null;
  }
  final task = obj(report['latestSession']);
  final n = task['catches'] is int ? amount(task['catches']) : null;
  final duration = amount(task['duration_secs']);
  final fish = n == 0 ? <String, dynamic>{} : obj(task['lastCatch']);
  final seen = beijing(fish['time']);
  final current = beijing(now);
  final state = sync == 0
      ? 'waiting'
      : now - sync >= 35000
      ? 'stale'
      : snapshot['appOnline'] == true
      ? 'online'
      : 'unavailable';
  final today = snapshot['day'] == snapshot['today']
      ? obj(obj(report['daily'])['summary'])
      : <String, dynamic>{};
  final taskRate = n != null && duration > 0
      ? (n * 36000 / duration).round() / 10
      : null;
  final running =
      state == 'online' &&
      snapshot['running'] == true &&
      (task['status'] == null || task['status'] == 'running') &&
      task['mode'] != 'assist';
  return {
    ...prior,
    'keyId': space.keyId,
    'serverTime': now,
    'syncedAt': snapshot['syncedAt'],
    'syncState': state,
    'online': state == 'online',
    'running': running,
    'taskId': task['id'],
    'taskStatus': task['status'],
    'taskStartedAt': task['startedAt'],
    'taskEndedAt': finishedStates.contains(task['status'])
        ? task['endedAt']
        : null,
    'taskStopReason': task['stopReason'],
    'lastFinishedTask': null,
    'mode': task['mode'],
    'durationSecs': duration,
    'taskCatches': n,
    'taskCatchesPerHour': taskRate,
    if (today.containsKey('catches')) 'todayCatches': today['catches'],
    if (today.containsKey('catches'))
      'todayPondCatches': amount(
        obj(obj(obj(report['daily'])['modes'])[pondMode])['catches'],
      ),
    'totalCatches': obj(report['totals'])['catches'],
    if (running) 'catchesPerHour': taskRate,
    'lastFish': fish['name'],
    'lastFishRarity': fish['rarity'],
    'lastFishRadiant': fish['radiant'] == true,
    'lastFishTime': fish['time'],
    'lastCastNo': fish['cast'],
    'secondsSinceLastCatch': seen == null || current == null
        ? null
        : max(0, current.difference(seen).inSeconds),
  };
}

/// The server's clock is used for heartbeat age. One failed probe is not a
/// disconnect, and rereading a failed heartbeat is not a second probe.
class SyncHealth {
  int? _firstMiss;

  Json observe(Json response) {
    final data = Json.of(response)..remove('connectionLabel');
    data['running'] = isFishing(data);
    final now = amount(data['serverTime']);
    final stamp = amount(data['syncedAt']);
    final age = max(0, now - stamp);
    if (data['online'] == true) {
      _firstMiss = null;
    } else if (data['syncState'] == 'waiting' || stamp == 0) {
      _firstMiss = null;
      data['connectionLabel'] = '待同步';
    } else if (data['syncState'] == 'stale' || age >= 35000) {
      _firstMiss = null;
      if (age < 60000) data['connectionLabel'] = '同步延迟';
    } else {
      _firstMiss ??= stamp;
      if (stamp - _firstMiss! < 1500 && now - _firstMiss! < 12000) {
        data['connectionLabel'] = '待确认';
      }
    }
    return data;
  }
}

/// A separate cancellable receive loop for each authorized account. Changing
/// the displayed account only changes rendering, never which feeds are live.
class AccountFeed {
  AccountFeed(
    this.api,
    this.space,
    this.interval,
    this.onStatus,
    this.onFailure,
  );
  final DashboardApi api;
  final Space space;
  final int interval;
  final void Function(Space, Json) onStatus;
  final void Function(Space, Object) onFailure;
  final _health = SyncHealth();
  Timer? _next;
  int _generation = 0, _failures = 0, _fallback = 0;
  bool _closed = false, _pending = false;
  String _tag = '';
  int _serverTime = 0;

  // Reconcile results from the two transports before updating health. A slow
  // response must not roll back either the last catch or the offline counter.
  Json? fromSnapshot(Json data) {
    final time = amount(data['serverTime']);
    if (_closed || time < _serverTime) return null;
    _serverTime = time;
    return _health.observe(data);
  }

  void refresh() {
    if (_closed) return;
    _generation++;
    _next?.cancel();
    if (_pending) api.cancelStatus(space.id);
    _tag = '';
    unawaited(_receive());
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _generation++;
    _next?.cancel();
    api.cancelStatus(space.id);
  }

  Future<void> _receive() async {
    if (_closed) return;
    final generation = _generation;
    final wait = interval == 0 && _tag.isNotEmpty && _fallback == 0;
    final started = Stopwatch()..start();
    _pending = true;
    Json? data;
    Object? failure;
    try {
      data = await (wait ? api.waitStatus(space, _tag) : api.status(space));
    } catch (e) {
      failure = e;
    }
    if (_closed || generation != _generation) return;
    _pending = false;
    int delay;
    if (data != null) {
      final tag = str(data['statusTag']);
      // Legacy sites without a cursor and proxies that ignore the wait
      // parameter get bounded short polling, never a tight request loop.
      if (wait && tag == _tag && started.elapsedMilliseconds < 400) {
        _fallback = 10;
      } else if (_fallback > 0) {
        _fallback--;
      }
      _tag = tag;
      _failures = 0;
      final live = interval == 0 && tag.isNotEmpty && _fallback == 0;
      delay = live
          ? max(0, 120 - started.elapsedMilliseconds)
          : max(
              100,
              (interval == 0 ? 1000 : interval * 1000) -
                  started.elapsedMilliseconds,
            );
      final fresh = fromSnapshot(data);
      if (fresh != null) onStatus(space, fresh);
    } else {
      _tag = '';
      if (wait) _fallback = 5;
      _failures++;
      onFailure(space, failure!);
      if (failure is AppError && [401, 403].contains(failure.code)) {
        close();
        return;
      }
      delay = failure is AppError && failure.code == 429
          ? 3000
          : min(6000, 500 << min(4, _failures - 1));
    }
    if (!_closed && generation == _generation) {
      _next = Timer(Duration(milliseconds: delay), _receive);
    }
  }
}
