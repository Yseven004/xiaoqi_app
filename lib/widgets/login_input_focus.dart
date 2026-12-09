import 'dart:ui' show FlutterView;

import 'package:flutter/widgets.dart';

mixin LoginInputFocus<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver {
  Iterable<(FocusNode, TextEditingController)> get loginFields;

  FlutterView? _inputView;
  bool _keyboardVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.of(context);
    if (identical(_inputView, view)) return;
    _inputView = view;
    _keyboardVisible = view.viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    final view = _inputView;
    if (view == null) return;
    final visible = view.viewInsets.bottom > 0;
    if (_keyboardVisible && !visible) {
      for (final (focus, controller) in loginFields) {
        if (focus.hasFocus && controller.text.isEmpty) focus.unfocus();
      }
    }
    _keyboardVisible = visible;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
