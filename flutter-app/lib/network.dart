import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'model.dart';
import 'routes.dart';

class AppError implements Exception {
  final String message;
  final int code;
  final String reason;
  const AppError(this.message, [this.code = 0, this.reason = '']);
  @override
  String toString() => message;
}

String friendly(Object e) {
  if (e is AppError) return e.message;
  if (e is HandshakeException) {
    final reason = e.toString().toUpperCase();
    return reason.contains('CERTIFICATE_VERIFY_FAILED') ||
            reason.contains('CERTIFICATE VERIFY FAILED')
        ? '服务器证书校验未通过，已阻止本次连接'
        : 'HTTPS 握手中断';
  }
  if (e is TimeoutException) return '连接超时';
  if (e is SocketException) return '无法连接服务器，请检查网络';
  if (e is HttpException || e is TlsException) return '网络连接中断';
  if (e is FormatException) return '服务器数据格式异常';
  return '操作未完成，请检查配置后重试';
}

String normalizeSite(String raw) {
  var text = raw.trim().replaceFirst(RegExp(r'/+$'), '');
  if (!text.contains('://')) text = 'https://$text';
  final url = Uri.tryParse(text);
  if (url == null ||
      !url.hasAuthority ||
      url.host.isEmpty ||
      url.host.contains(' ') ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment ||
      url.port < 1 ||
      url.port > 65535 ||
      (url.scheme != 'https' &&
          !(url.scheme == 'http' && url.host == '127.0.0.1'))) {
    throw const AppError('请输入有效的 HTTPS 服务器地址');
  }
  if (url.path.isEmpty) {
    return url.replace(path: '/fishing').toString();
  }
  return url.toString();
}

class DashboardApi {
  final HttpClient _http;
  final DashboardRoutes _routes = DashboardRoutes();
  final _listeners = <String, HttpClient>{};
  final _snapshots = <String, HttpClient>{};
  final _uploads = <String, HttpClient>{};
  final _gzipSites = <String>{};
  final Duration snapshotTimeout, uploadTimeout;
  DashboardApi({
    HttpClient? client,
    this.snapshotTimeout = const Duration(seconds: 12),
    this.uploadTimeout = const Duration(seconds: 18),
  }) : _http = configure(client ?? HttpClient()) {
    if (client == null) _http.connectionFactory = _routes.connect;
  }
  HttpClient _newClient() =>
      configure(HttpClient())..connectionFactory = _routes.connect;
  static HttpClient configure(HttpClient http) {
    http.findProxy = (_) => 'DIRECT';
    http.autoUncompress = true;
    http.connectionTimeout = const Duration(seconds: 9);
    http.idleTimeout = const Duration(seconds: 75);
    http.maxConnectionsPerHost = 6;
    http.userAgent =
        '$appName/${Platform.isAndroid ? androidVersion : appVersion}';
    return http;
  }

  void cancelStatus(String id) => _listeners.remove(id)?.close(force: true);
  void cancelSnapshot(String id) => _snapshots.remove(id)?.close(force: true);
  void cancelUpload(String id) => _uploads.remove(id)?.close(force: true);
  void resetRoutes() => _routes.reset();
  void close() {
    _routes.close();
    for (final pool in [_listeners, _snapshots, _uploads]) {
      for (final client in pool.values) {
        client.close(force: true);
      }
      pool.clear();
    }
    _http.close(force: true);
  }

  Future<Json> request(
    Uri uri, {
    String? token,
    Json? post,
    HttpClient? transport,
    Duration timeout = const Duration(seconds: 10),
    int max = 24 * 1024 * 1024,
  }) async {
    HttpClientRequest? pending;
    var expired = false;
    Future<Json> load() async {
      final req = await (transport ?? _http).openUrl(
        post == null ? 'GET' : 'POST',
        uri,
      );
      if (expired) {
        req.abort();
        throw TimeoutException('Connection deadline');
      }
      pending = req;
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (post != null) {
        List<int> bytes = utf8.encode(jsonEncode(post));
        if (bytes.length >= 4096 &&
            uri.path.endsWith('/api/sync') &&
            _gzipSites.contains(uri.toString())) {
          final compressed = gzip.encode(bytes);
          if (compressed.length < bytes.length) {
            bytes = compressed;
            req.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
          }
        }
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final response = await req.close();
      if (response.statusCode != 200) {
        final code = response.statusCode;
        String reason = '';
        try {
          if (response.headers.contentType?.mimeType == 'application/json') {
            final buffer = BytesBuilder(copy: false);
            await for (final chunk in response) {
              if (buffer.length + chunk.length > 8192) break;
              buffer.add(chunk);
            }
            reason = str(
              obj(jsonDecode(utf8.decode(buffer.takeBytes())))['error'],
            );
          } else {
            await response.drain<void>();
          }
        } on FormatException {
          // Unknown server response: use the HTTP status fallback.
          reason = '';
        }
        // A gateway error page is not a rejection from our authenticated API.
        if (code == 403 &&
            reason.isEmpty &&
            response.headers.contentType?.mimeType == 'text/html') {
          throw const AppError('访问线路暂时不可用', 503, 'gateway');
        }
        const reasons = {
          'setup_required': '首次使用请设置二次密码',
          'password_required': '请输入二次密码',
          'invalid_secondary': '二次密码错误，请重新输入',
          'invalid_key': '秘钥无效或已轮换',
          'password_mismatch': '两次输入的密码不一致',
          'password_format': '密码需为 8–128 个字符，且与秘钥不同',
          'already_configured': '该秘钥已有二次密码，请使用原密码登录',
          'key_expired': '该秘钥已到期',
          'key_disabled': '该秘钥已禁用',
          'reauth_required': '登录已失效，请重新验证二次密码',
          'permission_denied': '秘钥权限不足',
          'windows_upgrade_required': '请更新 Windows 客户端后再使用',
        };
        throw AppError(
          reasons[reason] ??
              switch (code) {
                401 => '秘钥无效或已轮换',
                403 => '秘钥已过期、禁用或权限不足',
                404 => '找不到看板接口，请检查服务器地址',
                429 => '请求过于频繁，请稍后再试',
                _ => '服务暂时不可用（$code）',
              },
          code,
          reason,
        );
      }
      if (response.headers.contentType?.mimeType != 'application/json') {
        await response.drain<void>();
        throw const AppError('地址未返回看板数据');
      }
      int received = 0;
      final content = await utf8.decoder
          .bind(
            response.map((chunk) {
              received += chunk.length;
              if (received > max) throw const AppError('响应超过大小限制');
              return chunk;
            }),
          )
          .join();
      final value = jsonDecode(content);
      if (value is! Json) throw const AppError('数据格式不正确');
      return value;
    }

    return load().timeout(
      timeout,
      onTimeout: () {
        expired = true;
        final e = TimeoutException('Connection deadline', timeout);
        pending?.abort(e);
        throw e;
      },
    );
  }

  Uri endpoint(String site, String path, [Map<String, String>? query]) =>
      Uri.parse(
        '${normalizeSite(site)}/api/$path',
      ).replace(queryParameters: query);
  Future<ClientRelease> latest({required bool windows, String site=defaultSite}) async {
    final base=normalizeSite(site);
    final data=await request(endpoint(base,'downloads'),max:65536);
    if (data[windows ? 'windows' : 'android'] == null) {
      throw const AppError('此站点尚未提供本平台安装包');
    }
    return ClientRelease.read(data,windows:windows,site:base);
  }

  Future<bool> needsSetup(
    String site,
    String raw, {
    required bool viewer,
  }) async {
    if (!RegExp(r'^[!-~]{1,256}$').hasMatch(raw.trim())) {
      throw const AppError('请输入有效的秘钥');
    }
    final reply = await request(
      endpoint(site, 'auth/challenge'),
      token: raw.trim(),
      post: {'viewer': viewer},
    );
    if (!['setup', 'password'].contains(reply['step'])) {
      throw const AppError('服务器未启用二次验证，请先更新服务端');
    }
    return reply['step'] == 'setup';
  }

  Future<void> logout(Space s) async {
    if (s.clientToken.isEmpty) return;
    try {
      await request(
        endpoint(s.site, 'auth/logout'),
        token: s.clientToken,
        post: {},
        timeout: const Duration(seconds: 4),
      );
    } on Exception {
      /* Local removal must work while offline. */
    }
  }

  Future<Space> verify(
    String site,
    String raw,
    String alias, {
    String? id,
    required String secondary,
    String? confirmation,
    bool? viewer,
  }) async {
    final base = normalizeSite(site);
    final token = raw.trim();
    if (!RegExp(r'^[!-~]{1,256}$').hasMatch(token)) {
      throw const AppError('请检查秘钥格式');
    }
    final data = await request(
      endpoint(base, 'auth/verify'),
      token: token,
      post: {
        'viewer': viewer ?? !Platform.isWindows,
        'secondary': secondary,
        if (confirmation != null) ...{
          'setup': true,
          'confirmation': confirmation,
        },
      },
    );
    if (data['valid'] != true ||
        str(data['keyId']).isEmpty ||
        str(data['clientToken']).isEmpty) {
      throw const AppError('秘钥无效');
    }
    if (!Platform.isWindows && data['canView'] != true) {
      throw const AppError('手机需要允许查看的秘钥');
    }
    return Space.fromJson({
      ...data,
      'site': base,
      'token': token,
      'id': id ?? uid(),
      'alias': alias.trim(),
    });
  }

  // A timeout must retire the whole affected connection, including a partial
  // response body. Late errors cannot close its replacement or another account.
  Future<Json> _exchange(
    Map<String, HttpClient> pool,
    Space s,
    Uri uri,
    Duration timeout, {
    Json? post,
    int max = 24 * 1024 * 1024,
  }) async {
    final client = pool.putIfAbsent(s.id, _newClient);
    try {
      final data = await request(
        uri,
        token: s.clientToken,
        transport: client,
        post: post,
        timeout: timeout,
        max: max,
      );
      if (s.keyId != data['keyId']) throw const AppError('空间已变更，请重新验证秘钥');
      return data;
    } catch (_) {
      if (identical(pool[s.id], client)) {
        pool.remove(s.id)?.close(force: true);
      }
      rethrow;
    }
  }

  Future<Json> desktopAccess(Space s) => request(
    endpoint(s.site, 'v1/desktop-access'),
    token: s.clientToken,
    timeout: const Duration(seconds: 8),
    max: 8192,
  );

  Future<Json> status(Space s) => _readStatus(s, '');
  Future<Json> waitStatus(Space s, String tag) => _readStatus(s, tag);
  Future<Json> _readStatus(Space s, String tag) async {
    // One connection pool per account: long waits never queue behind a large
    // snapshot, an upload or the six-connection limit of the shared client.
    final uri = endpoint(
      s.site,
      'v1/status',
      tag.isEmpty ? null : {'after': tag, 'wait': '9'},
    );
    final data = await _exchange(
      _listeners,
      s,
      uri,
      Duration(seconds: tag.isEmpty ? 10 : 17),
      max: 65536,
    );
    if (data['online'] is! bool) throw const AppError('账号状态响应不匹配');
    return data;
  }

  Future<Json> snapshot(
    Space s,
    String date,
    String key,
    String logsTag, {
    String modeFilter = '',
  }) => _exchange(
    _snapshots,
    s,
    endpoint(s.site, 'v1/snapshot', {
      if (Platform.isAndroid) 'withStatus': '1',
      if (date.isNotEmpty) 'date': date,
      if (modeFilter.isNotEmpty) 'mode': modeFilter,
      if (key.isNotEmpty) 'key': key,
      if (logsTag.isNotEmpty) 'logsTag': logsTag,
    }),
    snapshotTimeout,
  );
  Future<String> browserLink(Space s) async {
    final response = await request(
      endpoint(s.site, 'auth/web-ticket'),
      token: s.clientToken,
      post: {},
    );
    final short = str(response['ticket']);
    if (short.isEmpty) throw const AppError('网页凭证不可用');
    return '${normalizeSite(s.site)}/connect#ticket=${Uri.encodeComponent(short)}';
  }

  Future<String> upload(Space s, Json data) async {
    if (!s.canSync) throw const AppError('未取得上报权限', 403);
    final uri = endpoint(s.site, 'sync');
    final destination = uri.toString();
    late Json result;
    try {
      result = await _exchange(_uploads, s, uri, uploadTimeout, post: data);
    } on AppError catch (e) {
      if ([400, 415].contains(e.code)) _gzipSites.remove(destination);
      rethrow;
    }
    if (result['acceptGzip'] == true) {
      _gzipSites.add(destination);
    } else {
      _gzipSites.remove(destination);
    }
    return str(result['reportVersion']);
  }

  Future<Json> local(
    int port,
    String path, {
    String? account,
    int timeoutMs = 3200,
  }) {
    return request(
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: port,
        path: '/api/$path',
        queryParameters: account == null ? null : {'accountKey': account},
      ),
      timeout: Duration(milliseconds: timeoutMs),
    );
  }
}
