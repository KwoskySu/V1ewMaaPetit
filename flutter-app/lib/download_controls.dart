import 'package:flutter/material.dart';
import 'model.dart';
import 'network.dart';
import 'store.dart';
import 'design.dart';
import 'update.dart';

class DownloadControls extends StatefulWidget {
  const DownloadControls(this.store, this.release, {super.key});
  final DashboardStore store;
  final ClientRelease release;
  @override
  State<DownloadControls> createState() => _DownloadControlsState();
}

class _DownloadControlsState extends State<DownloadControls> {
  bool opening = false;
  String installHint = '';
  Future<void> useDownload() async {
    if (opening) return;
    setState(() {
      opening = true;
      installHint = '';
    });
    try {
      final store = widget.store;
      final name = await store.updates.verifiedName(widget.release);
      if (!mounted) return;
      if (store.windows) {
        await store.host.call('showUpdateFolder');
      } else {
        final outcome = await store.host.call<String>('installUpdate', name);
        if (outcome == 'permission') {
          installHint = '请允许 V1ewMaaPetit 安装应用，返回后再次点「开始安装」。';
        } else if (outcome != 'opened') {
          installHint = '无法打开安装器，请检查系统的安装权限。';
        }
      }
    } catch (e) {
      installHint = e is AppError ? e.message : '无法打开文件，请检查安装包及系统权限。';
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final updates = store.updates;
    final release = widget.release;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final c = context.c;
        final current = updates.matches(release);
        final status = current ? updates.stage : DownloadStage.idle;
        final complete = current && updates.ready;
        final resume = current && updates.received > 0 && !complete;
        return col([
          if (status != DownloadStage.idle) ...[
            h(14),
            LinearProgressIndicator(
              value: status == DownloadStage.verifying
                  ? null
                  : updates.progress.clamp(0.0, 1.0),
              minHeight: 6,
              borderRadius: BorderRadius.circular(8),
            ),
            h(7),
            Text(
              '${(updates.received / 1048576).toStringAsFixed(1)} / ${(release.bytes / 1048576).toStringAsFixed(1)} MB  ·  ${(updates.progress * 100).floor()}%',
              style: type(12, color: c.second),
            ),
            if (updates.message.isNotEmpty) ...[
              h(7),
              Text(
                updates.message,
                style: type(
                  13,
                  color: status == DownloadStage.failed
                      ? c.warning
                      : complete
                      ? c.mint
                      : c.second,
                ),
              ),
            ],
            if (complete && store.windows) ...[
              h(5),
              SelectableText(
                updates.location,
                style: type(12, color: c.second),
              ),
            ],
          ],
          h(10),
          Text(
            store.windows
                ? '保存到系统下载文件夹。升级前先从托盘退出旧版，再运行新文件。'
                : '下载后由系统安装器确认覆盖安装，保留原有账号和通知设置。',
            style: type(13, color: c.second, height: 1.5),
          ),
          if (installHint.isNotEmpty) ...[
            h(8),
            Text(installHint, style: type(13, color: c.gold)),
          ],
          h(12),
          if (complete)
            FilledButton.icon(
              onPressed: opening ? null : useDownload,
              icon: Icon(
                store.windows
                    ? Icons.folder_open_rounded
                    : Icons.install_mobile_rounded,
                size: 18,
              ),
              label: Text(
                opening
                    ? '正在确认文件…'
                    : store.windows
                    ? '打开下载文件夹'
                    : '开始安装',
              ),
            )
          else if (updates.active)
            OutlinedButton.icon(
              onPressed: updates.canPause ? updates.pause : null,
              icon: const Icon(Icons.pause_rounded, size: 18),
              label: Text(updates.canPause ? '暂停下载' : '正在校验安装包…'),
            )
          else
            FilledButton.icon(
              onPressed: () => updates.start(release),
              icon: const Icon(Icons.file_download_outlined),
              label: Text(
                resume
                    ? '继续下载'
                    : release.newer
                    ? '下载新版'
                    : '下载当前版本',
              ),
            ),
          if (status == DownloadStage.failed)
            TextButton(
              onPressed: () => guard(context, () async {
                await store.host.call(
                  'open',
                  '${release.origin}/downloads#${store.windows ? "windows" : "android"}',
                );
              }),
              child: const Text('使用本站分段下载'),
            ),
        ]);
      },
    );
  }
}
