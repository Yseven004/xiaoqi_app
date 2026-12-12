import 'dart:async';

import 'package:pdfrx/pdfrx.dart';

Completer<void>? _nativeAccess;

/// Serialize app calls to pdfrx's worker-suspending native handle API.
/// Keep [read] synchronous and do not retain the handle after it returns.
Future<T> readNativePdfDocument<T>(
  PdfDocument document,
  T Function(int handle) read,
) async {
  while (_nativeAccess != null) {
    await _nativeAccess!.future;
  }
  final access = _nativeAccess = Completer<void>();
  try {
    return await document.useNativeDocumentHandle(read);
  } finally {
    _nativeAccess = null;
    access.complete();
  }
}
