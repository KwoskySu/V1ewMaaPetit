import 'dart:io';
import 'dart:ui' as ui;
import 'package:fishing/main.dart';
import 'package:fishing/design.dart' show NoticeFishIcon;
import 'package:fishing/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

// Test the real navigation and confirmation with no device or network access.
class _SyncStore extends DashboardStore {
  _SyncStore() : super(windows: true, preview: true);
  int starts = 0, stops = 0;
  @override
  bool get capturing => starts > stops;
  @override
  Future<void> startCapture() async {
    starts++;
    notifyListeners();
  }

  @override
  Future<void> stopCapture() async {
    stops++;
    notifyListeners();
  }
}

const captureViews = bool.fromEnvironment('REVIEW_SCREENS');
Future<void> shot(WidgetTester t, GlobalKey key, String name) async {
  if (!captureViews) return;
  await t.runAsync(() async {
    final box = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await box.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '../build/widget-snapshots/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await NoticeFishIcon.prepare();
    final icons = File(
      '${Platform.environment["FLUTTER_ROOT"]}/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(icons.readAsBytesSync())),
          ))
          .load();
    }
    const fontPath = 'C:/Windows/Fonts/msyh.ttc';
    if (File(fontPath).existsSync()) {
      final data = ByteData.sublistView(File(fontPath).readAsBytesSync());
      for (final name in ['Microsoft YaHei UI', 'Roboto', 'Ahem']) {
        await (FontLoader(name)..addFont(Future.value(data))).load();
      }
    }
  });
  Future<void> launch(
    WidgetTester t,
    Size size,
    GlobalKey key,
    DashboardStore s,
  ) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: PlanetClient(store: s),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final width in [320, 390, 600, 820, 1180, 1440]) {
    testWidgets('dashboard ${width}px', (t) async {
      final key = GlobalKey();
      final desktop = width >= 800;
      final s = demo(windows: desktop);
      await launch(t, Size(width.toDouble(), width == 320 ? 650 : 844), key, s);
      expect(find.byKey(const ValueKey(1167)), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick-sync')),
        desktop ? findsOneWidget : findsNothing,
      );
      await shot(t, key, 'dash-$width');
      if (!desktop) {
        final toggle = find.byTooltip('切换主题');
        expect(toggle, findsOneWidget);
        expect(
          t.getCenter(toggle).dx,
          greaterThan(t.getCenter(find.byTooltip('偏好设置').first).dx),
        );
        expect(t.getCenter(toggle).dy, lessThan(80));
        expect(t.getCenter(toggle).dx, greaterThan(width - 50));
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(s.theme, 'day');
        expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
        if (width == 390) await shot(t, key, 'mobile-theme-day');
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(s.theme, 'night');
        if (width == 390) await shot(t, key, 'dash-390');
      }
      expect(t.takeException(), isNull);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -2900));
      await t.pumpAndSettle();
      expect(find.text('钓鱼流水'), findsOneWidget);
      expect(t.takeException(), isNull);
      for (final (i, name)
          in (desktop
                  ? ['渔获分析', '收益中心', '实时日志', '我的空间', '电脑采集', '偏好设置']
                  : ['分析', '收益', '日志', '我的'])
              .indexed) {
        final target = desktop && width <= 1120
            ? find.byTooltip(name)
            : find.text(name).first;
        await t.tap(target);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await shot(t, key, 'page-$width-$i');
      }
      if (!desktop) {
        await t.tap(find.byTooltip('通知栏设置').first);
        await t.pumpAndSettle();
        expect(find.text('折叠态指标'), findsOneWidget);
        expect(find.text('本次93尾 · 28.5尾/时 · 金球鲀'), findsOneWidget);
        await shot(t, key, 'notice-$width');
        await t.tap(find.byTooltip('预览展开'));
        await t.pumpAndSettle();
        for (final label in ['运行状态', '本次效率', '最近上鱼', '任务时长']) {
          expect(find.text(label), findsWidgets);
        }
        expect(find.text('1/3'), findsOneWidget);
        expect(find.text('本次任务 93 尾'), findsOneWidget);
        expect(find.text('本次 12 尾'), findsOneWidget);
        expect(find.text('效率 24 尾/时'), findsOneWidget);
        expect(find.text('今日 49 尾'), findsNothing);
        final grass = find.byWidgetPredicate(
          (widget) => widget is NoticeFishIcon && widget.name == '草鱼',
        );
        final backing = find
            .descendant(of: grass, matching: find.byType(Container))
            .first;
        expect(
          (t.widget<Container>(backing).decoration! as BoxDecoration).color,
          const Color(0xfffffaeb),
        );
        await shot(t, key, 'notice-open-$width');
        expect(t.takeException(), isNull);
      }
    });
  }
  testWidgets('Windows collection settings and mobile background guide', (t) async {
    final key = GlobalKey();
    final desktop = demo(windows: true, empty: true)..theme = 'day';
    await launch(t, const Size(1180, 760), key, desktop);
    if (captureViews) {
      final ctx = t.element(find.byType(Scaffold).first);
      await t.runAsync(() async {
        await Future.wait([
          for (final file in ['meadow.webp', 'starry.webp', 'yunguo.png'])
            precacheImage(AssetImage('assets/$file'), ctx),
        ]);
      });
    }
    expect(find.text('电脑采集'), findsOneWidget);
    await shot(t, key, 'collection-start');
    await t.pumpWidget(const SizedBox.shrink());
    final phone = demo(windows: false)
      ..powerLoaded = true
      ..monitoring = true;
    await launch(t, const Size(390, 844), key, phone);
    await t.tap(find.byKey(const ValueKey('power-banner')));
    await t.pumpAndSettle();
    await shot(t, key, 'power-220');
    expect(find.text('打开电池优化列表'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  for (final width in [470, 800, 1180]) {
    testWidgets(
      'Windows sync before overview, confirm and stop at ${width}px',
      (t) async {
        final store = _SyncStore();
        demo(store: store);
        store.activeId =
            'b'; // Viewing B must not silently change the upload target A.
        if (width == 470) store.theme = 'day';
        final key = GlobalKey();
        await launch(
          t,
          Size(width.toDouble(), width == 470 ? 560 : 760),
          key,
          store,
        );
        final sync = find.byKey(const ValueKey('quick-sync'));
        final overview = width == 800 ? find.byTooltip('总览') : find.text('总览');
        expect(sync, findsOneWidget);
        expect(find.byKey(const ValueKey(1167)), findsOneWidget);
        if (width < 800) {
          expect(t.getCenter(sync).dx, lessThan(t.getCenter(overview).dx));
          expect(
            t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
            1,
          );
          await shot(t, key, 'sync-470');
        } else {
          expect(t.getCenter(sync).dy, lessThan(t.getCenter(overview).dy));
        }
        await t.tap(sync);
        await t.pumpAndSettle();
        expect(find.text('开始同步？'), findsOneWidget);
        expect(find.textContaining('空间：星海小屋 · 主账本'), findsOneWidget);
        expect(find.textContaining('星海渔场'), findsOneWidget);
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
        expect(store.starts, 0);
        await t.tap(sync);
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('开始同步'),
          ),
        );
        await t.pumpAndSettle();
        expect(store.starts, 1);
        expect(find.text('停止同步'), findsOneWidget);
        expect(find.byKey(const ValueKey(1167)), findsOneWidget);
        if (width == 1180) await shot(t, key, 'sync-active-1180');
        await t.tap(sync);
        await t.pumpAndSettle();
        expect(store.stops, 1);
        expect(store.activeId, 'b');
        expect(store.targetId, 'a');
        expect(find.text('开始同步'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Unconfigured shortcut opens collection settings and preserves the bottom tab order',
    (t) async {
      final s = demo(windows: true, empty: true);
      await launch(t, const Size(470, 560), GlobalKey(), s);
      await t.tap(find.byKey(const ValueKey('quick-sync')));
      await t.pumpAndSettle();
      expect(find.text('电脑采集'), findsOneWidget);
      expect(find.text('自动检测'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await t.tap(find.text('总览'));
      await t.pumpAndSettle();
      expect(find.text('渔获手账'), findsOneWidget);
      await t.tap(find.text('我的'));
      await t.pumpAndSettle();
      expect(find.text('我的空间'), findsOneWidget);
      expect(s.capturing, isFalse);
      expect(t.takeException(), isNull);
    },
  );

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('first launch ${size.width}', (t) async {
      final key = GlobalKey();
      final s = demo(empty: true, windows: size.width > 500);
      await launch(t, size, key, s);
      await shot(t, key, 'empty-${size.width.toInt()}');
      await t.tap(find.text('添加秘钥').first);
      await t.pumpAndSettle();
      expect(find.text('下一步'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
