import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'design.dart';
import 'model.dart';
import 'store.dart';
import 'preferences.dart';

part 'analysis.dart';
part 'records.dart';

class Dashboard extends StatefulWidget {
  final DashboardStore s;
  final int section;
  final ValueChanged<int> go;
  const Dashboard({
    required this.s,
    required this.section,
    required this.go,
    super.key,
  });
  @override
  State<Dashboard> createState() => _DashState();
}

class _DashState extends State<Dashboard> {
  final scroll = ScrollController();
  DashboardStore get s => widget.s;
  Scope get scope => s.scope;
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void top() {
    if (scroll.hasClients) {
      scroll.animateTo(
        0,
        duration: Duration(milliseconds: context.reduce ? 1 : 330),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> copy() async {
    await Clipboard.setData(ClipboardData(text: scope.digest));
    if (mounted) toast(context, '日报已复制');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (widget.section == 3) return LogView(s: s);
    final data = scope;
    final analysis = widget.section == 1;
    final income = widget.section == 2;
    return LayoutBuilder(
      builder: (context, box) {
        final desktop = box.maxWidth >= 900;
        final padding = box.maxWidth >= 675 ? 26.0 : 15.0;
        final sections = <Widget>[
          if (!analysis && !income) HeroCatch(store: s, scope: data),
          if (analysis || income)
            Row(
              children: [
                Expanded(
                  child: Text(
                    analysis ? '渔获分析' : '收益中心',
                    style: type(25, weight: FontWeight.w800, spacing: -.6),
                  ),
                ),
                Text(
                  '${numText(data.catches)} 尾',
                  style: type(20, color: c.accent, weight: FontWeight.w700),
                ),
              ],
            ),
          PeriodBar(store: s, scope: data, copy: copy),
          if (s.reportError.isNotEmpty)
            Pane(
              inset: 12,
              outline: c.warning.withValues(alpha: .4),
              child: Row(
                children: [
                  Icon(Icons.cloud_off_outlined, color: c.warning),
                  w(10),
                  Expanded(
                    child: Text(
                      [
                        s.reportError,
                        if (s.reconnecting) '正在自动重连（第 ${s.reportRetryCount} 次）',
                        if (s.latestReport != null) '保留上次同步数据',
                      ].join('，'),
                      style: type(13),
                    ),
                  ),
                  TextButton(onPressed: s.refresh, child: const Text('立即重试')),
                ],
              ),
            ),
          if (s.latestReport == null && s.reportError.isEmpty)
            const ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(8)),
              child: LinearProgressIndicator(minHeight: 3),
            ),
          if (s.latestReport != null) ...[
            if (data.daily.isEmpty && data.session == null)
              NoRows(
                data.pondOnly ? '这个时段暂无鱼塘记录。请在新版电脑端同步鱼塘自动钓鱼账本。' : '这个时段还没有渔获记录',
              ),
            if (analysis)
              AnalysisView(s: s, data: data)
            else if (income)
              IncomeView(s: s, data: data)
            else ...[
              MetricTiles(data),
              if (!desktop) RecentPane(s: s, data: data),
              QualityPane(data),
              Trends(s: s, scope: data),
              SpeciesPanel(data),
              SessionsPanel(data, (key) {
                s.drill(key);
                top();
              }),
              if (!desktop) LogPreview(s, () => widget.go(3)),
            ],
          ],
        ];
        final body = col(sections, gap: 16);
        return RefreshIndicator(
          onRefresh: () async {
            s.refresh();
            await Future<void>.delayed(const Duration(milliseconds: 280));
          },
          child: Scrollbar(
            controller: scroll,
            child: SingleChildScrollView(
              controller: scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(padding, 0, padding, 28),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1550),
                  child: desktop
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 20,
                          children: [
                            Expanded(child: body),
                            SizedBox(
                              width: math.min(365, box.maxWidth * .29),
                              child: col([
                                RecentPane(s: s, data: data),
                                QuickSpaces(s, widget.go),
                                LogPreview(s, () => widget.go(3)),
                              ], gap: 16),
                            ),
                          ],
                        )
                      : body,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class NoRows extends StatelessWidget {
  const NoRows(this.message, {super.key});
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 22),
    child: Center(
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: type(13, color: context.c.second),
      ),
    ),
  );
}

class HeroCatch extends StatelessWidget {
  final DashboardStore store;
  final Scope scope;
  const HeroCatch({super.key, required this.store, required this.scope});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final s = store;
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 500;
        final height = compact ? 201.0 : 228.0;
        final loading = s.latestReport == null;
        final sky = c.dark ? 'assets/starry.webp' : 'assets/meadow.webp';
        return Pane(
          inset: 0,
          radius: 26,
          child: SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: c.dark
                          ? const [
                              Color(0xff1b3056),
                              Color(0xff202c5a),
                              Color(0xff142440),
                            ]
                          : const [
                              Color(0xffe3f4ef),
                              Color(0xfff7efcf),
                              Color(0xffcaedff),
                            ],
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.topRight,
                  child: SizedBox(
                    width: box.maxWidth * (compact ? 0.71 : .73),
                    height: height,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => const LinearGradient(
                        colors: [Colors.transparent, Colors.white],
                        stops: [.05, .43],
                      ).createShader(r),
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (r) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white,
                            Colors.white,
                            Colors.transparent,
                          ],
                          stops: [0, .66, .97],
                        ).createShader(r),
                        child: Image.asset(
                          sky,
                          fit: BoxFit.cover,
                          alignment: const Alignment(.79, 0),
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    height: 65,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          (c.dark
                                  ? const Color(0xff1b3056)
                                  : const Color(0xffe3f4ef))
                              .withValues(alpha: .98),
                        ],
                      ),
                    ),
                  ),
                ),
                IgnorePointer(child: CustomPaint(painter: TideLines(c))),
                Padding(
                  padding: EdgeInsets.all(compact ? 18 : 25),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_rounded,
                            size: 16,
                            color: c.gold,
                          ),
                          w(6),
                          Expanded(
                            child: Text(
                              scope.session == null
                                  ? '${scope.name}渔获'
                                  : scope.session?['mode'] == pondMode
                                  ? '鱼塘河钓 · 本次渔获'
                                  : '本次渔获',
                              style: type(15, weight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      SizedBox(
                        width: box.maxWidth * (compact ? 0.55 : .61),
                        height: compact ? 62 : 78,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              AnimatedSwitcher(
                                duration: Duration(
                                  milliseconds: context.reduce ? 0 : 240,
                                ),
                                child: Text(
                                  loading ? '—' : numText(scope.catches),
                                  key: ValueKey(scope.catches),
                                  style: type(
                                    compact ? 64 : 80,
                                    weight: FontWeight.w800,
                                    spacing: -3.4,
                                    height: 1,
                                  ),
                                ),
                              ),
                              w(8),
                              Text(
                                '尾',
                                style: type(
                                  20,
                                  color: c.accent,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      h(4),
                      Text(
                        loading ? '读取中…' : '抛竿 ${numText(scope.casts)} 次',
                        style: type(
                          13,
                          color: c.second,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          spacing: 6,
                          children: [
                            Icon(
                              Icons.timelapse_rounded,
                              size: 15,
                              color: c.accent,
                            ),
                            Text(
                              loading
                                  ? '等待统计'
                                  : '${durationText(scope.seconds)}　·　${scope.count} 场',
                              style: type(13, weight: FontWeight.w600),
                            ),
                            w(2),
                            Text(
                              '北京时间 ${s.today.substring(5)}',
                              style: type(12, color: c.second),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class TideLines extends CustomPainter {
  const TideLines(this.ink);
  final InkSet ink;
  @override
  void paint(Canvas canvas, Size size) {
    final lines = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var k = 0; k < 5; k++) {
      final y = size.height - 17 + k * 4;
      lines.color = ink.ocean.withValues(alpha: .10 + k * .016);
      final p = Path()
        ..moveTo(-4, y)
        ..cubicTo(
          size.width * .3,
          y + 24,
          size.width * .61,
          y - 34,
          size.width + 14,
          y + 3,
        );
      canvas.drawPath(p, lines);
    }
    final stars = Paint()..color = ink.gold.withValues(alpha: .7);
    for (final pos in const [
      (.45, .14, 2.7),
      (.40, .8, 1.9),
      (.54, .19, 1.5),
    ]) {
      final x = size.width * pos.$1, y = size.height * pos.$2, r = pos.$3;
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r * 1.5)
          ..quadraticBezierTo(x, y, x + r, y)
          ..quadraticBezierTo(x, y, x, y + r * 1.5)
          ..quadraticBezierTo(x, y, x - r, y)
          ..quadraticBezierTo(x, y, x, y - r * 1.5),
        stars,
      );
    }
  }

  @override
  bool shouldRepaint(TideLines old) => old.ink.dark != ink.dark;
}

class PeriodBar extends StatelessWidget {
  final DashboardStore store;
  final Scope scope;
  final VoidCallback copy;
  const PeriodBar({
    super.key,
    required this.store,
    required this.scope,
    required this.copy,
  });
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final periods = {'task': '本次', '': '今日', 'week': '近7日', 'all': '总数'};
    final chosen = periods.containsKey(store.range);
    final pond = store.modeFilter == pondMode;
    final count = scope.pondCatches;
    return col([
      Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            selected: !pond,
            button: true,
            child: Pill(
              '全部模式',
              selected: !pond,
              tap: () => store.filterPond(false),
            ),
          ),
          Semantics(
            selected: pond,
            button: true,
            child: Pill(
              count == null ? pondLabel : '$pondLabel  ${numText(count)} 尾',
              key: const ValueKey('pond-filter'),
              icon: Icons.water_rounded,
              selected: pond,
              color: c.ocean,
              tap: () => store.filterPond(true),
            ),
          ),
        ],
      ),
      h(9),
      Row(
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: c.low,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  for (final pair in periods.entries)
                    Expanded(
                      child: Semantics(
                        selected: pair.key == store.range,
                        button: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(19),
                          onTap: () => store.period(pair.key),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            alignment: Alignment.center,
                            height: 34,
                            decoration: BoxDecoration(
                              color:
                                  pair.key == store.range &&
                                      store.sessionId.isEmpty
                                  ? c.paper
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(19),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                pair.value,
                                style: type(
                                  13,
                                  color: pair.key == store.range
                                      ? c.accent
                                      : c.second,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          w(3),
          SmallIcon(
            Icons.calendar_month_outlined,
            '选择日期',
            () => pickDay(context, store),
            selected: !chosen,
          ),
          SmallIcon(
            Icons.copy_rounded,
            '复制日报',
            store.latestReport == null ? null : copy,
          ),
        ],
      ),
      if (scope.session != null && pondStrategy(scope.session!).isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 9),
          child: Text(
            pondStrategy(scope.session!),
            style: type(13, color: c.ocean, weight: FontWeight.w600),
          ),
        ),
      if (!chosen || store.range == 'task' || store.sessionId.isNotEmpty)
        Row(
          children: [
            Expanded(
              child: Text(scope.name, style: type(13, color: c.second)),
            ),
            TextButton(
              onPressed: () =>
                  store.period(store.sessionId.isEmpty ? '' : store.range),
              child: Text(store.sessionId.isEmpty ? '返回今日' : '返回汇总'),
            ),
          ],
        ),
    ]);
  }
}

Future<void> pickDay(BuildContext context, DashboardStore store) async {
  final today = store.today;
  final picked = await sheet<String>(
    context,
    col([
      Heading(
        store.modeFilter == pondMode ? '鱼塘河钓 · 按日期查看' : '按日期查看',
        sub: '按北京时间记录的任务开始日期统计',
      ),
      if (store.scope.days.isEmpty) const NoRows('暂无历史日期'),
      for (final d in store.scope.days)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(str(d['day'])),
          subtitle: d['day'] == today ? const Text('今日') : null,
          trailing: Text(
            '${numText(d['catches'])} 尾',
            style: type(15, color: context.c.accent),
          ),
          onTap: () => Navigator.pop(context, d['day']),
        ),
    ]),
  );
  if (picked != null) store.period(picked == today ? '' : picked);
}

class MetricTiles extends StatelessWidget {
  final Scope data;
  const MetricTiles(this.data, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final sum = data.summary;
    final items = [
      ('每小时平均', rate(data.efficiency), '尾/小时', Icons.speed_rounded, c.ocean),
      ('上鱼率', data.success, '', Icons.track_changes_rounded, c.mint),
      (
        '稀有渔获',
        numText(
          amount(sum['gold_rarity_catches']) + amount(sum['purple_catches']),
        ),
        '尾',
        Icons.auto_awesome_rounded,
        c.gold,
      ),
      (
        data.pondOnly ? '鱼塘累计' : '累计渔获',
        numText(data.totals['catches']),
        '尾',
        Icons.all_inclusive_rounded,
        c.accent,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final n = box.maxWidth >= 542 ? 4 : 2;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final item in items)
              SizedBox(
                width: (box.maxWidth - 10 * (n - 1)) / n,
                child: Pane(
                  inset: 15,
                  radius: 18,
                  child: col([
                    Row(
                      spacing: 6,
                      children: [
                        Icon(item.$4, color: item.$5, size: 17),
                        Expanded(
                          child: Text(
                            item.$1,
                            style: type(12, color: c.second),
                          ),
                        ),
                      ],
                    ),
                    h(10),
                    SizedBox(
                      height: 34,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: item.$2,
                                style: type(
                                  27,
                                  weight: FontWeight.w800,
                                  spacing: -.85,
                                ),
                              ),
                              if (item.$3.isNotEmpty)
                                TextSpan(
                                  text: '  ${item.$3}',
                                  style: type(11, color: c.second),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
          ],
        );
      },
    );
  }
}

class RecentPane extends StatelessWidget {
  const RecentPane({super.key, required this.s, required this.data});
  final DashboardStore s;
  final Scope data;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final last = data.latest;
    final item = obj(last['lastCatch']);
    final name = str(item['name'], '暂无记录');
    final icon = str(obj(data.prices[name])['name'], name);
    final quality = rarity(item);
    final since = beijing(item['time']);
    final gap = since == null
        ? null
        : DateTime.now()
              .toUtc()
              .add(const Duration(hours: 8))
              .difference(since)
              .inSeconds;
    final current = data.report['latestIsCurrent'] != false;
    final running =
        current && s.live['running'] == true && last['status'] == 'running';
    final strategy = pondStrategy(last);
    return Pane(
      child: col([
        Heading(
          data.pondOnly ? '鱼塘最近上鱼' : '最近上鱼',
          icon: Icons.waves_rounded,
          trailing: current
              ? StatusDot(s.live, error: s.failures[s.activeId])
              : null,
        ),
        h(15),
        Row(
          children: [
            Container(
              width: 60,
              height: 60,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.quality(quality).withValues(alpha: .12),
                shape: BoxShape.circle,
                border: Border.all(
                  color: c.quality(quality).withValues(alpha: .22),
                ),
              ),
              child: FishIcon(icon, size: 52),
            ),
            w(12),
            Expanded(
              child: col(
                [
                  Text(
                    name,
                    style: type(
                      19,
                      color: quality == 'normal' ? c.text : c.quality(quality),
                      weight: FontWeight.w700,
                    ),
                  ),
                  Wrap(
                    spacing: 7,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.isNotEmpty)
                        Text(
                          qualityNames[quality]!,
                          style: type(12, color: c.quality(quality)),
                        ),
                      Text(
                        timeText(item['time'], withDay: true),
                        style: type(12, color: c.second),
                      ),
                      if (amount(item['cast']) > 0)
                        Text(
                          '第 ${item['cast']} 竿',
                          softWrap: false,
                          style: type(12, color: c.second),
                        ),
                    ],
                  ),
                ],
                gap: 4,
                align: CrossAxisAlignment.start,
              ),
            ),
          ],
        ),
        if (last.isNotEmpty) ...[
          h(16),
          Divider(height: 1, color: c.line),
          h(12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${mode(last['mode'])} · ${states[last['status']] ?? '最近任务'}',
                  style: type(13, weight: FontWeight.w600),
                ),
              ),
              if (running && gap != null)
                Text(
                  '${shortDuration(gap)}前',
                  style: type(12, color: c.accent),
                ),
            ],
          ),
          h(7),
          Text(
            '本次 ${numText(last['catches'])} 尾  ·  ${durationText(last['duration_secs'])}',
            style: type(13, color: c.second),
          ),
          if (strategy.isNotEmpty) ...[
            h(6),
            Text(
              strategy,
              style: type(13, color: c.ocean, weight: FontWeight.w600),
            ),
          ],
          if ([
            'eats',
            'turnarounds',
            'pier_bypasses',
          ].any(last.containsKey)) ...[
            h(6),
            Text(
              [
                if (last['eats'] != null) '补食 ${last['eats']}',
                if (last['turnarounds'] != null) '掉头 ${last['turnarounds']}',
                if (last['pier_bypasses'] != null)
                  '绕码头 ${last['pier_bypasses']}',
              ].join('   '),
              style: type(12, color: c.second),
            ),
          ],
          if (str(last['stopReason']).isNotEmpty) ...[
            h(6),
            Text(str(last['stopReason']), style: type(12, color: c.warning)),
          ],
        ],
      ]),
    );
  }
}

class QuickSpaces extends StatelessWidget {
  final DashboardStore s;
  final ValueChanged<int> go;
  const QuickSpaces(this.s, this.go, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Pane(
      child: col([
        Heading(
          '其他空间',
          trailing: TextButton(onPressed: () => go(4), child: const Text('管理')),
        ),
        if (s.spaces.length < 2)
          TextButton.icon(
            onPressed: () => editSpace(context, s),
            icon: const Icon(Icons.add),
            label: const Text('添加另一个空间'),
          ),
        for (final v in s.spaces.where((e) => e.id != s.activeId).take(5))
          ListTile(
            contentPadding: EdgeInsets.zero,
            minVerticalPadding: 8,
            onTap: () => guard(context, () => s.select(v)),
            title: Text(
              v.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type(14),
            ),
            subtitle: Text(
              s.failures[v.id] ??
                  (v.canView ? runState(s.status[v.id] ?? {}) : '仅上报'),
              style: type(12, color: c.second),
            ),
            trailing: Text(
              '${numText(s.status[v.id]?['todayCatches'])} 尾',
              style: type(15, color: c.accent, weight: FontWeight.w700),
            ),
          ),
      ]),
    );
  }
}

class QualityPane extends StatelessWidget {
  final Scope data;
  const QualityPane(this.data, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = data.summary;
    final g = amount(d['gold_rarity_catches']),
        p = amount(d['purple_catches']),
        r = amount(d['radiant_catches']);
    final parts = {
      'gold': g,
      'purple': p,
      'normal': math.max(0, data.catches - g - p),
    };
    return Pane(
      child: col([
        Heading(
          '品质构成',
          icon: Icons.donut_large_rounded,
          trailing: Pill('焕彩 $r', color: c.quality('radiant'), compact: true),
        ),
        h(18),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Row(
            children: [
              if (data.catches == 0)
                Expanded(child: Container(height: 11, color: c.low)),
              for (final e in parts.entries)
                if (e.value > 0)
                  Expanded(
                    flex: e.value,
                    child: Container(color: c.quality(e.key), height: 11),
                  ),
            ],
          ),
        ),
        h(16),
        Row(
          children: [
            for (final e in parts.entries)
              Expanded(
                child: col([
                  Text(
                    qualityNames[e.key]!,
                    style: type(12, color: c.quality(e.key)),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      numText(e.value),
                      style: type(21, weight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    percent(e.value, data.catches),
                    style: type(12, color: c.second),
                  ),
                ], gap: 3),
              ),
          ],
        ),
        h(14),
        Text(
          '焕彩计入基础品质　·　脱钩 ${amount(d['escaped'])}　超时 ${amount(d['timeouts'])}',
          style: type(12, color: c.second),
        ),
      ]),
    );
  }
}
