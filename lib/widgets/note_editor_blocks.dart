import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/note_editor_block_ops.dart';
import 'note_editor_media_layout.dart';
import '../services/note_editor_visual_artifact.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import 'image_generation_glow.dart';
import 'note_editor_host.dart';
import 'note_editor_selection.dart';
import 'note_editor_media_players.dart';

const _cardInsets = EdgeInsets.symmetric(vertical: 10);

/// Empty block waiting for a picture, a file or a link.
class NotePlaceholderEmbedBuilder extends quill.EmbedBuilder {
  const NotePlaceholderEmbedBuilder({required this.host});

  final NoteEditorBlockHost host;

  @override
  String get key => notePlaceholderKey;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final payload = _payload(embedContext);
    final kind = payload?['kind'] as String? ?? 'file';
    final blockId = payload?['blockId'] as String? ?? '';
    if (embedContext.inline) {
      return Text(_kindLabel(kind), style: embedContext.textStyle);
    }
    final child = _PlaceholderBlock(host: host, kind: kind, blockId: blockId);
    return kind == 'image' || kind == 'video'
        ? _mediaFrame(host, embedContext, child, payload)
        : Padding(
            padding: _cardInsets,
            child: NoteEditorEmbeddedTapRegion(
              isolateFocus: !host.readOnly,
              child: child,
            ),
          );
  }
}

mixin _InlineLabelSpan on quill.EmbedBuilder {
  @override
  WidgetSpan buildWidgetSpan(Widget widget) => WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: widget,
  );
}

/// Imported picture, audio, video or file.
class NoteAttachmentEmbedBuilder extends quill.EmbedBuilder
    with _InlineLabelSpan {
  const NoteAttachmentEmbedBuilder({
    required this.host,
    this.inlineLabel = false,
  });

  final NoteEditorBlockHost host;
  final bool inlineLabel;

  @override
  String get key =>
      inlineLabel ? noteInlineAttachmentViewKey : 'note_attachment';

  @override
  bool get expanded => !inlineLabel;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final payload = inlineLabel
        ? noteOpPayload(
            noteUnprojectInlineAttachment({
              'insert': embedContext.node.value.toJson(),
            }),
          )
        : _payload(embedContext);
    if (payload == null) return const _UnsupportedBlock('附件无法显示');
    final path = _textField(payload, 'relativePath') ?? '';
    final name = _textField(payload, 'name') ?? '附件';
    final kind = _textField(payload, 'kind') ?? 'file';
    if (path.isEmpty) {
      return embedContext.inline
          ? Text('附件缺失 · $name', style: embedContext.textStyle)
          : _UnsupportedBlock('附件缺失 · $name');
    }
    if (kind == 'audio' || kind == 'file' || embedContext.inline) {
      return _InlineLabel(
        host: host,
        icon: switch (kind) {
          'audio' => PhosphorIconsRegular.musicNote,
          'image' => PhosphorIconsRegular.imageSquare,
          'video' => PhosphorIconsRegular.videoCamera,
          _ => PhosphorIconsRegular.file,
        },
        name: name,
        target: path,
        style: embedContext.textStyle,
        inSpan: embedContext.inline,
        node: embedContext.node,
        audio: kind == 'audio'
            ? () async {
                final file = await host.resolveAttachment(path);
                return file == null ? null : DeviceFileSource(file.path);
              }
            : null,
      );
    }
    if (kind == 'image') {
      return _mediaFrame(
        host,
        embedContext,
        _AttachmentImage(
          key: ValueKey(path),
          host: host,
          path: path,
          name: name,
        ),
        payload,
      );
    }
    if (kind == 'video') {
      return _mediaFrame(
        host,
        embedContext,
        NoteEditorVideoPlayer(
          key: ValueKey(path),
          resolve: () => host.resolveAttachment(path),
        ),
        payload,
      );
    }
    return Padding(
      padding: _cardInsets,
      child: _AttachmentFile(host: host, path: path, name: name, kind: kind),
    );
  }
}

const noteEditorLinkKey = 'pi_note_link';

Map<String, dynamic> noteEditorLinkBlock(String name, Uri uri) {
  if (_webUri(uri.toString()) == null) throw const FormatException('链接无效');
  return {
    'insert': {
      noteEditorLinkKey: jsonEncode({
        'name': name.trim().isEmpty ? uri.host : name.trim(),
        'url': uri.toString(),
      }),
    },
  };
}

class NoteEditorLinkEmbedBuilder extends quill.EmbedBuilder
    with _InlineLabelSpan {
  const NoteEditorLinkEmbedBuilder({required this.host});

  final NoteEditorBlockHost host;

  @override
  String get key => noteEditorLinkKey;

  @override
  bool get expanded => false;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final payload = _payload(embedContext);
    final uri = _webUri(_textField(payload, 'url') ?? '');
    if (uri == null) return Text('链接不可用', style: embedContext.textStyle);
    return _InlineLabel(
      host: host,
      icon: PhosphorIconsRegular.link,
      name: _textField(payload, 'name') ?? uri.host,
      target: uri.toString(),
      style: embedContext.textStyle,
      inSpan: embedContext.inline,
      node: embedContext.node,
    );
  }
}

Uri? _webUri(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
          const {'http', 'https'}.contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

class _InlineLabel extends StatelessWidget {
  const _InlineLabel({
    required this.host,
    required this.icon,
    required this.name,
    required this.target,
    required this.style,
    required this.inSpan,
    required this.node,
    this.audio,
  });

  final NoteEditorBlockHost host;
  final IconData icon;
  final String name;
  final String target;
  final TextStyle style;
  final bool inSpan;
  final quill.Embed node;
  final Future<Source?> Function()? audio;

  Future<void> _activate(BuildContext context, int revision) async {
    if (revision != CapabilityCloudSync.instance.emailSessionRevision.value) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (audio case final resolve?) {
      await showNoteEditorPopover<void>(
        context: context,
        anchor: context,
        builder: (_) => guardPrivateAnnotationContent(
          revision,
          NoteEditorAudioPlayer(resolve: resolve),
        ),
      );
    } else {
      await host.onOpenAttachment(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    final onCaret = host.readOnly || !inSpan ? null : host.onInlineCaret;
    final label = Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      heightFactor: 1,
      child: NoteEditorEmbeddedTapRegion(
        child: Semantics(
          button: icon != PhosphorIconsRegular.link,
          link: icon == PhosphorIconsRegular.link,
          child: NoteEditorPressable(
            onTap: (anchor) => _activate(anchor, revision),
            persistent: audio != null,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  color: noteEditorSelection,
                  size: style.fontSize ?? noteBodySize,
                  applyTextScaling: !inSpan,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(color: noteEditorSelection),
                    // The surrounding WidgetSpan already scales its content.
                    textScaler: inSpan ? TextScaler.noScaling : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (onCaret == null || node.parent == null) return label;
    const edgeWidth = 8.0;
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: edgeWidth),
          child: label,
        ),
        for (final before in [true, false])
          PositionedDirectional(
            start: before ? 0 : null,
            end: before ? null : 0,
            top: 0,
            bottom: 0,
            width: edgeWidth,
            child: NoteEditorEmbeddedTapRegion(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {
                  if (node.parent == null) return;
                  onCaret(
                    TextPosition(
                      offset: node.documentOffset + (before ? 0 : 1),
                      affinity: before
                          ? TextAffinity.downstream
                          : TextAffinity.upstream,
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// Visualization or generated picture block, including its pending states.
class NoteInteractiveEmbedBuilder extends quill.EmbedBuilder {
  const NoteInteractiveEmbedBuilder({required this.host});

  final NoteEditorBlockHost host;

  @override
  String get key => 'pi_note_interactive';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final payload = _payload(embedContext);
    if (payload == null) return const _UnsupportedBlock('可视化无法显示');
    if (embedContext.inline) {
      return Text(
        payload['title'] as String? ?? '可视化',
        style: embedContext.textStyle,
      );
    }
    return _mediaFrame(
      host,
      embedContext,
      _InteractiveBlock(host: host, payload: payload),
      payload,
    );
  }
}

class NoteMediaLinkEmbedBuilder extends quill.EmbedBuilder
    with _InlineLabelSpan {
  const NoteMediaLinkEmbedBuilder({required this.host});

  final NoteEditorBlockHost host;

  @override
  String get key => 'pi_note_media_link';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final payload = _payload(embedContext);
    final url = _textField(payload, 'url') ?? '';
    final uri = _webUri(url);
    if (uri == null) {
      return const _UnsupportedBlock('媒体链接不可用');
    }
    final audio = payload?['kind'] == 'audio';
    if (audio || embedContext.inline) {
      return _InlineLabel(
        host: host,
        icon: audio
            ? PhosphorIconsRegular.musicNote
            : PhosphorIconsRegular.link,
        name: uri.host,
        target: url,
        style: embedContext.textStyle,
        inSpan: embedContext.inline,
        node: embedContext.node,
        audio: audio ? () async => UrlSource(url) : null,
      );
    }
    return _mediaFrame(
      host,
      embedContext,
      NoteEditorVideoPlayer(
        key: ValueKey(uri),
        uri: uri,
        onOpenExternally: () => unawaited(host.onOpenAttachment(url)),
      ),
      payload,
    );
  }
}

/// Picture embeds written by earlier versions of the editor.
class NoteLegacyImageEmbedBuilder extends quill.EmbedBuilder {
  const NoteLegacyImageEmbedBuilder({required this.host});

  final NoteEditorBlockHost host;

  @override
  String get key => 'image';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final raw = embedContext.node.value.data;
    final payload = _payload(embedContext);
    final source = _textField(payload, 'source') ?? (raw is String ? raw : '');
    if (source.isEmpty) return const _UnsupportedBlock('图片无法显示');
    if (embedContext.inline) return Text('图片', style: embedContext.textStyle);
    final uri = Uri.tryParse(source);
    if (uri != null && const {'http', 'https'}.contains(uri.scheme)) {
      return _mediaFrame(
        host,
        embedContext,
        _ResolvedMediaImage(image: NetworkImage(source), name: '图片'),
        payload,
      );
    }
    return _mediaFrame(
      host,
      embedContext,
      _AttachmentImage(host: host, path: source, name: '图片'),
      payload,
    );
  }
}

class NoteDividerEmbedBuilder extends quill.EmbedBuilder {
  const NoteDividerEmbedBuilder();

  @override
  String get key => 'divider';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) =>
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Divider(height: 1, color: noteEditorDivider),
      );
}

class NoteFormulaEmbedBuilder extends quill.EmbedBuilder {
  const NoteFormulaEmbedBuilder();

  @override
  String get key => 'formula';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final raw = embedContext.node.value.data;
    final source = raw is String ? raw : raw?.toString() ?? '';
    if (source.isEmpty) return const _UnsupportedBlock('公式为空');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Math.tex(
        source,
        mathStyle: MathStyle.display,
        textStyle: const TextStyle(color: noteEditorInk, fontSize: 18),
        onErrorFallback: (error) => Text(
          source,
          style: const TextStyle(color: noteEditorInk, fontSize: 16),
        ),
      ),
    );
  }
}

/// Visualization blocks written before the interactive format existed.
class NoteLegacyVisualizationEmbedBuilder extends quill.EmbedBuilder {
  const NoteLegacyVisualizationEmbedBuilder(this.host);
  final NoteEditorBlockHost host;

  @override
  String get key => 'pi_note_visualization';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final payload = _payload(embedContext);
    final title = payload?['title'] as String? ?? '可视化';
    final items = (payload?['items'] as List? ?? const []).whereType<Map>();
    final layout = payload?['layout'];
    final storedAspect = layout is Map ? layout['aspect'] : null;
    final aspect =
        storedAspect is num && storedAspect.isFinite && storedAspect > 0
        ? storedAspect.toDouble()
        : 4 / 3;
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    Widget artwork(BuildContext _) => ColoredBox(
      color: noteEditorBlockFill,
      child: FittedBox(
        alignment: Alignment.topLeft,
        fit: BoxFit.contain,
        child: SizedBox(
          width: 300,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: noteEditorInk,
                  ),
                ),
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      [
                        item['label'],
                        item['value'],
                        item['detail'],
                      ].whereType<Object>().join(' · '),
                      style: const TextStyle(
                        fontSize: 14,
                        color: noteEditorInk,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return _mediaFrame(
      host,
      embedContext,
      NoteMediaContent(
        aspect: aspect,
        artwork: artwork,
        onPreview: () => unawaited(
          showNoteMediaPreview(
            context,
            aspect: aspect,
            artwork: artwork,
            accountRevision: revision,
          ),
        ),
        child: artwork(context),
      ),
      payload,
    );
  }
}

class NoteUnknownEmbedBuilder extends quill.EmbedBuilder {
  const NoteUnknownEmbedBuilder();

  @override
  String get key => 'unsupported_note_embed';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) =>
      const _UnsupportedBlock('此内容暂不支持预览');
}

Map<String, dynamic>? _payload(quill.EmbedContext embedContext) {
  final raw = embedContext.node.value.data;
  if (raw is! String) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

String? _textField(Map<String, dynamic>? data, String key) =>
    data?[key] is String ? data![key] as String : null;

Widget _mediaFrame(
  NoteEditorBlockHost host,
  quill.EmbedContext embed,
  Widget child, [
  Map<String, dynamic>? payload,
]) {
  final key = embed.node.value.type;
  final placeholder =
      key == notePlaceholderKey ||
      (key == 'pi_note_interactive' &&
          _textField(payload, 'relativePath') == null);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: NoteMediaLayout(
      key: ValueKey(
        payload?['blockId'] ??
            payload?['relativePath'] ??
            payload?['url'] ??
            payload?['source'] ??
            embed.node.value.type,
      ),
      host: host,
      embed: embed,
      blockId: _textField(payload, 'blockId'),
      layout: payload?['layout'],
      mediaAlignment: payload?['mediaAlignment'],
      mediaCropTop: payload?['mediaCropTop'],
      mediaCropBottom: payload?['mediaCropBottom'],
      placeholder: placeholder,
      video: payload?['kind'] == 'video',
      separateArtworkCrop: key == 'pi_note_interactive',
      offset: () => _mediaFrameOffset(embed, payload),
      contentIdentity: (
        key,
        payload?['relativePath'] ?? payload?['url'] ?? payload?['source'],
      ),
      child: child,
    ),
  );
}

int? _mediaFrameOffset(
  quill.EmbedContext embed,
  Map<String, dynamic>? payload,
) {
  // Quill 11.5.1 passes a detached node for custom embeds transformed for
  // display. The attached standard embed and stable custom block ID identify
  // their document locations without relying on Quill rendering internals.
  if (embed.node.parent != null) return embed.node.documentOffset;
  final ops = noteOpsFromDocument(embed.controller.document);
  if (_textField(payload, 'blockId') case final blockId?) {
    return noteBlockOffset(ops, blockId);
  }
  final path = _textField(payload, 'relativePath');
  final url = _textField(payload, 'url');
  if (path == null && url == null) return null;
  int? match;
  var offset = 0;
  for (final op in ops) {
    if (noteIsFullWidthMedia(op) &&
        ((path != null && noteOpPayload(op)?['relativePath'] == path) ||
            (url != null && noteOpPayload(op)?['url'] == url))) {
      if (match != null) return null;
      match = offset;
    }
    offset += noteOpLength(op);
  }
  return match;
}

String _kindLabel(String kind) => switch (kind) {
  'image' => '图片',
  'video' => '视频',
  'audio' => '音频',
  'visualization' => '可视化',
  _ => '文件',
};

class _UnsupportedBlock extends StatelessWidget {
  const _UnsupportedBlock(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: _cardInsets,
    child: Text(
      message,
      style: const TextStyle(fontSize: 14, color: noteEditorMuted),
    ),
  );
}

/// Dashed card with a centred icon and actions inside its lower edge.
class _BlockCard extends StatelessWidget {
  const _BlockCard({
    required this.icon,
    required this.child,
    this.height = 150,
  });

  final Widget icon;
  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: NoteEditorDashedFrame(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: FittedBox(fit: BoxFit.scaleDown, child: icon),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: NoteMediaControlRegion(child: child),
            ),
          ],
        ),
      ),
    ),
  );
}

class _BlockPill extends StatelessWidget {
  const _BlockPill({required this.children, this.separate = false});

  final List<Widget> children;
  final bool separate;

  @override
  Widget build(BuildContext context) => separate
      ? Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: children,
        )
      : Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: noteEditorDivider),
            boxShadow: _mediaControlShadow,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Wrap(alignment: WrapAlignment.center, children: children),
        );
}

class _PillAction extends StatelessWidget {
  const _PillAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.persistent = false,
    this.surface = false,
  });

  final String label;
  final IconData icon;
  final FutureOr<void> Function(BuildContext)? onTap;
  final bool persistent;
  final bool surface;

  @override
  Widget build(BuildContext context) {
    final compact = surface && compactNoteEditor(context);
    final ink = onTap == null
        ? noteEditorInk.withValues(alpha: .38)
        : noteEditorInk;
    final action = NoteEditorPressable(
      onTap: onTap == null
          ? null
          : (context) {
              NoteMediaControlRegion.clearFrameSelection(
                context,
                leaveInput: true,
              );
              return onTap!(context);
            },
      persistent: persistent,
      child: Container(
        constraints: BoxConstraints(minHeight: surface ? 48 : 44, minWidth: 48),
        padding: EdgeInsets.symmetric(horizontal: surface ? 10 : 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: compact
                  ? 14
                  : surface
                  ? 16
                  : 17,
              color: ink,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: compact
                      ? 12
                      : surface
                      ? 13
                      : 14,
                  color: ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: surface
          ? Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  top: compact ? 8 : 7,
                  bottom: compact ? 8 : 7,
                  child: DecoratedBox(decoration: _mediaControlDecoration),
                ),
                action,
              ],
            )
          : action,
    );
  }
}

const _mediaControlShadow = [
  BoxShadow(color: Color(0x120D1522), blurRadius: 8, offset: Offset(0, 2)),
];
final _mediaControlDecoration = BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(999),
  border: Border.all(color: noteEditorDivider, width: .7),
  boxShadow: _mediaControlShadow,
);

/// Prompt or link field that replaces the pill while it is open.
class _BlockField extends StatefulWidget {
  const _BlockField({
    required this.hint,
    required this.onSubmit,
    required this.confirmIcon,
    this.confirmLabel = '提交',
    this.autofocus = false,
    this.validate,
    this.onEmptyDismissed,
  });

  final String hint;
  final ValueChanged<String> onSubmit;
  final IconData confirmIcon;
  final String confirmLabel;
  final bool autofocus;
  final String? Function(String value)? validate;
  final VoidCallback? onEmptyDismissed;

  @override
  State<_BlockField> createState() => _BlockFieldState();
}

class _BlockFieldState extends State<_BlockField> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _tapGroup = Object();
  late final _selectionHandles = NoteEditorSelectionHandles(groupId: _tapGroup);
  bool _keyboardVisible = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_focusChanged);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      NoteMediaControlRegion.clearFrameSelection(context);
      _keyboardVisible = View.of(context).viewInsets.bottom > 0;
    } else if (_controller.text.isEmpty) {
      widget.onEmptyDismissed?.call();
    }
  }

  @override
  void didChangeMetrics() {
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_focus.hasFocus &&
        _keyboardVisible &&
        !visible &&
        _controller.text.isEmpty) {
      _focus.unfocus();
    }
    _keyboardVisible = visible;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    final error = widget.validate?.call(value);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    _focus.unfocus();
    widget.onSubmit(value);
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 320),
    child: TextFieldTapRegion(
      groupId: _tapGroup,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus.requestFocus,
        child: Stack(
          children: [
            Positioned.fill(
              top: 5,
              bottom: 5,
              child: DecoratedBox(decoration: _mediaControlDecoration),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 14, right: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: TextField(
                      groupId: _tapGroup,
                      selectionControls: _selectionHandles,
                      contextMenuBuilder: noteEditorFieldMenu,
                      controller: _controller,
                      focusNode: _focus,
                      onTapOutside: (_) => _focus.unfocus(),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      style: TextStyle(
                        fontSize: compactNoteEditor(context) ? 13 : 14,
                        color: noteEditorInk,
                      ),
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        hintText: widget.hint,
                        hintStyle: TextStyle(
                          fontSize: compactNoteEditor(context) ? 13 : 14,
                          color: noteEditorMuted,
                        ),
                        isDense: true,
                        errorText: _error,
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  NoteEditorPressable(
                    label: widget.confirmLabel,
                    onTap: (_) => _submit(),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(
                        color: noteEditorMuted,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        widget.confirmIcon,
                        size: 15,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PlaceholderBlock extends StatefulWidget {
  const _PlaceholderBlock({
    required this.host,
    required this.kind,
    required this.blockId,
  });

  final NoteEditorBlockHost host;
  final String kind;
  final String blockId;

  @override
  State<_PlaceholderBlock> createState() => _PlaceholderBlockState();
}

class _PlaceholderBlockState extends State<_PlaceholderBlock> {
  bool _linking = false;

  IconData get _icon => switch (widget.kind) {
    'image' => PhosphorIconsRegular.imageSquare,
    'video' => PhosphorIconsRegular.videoCamera,
    'audio' => PhosphorIconsRegular.musicNote,
    _ => PhosphorIconsRegular.file,
  };

  Future<void> _chooseImageSource(BuildContext anchor) async {
    final choice = await showNoteEditorPopover<String>(
      context: context,
      anchor: anchor,
      builder: (menuContext) => NoteEditorMenuPanel(
        width: 240,
        children: [
          NoteEditorMenuItem(
            label: '上传图像',
            icon: PhosphorIconsRegular.uploadSimple,
            onTap: () => closeNoteEditorPopover(menuContext, 'device'),
          ),
          NoteEditorMenuItem(
            label: '从资料空间中选择',
            icon: PhosphorIconsRegular.folderOpen,
            onTap: () => closeNoteEditorPopover(menuContext, 'material'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    unawaited(
      widget.host.onPickAttachment(
        widget.blockId,
        widget.kind,
        fromMaterial: choice == 'material',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final readOnly = widget.host.readOnly;
    final wide = !compactNoteEditor(context);
    if (readOnly) {
      return _BlockCard(
        height: wide ? 168 : 122,
        icon: Icon(_icon, size: wide ? 26 : 22, color: noteEditorMuted),
        child: Text(
          '未添加${_kindLabel(widget.kind)}',
          style: const TextStyle(fontSize: 13, color: noteEditorMuted),
        ),
      );
    }
    final Widget pill;
    if (_linking) {
      pill = _BlockField(
        autofocus: true,
        onEmptyDismissed: () => setState(() => _linking = false),
        hint: widget.kind == 'audio' ? '粘贴音频链接' : '粘贴视频链接',
        confirmIcon: PhosphorIconsRegular.check,
        confirmLabel: '添加链接',
        validate: (url) => _webUri(url) == null ? '请输入有效链接' : null,
        onSubmit: (url) => unawaited(
          widget.host.onSubmitLink(widget.blockId, widget.kind, url),
        ),
      );
    } else if (widget.kind == 'image') {
      pill = _BlockPill(
        separate: true,
        children: [
          _PillAction(
            surface: true,
            label: '添加图片',
            icon: PhosphorIconsRegular.imageSquare,
            onTap: _chooseImageSource,
            persistent: true,
          ),
        ],
      );
    } else {
      pill = _BlockPill(
        separate: true,
        children: [
          _PillAction(
            surface: true,
            label: '添加附件',
            icon: PhosphorIconsRegular.paperclip,
            onTap: (_) => unawaited(
              widget.host.onPickAttachment(
                widget.blockId,
                widget.kind,
                fromMaterial: false,
              ),
            ),
          ),
          if (widget.kind != 'file')
            _PillAction(
              surface: true,
              label: '链接',
              icon: PhosphorIconsRegular.link,
              onTap: (_) => setState(() => _linking = true),
            ),
        ],
      );
    }
    return _BlockCard(
      height: wide ? 168 : 122,
      icon: Icon(_icon, size: wide ? 26 : 22, color: noteEditorMuted),
      child: pill,
    );
  }
}

class _AttachmentImage extends StatefulWidget {
  const _AttachmentImage({
    super.key,
    required this.host,
    required this.path,
    required this.name,
  });

  final NoteEditorBlockHost host;
  final String path;
  final String name;

  @override
  State<_AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends State<_AttachmentImage> {
  late Future<File?> _file;

  @override
  void initState() {
    super.initState();
    _file = widget.host.resolveAttachment(widget.path);
  }

  @override
  void didUpdateWidget(covariant _AttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _file = widget.host.resolveAttachment(widget.path);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File?>(
    future: _file,
    builder: (context, snapshot) {
      final file = snapshot.data;
      if (snapshot.connectionState != ConnectionState.done) {
        return Container(
          width: double.infinity,
          height: 150,
          decoration: BoxDecoration(
            color: noteEditorBlockFill,
            borderRadius: BorderRadius.circular(12),
          ),
        );
      }
      if (file == null) {
        return _UnsupportedBlock('图片缺失 · ${widget.name}');
      }
      return Semantics(
        image: true,
        label: widget.name,
        child: _ResolvedMediaImage(image: FileImage(file), name: widget.name),
      );
    },
  );
}

class _ResolvedMediaImage extends StatefulWidget {
  const _ResolvedMediaImage({required this.image, required this.name});

  final ImageProvider image;
  final String name;

  @override
  State<_ResolvedMediaImage> createState() => _ResolvedMediaImageState();
}

class _ResolvedMediaImageState extends State<_ResolvedMediaImage> {
  final _accountRevision =
      CapabilityCloudSync.instance.emailSessionRevision.value;
  ImageStream? _stream;
  double? _aspect;
  late final _listener = ImageStreamListener((info, synchronous) {
    final aspect = info.image.width / info.image.height;
    info.dispose();
    if (!mounted || _aspect == aspect) return;
    if (synchronous) {
      _aspect = aspect;
    } else {
      setState(() => _aspect = aspect);
    }
  }, onError: (_, _) {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant _ResolvedMediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _resolveImage();
  }

  void _resolveImage() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _aspect = null;
    _stream = stream..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.image;
    final name = widget.name;
    Widget artwork(BuildContext _) => Image(
      image: provider,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => _UnsupportedBlock('图片无法显示 · $name'),
    );
    final picture = artwork(context);
    final aspect = _aspect;
    return aspect == null
        ? picture
        : NoteMediaContent(
            aspect: aspect,
            artwork: artwork,
            onPreview: () => unawaited(
              showNoteMediaPreview(
                context,
                aspect: aspect,
                artwork: artwork,
                accountRevision: _accountRevision,
              ),
            ),
            child: picture,
          );
  }
}

class _AttachmentFile extends StatelessWidget {
  const _AttachmentFile({
    required this.host,
    required this.path,
    required this.name,
    required this.kind,
  });

  final NoteEditorBlockHost host;
  final String path;
  final String name;
  final String kind;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: noteEditorDivider),
    ),
    child: NoteEditorPressable(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onTap: (_) => host.onOpenAttachment(path),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              switch (kind) {
                'audio' => PhosphorIconsRegular.musicNotes,
                'video' => PhosphorIconsRegular.videoCamera,
                _ => PhosphorIconsRegular.file,
              },
              size: 20,
              color: noteEditorInk,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, color: noteEditorInk),
                  ),
                  Text(
                    '${_kindLabel(kind)} · 点击打开',
                    style: const TextStyle(
                      fontSize: 13,
                      color: noteEditorMuted,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              PhosphorIconsRegular.arrowSquareOut,
              size: 18,
              color: noteEditorMuted,
            ),
          ],
        ),
      ),
    ),
  );
}

class _InteractiveBlock extends StatelessWidget {
  const _InteractiveBlock({required this.host, required this.payload});

  final NoteEditorBlockHost host;
  final Map<String, dynamic> payload;

  @override
  Widget build(BuildContext context) {
    final blockId = payload['blockId'] as String? ?? '';
    final kind = payload['kind'] as String? ?? 'visualization';
    final prompt = payload['prompt'] as String? ?? '';
    final path = payload['relativePath'] as String?;
    return ValueListenableBuilder<Map<String, NoteGenerationView>>(
      valueListenable: host.generations,
      builder: (context, states, _) {
        final state = states[blockId] ?? const NoteGenerationView();
        if (path != null && path.isNotEmpty) {
          return _SavedVisual(
            host: host,
            path: path,
            title: payload['title'] as String? ?? '可视化',
            summary: payload['summary'] as String? ?? '',
            blockId: blockId,
            kind: kind,
            prompt: prompt,
            generation: state,
          );
        }
        if (kind == 'image' && state.phase != NoteGenerationPhase.running) {
          return _PlaceholderBlock(host: host, kind: kind, blockId: blockId);
        }
        if (prompt.isEmpty) {
          return _BlockCard(
            height: MediaQuery.sizeOf(context).width >= 600 ? 168 : 132,
            icon: const Icon(
              PhosphorIconsRegular.squaresFour,
              size: 26,
              color: noteEditorMuted,
            ),
            child: host.readOnly
                ? const Text(
                    '可视化尚未生成',
                    style: TextStyle(fontSize: 13, color: noteEditorMuted),
                  )
                : _BlockField(
                    hint: '描述要生成的可视化内容',
                    confirmIcon: PhosphorIconsRegular.arrowUp,
                    confirmLabel: '生成',
                    onSubmit: (value) =>
                        unawaited(host.onGenerate(blockId, kind, value)),
                  ),
          );
        }
        return _PendingVisual(
          host: host,
          blockId: blockId,
          kind: kind,
          prompt: prompt,
          state: state,
        );
      },
    );
  }
}

class _PendingVisual extends StatelessWidget {
  const _PendingVisual({
    required this.host,
    required this.blockId,
    required this.kind,
    required this.prompt,
    required this.state,
  });

  final NoteEditorBlockHost host;
  final String blockId;
  final String kind;
  final String prompt;
  final NoteGenerationView state;

  @override
  Widget build(BuildContext context) {
    final running = state.phase == NoteGenerationPhase.running;
    final failed = state.phase == NoteGenerationPhase.failed;
    final cancelled = state.phase == NoteGenerationPhase.cancelled;
    if (running) {
      return _GenerationBlock(
        kind: kind,
        onStop: host.readOnly
            ? null
            : () => unawaited(host.onCancelGeneration(blockId)),
      );
    }
    final message = switch (state.phase) {
      NoteGenerationPhase.failed => state.message ?? '生成失败，请重试',
      NoteGenerationPhase.cancelled => '已取消',
      _ => '描述：$prompt',
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: noteEditorBlockFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: noteEditorDivider),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  failed
                      ? PhosphorIconsRegular.warningCircle
                      : PhosphorIconsRegular.squaresFour,
                  size: 18,
                  color: failed ? noteEditorDanger : noteEditorMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 14,
                      color: failed ? noteEditorDanger : noteEditorInk,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              prompt,
              style: const TextStyle(fontSize: 13, color: noteEditorMuted),
            ),
            if (!host.readOnly) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  NoteEditorTextButton(
                    onPressed: () {
                      NoteMediaControlRegion.clearFrameSelection(
                        context,
                        leaveInput: true,
                      );
                      unawaited(host.onGenerate(blockId, kind, prompt));
                    },
                    icon: PhosphorIconsRegular.arrowCounterClockwise,
                    label: failed || cancelled ? '重试' : '生成',
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GenerationBlock extends StatelessWidget {
  const _GenerationBlock({
    required this.kind,
    required this.onStop,
    this.compact = false,
  });

  final String kind;
  final VoidCallback? onStop;
  final bool compact;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: compact
        ? 90
        : MediaQuery.sizeOf(context).width >= 600
        ? 190
        : 150,
    width: double.infinity,
    child: Stack(
      fit: StackFit.expand,
      children: [
        const ImageGenerationGlow(),
        Positioned(
          left: 8,
          right: 8,
          bottom: compact ? 4 : 14,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final label = kind == 'image' ? '正在生成图片…' : '正在生成可视化…';
              final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final narrow = compact && constraints.maxWidth < 218 * textScale;
              return Center(
                child: Semantics(
                  label: label,
                  liveRegion: true,
                  child: _BlockPill(
                    children: [
                      if (!narrow || onStop == null)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: compact ? 8 : 12,
                          ),
                          child: ExcludeSemantics(
                            child: Text(narrow ? '生成中…' : label, maxLines: 1),
                          ),
                        ),
                      if (onStop case final stop?)
                        NoteEditorPressable(
                          onTap: (context) {
                            NoteMediaControlRegion.clearFrameSelection(
                              context,
                              leaveInput: true,
                            );
                            stop();
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text('停止'),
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
  );
}

/// A saved visualization: interactive when the platform supports it,
/// otherwise the static preview and summary.
class _SavedVisual extends StatefulWidget {
  const _SavedVisual({
    required this.host,
    required this.path,
    required this.title,
    required this.summary,
    required this.blockId,
    required this.kind,
    required this.prompt,
    required this.generation,
  });

  final NoteEditorBlockHost host;
  final String path;
  final String title;
  final String summary;
  final String blockId;
  final String kind;
  final String prompt;
  final NoteGenerationView generation;

  @override
  State<_SavedVisual> createState() => _SavedVisualState();
}

class _SavedVisualState extends State<_SavedVisual> {
  Future<NoteVisualArtifact?>? _artifact;
  late final int _accountRevision;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _accountRevision = CapabilityCloudSync.instance.emailSessionRevision.value;
    _artifact = widget.host.readVisualization(widget.path);
  }

  @override
  void didUpdateWidget(covariant _SavedVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _artifact = widget.host.readVisualization(widget.path);
    }
  }

  Future<void> _regenerate() async {
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    if (account.value != _accountRevision) return;
    var prompt = widget.prompt;
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => guardPrivateAnnotationContent(
        _accountRevision,
        AlertDialog(
          title: const Text('重新生成可视化'),
          content: TextFormField(
            initialValue: prompt,
            decoration: const InputDecoration(labelText: '描述要生成的可视化内容'),
            onChanged: (value) => prompt = value,
            maxLines: 3,
          ),
          actions: [
            NoteEditorTextButton(
              onPressed: () => Navigator.pop(dialog),
              label: '取消',
            ),
            NoteEditorTextButton(
              onPressed: () {
                if (prompt.trim().isNotEmpty) {
                  Navigator.pop(dialog, prompt.trim());
                }
              },
              fill: Theme.of(dialog).colorScheme.primary,
              label: '生成',
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted && account.value == _accountRevision) {
      await widget.host.onGenerate(widget.blockId, widget.kind, result);
    }
  }

  Future<void> _openInteractive(NoteVisualArtifact artifact) async {
    if (_opening) return;
    final path = widget.path;
    _opening = true;
    try {
      final controller = await openNoteVisualization(artifact);
      if (!mounted ||
          path != widget.path ||
          _accountRevision !=
              CapabilityCloudSync.instance.emailSessionRevision.value) {
        return;
      }
      final view = PlatformWebViewWidget(
        PlatformWebViewWidgetCreationParams(controller: controller),
      );
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => guardPrivateAnnotationContent(
            _accountRevision,
            Scaffold(
              backgroundColor: Colors.white,
              appBar: AppBar(title: Text(artifact.title)),
              body: Center(
                child: AspectRatio(
                  aspectRatio: artifact.aspectRatio,
                  child: view.build(context),
                ),
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted && path == widget.path) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('当前设备无法打开交互版本，可查看静态预览')));
      }
    } finally {
      _opening = false;
    }
  }

  void _preview(NoteVisualArtifact artifact, WidgetBuilder artwork) {
    final canRegenerate =
        !widget.host.readOnly &&
        widget.generation.phase != NoteGenerationPhase.running;
    final actions = [
      if (artifact.hasInteraction)
        const PopupMenuItem(value: 'interactive', child: Text('打开交互版本')),
      if (canRegenerate)
        PopupMenuItem(
          value: 'regenerate',
          child: Text(
            widget.generation.phase == NoteGenerationPhase.failed
                ? '重试生成'
                : '重新生成',
          ),
        ),
    ];
    unawaited(
      showNoteMediaPreview(
        context,
        aspect: artifact.aspectRatio,
        artwork: artwork,
        accountRevision: _accountRevision,
        toolbar: actions.isEmpty
            ? null
            : PopupMenuButton<String>(
                tooltip: '可视化操作',
                onSelected: (action) {
                  if (action == 'interactive') {
                    unawaited(_openInteractive(artifact));
                  } else if (action == 'regenerate') {
                    Navigator.of(context).pop();
                    unawaited(_regenerate());
                  }
                },
                itemBuilder: (_) => actions,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NoteVisualArtifact?>(
    future: _artifact,
    builder: (context, snapshot) {
      final artifact = snapshot.data;
      if (snapshot.connectionState != ConnectionState.done) {
        return Container(
          height: 150,
          decoration: BoxDecoration(
            color: noteEditorBlockFill,
            borderRadius: BorderRadius.circular(12),
          ),
        );
      }
      if (artifact == null) {
        return _UnsupportedBlock('可视化无法打开 · ${widget.title}');
      }
      Widget artwork(BuildContext _) => SvgPicture.string(
        artifact.previewSvg,
        fit: BoxFit.contain,
        semanticsLabel: '${artifact.title}，${artifact.summary}',
      );
      void preview() => _preview(artifact, artwork);
      return NoteMediaContent(
        aspect: artifact.aspectRatio,
        artwork: artwork,
        onPreview: preview,
        child: Semantics(
          label: '${artifact.title} · ${artifact.summary}',
          onTap: preview,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Builder(
                builder: (context) {
                  final picture = artwork(context);
                  return NoteMediaViewport.maybeOf(
                        context,
                      )?.cropArtwork(picture) ??
                      picture;
                },
              ),
              if (widget.generation.message case final String message)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ColoredBox(
                    color: const Color(0xF2FFFFFF),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: noteEditorDanger),
                      ),
                    ),
                  ),
                ),
              if (widget.generation.phase == NoteGenerationPhase.running)
                _GenerationBlock(
                  kind: widget.kind,
                  compact: true,
                  onStop: widget.host.readOnly
                      ? null
                      : () => unawaited(
                          widget.host.onCancelGeneration(widget.blockId),
                        ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
