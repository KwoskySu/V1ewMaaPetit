import 'dart:async';
import 'dart:io';

/// Race TCP + verified TLS, never HTTP requests. Only the winning connection
/// is returned to HttpClient, so an upload or login is written exactly once.
class DashboardRoutes {
  final _preferred = <String, InternetAddress>{};
  final _resolved = <String, Future<List<InternetAddress>>>{};
  final _until = <String, DateTime>{};
  final _active = <_Connecting>{};
  bool _closed = false;

  void reset() {
    _preferred.clear();
    _resolved.clear();
    _until.clear();
  }

  void close() {
    _closed = true;
    reset();
    for (final item in _active.toList()) {
      item.cancel();
    }
  }

  Future<List<InternetAddress>> _lookup(String host) async {
    if (_until[host]?.isAfter(DateTime.now()) != true) {
      _until[host] = DateTime.now().add(const Duration(seconds: 40));
      _resolved[host] = InternetAddress.lookup(
        host,
      ).timeout(const Duration(seconds: 3));
    }
    final pending = _resolved[host]!;
    try {
      final addresses = await pending;
      final best = _preferred[host];
      final choices = <InternetAddress>{
        if (best != null && addresses.contains(best)) best,
        ...addresses.where((ip) => ip.type == InternetAddressType.IPv4),
        ...addresses.where((ip) => ip.type == InternetAddressType.IPv6),
      };
      if (choices.isEmpty) throw const SocketException('No dashboard address');
      return choices.take(3).toList();
    } catch (_) {
      if (identical(pending, _resolved[host])) _until.remove(host);
      rethrow;
    }
  }

  Future<ConnectionTask<Socket>> connect(
    Uri url,
    String? proxy,
    int? port,
  ) async {
    if (_closed) throw const SocketException('Connection closed');
    if (proxy != null) return Socket.startConnect(proxy, port!);
    if (url.scheme != 'https') return Socket.startConnect(url.host, url.port);
    if (url.port != 443 || InternetAddress.tryParse(url.host) != null) {
      return SecureSocket.startConnect(url.host, url.port);
    }
    final race = _Connecting();
    _active.add(race);
    final result = race.open(_lookup(url.host), (ip) async {
      // lookup() preserves the original hostname for TLS verification and SNI.
      if (ip.host != url.host) {
        throw const SocketException('Unexpected DNS address');
      }
      return SecureSocket.startConnect(ip, url.port);
    }, (ip) => _preferred[url.host] = ip);
    unawaited(
      result.then<void>(
        (_) {
          _active.remove(race);
        },
        onError: (Object _) {
          _active.remove(race);
          _preferred.remove(url.host);
          _until.remove(url.host);
        },
      ),
    );
    return ConnectionTask.fromSocket(result, race.cancel);
  }
}

class _Connecting {
  final _result = Completer<Socket>();
  final _tasks = <ConnectionTask<Socket>>{};
  final _timers = <Timer>[];

  void _finish() {
    for (final timer in _timers) {
      timer.cancel();
    }
    for (final task in _tasks) {
      task.cancel();
    }
    _tasks.clear();
  }

  void cancel() {
    if (_result.isCompleted) return;
    _result.completeError(const SocketException('Connection cancelled'));
    _finish();
  }

  Future<Socket> open(
    Future<List<InternetAddress>> lookup,
    Future<ConnectionTask<Socket>> Function(InternetAddress) connect,
    void Function(InternetAddress) success,
  ) {
    void fail(Object error) {
      if (_result.isCompleted) return;
      _result.completeError(error);
      _finish();
    }

    _timers.add(
      Timer(const Duration(seconds: 8), () => fail(TimeoutException('TLS'))),
    );
    unawaited(
      lookup.then((ips) {
        if (_result.isCompleted) return;
        var remaining = ips.length;
        Future<void> attempt(InternetAddress ip) async {
          if (_result.isCompleted) return;
          ConnectionTask<Socket>? task;
          try {
            task = await connect(ip);
            if (_result.isCompleted) {
              task.cancel();
            } else {
              _tasks.add(task);
            }
            final socket = await task.socket;
            _tasks.remove(task);
            if (_result.isCompleted) {
              socket.destroy();
              return;
            }
            success(ip);
            _result.complete(socket);
            _finish();
          } catch (e) {
            _tasks.remove(task);
            if (--remaining == 0) fail(e);
          }
        }

        for (final (i, ip) in ips.indexed) {
          if (i == 0) {
            unawaited(attempt(ip));
          } else {
            _timers.add(
              Timer(Duration(milliseconds: 300 * i), () => attempt(ip)),
            );
          }
        }
      }, onError: fail),
    );
    return _result.future;
  }
}
