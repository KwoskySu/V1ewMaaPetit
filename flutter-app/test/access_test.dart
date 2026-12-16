import 'dart:convert';
import 'dart:io' show HttpClient;
import 'package:fishing/main.dart';
import 'package:fishing/design.dart' show sheet;
import 'package:fishing/model.dart';
import 'package:fishing/store.dart';
import 'package:fishing/network.dart';
import 'package:fishing/preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Json release({
  String version = androidVersion,
  int build = androidBuild,
  bool windows = false,
}) {
  final file = windows ? 'V1ewMaaPetit.exe' : 'V1ewMaaPetit.apk';
  return {
    windows ? 'windows' : 'android': {
      'version': version,
      'build': build,
      'releaseNotes': '测试更新说明',
      'bytes': 2048000,
      'filename': file,
      'sha256': 'a' * 64,
      'url': '/fishing/downloads/$file',
    },
  };
}

class AuthApi extends DashboardApi {
  bool setup = true, windows = false;
  String? updateToken;
  Uri? catalog;
  int verified = 0;
  @override
  Future<Json> request(
    Uri uri, {
    String? token,
    Json? post,
    HttpClient? transport,
    Duration timeout = const Duration(seconds: 10),
    int max = 24 * 1024 * 1024,
  }) async {
    if (uri.path.endsWith('/api/downloads')) {
      catalog = uri;
      updateToken = token;
      return release(version: '2.10.0', windows: windows);
    }
    if (uri.path.endsWith('/auth/challenge')) {
      expect(token, 'secret-fixture');
      return {'step': setup ? 'setup' : 'password'};
    }
    if (uri.path.endsWith('/auth/verify')) {
      expect(token, 'secret-fixture');
      expect(post?['viewer'], !windows);
      if (setup) {
        expect(post?['setup'], true);
        expect(post?['confirmation'], post?['secondary']);
      }
      if (post?['secondary'] != 'test-passphrase') {
        throw const AppError('二次密码错误，请重新输入', 401, 'invalid_secondary');
      }
      verified++;
      return {
        'valid': true,
        'keyId': 'space-1',
        'label': '星海测试',
        'clientToken': 'vmp2.test-session',
        'canView': true,
        'canSync': true,
        'keyType': 'trial',
        'serverTime': 1000000,
        'expiresAt': 1000000 + 7200000,
        'timeText': '体验 · {剩余}',
      };
    }
    return <String, dynamic>{};
  }
}

Future<void> show(WidgetTester t, Widget root, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => sheet(context, root),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.text('打开'));
  await t.pumpAndSettle();
}

void main() {
  test(
    'Server clock, labels, trial expiration and safe version comparison',
    () {
      expect(accessTime('私服', null, 0), '私服');
      expect(accessTime('体验 · {剩余}', 7200000, 0), '体验 · 02:00:00');
      expect(accessTime('短时', 1001, 0), '短时 · 剩余 00:00:02');
      expect(accessTime('长期有效', 100, 100), '已到期');
      expect(ClientRelease.read(release(), windows: false).newer, isFalse);
      expect(
        ClientRelease.read(
          release(build: androidBuild + 1),
          windows: false,
        ).newer,
        isTrue,
      );
      expect(
        ClientRelease.read(release(version: '2.0.99'), windows: false).newer,
        isFalse,
      );
      final evil = release();
      evil['android']['url'] = 'https://example.invalid/other.apk';
      expect(
        () => ClientRelease.read(evil, windows: false),
        throwsFormatException,
      );
    },
  );
  for (final windows in [false, true]) {
    testWidgets(
      '${windows ? "Windows" : "Android"} first setup and check updates without login data',
      (t) async {
        final api = AuthApi()..windows = windows;
        final s = DashboardStore(windows: windows, api: api, preview: true)
          ..ready = true;
        addTearDown(s.dispose);
        final size = windows ? const Size(470, 560) : const Size(320, 650);
        await show(t, LoginSheet(s, null), size);
        await t.enterText(find.byType(TextField).last, 'secret-fixture');
        await t.ensureVisible(find.text('下一步'));
        await t.tap(find.text('下一步'));
        await t.pumpAndSettle();
        expect(find.text('设置二次密码'), findsOneWidget);
        await t.enterText(find.byType(TextField).first, 'test-passphrase');
        await t.enterText(find.byType(TextField).last, 'other-passphrase');
        await t.ensureVisible(find.text('设置并登录'));
        await t.tap(find.text('设置并登录'));
        await t.pumpAndSettle();
        expect(api.verified, 0);
        expect(find.text('两次输入的密码不一致'), findsOneWidget);
        await t.enterText(find.byType(TextField).last, 'test-passphrase');
        await t.ensureVisible(find.text('设置并登录'));
        await t.tap(find.text('设置并登录'));
        await t.pumpAndSettle();
        expect(api.verified, 1);
        expect(s.current!.clientToken, 'vmp2.test-session');
        expect(
          jsonEncode(s.current!.encode()),
          isNot(contains('test-passphrase')),
        );
        expect(s.timeLabel(s.current!), startsWith('试用 · 体验 · '));
        await show(t, UpdateSheet(s), size);
        expect(find.text('发现新版本 2.10.0'), findsOneWidget);
        expect(find.text('下载新版'), findsOneWidget);
        expect(api.updateToken, isNull);
        expect(api.catalog.toString(), '$defaultSite/fishing/api/downloads');
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('Password failures cannot add an account or unlock an old key', (
    t,
  ) async {
    final api = AuthApi()..setup = false;
    final s = DashboardStore(windows: false, api: api)..ready = true;
    addTearDown(s.dispose);
    const old = Space(
      id: 'old',
      site: 'https://pond.example/fishing',
      token: 'secret-fixture',
      keyId: 'space-1',
      label: '旧空间',
    );
    s.spaces = [old];
    s.activeId = old.id;
    expect(s.canRead, isFalse);
    await show(t, LoginSheet(s, old), const Size(390, 844));
    await t.tap(find.text('下一步'));
    await t.pumpAndSettle();
    expect(find.text('验证二次密码'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'bad-password');
    await t.tap(find.text('验证并登录'));
    await t.pumpAndSettle();
    expect(find.text('二次密码错误，请重新输入'), findsOneWidget);
    expect(api.verified, 0);
    expect(s.canRead, isFalse);
  });

  testWidgets('Expired key cannot open a cached report or be chosen for sync', (
    t,
  ) async {
    final s = DashboardStore(windows: true, preview: true)..ready = true;
    final p = Space(
      id: 'x',
      site: defaultSite,
      token: 'sample',
      keyId: 'x',
      label: '已结束',
      clientToken: 'vmp2.old',
      keyType: 'trial',
      canSync: true,
      expiresAt: 1,
    );
    s.spaces = [p];
    s.activeId = p.id;
    s.targetId = p.id;
    expect(s.canRead, isFalse);
    expect(s.syncTarget, isNull);
    t.view.physicalSize = const Size(1180, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(PlanetClient(store: s));
    await t.pumpAndSettle();
    expect(find.text('秘钥已到期'), findsOneWidget);
    expect(find.text('添加其他秘钥'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
