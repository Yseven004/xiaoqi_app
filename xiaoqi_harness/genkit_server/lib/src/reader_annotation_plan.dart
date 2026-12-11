import 'dart:convert';

import 'selected_skills.dart';
import 'store.dart';
import 'ui_extension_service.dart';

class ReaderAnnotationRequest {
  factory ReaderAnnotationRequest(Map raw) {
    final event = raw['event'];
    final anchor = raw['anchor'];
    final previousNote = raw['previous_note'];
    final feedback = raw['feedback'];
    if (anchor is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(anchor) ||
        !(event == 'annotate' && previousNote == null && feedback == null ||
            event == 'revise' &&
                _text(previousNote, 2000) &&
                _text(feedback, 500))) {
      throw const FormatException('批注请求与原文选区不匹配');
    }
    return ReaderAnnotationRequest._(
      {
        for (final key in ['capability_id', 'version_id', 'extension_id'])
          key: raw[key],
        'action': 'reader.annotate',
      },
      event as String,
      anchor,
      previousNote as String?,
      feedback as String?,
    );
  }

  const ReaderAnnotationRequest._(
    this.binding,
    this.event,
    this.anchor,
    this.previousNote,
    this.feedback,
  );
  final Map<String, dynamic> binding;
  final String event, anchor;
  final String? previousNote, feedback;

  static bool _text(Object? value, int limit) =>
      value is String && value.trim().isNotEmpty && value.length <= limit;

  void authorize(CloudStore store, String tenant) {
    UiExtensionService(store).authorizeAction(tenant, binding);
  }

  String skill(CloudStore store, String tenant) {
    authorize(store, tenant);
    final selected = SelectedSkills(store, tenant, [
      {'id': binding['capability_id'], 'version_id': binding['version_id']},
    ]);
    if (selected.entries.length != 1) throw StateError('批注扩展需要一个关联技能');
    final bytes = selected.files(selected.entries.values.single)['SKILL.md'];
    if (bytes == null || bytes.isEmpty || bytes.length > 64 * 1024) {
      throw const FormatException('批注扩展的技能正文不可用');
    }
    return utf8.decode(bytes);
  }

  Map<String, dynamic> prompt(String quote) => {
    'event': event,
    'anchor': anchor,
    'quote': quote,
    if (event == 'revise') ...{
      'previous_note': previousNote,
      'feedback': feedback,
    },
  };

  Map<String, String> accept(Object? output) {
    if (output is! Map ||
        output.length != 2 ||
        output['anchor'] != anchor ||
        !_text(output['note'], 2000)) {
      throw const FormatException('模型未返回对应选区的有效批注');
    }
    return {'anchor': anchor, 'note': (output['note'] as String).trim()};
  }
}
