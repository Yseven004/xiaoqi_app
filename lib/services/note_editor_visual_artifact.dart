import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';
import 'package:xml/xml.dart';

/// Filenames are only a hint for inline cards. The viewer also checks the
/// document itself, so renamed exports and history links work.
bool hasVisualizationName(Object? path) => RegExp(
  r'^visualization(?:[-_. (].*)?\.json$',
  caseSensitive: false,
).hasMatch(path?.toString().trim().split(RegExp(r'[/\\]')).last ?? '');

typedef TaskVisualization = ({
  String title,
  String summary,
  String? interactiveHtml,
  NoteVisualArtifact? preview,
});

class NoteVisualArtifact {
  NoteVisualArtifact._(
    this.title,
    this.summary,
    this.interactiveHtml,
    this.previewSvg,
    this.aspectRatio,
  );
  final double aspectRatio;
  static const maxBytes = 512 * 1024;
  final String title, summary, previewSvg;
  final String? interactiveHtml;

  bool get hasInteraction => interactiveHtml != null;

  factory NoteVisualArtifact.parse(List<int> bytes) =>
      _read(bytes, requirePreview: true).preview!;

  /// A file can have an interactive document without a usable thumbnail.
  /// Never pass unvalidated SVG to the renderer or relax note import rules.
  static TaskVisualization? tryPreview(List<int> bytes) {
    try {
      return _read(bytes, requirePreview: false);
    } on Exception {
      return null;
    }
  }

  static TaskVisualization _read(
    List<int> bytes, {
    required bool requirePreview,
  }) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('可视化文件大小无效');
    }
    final payload = jsonDecode(utf8.decode(bytes));
    if (payload is! Map || payload['schemaVersion'] != 1) {
      throw const FormatException('可视化版本不支持');
    }
    String field(String key, int max) {
      final value = payload[key];
      if (value is! String || value.trim().isEmpty || value.length > max) {
        throw FormatException('可视化字段无效：$key');
      }
      return value;
    }

    final title = field('title', 256);
    final summary = field('summary', 4096);
    final html = payload['interactiveHtml'] == null
        ? null
        : field('interactiveHtml', maxBytes);
    NoteVisualArtifact? preview;
    try {
      final svg = field('previewSvg', 128 * 1024);
      preview = NoteVisualArtifact._(
        title,
        summary,
        html,
        svg,
        _validateSvg(svg),
      );
    } on Exception {
      if (requirePreview ||
          html == null ||
          !RegExp(
            r'^\s*(?:<!doctype\s+html\b|<html\b)',
            caseSensitive: false,
          ).hasMatch(html)) {
        rethrow;
      }
    }
    return (
      title: title,
      summary: summary,
      interactiveHtml: html,
      preview: preview,
    );
  }

  /// Only allow the same inert markup used by note previews. Keep original
  /// bytes separately for download and explicit source viewing.
  static String? staticSvg(String source) {
    if (source.length > 256 * 1024) return null;
    final svg = source.trim().replaceFirst(
      RegExp(r'^<\?xml\s[^<>]*\?>\s*'),
      '',
    );
    if (RegExp(r'<!(?!--)|<\?', caseSensitive: false).hasMatch(svg)) {
      return null;
    }
    try {
      // Standalone icons often specify only pixel dimensions. Normalize a
      // preview copy, leaving the original bytes and note format unchanged.
      final root = XmlDocument.parse(svg).rootElement;
      for (final comment in root.descendants.whereType<XmlComment>().toList()) {
        comment.remove();
      }
      if (root.getAttribute('viewBox') == null) {
        final dimension = RegExp(r'^(\d+(?:\.\d+)?)(?:px)?$');
        String? pixels(String name) => dimension
            .firstMatch(root.getAttribute(name)?.trim() ?? '')
            ?.group(1);
        final width = pixels('width');
        final height = pixels('height');
        if (width == null || height == null) return null;
        root.setAttribute('viewBox', '0 0 $width $height');
      }
      final normalized = root.toXmlString();
      _validateSvg(normalized);
      return normalized;
    } on Exception {
      return null;
    }
  }

  static double _validateSvg(String svg) {
    if (RegExp(r'<!|<\?', caseSensitive: false).hasMatch(svg)) {
      throw const FormatException('预览格式不支持');
    }
    final root = XmlDocument.parse(svg).rootElement;
    if (root.name.qualified != 'svg' || root.getAttribute('viewBox') == null) {
      throw const FormatException('预览缺少画布');
    }
    final bounds = root
        .getAttribute('viewBox')!
        .trim()
        .split(RegExp(r'[\s,]+'))
        .map(double.tryParse)
        .toList();
    if (bounds.length != 4 ||
        bounds.any((v) => v == null || !v.isFinite || v.abs() > 100000) ||
        bounds[2]! <= 0 ||
        bounds[3]! <= 0) {
      throw const FormatException('预览画布无效');
    }
    const elements = {
      'svg',
      'g',
      'title',
      'desc',
      'rect',
      'circle',
      'ellipse',
      'line',
      'polyline',
      'polygon',
      'path',
      'text',
      'tspan',
    };
    const attributes = {
      'xmlns',
      'viewBox',
      'width',
      'height',
      'x',
      'y',
      'dx',
      'dy',
      'rx',
      'ry',
      'cx',
      'cy',
      'r',
      'x1',
      'y1',
      'x2',
      'y2',
      'd',
      'points',
      'fill',
      'stroke',
      'stroke-width',
      'stroke-linecap',
      'stroke-linejoin',
      'stroke-dasharray',
      'stroke-miterlimit',
      'fill-rule',
      'clip-rule',
      'opacity',
      'fill-opacity',
      'stroke-opacity',
      'font-size',
      'font-family',
      'font-weight',
      'text-anchor',
      'dominant-baseline',
      'letter-spacing',
      'transform',
      'role',
      'aria-label',
      'version',
      'preserveAspectRatio',
    };
    var count = 0;
    for (final el in [root, ...root.descendantElements]) {
      if (++count > 3000 || !elements.contains(el.name.qualified)) {
        throw const FormatException('预览含不支持的元素');
      }
      for (final attr in el.attributes) {
        final name = attr.name.qualified, value = attr.value;
        if (!attributes.contains(name) ||
            (name == 'xmlns' && value != 'http://www.w3.org/2000/svg') ||
            RegExp(r'url\s*\(|[\\<>]', caseSensitive: false).hasMatch(value)) {
          throw const FormatException('预览属性无效');
        }
        if ((name == 'fill' || name == 'stroke') &&
            !RegExp(
              r'^(#[a-f0-9]{3,8}|[a-z]+|rgb[a]?\([\d\s.,%]+\))$',
              caseSensitive: false,
            ).hasMatch(value)) {
          throw const FormatException('预览颜色无效');
        }
      }
    }
    return bounds[2]! / bounds[3]!;
  }

  String get sandboxDocument {
    final html = interactiveHtml;
    if (html == null) throw StateError('此可视化只有静态版本');
    return sandboxedTaskHtml(title, html);
  }
}

// Runs only inside the opaque, sandboxed document. No data is sent to the
// parent or app. A page with a single dialog can otherwise stay blank after
// the document's own Close button (or Esc) hides it.
const _emptyPageRecovery = r'''
<script>
(() => {
  const restore = document.createElement('button');
  restore.type = 'button';
  restore.textContent = '重新打开网页';
  restore.style.cssText = 'position:fixed;left:50%;top:50%;transform:translate(-50%,-50%);z-index:2147483647;border:1px solid #ccc;border-radius:24px;padding:12px 20px;background:white;color:#272727;font:16px system-ui;';
  restore.addEventListener('click', () => location.reload());
  function check() {
    const body = document.body;
    if (!body) return;
    restore.remove();
    if (body.innerText.trim() || Array.from(body.querySelectorAll(
      'img,svg,canvas,video,audio,input,textarea,select,button,[contenteditable]'
    )).some(e => e.getClientRects().length)) return;
    body.appendChild(restore);
  }
  let timer;
  function schedule() {
    clearTimeout(timer);
    timer = setTimeout(check, 350);
  }
  for (const name of ['load','click','close','keyup','transitionend'])
    window.addEventListener(name, schedule, true);
  schedule();
})();
</script>''';

/// Same opaque-origin iframe, restrictive resource policy and no bridge for
/// generated HTML and visualizations. Inline thumbnails cannot execute scripts.
String sandboxedTaskHtml(
  String title,
  String html, {
  bool interactive = true,
  bool recoverEmpty = false,
}) {
  final script = interactive ? "'unsafe-inline'" : "'none'";
  final sandbox = interactive ? 'allow-scripts' : '';
  final policy =
      "default-src 'none'; script-src $script; style-src 'unsafe-inline'; img-src data:; frame-src about:; connect-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'; worker-src 'none'";
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  final child =
      """<meta http-equiv="Content-Security-Policy" content="frame-src 'none'; child-src 'none'">$html${interactive && recoverEmpty ? _emptyPageRecovery : ''}""";
  return '''<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="$policy"><style>html,body,iframe{border:0;margin:0;width:100%;height:100%}</style><iframe title="${escape.convert(title)}" sandbox="$sandbox" referrerpolicy="no-referrer" srcdoc="${escape.convert(child)}"></iframe>''';
}

/// Display the returned controller with PlatformWebViewWidget. No native bridge.
Future<PlatformWebViewController> openNoteVisualization(
  NoteVisualArtifact artifact,
) => _openIsolatedDocument(artifact.sandboxDocument, interactive: true);

Future<PlatformWebViewController> openTaskHtml(
  String title,
  String html, {
  required bool interactive,
  VoidCallback? onReady,
  VoidCallback? onFailed,
}) => _openIsolatedDocument(
  sandboxedTaskHtml(title, html, interactive: interactive, recoverEmpty: true),
  interactive: interactive,
  onReady: onReady,
  onFailed: onFailed,
);

Future<PlatformWebViewController> _openIsolatedDocument(
  String document, {
  required bool interactive,
  VoidCallback? onReady,
  VoidCallback? onFailed,
}) async {
  if (kIsWeb ||
      !{
        TargetPlatform.iOS,
        TargetPlatform.android,
      }.contains(defaultTargetPlatform)) {
    throw UnsupportedError('当前设备请使用静态预览');
  }
  if (WebViewPlatform.instance == null) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      AndroidWebViewPlatform.registerWith();
    } else {
      WebKitWebViewPlatform.registerWith();
    }
  }
  final controller = PlatformWebViewController(
    const PlatformWebViewControllerCreationParams(),
  );
  if (controller is AndroidWebViewController) {
    await controller.setAllowFileAccess(false);
    await controller.setAllowContentAccess(false);
    await controller.setOnShowFileSelector((_) async => []);
  }
  await controller.setOnPlatformPermissionRequest((request) => request.deny());
  final nav = PlatformNavigationDelegate(
    const PlatformNavigationDelegateCreationParams(),
  );
  await nav.setOnNavigationRequest(
    (request) => const {'about:blank', 'about:srcdoc'}.contains(request.url)
        ? NavigationDecision.navigate
        : NavigationDecision.prevent,
  );
  if (onReady != null) await nav.setOnPageFinished((_) => onReady());
  if (onFailed != null) {
    await nav.setOnWebResourceError((error) {
      if (error.isForMainFrame == true) onFailed();
    });
  }
  await controller.setPlatformNavigationDelegate(nav);
  await controller.setJavaScriptMode(
    interactive ? JavaScriptMode.unrestricted : JavaScriptMode.disabled,
  );
  await controller.loadHtmlString(document, baseUrl: 'about:blank');
  return controller;
}
