import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:genkit/genkit.dart' as genkit;

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/ui_extension_slot.dart';
import '../services/companion_annotation_store.dart';
import '../services/reading_book_preparation.dart';

typedef GenerateReaderNote =
    Future<String> Function(
      String? previousNote,
      genkit.CancellationToken cancel,
    );

Future<String> generateReaderNote(
  UiExtensionEntry entry,
  CompanionAnnotationSelection selection,
  String? previousNote,
  genkit.CancellationToken cancel,
  int sessionRevision,
) async {
  final token = await ReadingBookPreparation.instance.authorization();
  cancel.throwIfCancelled();
  if (token == null ||
      CapabilityCloudSync.instance.emailSessionRevision.value !=
          sessionRevision) {
    throw StateError('请重新确认当前账号');
  }
  final agent = CapabilityCloudSync.instance.createReadingExplanationAgent(
    token,
  );
  try {
    final response = await agent.chat().send(
      message: genkit.Message(
        role: genkit.Role.user,
        content: [
          genkit.TextPart(
            text: previousNote == null ? '为这段原文拟一条批注' : '换一个角度批注这段原文',
          ),
        ],
        metadata: {
          'reading_explanation': {
            'quote': selection.quote,
            'reader_annotation': {
              'capability_id': entry.capabilityId,
              'version_id': entry.versionId,
              'extension_id': entry.extensionId,
              'anchor': selection.key,
              'event': previousNote == null ? 'annotate' : 'revise',
              if (previousNote != null) ...{
                'previous_note': previousNote,
                'feedback': '换一个角度批注这段原文',
              },
            },
          },
        },
      ),
      cancel: cancel,
    );
    response.assertValid();
    cancel.throwIfCancelled();
    final plan = jsonDecode(response.text);
    if (plan is! Map ||
        plan.length != 2 ||
        plan['anchor'] != selection.key ||
        plan['note'] is! String) {
      throw const FormatException('批注计划与原文不匹配');
    }
    final note = (plan['note'] as String).trim();
    if (note.isEmpty || note.length > 2000) throw const FormatException('批注无效');
    return note;
  } finally {
    await agent.close();
  }
}

class ReaderAnnotationPreview extends StatefulWidget {
  const ReaderAnnotationPreview({
    super.key,
    required this.title,
    required this.generate,
    required this.onPlan,
    required this.quote,
    required this.append,
  });
  final String title, quote;
  final bool append;
  final GenerateReaderNote generate;
  final VoidCallback onPlan;

  @override
  State<ReaderAnnotationPreview> createState() =>
      _ReaderAnnotationPreviewState();
}

class _ReaderAnnotationPreviewState extends State<ReaderAnnotationPreview> {
  final _cancel = genkit.CancellationController();
  String? _note;
  bool _busy = true, _failed = false;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _generate() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final note = await widget.generate(_note, _cancel.token);
      if (!mounted) return;
      setState(() => _note = note);
      widget.onPlan();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(widget.quote, maxLines: 2, overflow: TextOverflow.ellipsis),
          const Divider(),
          Flexible(
            child: SingleChildScrollView(
              child: Text(
                _busy
                    ? '正在生成批注…'
                    : _failed
                    ? '暂时无法生成，请检查连接和插件授权后重试。'
                    : _note ?? '',
              ),
            ),
          ),
          OverflowBar(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              if (!_busy)
                TextButton(
                  onPressed: _generate,
                  child: Text(_failed ? '重试' : '换个角度'),
                ),
              if (!_busy && !_failed && _note != null)
                FilledButton(
                  onPressed: () => Navigator.pop(context, _note),
                  child: Text(widget.append ? '追加批注' : '保存批注'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
