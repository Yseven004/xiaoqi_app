part of 'extension_market_page.dart';

const _offlineSpeechEntry = _MarketEntry(
  id: OfflineSpeechPlugin.id,
  name: OfflineSpeechPlugin.title,
  description: '在设备上把中文语音转成文字。',
  introduction: '首次使用需下载约 21 MB 的中文语音识别模型。安装并启用后，语音在设备上转成文字，转写过程可离线完成。',
  kind: ExtensionKind.plugin,
  author: '第七世界（插件），k2-fsa（上游引擎）',
  url: 'https://github.com/k2-fsa/sherpa-onnx',
  projectLabel: 'sherpa-onnx',
  displayVersion: '2025-04-01',
  artworkCatalogId: OfflineSpeechPlugin.id,
  keywords: ['语音', '按住说话', '中文', '转写', '语音识别'],
);
