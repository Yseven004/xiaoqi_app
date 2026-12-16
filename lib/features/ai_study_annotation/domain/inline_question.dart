/// Local presentation state for an ordinary, non-blocking ask_user result.
/// No editor content is sent to the agent until the user taps Send.
class InlineQuestion {
  const InlineQuestion._({
    required this.id,
    required this.taskId,
    required this.parentId,
    required this.questions,
    required this.offset,
    required this.prefixTail,
    this.index = 0,
    this.draft = const {},
    this.answers = const {},
  });

  final String id;
  final String taskId;
  final String parentId;
  final List<Map<String, Object?>> questions;
  final int offset;
  final String prefixTail;
  final int index;
  final Map<String, Object?> draft;
  final Map<String, Object?> answers;

  (String, String) get key => (taskId, id);

  static InlineQuestion? receive(
    Map event, {
    required String taskId,
    required String parentId,
    required String prefix,
  }) {
    final id = event['id'];
    final items = event['questions'];
    if (id is! String ||
        id.isEmpty ||
        items is! List ||
        items.isEmpty ||
        items.length > 3 ||
        parentId.isEmpty ||
        taskId.isEmpty) {
      return null;
    }
    final seen = <String>{};
    final questions = <Map<String, Object?>>[];
    for (final item in items) {
      if (item is! Map) return null;
      final qid = item['id'];
      final title = item['question'];
      final options = item['options'] ?? const [];
      if (qid is! String ||
          qid.isEmpty ||
          !seen.add(qid) ||
          title is! String ||
          title.trim().isEmpty ||
          options is! List ||
          options.length > 6 ||
          options.any((v) => v is! String)) {
        return null;
      }
      final details = item['option_details'];
      questions.add({
        'id': qid,
        'question': title,
        'options': options.cast<String>(),
        if (item['selection_mode'] == 'multiple') 'selection_mode': 'multiple',
        if (details is List)
          'option_details': [
            for (final d in details.take(options.length)) d is String ? d : '',
          ],
        if (item['recommended_index'] is int)
          'recommended_index': item['recommended_index'],
      });
    }
    return InlineQuestion._(
      id: id,
      taskId: taskId,
      parentId: parentId,
      questions: questions,
      offset: prefix.length,
      prefixTail: prefix.length <= 48
          ? prefix
          : prefix.substring(prefix.length - 48),
    );
  }

  static InlineQuestion? read(Map value) {
    final taskId = value['task_id'];
    final parentId = value['parent_id'];
    if (taskId is! String || parentId is! String) return null;
    final initial = receive(
      {'id': value['inline_id'], 'questions': value['questions']},
      taskId: taskId,
      parentId: parentId,
      prefix: '',
    );
    if (initial == null) return null;
    return InlineQuestion._(
      id: initial.id,
      taskId: taskId,
      parentId: parentId,
      questions: initial.questions,
      offset: value['offset'] is int ? value['offset'] as int : 0,
      prefixTail: value['prefix_tail'] is String
          ? value['prefix_tail'] as String
          : '',
      index: value['current_index'] is int
          ? (value['current_index'] as int).clamp(
              0,
              initial.questions.length - 1,
            )
          : 0,
      draft: value['draft'] is Map
          ? Map<String, Object?>.from(value['draft'] as Map)
          : const {},
      answers: value['answers'] is Map
          ? Map<String, Object?>.from(value['answers'] as Map)
          : const {},
    );
  }

  Map<String, Object?> toJson() => {
    'inline_id': id,
    'task_id': taskId,
    'parent_id': parentId,
    'questions': questions,
    'offset': offset,
    'prefix_tail': prefixTail,
    'current_index': index,
    'draft': draft,
    'answers': answers,
  };

  InlineQuestion update({
    Map<String, Object?>? draft,
    int? index,
    Map<String, Object?>? answers,
  }) => InlineQuestion._(
    id: id,
    taskId: taskId,
    parentId: parentId,
    questions: questions,
    offset: offset,
    prefixTail: prefixTail,
    index: index ?? this.index,
    draft: draft ?? this.draft,
    answers: answers ?? this.answers,
  );

  static String answerText(Object? raw) {
    if (raw is! Map) return '';
    final selected = raw['selected_options'];
    final text = raw['custom_text']?.toString().trim() ?? '';
    return [
      if (selected is List) ...selected.whereType<String>(),
      if (text.isNotEmpty) text,
    ].join('、');
  }

  bool get complete => questions.every((q) => answers.containsKey(q['id']));
  bool get needsAttention => questions.any((q) {
    final entry = draft[q['id']];
    return !answers.containsKey(q['id']) &&
        !(entry is Map && entry['skipped'] == true);
  });

  Map<String, Object?> get pendingAnswers => {
    for (final q in questions)
      if (!answers.containsKey(q['id']) &&
          answerText(draft[q['id']]).isNotEmpty)
        q['id'] as String: draft[q['id']],
  };

  String get submissionText {
    final pending = pendingAnswers;
    String quote(String text) =>
        '「${text.replaceAll('「', '『').replaceAll('」', '』')}」';
    return [
      for (final q in questions)
        if (pending.containsKey(q['id']))
          'π 问${quote(q['question'] as String)}\n'
              '我的回答是${quote(answerText(pending[q['id']]))}',
    ].join('\n');
  }

  /// Only explicit choices and unambiguous durations count as typed answers.
  /// In particular a question, a negation or an unrelated number stays pending.
  InlineQuestion? matchSentText(String text) {
    final normalized = text.trim().replaceAll(RegExp(r'[。.!！\s]+$'), '');
    if (normalized.isEmpty || normalized.contains(RegExp('[?？]'))) return null;
    final matches = questions.where((q) {
      if (answers.containsKey(q['id'])) return false;
      final options = q['options'] as List<String>;
      if (options.contains(normalized)) return true;
      return RegExp(
            r'多久|时长|多少时间|几分钟|多少分钟|几小时|多长时间',
          ).hasMatch(q['question'] as String) &&
          RegExp(
            r'^(?:每天|每日|每次|每周|一天|一次)?\s*\d+(?:\.\d+)?\s*(分钟|小时|秒钟?|个小时)$',
          ).hasMatch(normalized);
    }).toList();
    if (matches.length != 1) return null;
    final qid = matches.single['id'] as String;
    return update(
      answers: {
        ...answers,
        qid: {'custom_text': text.trim()},
      },
      draft: {...draft}..remove(qid),
    );
  }
}
