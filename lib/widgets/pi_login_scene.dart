import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

class PiLoginScene extends StatelessWidget {
  const PiLoginScene({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Image(
            image: AssetImage('assets/login/pi_meadow.png'),
            fit: BoxFit.cover,
          ),
          if (!MediaQuery.disableAnimationsOf(context) &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android)
            const _MovingMeadow(),
        ],
      ),
    ),
  );
}

// The bundled scene only draws artwork. Flutter owns focus, input and account
// actions. The view has no script channel and the scene cannot use the network.
class _MovingMeadow extends StatefulWidget {
  const _MovingMeadow();

  @override
  State<_MovingMeadow> createState() => _MovingMeadowState();
}

class _MovingMeadowState extends State<_MovingMeadow>
    with WidgetsBindingObserver {
  PlatformWebViewController? _controller;
  Widget? _view;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _paused = lifecycle != null && lifecycle != AppLifecycleState.resumed;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final document = await rootBundle.loadString(
        'assets/login/pi_meadow.html',
      );
      if (!mounted) return;
      if (WebViewPlatform.instance == null) {
        AndroidWebViewPlatform.registerWith();
      }
      final controller = AndroidWebViewController(
        AndroidWebViewControllerCreationParams(),
      );
      await controller.setAllowFileAccess(false);
      await controller.setAllowContentAccess(false);
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(Colors.transparent);
      final delegate = AndroidNavigationDelegate(
        const PlatformNavigationDelegateCreationParams(),
      );
      await delegate.setOnNavigationRequest(
        (request) => request.url == 'about:blank'
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      );
      await delegate.setOnPageFinished((_) {
        if (mounted && identical(_controller, controller)) {
          unawaited(_setPaused());
        }
      });
      await controller.setPlatformNavigationDelegate(delegate);
      if (!mounted) return;
      _controller = controller;
      await controller.loadHtmlString(document, baseUrl: 'about:blank');
      if (!mounted) return;
      setState(() {
        _view = PlatformWebViewWidget(
          PlatformWebViewWidgetCreationParams(controller: controller),
        ).build(context);
      });
    } catch (_) {
      // Keep the composed still available if the system WebView cannot start.
    }
  }

  Future<void> _setPaused() async {
    try {
      await _controller?.runJavaScript('window.piSetScenePaused?.($_paused)');
    } catch (_) {
      // The view can be detached while a lifecycle notification is in flight.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final paused = state != AppLifecycleState.resumed;
    if (paused == _paused) return;
    _paused = paused;
    unawaited(_setPaused());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _paused = true;
    unawaited(_setPaused());
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _view ?? const SizedBox.shrink();
}
