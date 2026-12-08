part of 'extension_market_page.dart';

const _offlineSpeechEntry = _MarketEntry(
  id: OfflineSpeechPlugin.id,
  name: OfflineSpeechPlugin.title,
  description: '在本机把中文语音转成文字',
  kind: ExtensionKind.plugin,
  author: 'π',
  keywords: ['语音', '按住说话', '中文', '转写', '语音识别'],
);

class _OfflineSpeechMarketRow extends StatelessWidget {
  const _OfflineSpeechMarketRow({required this.plugin});

  final OfflineSpeechPlugin plugin;

  @override
  Widget build(BuildContext context) {
    final busy = plugin.installing || plugin.changing;
    final percent = plugin.percent;
    final description = plugin.installing
        ? plugin.cancelling
              ? '正在取消安装…'
              : percent == null
              ? '正在安装…'
              : '正在下载 $percent%'
        : plugin.enabled
        ? '已启用 · 系统识别不可用时使用'
        : plugin.installed
        ? '已安装 · 尚未启用'
        : '仅支持中文，录音留在设备上。下载约 21 MB。';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Image.asset(
                'assets/icons/extensions/sherpa_onnx.webp',
                width: 40,
                height: 40,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      OfflineSpeechPlugin.title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      description,
                      style: const TextStyle(fontSize: 14, color: marketMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (plugin.installing)
                TextButton(
                  onPressed: plugin.cancelling ? null : plugin.cancelInstall,
                  child: const Text('取消'),
                )
              else
                marketButton(
                  plugin.installed
                      ? plugin.enabled
                            ? '关闭'
                            : '启用'
                      : plugin.error == null
                      ? '安装'
                      : '重试',
                  busy
                      ? null
                      : plugin.installed
                      ? () => unawaited(plugin.setEnabled(!plugin.enabled))
                      : () => unawaited(plugin.install()),
                  primary: !plugin.enabled,
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
            ],
          ),
          if (plugin.installing) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: percent == null ? 1 : percent / 100,
              semanticsLabel: '离线语音输入安装进度',
            ),
          ],
          if (plugin.error case final error? when !plugin.installing) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(error, style: const TextStyle(color: marketMuted)),
            ),
          ],
        ],
      ),
    );
  }
}
