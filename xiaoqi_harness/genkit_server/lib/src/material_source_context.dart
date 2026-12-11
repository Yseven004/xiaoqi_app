import 'dart:convert';

import 'package:genkit/genkit.dart';

import 'reading_book_evidence.dart';

/// A bounded view of read receipts on the selected branch. Reads still go
/// through the current material binding and its owner.
class MaterialSourceContext extends GenerateMiddleware {
  MaterialSourceContext(
    this._history,
    this._priorEvidence,
    this.currentVersion,
  ) {
    final versions = <String, String?>{};
    for (final ref in _storedReceipts()) {
      final id = ref['id'];
      final materialId = ref['material_id'];
      final version = ref['source_version'];
      if (id is String &&
          materialId is String &&
          version is String &&
          version ==
              versions.putIfAbsent(
                materialId,
                () => currentVersion(materialId),
              )) {
        _refs.putIfAbsent(id, () => ref);
      }
      if (_refs.length == _limit) break;
    }
  }

  static const _limit = 24;
  final List<Message> _history;
  final List<Map<String, Object?>> _priorEvidence;
  final String? Function(String materialId) currentVersion;
  final _refs = <String, Map<String, Object?>>{};
  final _thisTurn = <String, Map<String, Object?>>{};

  Iterable<Map<String, Object?>> _storedReceipts({String? sourceId}) sync* {
    // Keep the newest tool receipts first when combining full-document reads
    // with the standard loop. Older stored tool responses need no migration.
    for (final message in _history.reversed) {
      if (message.role != Role.tool) continue;
      for (final part in message.content.reversed) {
        final tool = part.toolResponse;
        if (tool?.name != 'read_task_material') continue;
        Object? result = tool!.output;
        if (result is String) {
          try {
            result = jsonDecode(result);
          } on FormatException {
            continue;
          }
        }
        if (result is! Map<String, dynamic> ||
            result['material_id'] is! String ||
            result['sources'] is! List) {
          continue;
        }
        final id = result['material_id'] as String;
        final issued = (result['sources'] as List)
            .whereType<Map>()
            .map((source) => source['source_id'])
            .whereType<String>()
            .toSet();
        if (sourceId != null && !issued.contains(sourceId)) continue;
        for (final ref in taskMaterialEvidence(id, result)) {
          if (issued.contains(ref['id'])) yield ref;
        }
      }
    }
    yield* _priorEvidence;
  }

  void remember(Iterable<Map<String, Object?>> references) {
    final latest = {
      for (final ref in references)
        if (ref['source_version'] is String) ref['id'] as String: ref,
    };
    if (latest.isEmpty) return;
    _thisTurn.addAll(latest);
    _refs.removeWhere((id, _) => latest.containsKey(id));
    final ordered = {...latest, ..._refs};
    _refs
      ..clear()
      ..addEntries(ordered.entries.take(_limit));
  }

  Map<String, Object?>? resolve(String materialId, Object? sourceId) {
    if (sourceId is! String) return null;
    final version = currentVersion(materialId);
    if (version == null) return null;
    final ref =
        _refs[sourceId] ??
        _thisTurn[sourceId] ??
        _storedReceipts(
          sourceId: sourceId,
        ).where((ref) => ref['id'] == sourceId).firstOrNull;
    return ref != null &&
            ref['material_id'] == materialId &&
            ref['source_version'] == version
        ? ref
        : null;
  }

  @override
  Future<ModelResponse> model(
    ModelRequest request,
    ActionFnArg<ModelResponseChunk, ModelRequest, void> context,
    Future<ModelResponse> Function(
      ModelRequest,
      ActionFnArg<ModelResponseChunk, ModelRequest, void>,
    )
    next,
  ) {
    if (_refs.isEmpty ||
        request.tools?.any((tool) => tool.name == 'read_task_material') !=
            true) {
      return next(request, context);
    }
    final versions = <String, String?>{};
    final directory = [
      for (final ref in _refs.values)
        if (ref['source_version'] ==
            versions.putIfAbsent(
              ref['material_id'] as String,
              () => currentVersion(ref['material_id'] as String),
            ))
          {
            'source_id': ref['id'],
            'material_id': ref['material_id'],
            'source_version': ref['source_version'],
            if (ref['page'] != null) 'page': ref['page'],
            if (ref['chapter_id'] != null) 'chapter_id': ref['chapter_id'],
          },
    ];
    if (directory.isEmpty) return next(request, context);
    final text = TextPart(
      text:
          '\n本分支已读来源。需要原文时用 read_task_material 的 '
          'material_id 和 source_id 回读。\n${jsonEncode(directory)}',
    );
    final messages = [...request.messages];
    final index = messages.indexWhere((message) => message.role == Role.system);
    if (index < 0) {
      messages.insert(0, Message(role: Role.system, content: [text]));
    } else {
      final system = messages[index];
      messages[index] = Message(
        role: Role.system,
        metadata: system.metadata,
        content: [...system.content, text],
      );
    }
    return next(
      ModelRequest.fromJson({
        ...request.toJson(),
        'messages': [for (final message in messages) message.toJson()],
      }),
      context,
    );
  }
}
