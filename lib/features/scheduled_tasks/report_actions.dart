import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../services/agent_result_pdf_document.dart';
import '../../services/task_markdown_pdf.dart';
import '../../models/note.dart';
import '../../services/database_service.dart';
import '../../widgets/notebook_cover.dart';
import '../../widgets/pi_press_theme.dart';
import '../../widgets/pi_page.dart';
import 'schedule_panel.dart';
import 'scheduled_task.dart';
import 'scheduled_tasks.dart';

List<AgentResultPdfRow> reportPdfRows(ScheduledResult report) => [
  AgentResultPdfRow([
    [AgentResultPdfRun(stampText(report.due))],
  ]),
  ...taskMarkdownRows(report.reportBody),
];

Future<Uint8List> buildReportPdf(
  ({ScheduledResult report, ByteData font}) input,
) => buildAgentResultCardPdf(
  title: input.report.reportTitle,
  rows: reportPdfRows(input.report),
  font: input.font,
);

Future<bool> saveReportNote(
  BuildContext context,
  ScheduledTasks store,
  ScheduledResult report,
) async {
  final db = DatabaseService();
  final scope = await DatabaseService.currentPrivateNoteScope();
  if (scope == null) throw const ScheduleException('请重新登录后再保存');
  final books = await db.queryNotebooks();
  store.checkActive();
  if (!context.mounted) return false;
  final available = books.where((b) => b.id != null && b.isActive).toList();
  final l = PiPageLayout(context);
  final id = await showDialog<int>(
    context: context,
    barrierColor: const Color(0x73000000),
    builder: (ctx) => PiPressTheme(
      child: ScheduleSurface(
        child: SchedulePanel(
          title: '保存到笔记本',
          close: () => Navigator.pop(ctx),
          content: ScheduleGroup([
            if (available.isEmpty)
              ListTile(
                title: Text('默认笔记本', style: l.normal),
                onTap: () => Navigator.pop(ctx, -1),
              ),
            for (final book in available)
              ListTile(
                leading: SizedBox(
                  width: l.tablet ? 34 : 28,
                  height: l.tablet ? 46 : 38,
                  child: NotebookCover(notebook: book, showTitle: false),
                ),
                title: Text(book.name, style: l.normal),
                onTap: () => Navigator.pop(ctx, book.id),
              ),
          ]),
          actions: [
            PiPageButton('取消', () => Navigator.pop(ctx), secondary: true),
          ],
        ),
      ),
    ),
  );
  if (id == null || !context.mounted) return false;
  store.checkActive();
  final now = DateTime.now().toIso8601String();
  await db.insertNote(
    Note(
      type: 'text',
      notebookId: id == -1 ? null : id,
      title: report.title,
      content: report.content,
      createdAt: now,
      updatedAt: now,
      privateAccountScope: scope,
    ),
  );
  return true;
}
