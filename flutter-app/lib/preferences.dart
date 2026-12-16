import 'package:flutter/material.dart';
import 'design.dart';
import 'download_controls.dart';
import 'model.dart';
import 'network.dart';
import 'notice.dart';
import 'power.dart';
import 'store.dart';

part 'customize.dart';

Future<void> editSpace(
  BuildContext context,
  DashboardStore s, [
  Space? space,
]) => sheet(context, LoginSheet(s, space));
Future<void> openNotice(BuildContext context, DashboardStore s) async {
  await NoticeFishIcon.prepare();
  if (context.mounted) await sheet(context, NoticeEditor(s), width: 620);
}

Future<void> editProfit(BuildContext context, DashboardStore s) =>
    sheet(context, ProfitSheet(s));
Future<void> quitClient(BuildContext context, DashboardStore s) async {
  if (s.capturing &&
      !await ask(
        context,
        '退出 V1ewMaaPetit？',
        '采集会暂停，下次启动时将恢复。只希望隐藏窗口时可收至托盘。',
        ok: '退出',
      )) {
    return;
  }
  await s.host.call('exit');
}

Future<void> pickSpace(
  BuildContext context,
  DashboardStore s,
  ValueChanged<int> go,
) async {
  final id = await sheet<String>(
    context,
    col([
      const Heading('切换空间', sub: '秘钥仅保存在本机，可同时登录多个设备。'),
      h(10),
      for (final item in s.spaces)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${item.rights} · ${s.timeLabel(item)}\n${Uri.parse(item.site).host}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          leading: Icon(
            Icons.layers_rounded,
            color: s.activeId == item.id ? context.c.accent : context.c.second,
          ),
          trailing: s.activeId == item.id
              ? Icon(Icons.check_circle_rounded, color: context.c.accent)
              : null,
          onTap: () => Navigator.pop(context, item.id),
        ),
      h(10),
      FilledButton.icon(
        onPressed: () => Navigator.pop(context, 'add'),
        icon: const Icon(Icons.add),
        label: const Text('添加秘钥'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, 'all'),
        child: const Text('管理全部空间'),
      ),
    ]),
  );
  if (id == null || !context.mounted) return;
  if (id == 'add') {
    await editSpace(context, s);
    return;
  }
  if (id == 'all') {
    go(4);
    return;
  }
  final v = s.spaces.where((e) => e.id == id).firstOrNull;
  if (v != null) {
    if (!s.canUse(v)) {
      await editSpace(context, s, v);
      return;
    }
    await guard(context, () => s.select(v));
  }
}

class LoginSheet extends StatefulWidget {
  final DashboardStore s;
  final Space? old;
  const LoginSheet(this.s, this.old, {super.key});
  @override
  State<LoginSheet> createState() => _LoginState();
}

class _LoginState extends State<LoginSheet> {
  late final site = TextEditingController(
    text: widget.old?.site ?? widget.s.current?.site ?? defaultSite,
  );
  late final alias = TextEditingController(text: widget.old?.alias);
  final secret = TextEditingController();
  final password = TextEditingController(), confirm = TextEditingController();
  bool? setup;
  bool showPassword = false;
  bool reveal = false, busy = false;
  String error = '';
  @override
  void dispose() {
    site.dispose();
    alias.dispose();
    secret.dispose();
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final base = normalizeSite(site.text);
      final original = widget.old;
      final key = secret.text.trim().isNotEmpty
          ? secret.text.trim()
          : (original != null && original.site == base ? original.token : '');
      if (key.isEmpty) throw const AppError('请输入秘钥，更换服务器需重新填写');
      if (setup == null) {
        final first = await widget.s.api.needsSetup(
          base,
          key,
          viewer: !widget.s.windows,
        );
        if (mounted) {
          setState(() {
            setup = first;
            busy = false;
            reveal = false;
          });
        }
        return;
      }
      if (password.text.isEmpty) throw const AppError('请输入二次密码');
      if (setup!) {
        if (password.text.trim().runes.length < 8 ||
            password.text.runes.length > 128 ||
            password.text.trim() == key) {
          throw const AppError('请使用 8–128 个字符，不能与秘钥相同');
        }
        if (confirm.text != password.text) throw const AppError('两次输入的密码不一致');
      }
      await widget.s.connect(
        base,
        key,
        alias.text,
        replacing: widget.old,
        secondary: password.text,
        confirmation: setup! ? confirm.text : null,
      );
      password.clear();
      confirm.clear();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          if (e is AppError) {
            if (e.reason == 'already_configured') setup = false;
            if (e.reason == 'setup_required') setup = true;
            if ([
              'invalid_secondary',
              'setup_required',
              'already_configured',
            ].contains(e.reason)) {
              password.clear();
              confirm.clear();
            }
          }
          error = friendly(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return PopScope(
      canPop: !busy,
      child: col([
        Heading(
          setup == true
              ? '设置二次密码'
              : setup == false
              ? '验证二次密码'
              : widget.old == null
              ? '添加秘钥'
              : '重新验证秘钥',
          icon: Icons.vpn_key_outlined,
          trailing: SmallIcon(
            Icons.close,
            '关闭',
            busy ? null : () => Navigator.pop(context),
          ),
        ),
        if (setup == null) ...[
          Text(
            widget.s.windows ? '可添加允许查看或上报的秘钥。' : '请输入允许查看的秘钥。',
            style: type(13, color: c.second),
          ),
          h(19),
          TextField(
            controller: site,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            enabled: !busy,
            decoration: const InputDecoration(
              labelText: '服务器地址',
              hintText: 'https://fish.example.org',
              prefixIcon: Icon(Icons.public_rounded),
            ),
          ),
          h(15),
          TextField(
            controller: alias,
            maxLength: 48,
            enabled: !busy,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '本地备注（可选）',
              counterText: '',
              prefixIcon: Icon(Icons.label_outline_rounded),
            ),
          ),
          h(15),
          TextField(
            controller: secret,
            maxLength: 256,
            obscureText: !reveal,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            enabled: !busy,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: widget.old == null ? '秘钥或原查看口令' : '原地址下留空可沿用原秘钥',
              counterText: '',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: SmallIcon(
                reveal
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
                reveal ? '隐藏秘钥' : '显示秘钥',
                () => setState(() => reveal = !reveal),
              ),
            ),
          ),
        ] else ...[
          Text(
            setup!
                ? '首次使用请本人设置 8–128 个字符的密码，与秘钥不同。试用从首次登录成功开始计时。'
                : '请输入首次使用时设置的二次密码。',
            style: type(13, color: c.second, height: 1.55),
          ),
          h(8),
          Text(
            Uri.parse(normalizeSite(site.text)).host,
            style: type(12, color: c.accent),
            overflow: TextOverflow.ellipsis,
          ),
          h(16),
          TextField(
            controller: password,
            autofocus: true,
            enabled: !busy,
            obscureText: !showPassword,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: setup!
                ? TextInputAction.next
                : TextInputAction.done,
            onSubmitted: setup! ? null : (_) => submit(),
            decoration: InputDecoration(
              labelText: setup! ? '新二次密码' : '二次密码',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: SmallIcon(
                showPassword
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
                showPassword ? '隐藏密码' : '显示密码',
                () => setState(() => showPassword = !showPassword),
              ),
            ),
          ),
          if (setup!) ...[
            h(13),
            TextField(
              controller: confirm,
              enabled: !busy,
              obscureText: !showPassword,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(
                labelText: '再次输入二次密码',
                prefixIcon: Icon(Icons.lock_reset_rounded),
              ),
            ),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      setup = null;
                      password.clear();
                      confirm.clear();
                      showPassword = false;
                      error = '';
                    }),
              child: const Text('返回秘钥输入'),
            ),
          ),
        ],
        if (error.isNotEmpty) ...[
          h(10),
          Text(error, style: type(13, color: c.warning)),
        ],
        h(18),
        FilledButton(
          onPressed: busy ? null : submit,
          child: busy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  setup == null
                      ? '下一步'
                      : setup!
                      ? '设置并登录'
                      : '验证并登录',
                ),
        ),
        h(10),
        Text('二次密码不保存在本机。更换服务器需重新输入秘钥。', style: type(12, color: c.second)),
        if (setup == null)
          TextButton(
            onPressed: busy
                ? null
                : () => guard(context, () async {
                    await widget.s.host.call(
                      'open',
                      '${normalizeSite(site.text)}/home#trial',
                    );
                  }),
            child: const Text('免费领取试用秘钥 ↗'),
          ),
      ]),
    );
  }
}

class SpacesView extends StatelessWidget {
  final DashboardStore s;
  final ValueChanged<int> go;
  const SpacesView({required this.s, required this.go, super.key});
  Future<void> action(BuildContext context, String key, Space v) async {
    if (key == 'open') {
      await s.openBrowser(v);
      return;
    }
    if (key == 'edit') {
      await editSpace(context, s, v);
      return;
    }
    if (key == 'remove') {
      if (await ask(
        context,
        '移除「${v.title}」？',
        '只清除此设备的登录信息，服务器上的历史和其他设备不受影响。',
        ok: '移除',
      )) {
        await s.remove(v);
      }
      return;
    }
    if (key == 'name') {
      final field = TextEditingController(text: v.alias);
      final result = await sheet<String>(
        context,
        col([
          const Heading('修改本地备注'),
          h(14),
          TextField(
            controller: field,
            maxLength: 48,
            autofocus: true,
            decoration: const InputDecoration(hintText: '输入空间备注'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, field.text),
            child: const Text('保存'),
          ),
        ]),
      );
      if (result != null) await s.rename(v, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.narrow ? 16 : 26,
        0,
        context.narrow ? 16 : 26,
        32,
      ),
      children: [
        Heading(
          '我的空间',
          sub: '共 ${s.spaces.length} 个空间 · 点击切换',
          trailing: FilledButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('添加秘钥'),
            onPressed: () => editSpace(context, s),
          ),
        ),
        h(16),
        LayoutBuilder(
          builder: (context, box) {
            final n = box.maxWidth >= 1040
                ? 3
                : box.maxWidth >= 695
                ? 2
                : 1;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final v in s.spaces)
                  SizedBox(
                    width: (box.maxWidth - 12 * (n - 1)) / n,
                    child: Builder(
                      builder: (context) {
                        final selected = s.activeId == v.id;
                        final data = s.status[v.id] ?? {};
                        return Pane(
                          inset: 16,
                          outline: selected ? c.accent : null,
                          onTap: () => guard(context, () async {
                            if (!s.canUse(v)) {
                              await editSpace(context, s, v);
                              return;
                            }
                            await s.select(v);
                            if (context.mounted) go(v.canView ? 0 : 5);
                          }),
                          child: col([
                            Row(
                              children: [
                                Icon(
                                  selected
                                      ? Icons.check_circle
                                      : Icons.layers_outlined,
                                  color: selected ? c.accent : c.second,
                                  size: 19,
                                ),
                                w(7),
                                Expanded(
                                  child: Text(
                                    v.title,
                                    style: type(17, weight: FontWeight.w700),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (v.canView && s.canUse(v))
                                  StatusDot(data, error: s.failures[v.id]),
                                PopupMenuButton<String>(
                                  tooltip: '管理空间',
                                  onSelected: (k) => guard(
                                    context,
                                    () => action(context, k, v),
                                  ),
                                  itemBuilder: (_) => [
                                    if (v.canView && s.canUse(v))
                                      const PopupMenuItem(
                                        value: 'open',
                                        child: Text('打开网页版'),
                                      ),
                                    const PopupMenuItem(
                                      value: 'name',
                                      child: Text('修改备注'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('验证秘钥或更换地址'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'remove',
                                      child: Text('从本机移除'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            Text(
                              '${v.rights}  ·  ${Uri.parse(v.site).host}',
                              style: type(12, color: c.second),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            h(6),
                            Text(
                              s.timeLabel(v),
                              style: type(
                                13,
                                color: s.expired(v) ? c.warning : c.accent,
                                weight: FontWeight.w600,
                              ),
                            ),
                            h(10),
                            if (!s.canUse(v))
                              TextButton.icon(
                                onPressed: () => editSpace(context, s, v),
                                icon: const Icon(
                                  Icons.lock_outline_rounded,
                                  size: 17,
                                ),
                                label: Text(
                                  s.expired(v) ? '重新验证有效期' : '验证二次密码',
                                ),
                              )
                            else if (s.failures.containsKey(v.id))
                              Text(
                                s.failures[v.id]!,
                                style: type(13, color: c.warning),
                              )
                            else if (!v.canView)
                              Text(
                                '仅用于同步，无法查看看板',
                                style: type(14, color: c.second),
                              )
                            else ...[
                              Text(
                                '今日 ${numText(data['todayCatches'])} 尾  ·  ${rate(data['catchesPerHour'])} 尾/时',
                                style: type(16, weight: FontWeight.w700),
                              ),
                              h(6),
                              Text(
                                '累计 ${numText(data['totalCatches'])} 尾　最近 ${fishName(data)}',
                                style: type(13, color: c.second),
                              ),
                            ],
                          ]),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
        if (s.spaces.isEmpty) const NoRowsHint(),
        h(18),
        if (!s.windows) ...[
          Pane(
            onTap: () => openNotice(context, s),
            child: Heading(
              '通知栏监控',
              icon: Icons.notifications_outlined,
              sub: s.monitoring
                  ? '监控中 · ${s.notice.refreshLabel}'
                  : '打开后台同步，设置通知内容和告警',
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          ),
          h(12),
        ],
        Pane(
          onTap: () => go(6),
          child: const Heading(
            '偏好设置',
            icon: Icons.tune_rounded,
            trailing: Icon(Icons.chevron_right_rounded),
          ),
        ),
        h(12),
        TextButton.icon(
          onPressed: () => guard(context, () async {
            await s.host.call('open', '${normalizeSite(s.current?.site ?? defaultSite)}/admin');
          }),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('秘钥管理（管理员）'),
        ),
      ],
    );
  }
}

class NoRowsHint extends StatelessWidget {
  const NoRowsHint({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Text(
      '还没有连接空间。可使用原查看口令或新建的秘钥。',
      style: type(14, color: context.c.second),
    ),
  );
}

// Both the home shortcut and the collection page confirm the actual upload
// destination. The space being viewed can be different from the sync target.
Future<void> toggleSync(BuildContext context, DashboardStore s) async {
  if (s.capturing) {
    await guard(context, s.stopCapture);
    return;
  }
  final book = s.syncBook;
  final target = s.syncTarget;
  if (s.detecting || book == null || target == null) {
    s.showSource?.call();
    return;
  }
  final confirmed = await ask(
    context,
    '开始同步？',
    '账本：${book.description}\n空间：${target.title}\n服务器：${target.site}\n仅同步渔获记录、钓鱼状态和脱敏后的钓鱼日志。',
    ok: '开始同步',
  );
  if (!confirmed || !context.mounted || s.capturing) return;
  if (book != s.syncBook || target != s.syncTarget || s.detecting) {
    s.flash('同步来源或目标已变化，请重新确认');
    return;
  }
  await guard(context, s.startCapture);
}

class CaptureView extends StatelessWidget {
  final DashboardStore s;
  const CaptureView({required this.s, super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final src = s.source;
    final options = s.spaces.where((e) => e.canSync && s.canUse(e)).toList();
    final enabled = !s.capturing && !s.detecting;
    final selected = s.syncTarget;
    final book = s.syncBook;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.narrow ? 15 : 26,
        0,
        context.narrow ? 15 : 26,
        30,
      ),
      children: [
        Heading(
          '电脑采集',
          icon: Icons.sync_rounded,
          trailing: Pill(
            s.capturing ? '采集中' : '未启动',
            color: s.capturing ? c.mint : c.second,
            dot: true,
          ),
        ),
        h(18),
        Pane(
          child: col([
            Heading(
              'MaaPetit',
              sub: src == null
                  ? '检查本机端口与配置目录'
                  : '${src.online ? "已连接 · 端口 ${src.port}" : "离线 · 使用本地账本"} · ${src.available.length} 个账号',
            ),
            if (s.detecting) ...[h(16), const LinearProgressIndicator()],
            if (src != null) ...[
              h(10),
              SelectableText(src.root, style: type(13, color: c.second)),
            ],
            if (s.discoveryMessage.isNotEmpty) ...[
              h(12),
              Text(s.discoveryMessage, style: type(13, color: c.warning)),
            ],
            h(18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: enabled ? () => s.detect() : null,
                  icon: const Icon(Icons.radar),
                  label: const Text('自动检测'),
                ),
                OutlinedButton.icon(
                  onPressed: enabled ? () => guard(context, s.pickRoot) : null,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('选择目录'),
                ),
              ],
            ),
          ]),
        ),
        h(14),
        Pane(
          child: col([
            const Heading('同步来源与目标'),
            h(17),
            if (src != null && src.available.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey('${src.root}-${s.bookId}'),
                initialValue: book?.key,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'MaaPetit 账号账本'),
                items: [
                  for (final b in src.available)
                    DropdownMenuItem(
                      value: b.key,
                      child: Text(
                        b.description,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: enabled ? (v) => s.chooseAccount(v!) : null,
              )
            else
              Text('请先选择安装目录并识别账本。', style: type(14, color: c.second)),
            h(16),
            if (options.isNotEmpty)
              DropdownButtonFormField<String>(
                isExpanded: true,
                key: ValueKey('target-${s.targetId}'),
                initialValue: selected?.id,
                decoration: const InputDecoration(labelText: '上报到数据空间'),
                items: [
                  for (final p in options)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(
                        '${p.title} · ${Uri.parse(p.site).host}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: enabled ? (v) => s.chooseTarget(v!) : null,
              )
            else
              TextButton.icon(
                icon: const Icon(Icons.add_rounded),
                label: const Text('添加允许上报的秘钥'),
                onPressed: () => editSpace(context, s),
              ),
            h(12),
            Text(
              '选择历史账本时不会混入其他账号的日志。不同采集电脑请使用不同上报空间，以免相互覆盖。',
              style: type(13, color: c.second, height: 1.65),
            ),
            if (s.captureMessage.isNotEmpty) ...[
              h(14),
              Text(s.captureMessage, style: type(13, color: c.accent)),
            ],
            h(18),
            FilledButton.icon(
              onPressed: s.capturing || s.canStartSync
                  ? () => toggleSync(context, s)
                  : null,
              icon: Icon(
                s.capturing
                    ? Icons.stop_circle_outlined
                    : Icons.play_circle_outline,
              ),
              label: Text(s.capturing ? '停止同步' : '开始同步'),
            ),
          ]),
        ),
        h(14),
        Pane(
          inset: 8,
          child: SwitchListTile(
            title: const Text('登录 Windows 后启动'),
            value: s.autoStart,
            subtitle: const Text('上次运行中退出时会恢复原账本和目标。'),
            onChanged: (v) => guard(context, () => s.startup(v)),
          ),
        ),
      ],
    );
  }
}

class SettingsView extends StatelessWidget {
  final DashboardStore s;
  final ValueChanged<int> go;
  const SettingsView({required this.s, required this.go, super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget tile(IconData icon, String label, String sub, VoidCallback fn) =>
        ListTile(
          leading: Icon(icon, color: c.accent),
          title: Text(label, style: type(15, weight: FontWeight.w600)),
          subtitle: Text(sub, style: type(12, color: c.second)),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: fn,
        );
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.narrow ? 15 : 26,
        0,
        context.narrow ? 15 : 26,
        32,
      ),
      children: [
        Heading(
          '偏好设置',
          trailing: TextButton(
            onPressed: () => go(4),
            child: const Text('管理空间'),
          ),
        ),
        h(12),
        Pane(
          child: col([
            const Heading('外观', icon: Icons.contrast_rounded),
            h(10),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final v in [
                  ('auto', '跟随系统', Icons.brightness_auto_outlined),
                  ('day', '晴空草甸', Icons.wb_sunny_outlined),
                  ('night', '星海夜幕', Icons.dark_mode_outlined),
                ])
                  Pill(
                    v.$2,
                    icon: v.$3,
                    selected: s.theme == v.$1,
                    tap: () => guard(context, () => s.changeTheme(v.$1)),
                  ),
              ],
            ),
          ]),
        ),
        h(14),
        Pane(
          inset: 6,
          child: col([
            if (!s.windows)
              tile(
                Icons.notifications_active_outlined,
                '通知栏与提醒',
                s.monitoring
                    ? '已开启 · ${s.notice.refreshLabel}'
                    : '自定义指标、顺序及稀有提醒',
                () => openNotice(context, s),
              ),
            tile(
              Icons.savings_outlined,
              '收益估算',
              '星级权重、入锅范围与熟练度',
              () => editProfit(context, s),
            ),
            if (s.windows) ...[
              tile(
                Icons.sync_rounded,
                '电脑采集',
                s.capturing ? '记录同步中' : '自动检测、账本和秘钥',
                () => go(5),
              ),
              SwitchListTile(
                value: s.autoStart,
                onChanged: (v) => guard(context, () => s.startup(v)),
                title: Text('开机自启', style: type(15)),
              ),
              tile(
                Icons.minimize_rounded,
                '收至托盘',
                '双击图标恢复窗口',
                () => s.host.call('hide'),
              ),
            ],
            if (s.canRead)
              tile(
                Icons.open_in_new_rounded,
                '打开网页版',
                '使用单次凭证进入当前空间',
                () => guard(context, () => s.openBrowser(s.current!)),
              ),
            tile(
              Icons.system_update_alt_rounded,
              '检查更新',
              '当前版本 ${s.releaseVersion} · ${s.platformLabel}',
              () => sheet(context, UpdateSheet(s), width: 460),
            ),
            tile(
              Icons.source_outlined,
              '项目源码',
              'GNU AGPL-3.0',
              () => guard(context, () async {
                final source = Uri.tryParse(sourceRepository);
                if (source == null || source.scheme != 'https' || source.host.isEmpty || source.userInfo.isNotEmpty) {
                  throw const AppError('项目源码地址必须使用 HTTPS');
                }
                await s.host.call('open', source.toString());
              }),
            ),
            tile(
              Icons.code_rounded,
              'MaaPetit 原项目',
              'github.com/architect9331/MaaPetit',
              () => guard(context, () async {
                await s.host.call('open', maaGithub);
              }),
            ),
            tile(
              Icons.language_rounded,
              '访问主站',
              Uri.parse(normalizeSite(s.current?.site ?? defaultSite)).origin,
              () => guard(context, () async {
                await s.host.call('open', Uri.parse(normalizeSite(s.current?.site ?? defaultSite)).origin);
              }),
            ),
            if (s.windows)
              tile(
                Icons.power_settings_new_rounded,
                '退出程序',
                '关闭窗口默认保留后台采集',
                () => quitClient(context, s),
              ),
          ]),
        ),
        h(22),
        const Center(child: Avatar(size: 64)),
        h(10),
        Text(
          appName,
          textAlign: TextAlign.center,
          style: type(17, weight: FontWeight.w800),
        ),
        h(4),
        Text(
          'v${s.releaseVersion}   ·   星布谷地渔获助手\n社区自托管版 · 非官方工具。',
          style: type(12, color: c.second, height: 1.6),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class UpdateSheet extends StatefulWidget {
  final DashboardStore store;
  const UpdateSheet(this.store, {super.key});
  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<UpdateSheet> {
  Future<ClientRelease> query() {
    final active = widget.store.updates;
    if (active.active && active.release != null) {
      return Future.value(active.release!);
    }
    return widget.store.api.latest(windows: widget.store.windows,site:widget.store.current?.site ?? defaultSite);
  }

  late Future<ClientRelease> result = query();
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return col([
      Heading(
        '检查更新',
        trailing: SmallIcon(Icons.close, '关闭', () => Navigator.pop(context)),
      ),
      h(12),
      Row(
        children: [
          const Avatar(size: 44),
          w(12),
          Expanded(
            child: col([
              Text(appName, style: type(17, weight: FontWeight.w700)),
              Text(
                '当前版本 ${widget.store.releaseVersion} · ${widget.store.platformLabel}',
                style: type(13, color: c.second),
              ),
            ], gap: 3),
          ),
        ],
      ),
      h(18),
      FutureBuilder<ClientRelease>(
        future: result,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return col([
              const LinearProgressIndicator(),
              h(8),
              const Text('正在检查站点最新版本…'),
            ]);
          }
          final release = snapshot.data;
          if (release == null) {
            return col([
              Text(
                friendly(snapshot.error ?? const FormatException()),
                style: type(14, color: c.warning),
              ),
              h(10),
              OutlinedButton(
                onPressed: () => setState(() => result = query()),
                child: const Text('重新检查'),
              ),
            ]);
          }
          return col([
            Text(
              release.newer ? '发现新版本 ${release.version}' : '已是最新版本',
              style: type(18, weight: FontWeight.w800, color: c.accent),
            ),
            h(7),
            Text(
              '站点版本 ${release.version} · ${(release.bytes / 1048576).toStringAsFixed(1)} MB',
              style: type(13, color: c.second),
            ),
            h(8),
            Text('安装包来源 · ${release.origin}。请仅安装可信站点提供的软件。',style:type(13,color:c.second)),
            if (release.notes.isNotEmpty) ...[
              h(10),
              Text(release.notes, style: type(14, height: 1.5)),
            ],
            if (release.newer ||
                (release.version == widget.store.releaseVersion &&
                    release.build ==
                        (widget.store.windows ? buildNumber : androidBuild)))
              DownloadControls(widget.store, release),
          ]);
        },
      ),
      h(16),
      Text(
        '应用内下载支持断点续传与 SHA-256 校验，不会发送秘钥、密码或渔获数据。',
        style: type(12, color: c.second, height: 1.55),
      ),
    ]);
  }
}
