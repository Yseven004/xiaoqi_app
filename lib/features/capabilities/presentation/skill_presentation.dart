import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../widgets/app_toast.dart';
import '../data/capability_models.dart';
import 'market_ui.dart';

Widget skillDataImage(String data, {BoxFit fit = BoxFit.contain}) {
  try {
    final uri = UriData.parse(data);
    final bytes = uri.contentAsBytes();
    return uri.mimeType == 'image/svg+xml'
        ? SvgPicture.memory(bytes, fit: fit)
        : Image.memory(
            bytes,
            fit: fit,
            gaplessPlayback: true,
            errorBuilder: (_, error, stack) =>
                const Center(child: Text('图片无法显示')),
          );
  } catch (_) {
    return const Center(child: Text('图片无法显示'));
  }
}

const _catalogIconDirectory = 'assets/icons/extension_market/catalog/';

const createSkillSummary = '告诉 π 你想做什么，把任何想法变成能反复使用的插件/技能以及MCP。';
const noteVisualizationSummary = '用图解读懂复杂文字';
const drawingSummary = '把说不清的想法画给 AI 看';
const drawingDisplayName = '绘图';

String? marketCatalogIconPath(String? id) => switch (id) {
  'create-skill' => 'assets/icons/composer-create.svg',
  noteVisualizationSkillId => 'assets/icons/composer-visual.svg',
  'drawing-board' => 'assets/icons/composer-draw.svg',
  'reading-companion' ||
  'online-book-search' ||
  'isbn-scanner' ||
  'notes' ||
  'conversation-notes' ||
  'find-skills' ||
  'skill-installer' ||
  'online-book-search-workflow' ||
  'conversation-notes-skill' => '$_catalogIconDirectory$id.png',
  browserOperationId ||
  'memory-management' ||
  'context-compression' ||
  'markitdown' ||
  'github-repositories-readonly' => '$_catalogIconDirectory$id.svg',
  'offline-speech-input' => 'assets/icons/extensions/sherpa_onnx.webp',
  _ => null,
};

String? marketComponentCatalogId(
  Object? parentCatalogId,
  String componentName,
) {
  if (parentCatalogId != 'conversation-notes') return null;
  return switch (componentName) {
    'conversation-notes' ||
    'skills/conversation-notes' => 'conversation-notes-skill',
    noteVisualizationSkillId ||
    'skills/$noteVisualizationSkillId' => noteVisualizationSkillId,
    _ => null,
  };
}

Map<String, dynamic> marketRecordPresentation(
  CapabilityRecord record, {
  String? fallbackCatalogId,
}) => {
  ...record.presentation,
  'asset_path': ?marketCatalogIconPath(
    record.source['curated_capability_id']?.toString() ?? fallbackCatalogId,
  ),
};

Map<String, dynamic> marketConnectionPresentation(
  McpConnectionRecord connection, {
  String? catalogAsset,
}) => {
  ...connection.presentation,
  ...connection.icon,
  if ((connection.icon['icon_data'] ?? '') == '' &&
      connection.presentation['icon_data'] is String)
    'icon_data': connection.presentation['icon_data'],
  'asset_path':
      ?(marketCatalogIconPath(connection.catalogId) ??
      marketPresentationAsset(connection.icon) ??
      marketPresentationAsset(connection.presentation) ??
      catalogAsset),
};

Widget marketFallbackIcon(String kind) => switch (kind) {
  'plugin' || 'extension' => const FittedBox(
    child: Icon(Icons.power_rounded, color: marketInk),
  ),
  'mcp' => marketIconArtwork('assets/icons/capabilities/mcp_connector.svg'),
  'tool' => marketIconArtwork('assets/images/reading_sidebar_wrench.svg'),
  _ => marketIconArtwork('assets/icons/capabilities/extension.svg'),
};

String? marketPresentationAsset(Map<String, Object?> presentation) {
  final path = presentation['asset_path'] ?? presentation['icon_asset'];
  return path is String &&
          RegExp(
            r'^assets/icons/(?:[\w-]+/)*[\w-]+\.(svg|png|webp)$',
          ).hasMatch(path)
      ? path
      : null;
}

Widget marketIconArtwork(String path, {Widget? fallback}) =>
    path.endsWith('.svg')
    ? SvgPicture.asset(
        path,
        excludeFromSemantics: true,
        errorBuilder: fallback == null ? null : (_, _, _) => fallback,
      )
    : Image.asset(
        path,
        excludeFromSemantics: true,
        fit: BoxFit.contain,
        errorBuilder: fallback == null ? null : (_, _, _) => fallback,
      );

/// The same capability artwork is used in app entry points, menus and market cards.
/// Supply a catalog ID only for a known catalog item, never a personal record ID.
class CapabilityArtwork extends StatelessWidget {
  const CapabilityArtwork({
    this.catalogId,
    this.presentation = const {},
    this.kind = 'skill',
    this.size,
    super.key,
  });

  final String? catalogId;
  final Map<String, dynamic> presentation;
  final String kind;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final data = presentation['icon_data'];
    final asset =
        marketCatalogIconPath(catalogId) ??
        marketPresentationAsset(presentation);
    final fallback = marketFallbackIcon(kind);
    final art = data is String && data.isNotEmpty
        ? skillDataImage(data)
        : asset == null
        ? fallback
        : marketIconArtwork(asset, fallback: fallback);
    return size == null ? art : SizedBox.square(dimension: size, child: art);
  }
}

class SkillPresentationIcon extends StatelessWidget {
  const SkillPresentationIcon(
    this.presentation, {
    this.catalogId,
    this.size = 82,
    this.defaultAsset = 'file-text',
    super.key,
  });
  final Map<String, dynamic> presentation;
  final String? catalogId;
  final double size;
  final String defaultAsset;
  @override
  Widget build(BuildContext context) {
    final asset =
        marketCatalogIconPath(catalogId) ??
        marketPresentationAsset(presentation);
    final art = CapabilityArtwork(
      catalogId: catalogId,
      presentation: presentation,
      kind: defaultAsset,
    );
    if (asset == marketCatalogIconPath('offline-speech-input') &&
        (presentation['icon_data'] ?? '') == '') {
      return SizedBox.square(dimension: size, child: art);
    }
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * .22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            SvgPicture.asset(
              '${marketAssets}detail/presentation-icon-frame.svg',
            ),
            Padding(padding: EdgeInsets.all(size * .16), child: art),
          ],
        ),
      ),
    );
  }
}

Future<String?> pickSkillPresentationImage({bool icon = false}) async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: icon
        ? ['svg', 'png', 'jpg', 'jpeg', 'webp']
        : ['png', 'jpg', 'jpeg', 'webp'],
  );
  if (file == null) return null;
  final length = await file.length();
  if (length == null || length <= 0 || length > 10 * 1024 * 1024) {
    throw const FormatException('请选择不超过 10 MB 的图片');
  }
  final bytes = await file.readAsBytes();
  if (icon && file.name.toLowerCase().endsWith('.svg')) {
    final svg = utf8.decode(bytes);
    if (bytes.length > 128 * 1024 ||
        RegExp(
          r'<!|<\?|\bon\w+\s*=|\bhref\s*=|\bstyle\s*=|url\s*\(',
          caseSensitive: false,
        ).hasMatch(svg) ||
        RegExp(r'<\s*/?\s*([\w:-]+)')
            .allMatches(svg)
            .any(
              (m) => !const {
                'svg',
                'g',
                'path',
                'rect',
                'circle',
                'ellipse',
                'line',
                'polyline',
                'polygon',
                'title',
                'desc',
              }.contains(m.group(1)),
            ) ||
        !RegExp(r'<svg\b').hasMatch(svg)) {
      throw const FormatException('请选择 128 KB 内、不含脚本、外链或嵌入图片的 SVG');
    }
    return 'data:image/svg+xml;base64,${base64Encode(bytes)}';
  }
  final limit = (icon ? 128 : 512) * 1024;
  for (final width in icon ? [256, 192, 128] : [1200, 900, 600]) {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: width,
      allowUpscaling: false,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data != null && data.lengthInBytes <= limit) {
          return 'data:image/png;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))}';
        }
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
  throw FormatException('图片处理后仍超过 ${icon ? "128" : "512"} KB，请选择较小的图片');
}

Future<Map<String, dynamic>?> chooseSkillIcon(
  BuildContext context,
  Map<String, dynamic> current, {
  String defaultAsset = 'file-text',
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  try {
    final data = await pickSkillPresentationImage(icon: true);
    return data == null
        ? null
        : {'icon_asset': defaultAsset, 'icon_data': data};
  } catch (error) {
    if (context.mounted) AppToast.show(context, '$error');
    return null;
  }
}
