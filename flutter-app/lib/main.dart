import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'dashboard.dart';
import 'design.dart';
import 'ledger.dart';
import 'model.dart';
import 'network.dart';
import 'preferences.dart';
import 'power.dart';
import 'store.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows && args.contains('--self-test')) {
    final bridge = Bridge();
    final out = <String, dynamic>{};
    final api = DashboardApi();
    try {
      out['dpapi'] = await bridge.call<String>('load') == '{}';
      final roots = await bridge.call<List<dynamic>>('roots') ?? [];
      final found = await discover(api, roots.cast<String>());
      out.addAll({
        'application': appName,
        'port': found.port,
        'online': found.online,
        'accounts': found.available.length,
        'active': found.available.where((v) => v.active).length,
        'version': appVersion,
      });
    } catch (e) {
      out['error'] = friendly(e);
    }
    api.close();
    final report = File(args[args.indexOf('--self-test') + 1]);
    await report.writeAsString(jsonEncode(out), flush: true);
    await bridge.call('exit');
    return;
  }
  final store = DashboardStore();
  runApp(PlanetClient(store: store));
  await store.init();
}

class PlanetClient extends StatefulWidget {
  final DashboardStore store;
  const PlanetClient({super.key, required this.store});
  @override
  State<PlanetClient> createState() => _PlanetState();
}

class _PlanetState extends State<PlanetClient> with WidgetsBindingObserver {
  DashboardStore get s => widget.store;
  final messages = GlobalKey<ScaffoldMessengerState>();
  final light = design(false), night = design(true);
  String theme = 'auto';
  @override
  void initState() {
    super.initState();
    theme = s.theme;
    WidgetsBinding.instance.addObserver(this);
    s.addListener(_observe);
  }

  @override
  void dispose() {
    s.removeListener(_observe);
    WidgetsBinding.instance.removeObserver(this);
    s.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) s.setVisible(true);
    if ([
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ].contains(state)) {
      s.setVisible(false);
    }
  }

  void _observe() {
    if (theme != s.theme) setState(() => theme = s.theme);
    if (s.message.isNotEmpty && s.ready && !s.locked) {
      final message = s.message;
      s.message = '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        messages.currentState
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: appName,
    debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: messages,
    theme: light,
    darkTheme: night,
    themeMode: theme == 'day'
        ? ThemeMode.light
        : theme == 'night'
        ? ThemeMode.dark
        : ThemeMode.system,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Shell(s: s),
  );
}

const sections = ['总览', '渔获分析', '收益中心', '实时日志', '我的空间', '电脑采集', '偏好设置'];
const navIcons = [
  Icons.space_dashboard_rounded,
  Icons.query_stats_rounded,
  Icons.savings_outlined,
  Icons.subject_rounded,
  Icons.layers_rounded,
  Icons.sync_alt_rounded,
  Icons.tune_rounded,
];

class Shell extends StatefulWidget {
  final DashboardStore s;
  const Shell({super.key, required this.s});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int page = 0;
  DashboardStore get s => widget.s;
  String get syncAction => s.capturing ? '停止同步' : '开始同步';
  IconData get syncIcon =>
      s.capturing ? Icons.stop_circle_outlined : Icons.sync_rounded;
  String get syncHint => s.capturing
      ? '停止同步到 ${s.syncTarget?.title ?? "当前空间"}'
      : s.canStartSync
      ? '${s.syncBook!.name} → ${s.syncTarget!.title}'
      : '设置同步来源和上报空间';

  // Windows adds an action before the five page destinations. Keep the page
  // indices stable for the dashboard, keyboard shortcuts and Android.
  int get bottomIndex {
    if (s.windows && page == 5) return 0;
    return (page > 4 ? 4 : page) + (s.windows ? 1 : 0);
  }

  void selectBottom(int index) {
    if (s.windows && index == 0) {
      toggleSync(context, s);
      return;
    }
    go(s.windows ? index - 1 : index);
  }

  void go(int index) => setState(() => page = index);
  void settings() => go(6);
  void manage() => go(4);
  @override
  void initState() {
    super.initState();
    s.showSource = () => go(5);
  }

  @override
  void dispose() {
    s.showSource = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (!s.ready) {
          return const Scaffold(body: Center(child: Avatar(size: 84)));
        }
        if (s.locked) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: col([Text(s.message)], align: CrossAxisAlignment.center),
              ),
            ),
          );
        }
        final width = MediaQuery.sizeOf(context).width;
        final rail = width >= 800;
        final nav = rail ? sidebar(context, width > 1120) : null;
        final key = ValueKey('${s.activeId}-$page');
        final child = page == 4
            ? SpacesView(s: s, go: go)
            : page == 5
            ? CaptureView(s: s)
            : page == 6
            ? SettingsView(s: s, go: go)
            : s.canRead
            ? Dashboard(key: key, s: s, section: page, go: go)
            : welcome(context);
        final content = Column(
          children: [
            top(context, rail),
            if (!s.windows && s.showPowerHint) PowerHelp(s, banner: true),
            Expanded(
              child: AnimatedSwitcher(
                duration: Duration(milliseconds: context.reduce ? 0 : 220),
                switchInCurve: Curves.easeOutCubic,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    ...previous.map((p) => IgnorePointer(child: p)),
                    ?current,
                  ],
                ),
                child: KeyedSubtree(key: key, child: child),
              ),
            ),
          ],
        );
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.f5): s.refresh,
            const SingleActivator(
              LogicalKeyboardKey.digit1,
              control: true,
            ): () =>
                go(0),
            const SingleActivator(
              LogicalKeyboardKey.digit2,
              control: true,
            ): () =>
                go(1),
            const SingleActivator(
              LogicalKeyboardKey.digit3,
              control: true,
            ): () =>
                go(2),
            const SingleActivator(
              LogicalKeyboardKey.digit4,
              control: true,
            ): () =>
                go(3),
            const SingleActivator(LogicalKeyboardKey.comma, control: true):
                settings,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              body: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.alphaBlend(c.ocean.withValues(alpha: .09), c.bg),
                      c.bg,
                      Color.alphaBlend(c.gold.withValues(alpha: .04), c.bg),
                    ],
                    stops: const [0, .55, 1],
                  ),
                ),
                child: SafeArea(
                  bottom: rail,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?nav,
                      Expanded(child: content),
                    ],
                  ),
                ),
              ),
              bottomNavigationBar: rail
                  ? null
                  : NavigationBar(
                      backgroundColor: c.paper,
                      indicatorColor: c.tint,
                      surfaceTintColor: Colors.transparent,
                      height: 68,
                      animationDuration: const Duration(milliseconds: 230),
                      selectedIndex: bottomIndex,
                      onDestinationSelected: selectBottom,
                      destinations: [
                        if (s.windows)
                          NavigationDestination(
                            key: const ValueKey('quick-sync'),
                            icon: Icon(
                              syncIcon,
                              color: s.capturing ? c.mint : c.ocean,
                            ),
                            label: syncAction,
                            tooltip: syncHint,
                          ),
                        for (int i = 0; i < 5; i++)
                          NavigationDestination(
                            selectedIcon: Icon(navIcons[i], color: c.accent),
                            icon: Icon(navIcons[i], color: c.second),
                            label: const ['总览', '分析', '收益', '日志', '我的'][i],
                          ),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget top(BuildContext context, bool rail) {
    final c = context.c;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 370;
    final phone = !s.windows && !rail;
    Widget action(Widget child) => phone && width < 440
        ? SizedBox(width: 40, height: 48, child: Center(child: child))
        : child;
    final themeSwitch = SmallIcon(
      c.dark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined,
      '切换主题',
      () => guard(context, () => s.changeTheme(c.dark ? 'day' : 'night')),
      selected: !s.windows,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: rail
            ? 26
            : phone && compact
            ? 8
            : phone
            ? 12
            : 14,
        vertical: rail ? 16 : 7,
      ),
      child: Row(
        children: [
          if (!rail) ...[
            Avatar(size: phone && compact ? 30 : 36),
            w(phone && compact ? 6 : 9),
          ],
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => pickSpace(context, s, go),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 5,
                    horizontal: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: col(
                          [
                            Text(
                              s.current?.title ?? appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(
                                rail
                                    ? 19
                                    : phone && compact
                                    ? 14
                                    : 16,
                                weight: FontWeight.w700,
                              ),
                            ),
                            if (s.current != null)
                              Text(
                                !s.currentAllowed
                                    ? s.timeLabel(s.current!)
                                    : s.current!.canView
                                    ? '${runState(s.live)} · ${s.syncLabel}'
                                    : '仅上报权限',
                                style: type(11, color: c.second),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            if (s.currentAllowed)
                              Text(
                                s.timeLabel(s.current!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  11,
                                  color: c.accent,
                                  weight: FontWeight.w600,
                                ),
                              ),
                          ],
                          gap: 1,
                          align: CrossAxisAlignment.start,
                        ),
                      ),
                      w(4),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: c.second,
                        size: 19,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!compact && s.canRead)
            action(SmallIcon(Icons.refresh_rounded, '立即刷新', s.refresh)),
          if (!s.windows)
            action(
              SmallIcon(
                s.monitoring
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
                '通知栏设置',
                () => openNotice(context, s),
                selected: s.monitoring,
              ),
            ),
          if (s.windows && rail) themeSwitch,
          if (!rail || !s.windows)
            action(SmallIcon(Icons.tune_rounded, '偏好设置', settings)),
          if (rail && s.canRead) ...[
            w(8),
            OutlinedButton.icon(
              onPressed: () => guard(context, () => s.openBrowser(s.current!)),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('网页版'),
            ),
          ],
          if (!s.windows) action(themeSwitch),
        ],
      ),
    );
  }

  Widget syncButton(BuildContext context, bool full) {
    final c = context.c;
    final color = s.capturing ? c.mint : c.ocean;
    final icon = Icon(syncIcon, size: 21, color: color);
    final action = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: full ? Alignment.centerLeft : Alignment.center,
      child: Text(
        syncAction,
        maxLines: 1,
        style: type(full ? 14 : 11, color: color, weight: FontWeight.w700),
      ),
    );
    return Tooltip(
      message: syncHint,
      child: Material(
        color: color.withValues(alpha: .1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: color.withValues(alpha: .28)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('quick-sync'),
          onTap: () => toggleSync(context, s),
          child: SizedBox(
            width: double.infinity,
            height: full ? 47 : 58,
            child: full
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      spacing: 13,
                      children: [
                        icon,
                        Expanded(child: action),
                      ],
                    ),
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 3,
                    children: [
                      icon,
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: action,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget sidebar(BuildContext context, bool full) {
    final c = context.c;
    Widget item(int i) {
      final selected = page == i;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Tooltip(
          message: full ? '' : sections[i],
          child: Material(
            borderRadius: BorderRadius.circular(14),
            color: selected ? c.accent : Colors.transparent,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => go(i),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: full ? 16 : 12,
                  vertical: 13,
                ),
                child: Row(
                  mainAxisAlignment: full
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  spacing: full ? 13 : 0,
                  children: [
                    Icon(
                      navIcons[i],
                      color: selected ? c.onAccent : c.second,
                      size: 21,
                    ),
                    if (full)
                      Text(
                        sections[i],
                        style: type(
                          14,
                          color: selected ? c.onAccent : c.text,
                          weight: selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: full ? 218 : 86,
      padding: EdgeInsets.symmetric(vertical: 21, horizontal: full ? 16 : 12),
      decoration: BoxDecoration(
        color: c.paper.withValues(alpha: .8),
        border: Border(right: BorderSide(color: c.line)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: full ? 10 : 0,
            children: [
              const Avatar(size: 42),
              if (full)
                Expanded(
                  child: col([
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        appName,
                        style: type(17, weight: FontWeight.w800, spacing: -.45),
                      ),
                    ),
                    Text('星布谷地 · 渔获助手', style: type(11, color: c.second)),
                  ], gap: 3),
                ),
            ],
          ),
          h(s.windows ? 20 : 26),
          if (s.windows) ...[syncButton(context, full), h(9)],
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (int i = 0; i < 4; i++) item(i),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 14,
                    horizontal: 8,
                  ),
                  child: Divider(color: c.line, height: 1),
                ),
                item(4),
                if (s.windows) item(5),
                item(6),
              ],
            ),
          ),
          if (s.windows) ...[
            if (full)
              Align(
                alignment: Alignment.centerLeft,
                child: Pill(
                  s.capturing ? '后台采集中' : '采集未启动',
                  color: s.capturing ? c.mint : c.second,
                  dot: true,
                  tap: () => go(5),
                ),
              ),
            h(8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (full)
                  Expanded(
                    child: Text(
                      'v$appVersion',
                      style: type(11, color: c.second),
                    ),
                  ),
                if (full)
                  SmallIcon(
                    Icons.minimize_rounded,
                    '收至托盘',
                    () => s.host.call('hide'),
                  ),
                SmallIcon(
                  Icons.power_settings_new_rounded,
                  '退出程序',
                  () => quitClient(context, s),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget welcome(BuildContext context) {
    final c = context.c;
    final only = s.current != null;
    final relogin = only && !s.currentAllowed;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 820;
        final image = Image.asset(
          c.dark ? 'assets/starry.webp' : 'assets/meadow.webp',
          fit: BoxFit.cover,
          alignment: const Alignment(.68, 0),
          excludeFromSemantics: true,
        );
        final info = col([
          Row(
            spacing: 7,
            children: [
              Icon(Icons.auto_awesome_rounded, size: 16, color: c.accent),
              Text(
                '星布谷地   /   FISHING',
                style: type(
                  12,
                  color: c.accent,
                  weight: FontWeight.w700,
                  spacing: .85,
                ),
              ),
            ],
          ),
          h(12),
          Text(
            relogin
                ? (s.expired(s.current!) ? '秘钥已到期' : '验证二次密码')
                : only
                ? '仅上报空间'
                : '渔获手账',
            style: type(wide ? 46 : 34, weight: FontWeight.w800, spacing: -1.1),
          ),
          h(12),
          Text(
            relogin
                ? (s.expired(s.current!)
                      ? '试用或使用期限已结束。可添加其他秘钥，或联系开发者。'
                      : '已保留本机秘钥。首次使用需由本人设置二次密码，通过后才能继续查看和同步。')
                : only
                ? '这把秘钥允许上传数据。查看渔获详情需要开启查看权限。'
                : '同步每一竿的收获，查看上鱼趋势、预计收益和实时日志。',
            style: type(15, color: c.second, height: 1.75),
          ),
          h(24),
          FilledButton.icon(
            onPressed: () => relogin
                ? editSpace(
                    context,
                    s,
                    s.expired(s.current!) ? null : s.current,
                  )
                : only
                ? go(5)
                : editSpace(context, s),
            icon: Icon(only ? Icons.sync : Icons.add_rounded),
            label: Text(
              relogin
                  ? (s.expired(s.current!) ? '添加其他秘钥' : '继续验证')
                  : only
                  ? '配置采集'
                  : '添加秘钥',
            ),
          ),
          h(6),
          TextButton.icon(
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            onPressed: () => guard(context, () async {
              await s.host.call('open', Uri.parse(normalizeSite(s.current?.site ?? defaultSite)).origin);
            }),
            label: const Text('访问主站'),
          ),
        ]);
        return SingleChildScrollView(
          padding: EdgeInsets.all(wide ? 32 : 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1050),
              child: col([
                Pane(
                  inset: 0,
                  radius: 28,
                  child: wide
                      ? SizedBox(
                          height: 410,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (r) => const LinearGradient(
                                  colors: [Colors.transparent, Colors.white],
                                  stops: [.32, .62],
                                ).createShader(r),
                                child: image,
                              ),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: SizedBox(
                                  width: 355,
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 32),
                                    child: info,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : col([
                          SizedBox(
                            height: 194,
                            child: ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: (r) => const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.white, Colors.transparent],
                                stops: [.72, 1],
                              ).createShader(r),
                              child: image,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                            child: info,
                          ),
                        ]),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: c.second,
                      ),
                      w(6),
                      Expanded(
                        child: Text(
                          '秘钥由本机加密保存，可与其他设备同时使用。',
                          style: type(12, color: c.second),
                        ),
                      ),
                    ],
                  ),
                ),
              ], gap: 18),
            ),
          ),
        );
      },
    );
  }
}
