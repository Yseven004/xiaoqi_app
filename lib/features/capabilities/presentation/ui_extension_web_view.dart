import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as win;
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart'
    as win;
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'mcp_app_shell.dart';

/// A workspace can ask the host to acknowledge its own open panel. No URL,
/// method name, task, file or tool is supplied by the workspace to native APIs.
String? workspaceRequestId(String message, String nonce) {
  if (message.length > 2048) return null;
  try {
    final envelope = jsonDecode(message);
    if (envelope is! Map || envelope['nonce'] != nonce) return null;
    final rpc = envelope['rpc'];
    if (rpc is! Map ||
        rpc['jsonrpc'] != '2.0' ||
        rpc['method'] != 'ui/open-workspace' ||
        rpc.keys.any((key) => !{'jsonrpc', 'method', 'id'}.contains(key))) {
      return null;
    }
    final id = rpc['id'];
    return id is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id)
        ? id
        : null;
  } on FormatException {
    return null;
  }
}

class UiExtensionWebView extends StatefulWidget {
  const UiExtensionWebView({
    super.key,
    required this.html,
    required this.title,
    required this.authorize,
  });
  final String html, title;
  final Future<bool> Function() authorize;
  @override
  State<UiExtensionWebView> createState() => _UiExtensionWebViewState();
}

class _UiExtensionWebViewState extends State<UiExtensionWebView> {
  late final String nonce;
  late final McpAppShell shell;
  PlatformWebViewController? controller;
  PlatformWebViewWidget? mobileView;
  win.WindowsInAppWebViewWidget? windowsView;
  bool failed = false, pending = false;

  @override
  void initState() {
    super.initState();
    final random = Random.secure();
    nonce = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    shell = McpAppShell(
      html: widget.html + _workspaceControls,
      nonce: nonce,
      windowsWorkspace:
          !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
    );
    unawaited(_open());
  }

  Future<void> _receive(
    String value,
    Future<void> Function(String) reply,
  ) async {
    final id = workspaceRequestId(value, nonce);
    if (!mounted || id == null || pending) return;
    pending = true;
    try {
      final allowed = await widget.authorize();
      if (!mounted) return;
      final response = jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        if (allowed)
          'result': {'open': true, 'title': widget.title}
        else
          'error': {'code': -32001, 'message': 'Authorization required'},
      });
      await reply('window.xiaoqiAppDeliver($response)');
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      pending = false;
    }
  }

  Future<void> _open() async {
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
        win.WindowsInAppWebViewPlatform.registerWith();
        final runtime = await win.WindowsWebViewEnvironment.static()
            .getAvailableVersion();
        if (!mounted) return;
        if (runtime == null || runtime.isEmpty) {
          throw UnsupportedError('WebView2');
        }
        // The adapter lives in the outer document. The opaque resource frame
        // only communicates with its parent via postMessage.
        windowsView = win.WindowsInAppWebViewWidget(
          win.WindowsInAppWebViewWidgetCreationParams(
            initialSettings: win.InAppWebViewSettings(
              useShouldOverrideUrlLoading: true,
              disableContextMenu: true,
              supportMultipleWindows: false,
              javaScriptCanOpenWindowsAutomatically: false,
              allowFileAccess: false,
              allowContentAccess: false,
            ),
            onCreateWindow: (_, _) async => false,
            onPermissionRequest: (_, request) async => win.PermissionResponse(
              resources: request.resources,
              action: win.PermissionResponseAction.DENY,
            ),
            shouldOverrideUrlLoading: (_, navigation) async =>
                shell.allowsNavigation(navigation.request.url.toString())
                ? win.NavigationActionPolicy.ALLOW
                : win.NavigationActionPolicy.CANCEL,
            onWebViewCreated: (web) async {
              if (!mounted) return;
              try {
                web.addJavaScriptHandler(
                  handlerName: 'piWorkspace',
                  callback: (List<dynamic> args) async {
                    if (args.length == 1 && args.first is String) {
                      await _receive(args.first, (script) async {
                        await web.evaluateJavascript(source: script);
                      });
                    }
                  },
                );
                await web.loadData(data: shell.document);
              } catch (_) {
                if (mounted) setState(() => failed = true);
              }
            },
          ),
        );
        setState(() {});
        return;
      }
      if (kIsWeb) throw UnsupportedError('WebView');
      if (WebViewPlatform.instance == null) {
        switch (defaultTargetPlatform) {
          case TargetPlatform.android:
            AndroidWebViewPlatform.registerWith();
          case TargetPlatform.iOS:
            WebKitWebViewPlatform.registerWith();
          default:
            throw UnsupportedError('WebView');
        }
      }
      final web = PlatformWebViewController(
        const PlatformWebViewControllerCreationParams(),
      );
      controller = web;
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      final delegate = PlatformNavigationDelegate(
        const PlatformNavigationDelegateCreationParams(),
      );
      await delegate.setOnNavigationRequest(
        (request) => shell.allowsNavigation(request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      );
      await web.setPlatformNavigationDelegate(delegate);
      if (!mounted) return;
      await web.addJavaScriptChannel(
        JavaScriptChannelParams(
          name: 'XiaoqiMcpApp',
          onMessageReceived: (message) =>
              unawaited(_receive(message.message, web.runJavaScript)),
        ),
      );
      if (!mounted) return;
      mobileView = PlatformWebViewWidget(
        PlatformWebViewWidgetCreationParams(controller: web),
      );
      await web.loadHtmlString(
        shell.document,
        baseUrl: 'https://xiaoqi-app.invalid/',
      );
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    windowsView?.dispose();
    unawaited(
      controller
          ?.removeJavaScriptChannel('XiaoqiMcpApp')
          .catchError((Object _) {}),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 320,
    child: failed
        ? const Center(child: Text('此设备暂时无法打开插件界面'))
        : windowsView?.build(context) ??
              mobileView?.build(context) ??
              const SizedBox.shrink(),
  );
}

// This fixed adapter is appended after server-side HTML sanitization.
// The extension cannot supply native methods, identities or action arguments.
const _workspaceControls = r'''
<output id="pi-result" role="status"></output>
<script>
let sequence=0, pendingId;
document.addEventListener('click',event=>{
  if(!event.isTrusted || !event.target.closest('button[data-pi-action="workspace.open"]'))return;
  pendingId=String(++sequence);
  parent.postMessage({jsonrpc:'2.0',id:pendingId,method:'ui/open-workspace'},'*');
});
window.addEventListener('message',event=>{
  if(event.source!==parent || !pendingId || event.data?.id!==pendingId)return;
  pendingId=null;
  document.getElementById('pi-result').textContent=event.data.result?.title || '需要重新授权';
});
</script>''';
