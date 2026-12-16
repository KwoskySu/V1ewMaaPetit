part of 'dashboard.dart';

class SpeciesPanel extends StatefulWidget {
  const SpeciesPanel(this.data, {super.key});
  final Scope data;
  @override
  State<SpeciesPanel> createState() => _SpeciesState();
}

class _SpeciesState extends State<SpeciesPanel> {
  final query = TextEditingController();
  String quality = '';
  bool byRarity = false, expand = false;
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = widget.data;
    final list = d.fish.where((f) {
      final basic = ['gold', 'purple'].contains(f['rarity'])
          ? f['rarity']
          : 'normal';
      return (quality.isEmpty ||
              quality == basic ||
              (quality == 'radiant' && amount(f['radiant']) > 0)) &&
          str(
            f['name'],
          ).toLowerCase().contains(query.text.trim().toLowerCase());
    }).toList();
    list.sort((a, b) {
      if (byRarity) {
        const order = ['normal', 'purple', 'gold', 'radiant'];
        final diff = order
            .indexOf(rarity(b))
            .compareTo(order.indexOf(rarity(a)));
        if (diff != 0) return diff;
      }
      return amount(b['count']).compareTo(amount(a['count']));
    });
    final items = list.take(expand ? list.length : 6);
    final maximum = list.fold<int>(
      1,
      (m, v) => math.max(m, amount(v['count'])),
    );
    return Pane(
      child: col([
        Heading(
          '鱼种排行',
          sub: '${list.length} / ${d.fish.length} 种',
          trailing: TextButton.icon(
            icon: const Icon(Icons.sort_rounded, size: 18),
            onPressed: () => setState(() => byRarity = !byRarity),
            label: Text(byRarity ? '按稀有度' : '按数量'),
          ),
        ),
        h(12),
        TextField(
          controller: query,
          onChanged: (_) => setState(() => expand = false),
          decoration: InputDecoration(
            hintText: '搜索鱼种',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: query.text.isEmpty
                ? null
                : SmallIcon(
                    Icons.close_rounded,
                    '清空',
                    () => setState(query.clear),
                  ),
          ),
        ),
        h(11),
        Wrap(
          spacing: 5,
          runSpacing: 6,
          children: [
            for (final e in {'': '全部', ...qualityNames}.entries)
              Pill(
                e.value,
                compact: true,
                selected: quality == e.key,
                tap: () => setState(() {
                  quality = e.key;
                  expand = false;
                }),
              ),
          ],
        ),
        if (items.isEmpty) const NoRows('没有符合条件的鱼种'),
        for (final (i, f) in items.indexed) ...[
          if (i > 0) Divider(height: 1, color: c.line),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${i + 1}',
                    style: type(
                      12,
                      color: i < 3 ? c.gold : c.second,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
                FishIcon(
                  str(obj(d.prices[f['name']])['name'], str(f['name'])),
                  size: 42,
                ),
                w(9),
                Expanded(
                  child: col([
                    Wrap(
                      spacing: 5,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          str(f['name'], '未识别'),
                          style: type(14, weight: FontWeight.w600),
                        ),
                        if (amount(f['radiant']) > 0)
                          Text(
                            '焕彩 ×${f['radiant']}',
                            style: type(11, color: c.quality('radiant')),
                          ),
                        if (['gold', 'purple'].contains(f['rarity']))
                          Text(
                            qualityNames[f['rarity']]!,
                            style: type(11, color: c.quality(f['rarity'])),
                          ),
                      ],
                    ),
                    h(6),
                    LinearProgressIndicator(
                      minHeight: 3.5,
                      value: amount(f['count']) / maximum,
                      color: c.quality(rarity(f)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ]),
                ),
                w(10),
                col([
                  Text(
                    numText(f['count']),
                    style: type(16, weight: FontWeight.w700),
                  ),
                  Text(
                    percent(amount(f['count']), d.catches),
                    style: type(11, color: c.second),
                  ),
                ], align: CrossAxisAlignment.end),
              ],
            ),
          ),
        ],
        if (list.length > 6)
          TextButton(
            onPressed: () => setState(() => expand = !expand),
            child: Text(expand ? '收起鱼种' : '展开全部 ${list.length} 种'),
          ),
      ]),
    );
  }
}

class SessionsPanel extends StatefulWidget {
  const SessionsPanel(this.data, this.open, {super.key});
  final Scope data;
  final ValueChanged<String> open;
  @override
  State<SessionsPanel> createState() => _SessionsState();
}

class _SessionsState extends State<SessionsPanel> {
  bool expand = false, fast = false;
  @override
  Widget build(BuildContext context) {
    final input = widget.data.sessions;
    final c = context.c;
    if (fast) input.sort((a, b) => (hourly(b) ?? 0).compareTo(hourly(a) ?? 0));
    final total = amount(obj(widget.data.daily['summary'])['sessions']);
    final shown = input.take(expand ? input.length : 8);
    return Pane(
      child: col([
        Heading(
          '钓鱼流水',
          sub: '${total == 0 ? input.length : total} 场 · 点选查看单场统计',
          trailing: TextButton.icon(
            onPressed: () => setState(() => fast = !fast),
            icon: const Icon(Icons.sort_rounded, size: 18),
            label: Text(fast ? '按效率' : '按时间'),
          ),
        ),
        if (input.isEmpty) const NoRows('暂无流水'),
        for (final row in shown)
          InkWell(
            onTap: str(row['id']).isEmpty
                ? null
                : () => widget.open(str(row['id'])),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.line)),
              ),
              child: col([
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        mode(row['mode']),
                        style: type(15, weight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      states[row['status']] ?? str(row['status'], '未知'),
                      style: type(
                        12,
                        color: row['status'] == 'running' ? c.mint : c.second,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: c.second,
                    ),
                  ],
                ),
                Text(
                  '${timeText(row['startedAt'], withDay: true)}  ·  ${durationText(row['duration_secs'])}',
                  style: type(12, color: c.second),
                ),
                if (pondStrategy(row).isNotEmpty)
                  Text(pondStrategy(row), style: type(12, color: c.ocean)),
                Wrap(
                  spacing: 10,
                  runSpacing: 5,
                  children: [
                    Text(
                      '上鱼 / 抛竿  ${numText(row['catches'])} / ${numText(row['casts'])}',
                      style: type(12, weight: FontWeight.w600),
                    ),
                    Text(
                      '${rate(hourly(row))} 尾/时',
                      style: type(12, color: c.accent),
                    ),
                    for (final v in [
                      ('radiant_catches', '焕', 'radiant'),
                      ('gold_rarity_catches', '金', 'gold'),
                      ('purple_catches', '紫', 'purple'),
                    ])
                      Text(
                        '${v.$2} ${amount(row[v.$1])}',
                        style: type(12, color: c.quality(v.$3)),
                      ),
                  ],
                ),
              ], gap: 5),
            ),
          ),
        if (input.length > 8)
          TextButton(
            onPressed: () => setState(() => expand = !expand),
            child: Text(
              expand
                  ? '收起流水'
                  : total > input.length
                  ? '展开最近 ${input.length} 场'
                  : '展开全部流水',
            ),
          ),
      ]),
    );
  }
}

String logText(Json item) =>
    '[${timeText(item['time'])}] [${logLevels[item['level']] ?? '信息'}] [${item['source']}] ${item['text']}';

class LogLine extends StatelessWidget {
  const LogLine(this.item, {this.short = false, super.key});
  final Json item;
  final bool short;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final color = switch (item['level']) {
      'success' => c.mint,
      'warning' => c.gold,
      'error' => c.warning,
      'focus' => c.accent,
      _ => c.ocean,
    };
    final text = str(item['text']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: col([
        Row(
          children: [
            Text(timeText(item['time']), style: type(11, color: c.second)),
            w(9),
            Text(
              logLevels[item['level']] ?? '信息',
              style: type(12, color: color, weight: FontWeight.w700),
            ),
            w(9),
            Expanded(
              child: Text(
                str(item['source']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(11, color: c.second),
              ),
            ),
            if (amount(item['repeats']) > 1)
              Text('×${item['repeats']}', style: type(12, color: c.accent)),
          ],
        ),
        h(5),
        Text(
          text,
          maxLines: short ? 2 : null,
          overflow: short ? TextOverflow.ellipsis : null,
          style: type(
            13,
            color: item['level'] == 'error' ? c.warning : c.text,
            height: 1.55,
          ),
        ),
      ]),
    );
  }
}

class LogPreview extends StatelessWidget {
  const LogPreview(this.s, this.open, {super.key});
  final DashboardStore s;
  final VoidCallback open;
  @override
  Widget build(BuildContext context) => Pane(
    child: col([
      Heading(
        '实时日志',
        sub: s.paused
            ? '已暂停'
            : s.modeFilter == pondMode
            ? '全部模式 · 2.8 秒刷新'
            : '2.8 秒刷新',
        icon: Icons.rss_feed_rounded,
        trailing: SmallIcon(Icons.open_in_full_rounded, '查看全部日志', open),
      ),
      if (s.logs.isEmpty) const NoRows('暂无运行日志'),
      for (final item in s.logs.reversed.take(4)) LogLine(item, short: true),
    ]),
  );
}

class LogView extends StatefulWidget {
  const LogView({required this.s, super.key});
  final DashboardStore s;
  @override
  State<LogView> createState() => _LogState();
}

class _LogState extends State<LogView> {
  final ctrl = ScrollController();
  final query = TextEditingController();
  String level = '';
  bool concise = true;
  @override
  void dispose() {
    ctrl.dispose();
    query.dispose();
    super.dispose();
  }

  void top() {
    if (ctrl.hasClients) {
      ctrl.animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  List<Json> filtered() {
    final input = widget.s.logs;
    final q = query.text.trim().toLowerCase();
    final out = <Json>[];
    for (final l in input.reversed) {
      final text = str(l['text']);
      if (q.isNotEmpty && !'$text ${l['source']}'.toLowerCase().contains(q)) {
        continue;
      }
      if (level == 'catch') {
        if (!RegExp('渔获|鱼获|钓获|上鱼|收竿|钓到|巡逻结算|鱼塘结算').hasMatch(text)) continue;
      } else if (level == 'pond') {
        if (!RegExp('鱼塘|河钓|白线巡塘').hasMatch(text)) continue;
      } else if (level == 'warn') {
        if (!['warning', 'error'].contains(l['level'])) continue;
      } else if (level.isNotEmpty && l['level'] != level) {
        continue;
      }
      if (concise &&
          out.isNotEmpty &&
          out.last['source'] == l['source'] &&
          out.last['level'] == l['level'] &&
          out.last['text'] == l['text']) {
        out.last['repeats'] = amount(out.last['repeats']) + 1;
      } else {
        out.add({...l, 'repeats': 1});
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final data = filtered();
    final c = context.c;
    final filters = {
      '': '全部',
      'catch': '渔获',
      'pond': '鱼塘',
      'warn': '警错',
      ...logLevels,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.narrow ? 14 : 25,
        0,
        context.narrow ? 14 : 25,
        12,
      ),
      child: Pane(
        inset: 14,
        child: Column(
          children: [
            Heading(
              '实时日志',
              sub: s.paused
                  ? '已暂停 · ${s.unread} 条新消息'
                  : '2.8 秒刷新 · ${data.length} 条 · 最新在上',
              trailing: SmallIcon(
                s.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                s.paused ? '继续' : '暂停',
                s.toggleLogs,
                selected: s.paused,
              ),
            ),
            h(12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: query,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '搜索日志或来源',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: query.text.isEmpty
                          ? null
                          : SmallIcon(
                              Icons.clear,
                              '清空',
                              () => setState(query.clear),
                            ),
                    ),
                  ),
                ),
                w(7),
                PopupMenuButton<String>(
                  tooltip: '筛选级别',
                  initialValue: level,
                  onSelected: (v) {
                    setState(() => level = v);
                    top();
                  },
                  itemBuilder: (_) => [
                    for (final e in filters.entries)
                      PopupMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  child: Pill(filters[level]!, icon: Icons.filter_list_rounded),
                ),
              ],
            ),
            h(8),
            Row(
              children: [
                Pill(
                  concise ? '精简' : '原文',
                  icon: Icons.short_text,
                  selected: concise,
                  tap: () => setState(() => concise = !concise),
                ),
                const Spacer(),
                SmallIcon(
                  Icons.copy_all_rounded,
                  '复制筛选结果',
                  data.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(
                            ClipboardData(
                              text: data.reversed.map(logText).join('\n'),
                            ),
                          );
                          if (context.mounted) {
                            toast(context, '已复制 ${data.length} 条日志');
                          }
                        },
                ),
                TextButton.icon(
                  onPressed: top,
                  icon: const Icon(Icons.vertical_align_top, size: 17),
                  label: const Text('最新'),
                ),
              ],
            ),
            Divider(height: 9, color: c.line),
            Expanded(
              child: data.isEmpty
                  ? Center(
                      child: NoRows(
                        s.reportError.isEmpty ? '没有匹配的日志' : s.reportError,
                      ),
                    )
                  : Scrollbar(
                      controller: ctrl,
                      child: ListView.separated(
                        controller: ctrl,
                        padding: const EdgeInsets.only(right: 5),
                        itemCount: data.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: c.line),
                        itemBuilder: (context, i) => InkWell(
                          onTap: () => sheet(
                            context,
                            col([
                              const Heading('日志详情'),
                              h(14),
                              SelectableText(logText(data[i])),
                              h(15),
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('关闭'),
                              ),
                            ]),
                          ),
                          child: LogLine(data[i], short: concise),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
