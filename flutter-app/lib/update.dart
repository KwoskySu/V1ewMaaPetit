import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'model.dart';
import 'network.dart';
import 'routes.dart';

enum DownloadStage {
  idle,
  downloading,
  retrying,
  verifying,
  paused,
  ready,
  failed,
}

/// The updater uses its own connections and never shares login headers, cookies
/// or cancellation with fishing uploads, snapshots or status long polls.
class UpdateTransfer extends ChangeNotifier {
  UpdateTransfer({required this.windows, required this.directory, this.reader});
  final bool windows;
  final Future<String> Function() directory;
  final Stream<List<int>> Function(ClientRelease file, int offset, int attempt)?
  reader;
  final _routes = DashboardRoutes();
  HttpClient? _connection;
  ClientRelease? release;
  File? _verified;
  String message = '';
  DownloadStage stage = DownloadStage.idle;
  int received = 0;
  bool _pause = false, _disposed = false, _working = false;
  int _lastPaint = 0;
  bool get active => _working;
  bool get canPause =>
      stage == DownloadStage.downloading || stage == DownloadStage.retrying;
  bool matches(ClientRelease item) => release?.digest == item.digest && release?.origin == item.origin;
  String get location => _verified?.path ?? '';
  double get progress => received / (release?.bytes ?? 1);
  bool get ready => stage == DownloadStage.ready && _verified != null;

  void _notify({bool force = true}) {
    if (_disposed) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (force || now - _lastPaint >= 130) {
      _lastPaint = now;
      notifyListeners();
    }
  }

  void _checkPause() {
    if (_pause || _disposed) throw const _Paused();
  }

  void pause() {
    if (!canPause) return;
    _pause = true;
    _connection?.close(force: true);
    _routes.reset();
  }

  Stream<List<int>> _read(ClientRelease file, int start, int attempt) async* {
    // Retries stay on the exact origin that supplied the validated catalog.
    final uri = Uri.parse(file.link);
    final http = DashboardApi.configure(HttpClient())
      ..autoUncompress = false
      ..connectionFactory = _routes.connect;
    _connection = http;
    try {
      final request = await http
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      _checkPause();
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (start > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
      }
      final reply = await request.close().timeout(const Duration(seconds: 18));
      _checkPause();
      if (reply.statusCode != (start == 0 ? 200 : 206)) {
        throw HttpException('HTTP ${reply.statusCode}');
      }
      if (start > 0 &&
          reply.headers.value(HttpHeaders.contentRangeHeader) !=
              'bytes $start-${file.bytes - 1}/${file.bytes}') {
        throw const HttpException('Unexpected byte range');
      }
      if (reply.contentLength != file.bytes - start) {
        throw const HttpException('Unexpected content length');
      }
      yield* reply.timeout(const Duration(seconds: 16));
    } finally {
      http.close(force: true);
      if (identical(http, _connection)) _connection = null;
    }
  }

  Future<bool> _correct(File file, ClientRelease item) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() != item.bytes) {
      return false;
    }
    return (await sha256.bind(file.openRead()).first).toString() == item.digest;
  }

  Future<void> _transfer(File partial, ClientRelease item) async {
    int attempt = 0, stalls = 0;
    while (received < item.bytes) {
      _checkPause();
      final start = received;
      try {
        stage = DownloadStage.downloading;
        message = '';
        _notify();
        final output = await partial.open(mode: FileMode.append);
        try {
          if (await output.length() != received) {
            throw const AppError('下载文件已变化，请重新检查更新');
          }
          await for (final bytes in (reader ?? _read)(item, start, attempt)) {
            _checkPause();
            if (bytes.isEmpty) continue;
            if (received + bytes.length > item.bytes) {
              throw const HttpException('Unexpected file size');
            }
            await output.writeFrom(bytes);
            received += bytes.length;
            _notify(force: false);
          }
          await output.flush();
        } finally {
          await output.close();
        }
        if (received < item.bytes) {
          throw const HttpException('Incomplete download');
        }
      } on FileSystemException {
        rethrow;
      } on AppError {
        rethrow;
      } on Exception catch (e) {
        _checkPause();
        if (received == item.bytes) break;
        _routes.reset();
        attempt++;
        stalls = received == start ? stalls + 1 : 0;
        if (stalls >= 4 || attempt >= 12) {
          throw AppError('${friendly(e)}，进度已保留，可继续下载');
        }
        stage = DownloadStage.retrying;
        message = '网络中断，正在从断点重连（$attempt）';
        _notify();
        for (int t = 0; t < 5 + stalls * 4; t++) {
          _checkPause();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    }
  }

  Future<void> start(ClientRelease item) async {
    if (_working || _disposed) return;
    _pause = false;
    _working = true;
    release = item;
    received = 0;
    _verified = null;
    stage = DownloadStage.downloading;
    message = '';
    _notify();
    try {
      final extension = windows ? 'exe' : 'apk';
      if (item.file != 'V1ewMaaPetit.$extension' ||
          item.bytes <= 0 ||
          item.bytes > 512 * 1024 * 1024) {
        throw const AppError('安装包平台或大小不匹配');
      }
      final base = Directory(await directory());
      _checkPause();
      if (!base.isAbsolute || !await base.exists()) {
        throw const AppError('找不到系统下载目录');
      }
      final dest = File(
        '${base.path}${Platform.pathSeparator}V1ewMaaPetit-${item.version}-${item.digest.substring(0, 12)}.$extension',
      );
      final partial = File('${dest.path}.part');
      final old = await FileSystemEntity.type(dest.path, followLinks: false);
      if (old != FileSystemEntityType.notFound) {
        if (!await _correct(dest, item)) {
          throw const AppError('已有同名文件与站点校验值不符，请移走后重试');
        }
      } else {
        final kind = await FileSystemEntity.type(
          partial.path,
          followLinks: false,
        );
        if (kind == FileSystemEntityType.notFound) {
          await partial.create(exclusive: true);
        } else if (kind != FileSystemEntityType.file) {
          throw const AppError('临时下载路径不可用');
        }
        received = await partial.length();
        if (received > item.bytes) throw const AppError('分段文件大小不正确，请移走后重试');
        await _transfer(partial, item);
        _checkPause();
        stage = DownloadStage.verifying;
        _notify();
        if (!await _correct(partial, item)) {
          await partial.delete();
          received = 0;
          throw const AppError('安装包校验失败，已移除损坏的临时文件，请重新下载');
        }
        _checkPause();
        if (await FileSystemEntity.type(dest.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const AppError('目标文件已存在，请重新检查');
        }
        await partial.rename(dest.path);
      }
      _checkPause();
      received = item.bytes;
      _verified = dest;
      stage = DownloadStage.ready;
      message = '已下载，SHA-256 校验通过';
    } catch (e) {
      if (e is _Paused || _pause) {
        stage = DownloadStage.paused;
        message = '下载已暂停，进度已保留';
      } else {
        stage = DownloadStage.failed;
        message = e is FileSystemException ? '无法写入下载目录，请检查空间和权限' : friendly(e);
      }
    } finally {
      _working = false;
      _notify();
    }
  }

  Future<String> verifiedName(ClientRelease item) async {
    final file = _verified;
    if (!ready ||
        !matches(item) ||
        file == null ||
        !await _correct(file, item)) {
      _verified = null;
      stage = DownloadStage.failed;
      message = '安装包已变化，请重新下载';
      _notify();
      throw AppError(message);
    }
    return file.uri.pathSegments.last;
  }

  @override
  void dispose() {
    _disposed = true;
    _pause = true;
    _connection?.close(force: true);
    _routes.close();
    super.dispose();
  }
}

class _Paused implements Exception {
  const _Paused();
}
