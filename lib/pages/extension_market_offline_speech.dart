part of 'extension_market_page.dart';

const _offlineSpeechEntry = _MarketEntry(
  id: OfflineSpeechPlugin.id,
  name: OfflineSpeechPlugin.title,
  description: '在手机或平板上，把中文语音转成可以编辑的文字。',
  introduction:
      "首次使用时，在 Android 或 iOS 设备上联网下载约 21 MB 的中文语音模型并启用。允许使用麦克风后，按住说出课后疑问，松开后核对文字。\n\n1. 没有网络也能转写\n语音识别在设备上完成。临时没有网络时，仍可以把说的话转成文字。\n\n2. 检查后再发送\n先核对转写出的姓名、数字或专有名词，再把文字发给 π。发送消息和接收在线回复仍需要网络。",
  examples: [
    "在地铁上口述一段读书感想，网络恢复后再发给 π。",
    "说出一道想问的问题，检查书名和人名后再发送。",
    "下课后口述今天的作业，转成文字后再补上交作业的时间。",
  ],
  kind: ExtensionKind.plugin,
  author: '第七世界（插件），k2-fsa（上游引擎）',
  url: 'https://github.com/k2-fsa/sherpa-onnx',
  projectLabel: 'sherpa-onnx',
  displayVersion: '2025-04-01',
  artworkCatalogId: OfflineSpeechPlugin.id,
  keywords: ['语音', '按住说话', '中文', '转写', '语音识别'],
);
