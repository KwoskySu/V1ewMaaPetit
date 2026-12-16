import 'package:flutter/material.dart';
import 'design.dart';
import 'store.dart';

/// Android can report standard battery optimization and background restriction.
/// Manufacturer-specific "high background usage" switches remain user-controlled.
class PowerHelp extends StatelessWidget {
  const PowerHelp(this.s, {super.key, this.banner = false});
  final DashboardStore s;
  final bool banner;
  Future<void> showHelp(BuildContext context) => sheet<void>(
    context,
    ListenableBuilder(
      listenable: s,
      builder: (context, _) => _instructions(context),
    ),
    width: 510,
  );

  Widget _instructions(BuildContext context) {
    final c = context.c;
    Widget step(String n, String line) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 11,
      children: [
        CircleAvatar(
          backgroundColor: c.tint,
          foregroundColor: c.accent,
          radius: 13,
          child: Text(n, style: type(12, weight: FontWeight.w700)),
        ),
        Expanded(child: Text(line, style: type(14, height: 1.65))),
      ],
    );
    return col([
      Heading(
        '允许后台高耗电',
        trailing: SmallIcon(
          Icons.close_rounded,
          '关闭',
          () => Navigator.pop(context),
        ),
      ),
      h(10),
      Text(
        '减少锁屏或切到其他应用后，通知更新被系统暂停的情况。',
        style: type(14, color: c.second, height: 1.55),
      ),
      h(19),
      step('1', '打开应用信息，找到「电池」或「耗电管理」。'),
      h(13),
      step('2', '允许后台活动。若系统提供「允许后台高耗电」或「不限制」，请选择对应选项。'),
      h(13),
      step('3', '找不到时，在系统设置中搜索「后台耗电管理」，或打开电池优化列表，选择全部应用中的 V1ewMaaPetit。'),
      h(16),
      Text(
        '不同品牌的菜单名称可能不同。持续同步会增加耗电与流量，Android 的后台同步时限仍然适用。',
        style: type(12, color: c.second, height: 1.6),
      ),
      h(15),
      _status(context),
      h(17),
      if (!s.notificationsAllowed) ...[
        OutlinedButton.icon(
          onPressed: () => guard(context, () async {
            await s.host.call('notificationSettings');
          }),
          icon: const Icon(Icons.notifications_outlined, size: 18),
          label: const Text('打开通知权限'),
        ),
        h(9),
      ],
      FilledButton.icon(
        key: const ValueKey('system-app-battery'),
        onPressed: () => guard(context, s.powerSettings),
        icon: const Icon(Icons.battery_charging_full_rounded, size: 19),
        label: const Text('打开应用信息'),
      ),
      h(6),
      TextButton(
        key: const ValueKey('system-battery-list'),
        onPressed: () => guard(context, () => s.powerSettings(list: true)),
        child: const Text('打开电池优化列表'),
      ),
    ]);
  }

  Widget _status(BuildContext context) {
    final c = context.c;
    final text = !s.powerLoaded
        ? '可在系统设置中检查后台权限'
        : !s.notificationsAllowed
        ? '系统通知未开启'
        : s.backgroundRestricted
        ? '系统限制了后台运行'
        : s.batteryExempt
        ? '已豁免系统电池优化'
        : '系统电池优化中';
    final ok =
        s.batteryExempt && s.notificationsAllowed && !s.backgroundRestricted;
    return Text(
      text,
      style: type(12, color: ok ? c.mint : c.gold, weight: FontWeight.w600),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (banner && !s.showPowerHint) return const SizedBox.shrink();
        return Padding(
          padding: banner
              ? const EdgeInsets.fromLTRB(14, 0, 14, 6)
              : EdgeInsets.zero,
          child: Material(
            color: c.tint,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey(banner ? 'power-banner' : 'power-guide'),
              onTap: () => showHelp(context),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  13,
                  banner ? 6 : 11,
                  7,
                  banner ? 6 : 11,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.battery_charging_full_rounded,
                      color: c.accent,
                      size: 22,
                    ),
                    w(8),
                    Expanded(
                      child: col([
                        Text(
                          !s.notificationsAllowed ? '恢复通知权限' : '后台高耗电设置',
                          style: type(14, weight: FontWeight.w700),
                        ),
                        if (!banner) _status(context),
                        if (!banner)
                          Text(
                            '允许后台活动，减少锁屏后停止更新的情况。',
                            style: type(12, height: 1.45, color: c.second),
                          ),
                      ], gap: 3),
                    ),
                    w(4),
                    Text(
                      '去设置',
                      style: type(13, color: c.accent, weight: FontWeight.w700),
                    ),
                    if (banner)
                      IconButton(
                        tooltip: '不再提醒',
                        onPressed: () => guard(context, s.dismissPower),
                        icon: const Icon(Icons.close_rounded, size: 17),
                      )
                    else
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: c.accent,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
