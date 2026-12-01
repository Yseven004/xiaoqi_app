import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'agent_result_pdf_document.dart';

export 'agent_result_pdf_document.dart'
    show AgentResultPdfRow, AgentResultPdfRun;

/// Exports one result card using the same native save dialog as chat files.
Future<bool> saveAgentResultCardPdf({
  required String title,
  required List<AgentResultPdfRow> rows,
}) async {
  final font = await rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf');
  final bytes = await buildAgentResultCardPdf(
    title: title,
    rows: rows,
    font: font,
  );
  final path = await FilePicker.saveFile(
    dialogTitle: '保存结果卡片',
    fileName: agentResultPdfFileName(title),
    bytes: bytes,
  );
  return path != null;
}
