import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens the Android share sheet. Other platforms copy the text for pasting.
/// Returns true when the share sheet was opened.
Future<bool> shareOrCopyText(String text) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await const MethodChannel('qsm/share').invokeMethod<void>('text', text);
      return true;
    } on MissingPluginException {
      // The clipboard remains available when the native handler is absent.
    }
  }
  await Clipboard.setData(ClipboardData(text: text));
  return false;
}

/// Shares a PDF with Android's system share sheet; other platforms return false.
Future<bool> sharePdfFile(Uint8List bytes, String fileName) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  await const MethodChannel('qsm/share').invokeMethod<void>('pdf', {
    'fileName': fileName,
    'bytes': bytes,
  });
  return true;
}
