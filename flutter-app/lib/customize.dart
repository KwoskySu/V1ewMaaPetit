part of 'preferences.dart';

class _NoticeCardPreview extends StatelessWidget {
  const _NoticeCardPreview(this.data, this.expanded);
  final Json data;
  final bool expanded;

  Widget thumbnail(Json entry, double size) =>
      NoticeFishIcon(str(entry['fishName']), str(entry['quality']), size: size);

  Widget state(BuildContext context, Json entry) {
    final c = context.c, value = str(entry['state']);
    final tone = switch (value) {
      '挂机中' => c.mint,
      '离线' || '重连中' || '待确认' || '同步延迟' => c.warning,
      _ => c.ocean,
    };
    return Text(
      value,
      style: type(11, color: tone, weight: FontWeight.w700),
      maxLines: 1,
    );
  }

  Widget metric(BuildContext context, Json item) => Row(
    children: [
      Text(str(item['label']), style: type(11, color: context.c.second)),
      w(5),
      Expanded(
        child: Text(
          str(item['value']),
          style: type(12, weight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final details = rows(data['details']);
    final other = rows(data['spaces']);
    final position = str(data['position']);
    final line = str(data[expanded ? 'expandedLine' : 'cardLine']);
    return col([
      Row(
        children: [
          thumbnail(data, 42),
          w(9),
          Expanded(
            child: col([
              Row(
                children: [
                  Expanded(
                    child: Text(
                      str(data['heading']),
                      style: type(14, weight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  w(4),
                  if (!expanded || data['showExpandedState'] != false)
                    state(context, data)
                  else
                    Icon(
                      Icons.circle,
                      size: 7,
                      color: data['state'] == '挂机中'
                          ? c.mint
                          : data['state'] == '离线'
                          ? c.warning
                          : c.ocean,
                    ),
                  if (position.isNotEmpty) ...[
                    w(5),
                    Text(position, style: type(11, color: c.second)),
                  ],
                ],
              ),
              if (line.isNotEmpty)
                Text(
                  line,
                  style: type(12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ], gap: 3),
          ),
        ],
      ),
      if (expanded) ...[
        for (int i = 0; i < details.length; i += 2)
          Row(
            children: [
              Expanded(child: metric(context, details[i])),
              w(6),
              Expanded(
                child: i + 1 < details.length
                    ? metric(context, details[i + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        for (final item in other)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: c.paper,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                thumbnail(item, 31),
                w(7),
                Expanded(
                  child: col([
                    Text(
                      str(item['name']),
                      style: type(12, weight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                    state(context, item),
                  ], gap: 1),
                ),
                w(4),
                Flexible(
                  child: col(
                    [
                      Text(
                        '本次 ${str(item['task'])}',
                        style: type(11, weight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '效率 ${str(item['taskRate'])}',
                        style: type(11, color: c.second),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    gap: 1,
                    align: CrossAxisAlignment.end,
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 15, color: c.second),
              ],
            ),
          ),
      ],
    ], gap: 7);
  }
}

class NoticeEditor extends StatefulWidget {
  final DashboardStore s;
  const NoticeEditor(this.s, {super.key});
  @override
  State<NoticeEditor> createState() => _NoticeState();
}

class _NoticeState extends State<NoticeEditor> {
  DashboardStore get s => widget.s;
  late final title = TextEditingController(text: s.notice.title);
  late List<String> compact = [...s.notice.compact],
      details = [...s.notice.details];
  late Set<String> alerts = {...s.notice.alerts};
  late bool multi = s.notice.multi, name = s.notice.showName;
  late int period = s.notice.realtime ? 0 : s.notice.interval;
  bool busy = false, showDetails = false;
  String error = '';
  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  NoticeOptions get settings => NoticeOptions(
    compact: compact,
    details: details,
    showName: name,
    multi: multi,
    title: title.text.trim(),
    realtime: period == 0,
    interval: period == 0 ? s.notice.interval : period,
    alerts: alerts,
  );

  void defaults() {
    setState(() {
      title.clear();
      compact = [...NoticeOptions.miniDefault];
      details = [...NoticeOptions.moreDefault];
      alerts = {...const NoticeOptions().alerts};
      multi = name = true;
      period = 0;
      error = '';
    });
  }

  Future<void> apply({bool? toggle}) async {
    if (busy) return;
    setState(() {
      error = '';
      busy = true;
    });
    try {
      await s.setNotice(settings);
      if (toggle != null) await s.setMonitoring(toggle);
      if (!mounted) return;
      if (toggle == null) {
        Navigator.pop(context);
        return;
      }
    } catch (e) {
      if (mounted) error = friendly(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget picker(List<String> selected, int max, bool mandatory) {
    final c = context.c;
    return col([
      Row(
        children: [
          Expanded(
            child: Text(
              mandatory ? '折叠态指标' : '展开态追加指标',
              style: type(15, weight: FontWeight.w700),
            ),
          ),
          Text('${selected.length} / $max', style: type(12, color: c.accent)),
        ],
      ),
      Text(
        mandatory ? '按点选顺序排列，至少保留一项。' : '点按下方字段可增减，已选字段可拖动排序。',
        style: type(12, color: c.second),
      ),
      if (selected.isNotEmpty)
        SizedBox(
          height: 42,
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            scrollDirection: Axis.horizontal,
            itemCount: selected.length,
            onReorderItem: (from, to) => setState(() {
              selected.insert(to, selected.removeAt(from));
            }),
            itemBuilder: (context, i) => ReorderableDragStartListener(
              key: ValueKey(selected[i]),
              index: i,
              child: Padding(
                padding: const EdgeInsets.only(right: 5, top: 5, bottom: 5),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: mandatory ? 5 : 8),
                  decoration: BoxDecoration(
                    color: c.tint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.drag_indicator_rounded,
                        size: 15,
                        color: c.accent,
                      ),
                      Text(
                        '${i + 1} ${noticeFields[selected[i]]}',
                        style: type(12, color: c.accent),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      Wrap(
        spacing: 6,
        runSpacing: 7,
        children: [
          for (final e in noticeFields.entries)
            Pill(
              e.value,
              selected: selected.contains(e.key),
              tap: () {
                if (selected.contains(e.key)) {
                  if (mandatory && selected.length == 1) return;
                  setState(() => selected.remove(e.key));
                } else if (selected.length < max) {
                  setState(() => selected.add(e.key));
                } else {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('最多选择 $max 项，请先取消一项')));
                }
              },
            ),
        ],
      ),
    ], gap: 8);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final demo = s.live.isEmpty;
    return col([
      Heading(
        '通知栏设置',
        sub: '上鱼数和效率按各秘钥的本次任务计算',
        trailing: SmallIcon(
          Icons.close_rounded,
          '关闭',
          busy ? null : () => Navigator.pop(context),
        ),
      ),
      h(12),
      Pane(
        color: c.dark ? c.low : c.tint,
        outline: c.line,
        inset: 15,
        radius: 19,
        child: col([
          Row(
            children: [
              const Avatar(size: 24),
              w(7),
              Expanded(
                child: Text(
                  demo ? '$appName · 示例预览' : appName,
                  style: type(12, color: c.second),
                ),
              ),
              IconButton(
                tooltip: showDetails ? '预览折叠' : '预览展开',
                onPressed: () => setState(() => showDetails = !showDetails),
                icon: Icon(
                  showDetails
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                ),
              ),
            ],
          ),
          ListenableBuilder(
            listenable: s,
            builder: (context, _) => _NoticeCardPreview(
              s.notification(options: settings, demo: true),
              showDetails,
            ),
          ),
          if (showDetails) ...[
            h(10),
            Wrap(
              spacing: 18,
              runSpacing: 5,
              children: [
                for (final action in ['立即刷新', '切换秘钥', '停止监控'])
                  Text(
                    action,
                    style: type(12, color: c.accent, weight: FontWeight.w600),
                  ),
              ],
            ),
          ],
        ]),
      ),
      h(10),
      Row(
        children: [
          Expanded(
            child: Text(
              s.monitoring ? '后台同步与通知已开启' : '开启后台同步与通知',
              style: type(15, weight: FontWeight.w700),
            ),
          ),
          Switch(
            value: s.monitoring,
            onChanged: busy ? null : (v) => apply(toggle: v),
          ),
        ],
      ),
      if (error.isNotEmpty) ...[
        Text(error, style: type(13, color: c.warning)),
        TextButton(
          onPressed: () => s.host.call('notificationSettings'),
          child: const Text('打开系统通知设置'),
        ),
      ],
      Text(
        '覆盖升级会保留监控开关和通知设置。Android 15 及以上有后台同步时限，系统暂停后可打开应用恢复。熄屏实时同步会增加耗电和流量。',
        style: type(12, color: c.second, height: 1.55),
      ),
      if (!s.windows) ...[h(13), PowerHelp(s)],
      h(19),
      TextField(
        controller: title,
        maxLength: 18,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          labelText: '自定义标题（留空跟随空间）',
          counterText: '',
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('显示空间名称'),
        value: name,
        onChanged: (v) => setState(() => name = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('多秘钥同屏'),
        subtitle: Text(
          s.viewable.length < 2
              ? '可在「我的」中添加其他查看秘钥。'
              : '展开通知最多同时显示 3 个空间。点选一行切换，或用「切换秘钥」轮看全部 ${s.viewable.length} 个空间。',
          style: type(12, color: c.second, height: 1.5),
        ),
        value: multi,
        onChanged: (v) => setState(() {
          multi = v;
          showDetails = true;
        }),
      ),
      h(12),
      picker(compact, 3, true),
      h(20),
      picker(details, 8, false),
      h(8),

      Text('通知刷新方式', style: type(15, weight: FontWeight.w700)),
      h(5),
      Text(
        period == 0
            ? '所有账号同时监听，有新上报就更新。收起看板后继续运行。'
            : '每 $period 秒查询所有账号。点「立即刷新」可以随时更新。',
        style: type(12, color: c.second, height: 1.5),
      ),
      h(9),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final n in [0, 5, 10, 15, 30, 60])
            Pill(
              n == 0 ? '实时监听' : '$n 秒',
              selected: n == period,
              tap: () => setState(() => period = n),
            ),
        ],
      ),
      h(20),
      Text('提醒类型', style: type(15, weight: FontWeight.w700)),
      h(10),
      Wrap(
        spacing: 6,
        runSpacing: 7,
        children: [
          for (final option in const {
            'completed': '任务完成',
            'ended': '任务结束',
            'radiant': '焕彩',
            'gold': '金色',
            'offline': '离线',
            'error': '异常',
          }.entries)
            Pill(
              option.value,
              selected: alerts.contains(option.key),
              tap: () => setState(() {
                if (!alerts.add(option.key)) alerts.remove(option.key);
              }),
            ),
        ],
      ),
      h(8),
      Text(
        '完成按账本结算提醒。手动停止、取消或中断时发送结束提醒。',
        style: type(12, color: c.second, height: 1.5),
      ),
      h(24),
      Row(
        children: [
          TextButton(
            onPressed: busy ? null : defaults,
            child: const Text('恢复默认'),
          ),
          w(8),
          Expanded(
            child: FilledButton(
              onPressed: busy ? null : () => apply(),
              child: const Text('保存设置'),
            ),
          ),
        ],
      ),
    ]);
  }
}

class ProfitSheet extends StatefulWidget {
  final DashboardStore s;
  const ProfitSheet(this.s, {super.key});
  @override
  State<ProfitSheet> createState() => _ProfitState();
}

class _ProfitState extends State<ProfitSheet> {
  final names = const {
    'one': '一星',
    'two': '二星',
    'three': '三星',
    'multiplier': '时鱼汤倍率（1 至 5）',
  };
  late final controllers = {
    for (final key in names.keys)
      key: TextEditingController(text: widget.s.profit[key].toString()),
  };
  late bool cookAll = widget.s.profit['cookAll'] == true,
      sell = widget.s.profit['sellRadiant'] == true;
  String error = '';
  @override
  void dispose() {
    for (final field in controllers.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> apply() async {
    final values = <String, dynamic>{'cookAll': cookAll, 'sellRadiant': sell};
    for (final field in controllers.entries) {
      final v = num.tryParse(field.value.text.trim());
      final factor = field.key == 'multiplier';
      if (v == null ||
          !v.isFinite ||
          v < (factor ? 1 : 0) ||
          v > (factor ? 5 : 100)) {
        setState(() => error = '请检查${names[field.key]}');
        return;
      }
      values[field.key] = v;
    }
    if (values['one'] + values['two'] + values['three'] == 0) {
      setState(() => error = '至少设置一个大于零的权重');
      return;
    }
    await widget.s.setProfit(values);
    if (mounted) Navigator.pop(context);
  }

  Widget field(String name) => TextField(
    controller: controllers[name],
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: names[name]),
  );
  @override
  Widget build(BuildContext context) => col([
    const Heading('收益估算设置', sub: '各星级权重按比例折算，仅保存在本机。'),
    h(20),
    Row(
      spacing: 9,
      children: [
        for (final name in ['one', 'two', 'three'])
          Expanded(child: field(name)),
      ],
    ),
    h(15),
    field('multiplier'),
    h(10),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('全部可入锅鱼种'),
      subtitle: const Text('关闭时仅使用普通鱼'),
      value: cookAll,
      onChanged: (v) => setState(() => cookAll = v),
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('焕彩按三星价直卖'),
      subtitle: const Text('关闭时保留焕彩，不计入收益'),
      value: sell,
      onChanged: (v) => setState(() => sell = v),
    ),
    if (error.isNotEmpty)
      Text(error, style: type(13, color: context.c.warning)),
    h(16),
    Row(
      children: [
        TextButton(
          onPressed: () async {
            await widget.s.setProfit({...Profit.defaults});
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('恢复默认'),
        ),
        w(8),
        Expanded(
          child: FilledButton(
            onPressed: () => guard(context, apply),
            child: const Text('应用设置'),
          ),
        ),
      ],
    ),
  ]);
}
