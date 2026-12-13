import 'dart:async';

import 'package:a2ui_core/a2ui_core.dart' as a2ui;
import 'package:a2ui_flutter/a2ui_flutter.dart' as ui;
import 'package:flutter/material.dart';
import 'package:json_schema_builder/json_schema_builder.dart' as schema;

import '../features/capabilities/data/capability_cloud_sync.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;

Future<Map<String, Object?>?> confirmConversationNote(
  BuildContext context, {
  required String heading,
  required String detail,
  String? title,
  String? initialNotebook,
  Map<String, String> notebooks = const {},
  bool merge = false,
  String dismissLabel = '暂不',
  Widget? preview,
}) async {
  const id = 'conversation-note-confirmation';
  const version = a2ui.A2uiProtocolVersion.v0_9;
  final catalog = ui.CatalogImplementation(
    id: 'com.xiaoqi.note.confirmation.v1',
    protocolVersion: version,
    components: [
      ui.ComponentImplementation(
        name: 'NoteConfirmation',
        schema: schema.Schema.object(properties: {}),
        builder: (context, node, props, child) => _NoteConfirmation(
          heading: heading,
          detail: detail,
          title: title,
          notebook: initialNotebook,
          notebooks: notebooks,
          merge: merge,
          dismissLabel: dismissLabel,
          preview: preview,
          componentId: node.componentId,
        ),
      ),
    ],
  );
  final processor = a2ui.MessageProcessor<ui.ComponentImplementation>(
    catalogs: [catalog],
    defaultVersion: version,
    validationConfig: a2ui.ValidationConfig.relaxed,
  );
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  processor.processMessages([
    {
      'version': version.jsonValue,
      'createSurface': {'surfaceId': id, 'catalogId': catalog.id},
    },
    {
      'version': version.jsonValue,
      'updateComponents': {
        'surfaceId': id,
        'components': [
          {'id': 'root', 'component': 'NoteConfirmation'},
        ],
      },
    },
  ]);
  a2ui.Subscription? subscription;
  try {
    return await showDialog<Map<String, Object?>>(
      context: context,
      requestFocus: false,
      barrierDismissible: false,
      builder: (dialog) {
        subscription ??= processor.model.onAction.subscribe((action) {
          if (!dialog.mounted || ModalRoute.of(dialog)?.isCurrent != true) {
            return;
          }
          Navigator.pop(dialog, Map<String, Object?>.from(action.context));
        });
        return guardPrivateAnnotationContent(
          revision,
          Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ui.A2uiSurface(surface: processor.model.getSurface(id)!),
            ),
          ),
        );
      },
    );
  } finally {
    subscription?.unsubscribe();
    processor.dispose();
  }
}

class _NoteConfirmation extends StatefulWidget {
  const _NoteConfirmation({
    required this.heading,
    required this.detail,
    required this.title,
    required this.notebook,
    required this.notebooks,
    required this.merge,
    required this.dismissLabel,
    required this.preview,
    required this.componentId,
  });

  final String heading, detail, componentId, dismissLabel;
  final String? title, notebook;
  final Map<String, String> notebooks;
  final bool merge;
  final Widget? preview;

  @override
  State<_NoteConfirmation> createState() => _NoteConfirmationState();
}

class _NoteConfirmationState extends State<_NoteConfirmation>
    with WidgetsBindingObserver {
  late final _title = TextEditingController(text: widget.title);
  final _focus = FocusNode();
  bool _picked = false;
  late String? _notebook = widget.notebook;
  String? _disposition;
  bool _keyboard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _title.addListener(_titleChanged);
  }

  void _titleChanged() => setState(() {});

  @override
  void didChangeMetrics() {
    final visible = (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;
    if (_keyboard && !visible && _title.text.isEmpty) _focus.unfocus();
    _keyboard = visible;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _dispatch(bool approved) {
    _focus.unfocus();
    final surface = ui.A2uiSurface.of(context);
    unawaited(
      surface.dispatchAction({
        'event': {
          'name': approved ? 'confirm_note' : 'skip_note',
          'context': {
            'approved': approved,
            if (widget.title != null) 'title': _title.text.trim(),
            'notebook': ?_notebook,
            if (_picked) 'picked': true,
            'source_disposition': ?_disposition,
          },
        },
      }, widget.componentId),
    );
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.heading, style: Theme.of(context).textTheme.titleLarge),
        if (widget.detail.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(widget.detail),
        ],
        if (widget.preview case final preview?) ...[
          const SizedBox(height: 12),
          preview,
        ],
        if (widget.title != null) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            focusNode: _focus,
            maxLength: 120,
            decoration: const InputDecoration(labelText: '笔记标题'),
            onTapOutside: (_) => _focus.unfocus(),
          ),
        ],
        if (widget.notebooks.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: _notebook,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '笔记本'),
            items: [
              for (final entry in widget.notebooks.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) {
              _focus.unfocus();
              _picked = true;
              setState(() => _notebook = value);
            },
          ),
        if (widget.merge) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            decoration: const InputDecoration(labelText: '原笔记去向'),
            items: const [
              DropdownMenuItem(value: 'keep', child: Text('保留原处')),
              DropdownMenuItem(value: 'archive', child: Text('移到归档')),
            ],
            onChanged: (value) => setState(() => _disposition = value),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => _dispatch(false),
              child: Text(widget.dismissLabel),
            ),
            FilledButton(
              onPressed:
                  (widget.title == null || _title.text.trim().isNotEmpty) &&
                      (widget.notebooks.isEmpty || _notebook != null) &&
                      (!widget.merge || _disposition != null)
                  ? () => _dispatch(true)
                  : null,
              child: const Text('确认'),
            ),
          ],
        ),
      ],
    ),
  );
}
