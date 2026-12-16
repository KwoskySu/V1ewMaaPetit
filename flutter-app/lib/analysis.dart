part of 'dashboard.dart';

class Trends extends StatelessWidget {
  final DashboardStore s;
  final Scope scope;
  const Trends({required this.s, required this.scope, super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final days = scope.week;
    final valid = days.nonNulls;
    final mean = valid.isEmpty
        ? 0
        : valid.reduce((a, b) => a + b) / valid.length;
    final ceiling = math.max(1, valid.fold<int>(0, math.max));
    return Pane(
      child: col([
        Heading(
          '近 7 日趋势',
          icon: Icons.show_chart_rounded,
          sub: '有记录的日期日均 ${rate(mean)} 尾 · 点选柱形查看当天',
        ),
        h(18),
        SizedBox(
          height: 154,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, v) in days.indexed)
                Expanded(
                  child: Builder(
                    builder: (ctx) {
                      final date = shiftDay(s.today, i - 6);
                      final selected = s.range != 'task' && s.scope.day == date;
                      final bar = selected ? c.accent : c.ocean;
                      return Semantics(
                        button: true,
                        label: '$date · ${numText(v)} 尾',
                        child: InkWell(
                          onTap: v == null
                              ? null
                              : () => s.period(i == 6 ? '' : date),
                          borderRadius: BorderRadius.circular(10),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    numText(v),
                                    style: type(
                                      12,
                                      color: selected ? c.accent : c.text,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              h(7),
                              FractionallySizedBox(
                                widthFactor: .53,
                                child: AnimatedContainer(
                                  duration: Duration(
                                    milliseconds: context.reduce ? 0 : 340,
                                  ),
                                  curve: Curves.easeOutCubic,
                                  height: v == null
                                      ? 3
                                      : math.max(4.0, v / ceiling * 96),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    color: v == null ? c.line : null,
                                    gradient: v == null
                                        ? null
                                        : LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              bar.withValues(
                                                alpha: selected ? 1 : .85,
                                              ),
                                              bar.withValues(
                                                alpha: selected ? 0.76 : .38,
                                              ),
                                            ],
                                          ),
                                  ),
                                ),
                              ),
                              h(8),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  i == 6
                                      ? '今日'
                                      : date.substring(5).replaceAll('-', '/'),
                                  style: type(11, color: c.second),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class AnalysisView extends StatefulWidget {
  final DashboardStore s;
  final Scope data;
  const AnalysisView({super.key, required this.s, required this.data});
  @override
  State<AnalysisView> createState() => _AnalysisState();
}

class _AnalysisState extends State<AnalysisView> {
  bool rates = false;
  int? selected;
  int? selectedHeat;
  late DateTime month;
  Scope get d => widget.data;
  @override
  void initState() {
    super.initState();
    month = DateTime.parse(d.today).copyWith(day: 1);
  }

  @override
  void didUpdateWidget(covariant AnalysisView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data.name != d.name) {
      selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final buckets = d.hours;
    final values = buckets
        .map((item) => rates ? item?.rate : item?.count.toDouble())
        .toList();
    final maximum = math.max(1.0, values.nonNulls.fold<double>(0, math.max));
    final best = values.indexOf(maximum);
    final index =
        selected ?? (best < 0 ? values.indexWhere((e) => e != null) : best);
    final current = index < 0 ? null : buckets[index];
    final heat = d.heat;
    final high = math.max(
      1,
      heat.expand((e) => e).nonNulls.fold<int>(0, math.max),
    );
    final focus = selectedHeat == null
        ? null
        : heat[selectedHeat! ~/ 24][selectedHeat! % 24];
    final recent = obj(widget.s.snapshot['recent']);
    final seconds = amount(recent['seconds']);
    return col([
      Pane(
        child: col([
          const Heading('24 小时分布', icon: Icons.schedule_rounded),
          h(12),
          Wrap(
            spacing: 6,
            children: [
              Pill(
                '上鱼数',
                selected: !rates,
                tap: () => setState(() {
                  rates = false;
                  selected = null;
                }),
              ),
              Pill(
                '每小时效率',
                selected: rates,
                tap: () => setState(() {
                  rates = true;
                  selected = null;
                }),
              ),
            ],
          ),
          if (index < 0)
            const NoRows('这个时段没有分时记录')
          else ...[
            h(14),
            Text(
              '${digits(index)}:00–${digits(index + 1)}:00   ·   ${current == null ? "未记录" : "${current.count} 尾 · ${rate(current.rate)} 尾/小时"}',
              style: type(14, color: c.accent, weight: FontWeight.w700),
            ),
            h(12),
            SizedBox(
              height: 158,
              child: Stack(
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(
                      5,
                      (_) => Divider(height: 1, color: c.line),
                    ),
                  ),
                  Positioned.fill(
                    child: Row(
                      children: [
                        for (final (i, n) in values.indexed)
                          Expanded(
                            child: MouseRegion(
                              onEnter: (_) => setState(() => selected = i),
                              cursor: SystemMouseCursors.click,
                              child: Semantics(
                                label: '$i 时，${rate(n)}',
                                button: true,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setState(() => selected = i),
                                  child: Container(
                                    alignment: Alignment.bottomCenter,
                                    color: index == i
                                        ? c.accent.withValues(alpha: .08)
                                        : null,
                                    child: FractionallySizedBox(
                                      widthFactor: .65,
                                      child: AnimatedContainer(
                                        duration: Duration(
                                          milliseconds: context.reduce
                                              ? 0
                                              : 250,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        height: math.max(
                                          3.0,
                                          (n ?? 0) / maximum * 149,
                                        ),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                          color: n == null
                                              ? c.line
                                              : index == i
                                              ? c.accent
                                              : c.ocean.withValues(alpha: .68),
                                        ),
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
                ],
              ),
            ),
            h(8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (int h = 0; h <= 24; h += 4)
                  Text(digits(h), style: type(11, color: c.second)),
              ],
            ),
          ],
          if (d.pondOnly) ...[
            h(15),
            Text(
              '鱼塘上鱼率 ${d.success}  ·  上鱼 ${numText(d.catches)} 尾 / 抛竿 ${numText(d.casts)} 次',
              style: type(13, color: c.second),
            ),
          ] else if (seconds > 0) ...[
            h(15),
            Text(
              '近 ${seconds ~/ 60} 分钟 · ${amount(recent['catches'])} 尾 / ${rate(hourly({'duration_secs': seconds, 'catches': recent['catches']}))} 尾/时',
              style: type(13, color: c.second),
            ),
          ],
        ]),
      ),
      Pane(
        child: col([
          const Heading(
            '近 7 日时段热力图',
            sub: '按上鱼时刻归日 · 颜色越深数量越多',
            icon: Icons.grid_view_rounded,
          ),
          h(16),
          Row(
            children: [
              w(44),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (int i = 0; i <= 24; i += 4)
                      Text(digits(i), style: type(10, color: c.second)),
                  ],
                ),
              ),
            ],
          ),
          for (int row = 0; row < 7; row++) ...[
            h(4),
            Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    shiftDay(d.today, row - 6).substring(5),
                    style: type(11, color: c.second),
                  ),
                ),
                if (heat[row].nonNulls.isEmpty)
                  Expanded(
                    child: Container(
                      alignment: Alignment.center,
                      height: 24,
                      decoration: BoxDecoration(
                        color: c.low,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text('无分时记录', style: type(11, color: c.second)),
                    ),
                  )
                else
                  for (int hour = 0; hour < 24; hour++)
                    Expanded(
                      child: GestureDetector(
                        onTap: () =>
                            setState(() => selectedHeat = row * 24 + hour),
                        child: Container(
                          height: 24,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: heat[row][hour] == null
                                ? c.low
                                : Color.lerp(
                                    c.low,
                                    c.ocean,
                                    .15 + .85 * heat[row][hour]! / high,
                                  ),
                            border: selectedHeat == row * 24 + hour
                                ? Border.all(color: c.text)
                                : null,
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ],
          h(12),
          Text(
            selectedHeat == null
                ? '点按色块查看每小时渔获'
                : '${shiftDay(d.today, selectedHeat! ~/ 24 - 6)}   ${digits(selectedHeat! % 24)}:00   ·   ${focus == null ? "未记录" : "$focus 尾"}',
            style: type(12, color: c.second),
          ),
        ]),
      ),
      Trends(s: widget.s, scope: d),
      calendar(c),
      breakdown(c),
    ], gap: 16);
  }

  Widget calendar(InkSet c) {
    final first = DateTime(month.year, month.month);
    final next = DateTime(month.year, month.month + 1);
    final finalDay = DateTime(month.year, month.month + 1, 0).day;
    final prev = DateTime(month.year, month.month - 1);
    final values = {
      for (final t in d.days) str(t['day']): amount(t['catches']),
    };
    final active = values.keys.where(
      (date) => date.startsWith(dayText(first).substring(0, 7)),
    );
    final total = active.fold<int>(0, (a, t) => a + values[t]!);
    final earliest = d.days.isEmpty
        ? DateTime.parse(d.today)
        : DateTime.parse(str(d.days.last['day']));
    return Pane(
      child: col([
        Heading(
          '${month.year} 年 ${month.month} 月',
          sub: '${active.length} 天有记录 · ${numText(total)} 尾',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmallIcon(
                Icons.chevron_left_rounded,
                '上月',
                first.isAfter(earliest)
                    ? () => setState(() => month = prev)
                    : null,
              ),
              SmallIcon(
                Icons.chevron_right_rounded,
                '下月',
                next.isAfter(DateTime.parse(d.today))
                    ? null
                    : () => setState(() => month = next),
              ),
            ],
          ),
        ),
        h(16),
        Row(
          children: [
            for (final n in '一二三四五六日'.split(''))
              Expanded(
                child: Center(
                  child: Text(n, style: type(12, color: c.second)),
                ),
              ),
          ],
        ),
        h(8),
        GridView.builder(
          padding: EdgeInsets.zero,
          primary: false,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            crossAxisSpacing: 4,
            mainAxisSpacing: 4,
            mainAxisExtent: 50,
          ),
          itemCount: first.weekday - 1 + finalDay,
          itemBuilder: (context, i) {
            final day = i - first.weekday + 2;
            if (day <= 0) return const SizedBox.shrink();
            final date = dayText(DateTime(month.year, month.month, day));
            final count = values[date];
            final current = d.day == date && d.session == null;
            return Material(
              color: current
                  ? c.accent
                  : count == null
                  ? c.bg
                  : c.tint,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: count == null
                    ? null
                    : () {
                        widget.s.period(date == d.today ? '' : date);
                        Scrollable.ensureVisible(
                          this.context,
                          duration: const Duration(milliseconds: 280),
                          alignment: 0,
                        );
                      },
                child: Center(
                  child: col([
                    Text(
                      '$day',
                      style: type(
                        13,
                        color: current
                            ? c.onAccent
                            : count == null
                            ? c.second
                            : c.text,
                      ),
                    ),
                    if (count != null)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          numText(count),
                          style: type(
                            11,
                            color: current ? c.onAccent : c.accent,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ], align: CrossAxisAlignment.center),
                ),
              ),
            );
          },
        ),
      ]),
    );
  }

  Widget breakdown(InkSet c) {
    final modes = d.session != null
        ? {str(d.session?['mode']): d.summary}
        : obj(d.daily['modes']);
    return Pane(
      child: col([
        const Heading('钓鱼模式对比', icon: Icons.compare_arrows_rounded),
        if (modes.isEmpty) const NoRows('暂无模式统计'),
        for (final entry in modes.entries) ...[
          h(14),
          Row(
            children: [
              Expanded(
                child: Text(
                  mode(entry.key),
                  style: type(14, weight: FontWeight.w700),
                ),
              ),
              Text(
                '${numText(entry.value["catches"])} 尾  ·  ${rate(hourly(obj(entry.value)))} 尾/时',
                style: type(13, color: c.second),
              ),
            ],
          ),
          h(6),
          LinearProgressIndicator(
            value: d.catches == 0
                ? 0
                : amount(entry.value['catches']) / d.catches,
            borderRadius: BorderRadius.circular(10),
          ),
        ],
      ]),
    );
  }
}

class IncomeView extends StatelessWidget {
  final Scope data;
  final DashboardStore s;
  const IncomeView({required this.s, required this.data, super.key});
  @override
  Widget build(BuildContext context) {
    final p = Profit(data, s.profit);
    final c = context.c;
    final known = p.priced > 0;
    Widget valueBox(String name, double value, String icon) {
      return Expanded(
        child: Pane(
          inset: context.narrow ? 13 : 20,
          child: col([
            Row(
              children: [
                FishIcon(icon, size: context.narrow ? 32 : 40),
                w(6),
                Expanded(
                  child: Text(name, style: type(13, color: c.second)),
                ),
              ],
            ),
            h(13),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                known ? numText(value.round()) : '—',
                style: type(32, spacing: -1, weight: FontWeight.w800),
              ),
            ),
            h(5),
            Text(
              known && data.seconds >= 30
                  ? '${numText((value * 3600 / data.seconds).round())} 碎钱/时'
                  : '时薪数据不足',
              style: type(12, color: c.second),
            ),
          ]),
        ),
      );
    }

    final top = p.items.isEmpty ? 0 : number(p.items.first['value']);
    return col([
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          valueBox('生鱼直卖', p.direct, '碎钱'),
          valueBox('时鱼汤', p.soup, '时鱼汤'),
        ],
      ),
      Pane(
        color: c.tint,
        child: col([
          Text(
            known
                ? '加工多得 ${numText(p.gain.round())} 碎钱 · ${percent(p.gain, p.direct)}'
                : '暂无可估价的渔获',
            style: type(16, color: c.accent, weight: FontWeight.w700),
          ),
          h(7),
          Text(
            '已计价 ${numText(p.priced)} 尾 · 保留 ${p.kept} 尾焕彩 · 未计价 ${p.unpriced} 尾',
            style: type(12, color: c.second),
          ),
          Text(
            '可制作 ${numText(p.pots)} 锅时鱼汤，其余 ${numText(p.priced - p.pots * 2)} 尾直卖。',
            style: type(12, color: c.second),
          ),
        ]),
      ),
      Pane(
        onTap: () => editProfit(context, s),
        child: Heading(
          '估算设置',
          icon: Icons.tune_rounded,
          sub:
              '星级 ${s.profit['one']} / ${s.profit['two']} / ${s.profit['three']}　·　倍率 ×${s.profit['multiplier']}',
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
      ),
      Pane(
        child: col([
          const Heading('按当前效率预估', sub: '单位为碎钱，未扣除加工耗时。'),
          h(12),
          Table(
            columnWidths: const {0: FlexColumnWidth(.8)},
            children: [
              _line(c, ['垂钓时长', '直卖', '鱼汤'], title: true),
              for (final hrs in [8, 12, 24])
                _line(c, [
                  '$hrs 小时',
                  for (final v in [p.direct, p.soup])
                    known && data.seconds >= 30
                        ? numText((v * 3600 * hrs / data.seconds).round())
                        : '—',
                ]),
            ],
          ),
        ]),
      ),
      Pane(
        child: col([
          Heading('鱼种收益贡献', sub: '按直卖估价排序 · ${p.items.length} 种'),
          if (p.items.isEmpty) const NoRows('当前时段暂无已计价鱼种'),
          for (final f in p.items)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Row(
                children: [
                  FishIcon(str(f['name']), size: 40),
                  w(11),
                  Expanded(
                    child: col([
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${f['name']} · ${f['count']} 尾',
                              style: type(13),
                            ),
                          ),
                          Text(
                            numText(number(f['value']).round()),
                            style: type(
                              14,
                              color: c.accent,
                              weight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      h(6),
                      LinearProgressIndicator(
                        value: top <= 0 ? 0 : number(f['value']) / top,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
        ]),
      ),
    ], gap: 14);
  }

  TableRow _line(InkSet c, List<String> labels, {bool title = false}) =>
      TableRow(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.line)),
        ),
        children: [
          for (final (i, text) in labels.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: i > 0 ? Alignment.centerRight : Alignment.centerLeft,
                child: Text(
                  text,
                  style: type(
                    title ? 12 : 15,
                    color: title
                        ? c.second
                        : i == 2
                        ? c.accent
                        : c.text,
                    weight: title ? FontWeight.w500 : FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      );
}
