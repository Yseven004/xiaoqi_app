part of 'agent_memory_store.dart';

String memoryText(String value) => value.replaceAll(RegExp(r'\r\n?'), '\n');
int memoryLength(String value) => memoryText(value).characters.length;

typedef _Line = Map<String, dynamic>;

class MemoryDocument {
  const MemoryDocument(this.revision, this.lines);
  static const limit = 2000;
  final int revision;
  final List<Map<String, dynamic>> lines;
  String get text => lines.map((line) => line['content']).join('\n');
  int get length => memoryLength(text);
}

String _topic(String text) {
  if (RegExp(r'(中文|英文|英语|日语|汉语|法语|双语).{0,8}(回答|回复|交流|作答|解释)').hasMatch(text)) {
    return 'profile:language';
  }
  if (RegExp(r'术语|原词').hasMatch(text)) return 'profile:terms';
  if (RegExp(r'称呼我|我叫|叫我|我名叫').hasMatch(text)) return 'profile:name';
  if (RegExp(r'简短回答|详细说明|简要回答').hasMatch(text)) return 'profile:detail';
  return 'text:${AgentMemoryStore._fingerprint(text.trim())}';
}

String _theme(String text) {
  if (RegExp(r'术语|学习|工作|任务|项目|考试|学.+时').hasMatch(text)) return '学习与工作';
  if (_topic(text) == 'profile:name' || RegExp(r'我在|身份|专业|职业').hasMatch(text)) {
    return '关于我';
  }
  if (_topic(text).startsWith('profile:') ||
      RegExp(r'交流|语气|回复|回答').hasMatch(text)) {
    return '交流偏好';
  }
  return '其他';
}

class MemoryChanged implements Exception {
  const MemoryChanged();
}

/// The document revision and operation receipt are committed in one SQLite
/// transaction. Delete migrated rows only after checking the complete payload.
/// An exception rolls back the entire operation, including the original rows.
extension MemoryDocuments on AgentMemoryStore {
  Future<MemoryDocument> _readDocument(Transaction tx) async {
    final row = (await tx.query(
      'agent_memory_documents',
      where: 'owner = ?',
      whereArgs: [owner],
    )).firstOrNull;
    if (row == null) {
      final old = await tx.query(
        'agent_memories',
        where: 'owner = ?',
        whereArgs: [owner],
        orderBy: 'created_at,id',
      );
      final lines = [
        for (final e in old) <String, dynamic>{...e, 'ref': 'old-${e['id']}'},
      ];
      await _put(tx, MemoryDocument(0, lines), migration: true);
      final check = await tx.query(
        'agent_memory_documents',
        where: 'owner = ?',
        whereArgs: [owner],
      );
      if (check.single['lines'] != jsonEncode(lines)) {
        throw StateError('记忆迁移未完成');
      }
      if (old.isNotEmpty) {
        final count = await tx.delete(
          'agent_memories',
          where: 'owner = ?',
          whereArgs: [owner],
        );
        if (count != old.length) throw StateError('记忆数量不一致');
      }
    }
    final doc = row == null
        ? await _readDocument(tx)
        : MemoryDocument(
            row['revision'] as int,
            (jsonDecode(row['lines'] as String) as List).cast<_Line>(),
          );
    final now = clock().millisecondsSinceEpoch;
    final live = doc.lines
        .where((l) => l['expires_at'] == null || l['expires_at'] > now)
        .toList();
    if (live.length == doc.lines.length) return doc;
    return _put(
      tx,
      MemoryDocument(doc.revision + 1, _organize(live, doc.revision + 1)),
      migration: true,
    );
  }

  Future<MemoryDocument> document() => _transaction(_readDocument);

  // Rebuild only headings created by π. Preserve user and imported formatting.
  List<_Line> _organize(List<_Line> lines, int revision) {
    if (lines.any(
      (line) => line['origin'] == 'manual' || line.containsKey('id'),
    )) {
      return lines;
    }
    final body = lines.where((l) => l['layout'] != true).toList();
    final groups = <String, List<_Line>>{};
    for (final line in body) {
      (groups[_theme(line['content'])] ??= []).add(line);
    }
    if (groups.length < 2) return body;
    final organized = <_Line>[];
    void marker(String label) {
      organized.add({
        ..._newLine(
          label,
          'local',
          'automatic',
          revision,
          -1 - organized.length,
        ),
        'layout': true,
      });
    }

    for (final entry in groups.entries) {
      if (organized.isNotEmpty) marker('');
      marker(entry.key);
      organized.addAll(entry.value);
    }
    return MemoryDocument(revision, organized).length <= MemoryDocument.limit
        ? organized
        : body;
  }

  Future<MemoryDocument> _put(
    Transaction tx,
    MemoryDocument next, {
    bool migration = false,
  }) async {
    if (!migration && next.length > MemoryDocument.limit) {
      throw const FormatException('超过 2,000 字，缩短后再保存');
    }
    await tx.insert('agent_memory_documents', {
      'owner': owner,
      'revision': next.revision,
      'lines': jsonEncode(next.lines),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return next;
  }

  _Line _newLine(
    String content,
    String scope,
    String origin,
    int revision,
    int i, {
    int? expires,
  }) => {
    'content': content,
    'scope': scope,
    'origin': origin,
    'topic': _topic(content),
    'updated_at': clock().millisecondsSinceEpoch,
    'expires_at': expires,
    'revision': 1,
    'ref': AgentMemoryStore._fingerprint(
      '$owner/$revision/$i',
    ).substring(0, 16),
  };
  Future<MemoryDocument> saveDocument(
    String text,
    int revision, {
    Map<String, String> tasks = const {},
  }) => _transaction((tx) async {
    final doc = await _readDocument(tx);
    if (doc.revision != revision) throw const MemoryChanged();
    text = memoryText(text);
    if (doc.text == text) return doc;
    if (memoryLength(text) > MemoryDocument.limit) {
      throw const FormatException('超过 2,000 字');
    }
    final raw = text.isEmpty ? <String>[] : text.split('\n');
    final old = [
      for (final line in doc.lines)
        if (line['layout'] == true)
          {...line, 'origin': 'manual', 'layout': false}
        else
          line,
    ];
    final saved = List<_Line?>.filled(raw.length, null);
    // Bind unchanged lines before matching edits, including reordered paragraphs.
    for (final (i, v) in raw.indexed) {
      final match = old.indexWhere((l) => l['content'] == v);
      if (match != -1) saved[i] = old.removeAt(match);
    }
    final scopes = old
        .where((l) => l['content'].toString().trim().isNotEmpty)
        .map((l) => l['scope'])
        .toSet();
    final edited = raw.length - saved.whereType<_Line>().length;
    final deadlines = old.map((l) => l['expires_at']).whereType<int>().toList()
      ..sort();
    var changedIndex = 0;
    for (final (i, v) in raw.indexed) {
      if (saved[i] != null) continue;
      final prev = edited == old.length
          ? old[changedIndex++]
          : old.length == 1
          ? old.first
          : null;
      // Never broaden an ambiguous split or merge. These lines remain device-only
      // until the user explicitly chooses a scope.
      String scope =
          prev?['scope'] ??
          (scopes.length > 1 ? 'local' : scopes.firstOrNull ?? 'account');
      final ambiguous =
          scopes.length > 1 &&
          (prev == null || !identical(doc.lines.elementAtOrNull(i), prev));
      if (ambiguous) scope = 'local';
      final matches = tasks.entries
          .where(
            (e) =>
                e.value.isNotEmpty &&
                v.contains(e.value) &&
                RegExp(r'任务|学习|学.+时').hasMatch(v),
          )
          .toList();
      if (!ambiguous && matches.length == 1) {
        scope = matches.single.key;
      } else if (matches.length > 1 ||
          RegExp(r'仅限本次|这个任务|当前会话|当前对话|只在.+任务').hasMatch(v)) {
        scope = 'local';
      }
      final deadline = RegExp(
        r'(?:截至|有效期至|到)\s*(\d{4})[-年](\d{1,2})[-月](\d{1,2})',
      ).firstMatch(v);
      // A merge must not extend any source's expiry.
      int? expiry = prev == null ? deadlines.firstOrNull : prev['expires_at'];
      if (deadline != null) {
        final end = DateTime(
          int.parse(deadline[1]!),
          int.parse(deadline[2]!),
          int.parse(deadline[3]!) + 1,
        );
        if (!end.isAfter(clock())) throw const FormatException('请核对记忆的有效期');
        expiry = end.millisecondsSinceEpoch;
      }
      final line = _newLine(
        v,
        scope,
        'manual',
        revision + 1,
        i,
        expires: expiry,
      );
      if (prev != null && edited == old.length) {
        line['ref'] = prev['ref'];
        line['revision'] = (prev['revision'] as int) + 1;
      }
      saved[i] = line;
    }
    return _put(tx, MemoryDocument(revision + 1, saved.cast<_Line>()));
  });
  Future<MemoryDocument> changeLine(
    int revision,
    int index, {
    String? scope,
    DateTime? until,
    bool changeExpiry = false,
  }) => _transaction((tx) async {
    final doc = await _readDocument(tx);
    if (doc.revision != revision || index < 0 || index >= doc.lines.length) {
      throw const MemoryChanged();
    }
    final target = doc.lines[index];
    if (changeExpiry && until != null && !until.isAfter(clock())) {
      throw const FormatException('请选择未来的日期');
    }
    final result = <_Line>[];
    for (final line in doc.lines) {
      if (line == target) {
        result.add({
          ...line,
          'scope': scope ?? line['scope'],
          'origin': 'manual',
          'revision': line['revision'] + 1,
          'updated_at': clock().millisecondsSinceEpoch,
          if (changeExpiry) 'expires_at': until?.millisecondsSinceEpoch,
        });
      } else if (scope == null ||
          line['scope'] != scope ||
          _topic(line['content']) != _topic(target['content'])) {
        result.add(line);
      }
    }
    return _put(tx, MemoryDocument(revision + 1, result));
  });

  List<_Line> _eligible(
    MemoryDocument doc,
    AgentMemoryScope scope,
    String query,
  ) {
    final allowed = [
      'account',
      if (scope.projectKey != null) scope.projectKey!,
      scope.sessionKey,
    ];
    final words = AgentMemoryStore._terms(query);
    final all = RegExp(
      r'我的记忆|我的偏好|有哪些偏好|记得我|记住了什么|我的资料|帮我整理记忆',
    ).hasMatch(query);
    final edit = RegExp(r'忘掉|遗忘|记住|更新记忆|更正|调整范围|忘记我|合并记忆|删除记忆').hasMatch(query);
    final found = doc.lines.where((line) {
      final v = line['content'] as String;
      return allowed.contains(line['scope']) &&
          !const {'关于我', '交流偏好', '学习与工作'}.contains(v.trim()) &&
          v.trim().isNotEmpty &&
          !AgentMemoryStore.sensitive(v) &&
          (all ||
              edit ||
              const {
                'profile:language',
                'profile:detail',
                'profile:terms',
              }.contains(_topic(v)) ||
              (line['scope'] != 'account' &&
                  RegExp(r'请|需要|要求|使用|偏好').hasMatch(v)) ||
              AgentMemoryStore._terms(v).intersection(words).isNotEmpty);
    }).toList();
    int rank(_Line row) =>
        (row['origin'] == 'automatic' ? 0 : 10) + allowed.indexOf(row['scope']);
    found.sort((a, b) {
      final r = rank(b).compareTo(rank(a));
      if (r != 0) return r;
      return (b['updated_at'] as int).compareTo(a['updated_at']);
    });
    final topics = <String>{};
    return found.where((l) => topics.add(_topic(l['content']))).toList();
  }

  Future<bool> hasMatch(AgentMemoryScope scope, String query) => _transaction(
    (tx) async =>
        (await _settings(tx)).recall &&
        _eligible(await _readDocument(tx), scope, query).isNotEmpty,
  );

  /// Return only opaque references through Genkit's persistent tool result.
  /// The text is re-read, permission-checked and sent at inference time only.
  // Keep the existing wire limit, including the reference. A cluster may
  // contain several UTF-16 units (emoji, combining characters).
  String? _excerpt(_Line line) {
    final prefix = "${line['ref']} ";
    final out = StringBuffer(prefix);
    final content = (line['content'] as String)
        .replaceAll(RegExp(r'[\x00-\x1f]'), ' ')
        .trim();
    for (final c in content.characters) {
      if (out.length + c.length > 160) break;
      out.write(c);
    }
    return out.length == prefix.length ? null : out.toString();
  }

  Future<List<String>> excerpts(
    AgentMemoryScope scope,
    String query,
    Map receipt,
  ) => _transaction((tx) async {
    if (!(await _settings(tx)).recall) return <String>[];
    final doc = await _readDocument(tx);
    if (doc.revision != receipt['revision']) return <String>[];
    final refs = (receipt['matches'] as List? ?? [])
        .whereType<Map>()
        .map((m) => m['ref'])
        .toSet();
    return [
      for (final l in _eligible(
        doc,
        scope,
        query,
      ).where((l) => refs.contains(l['ref'])).take(3))
        if (_excerpt(l) case final String v) v,
    ];
  });

  Future<Map<String, dynamic>?> memoryReceipt(
    String chat,
    String messageId,
    String operationId,
    String tool,
  ) => _transaction(
    (tx) => _receipt(tx, _operationKey(chat, messageId, operationId, tool)),
  );

  String _operationKey(
    String chat,
    String messageId,
    String operationId,
    String tool,
  ) => AgentMemoryStore._fingerprint(
    jsonEncode([chat, messageId, operationId, tool]),
  );

  Future<Map<String, dynamic>?> _receipt(Transaction tx, String key) async {
    final row = (await tx.query(
      'agent_memory_receipts',
      where: 'owner=? AND operation=?',
      whereArgs: [owner, key],
    )).firstOrNull;
    return row == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(row['receipt'] as String));
  }

  Future<Map<String, dynamic>> memoryOperation({
    required String tool,
    required Map input,
    required String userText,
    required AgentMemoryScope scope,
    required String messageId,
    required String operationId,
    required bool Function() active,
    bool approved = false,
  }) => _transaction((tx) async {
    void check() {
      checkActive();
      if (!active()) throw const MemoryChanged();
    }

    check();
    final config = await _settings(tx);
    final doc = await _readDocument(tx);
    final affected = _eligible(doc, scope, userText);
    Map<String, dynamic> result(String status) => {'status': status};
    if (tool == 'recall_memory') {
      if (!config.recall) return result('denied');
      final terms = AgentMemoryStore._terms(input['query']?.toString() ?? '');
      int score(_Line line) =>
          AgentMemoryStore._terms(line['content']).intersection(terms).length;
      final ordered = [...affected]
        ..sort((a, b) => score(b).compareTo(score(a)));
      if (ordered.isNotEmpty && score(ordered.first) > 0 && terms.isNotEmpty) {
        ordered.removeWhere((line) => score(line) == 0);
      }
      check();
      return {
        'status': ordered.isEmpty ? 'empty' : 'matched',
        'revision': doc.revision,
        'matches': [
          for (final line in ordered.take(3))
            {'ref': line['ref'], 'scope': _scopeName(line['scope'])},
        ],
      };
    }
    if (!const ['update_memory', 'forget_memory'].contains(tool) ||
        operationId.isEmpty ||
        messageId.isEmpty) {
      return result('denied');
    }
    final key = _operationKey(scope.chat, messageId, operationId, tool);
    final receipt = await _receipt(tx, key);
    check();
    if (receipt != null) return receipt;
    final fingerprint = AgentMemoryStore._fingerprint(
      jsonEncode([scope.chat, messageId]),
    );
    if ((await tx.query(
      'agent_memory_sources',
      where: 'owner=? AND fingerprint=?',
      whereArgs: [owner, fingerprint],
    )).isNotEmpty) {
      return result('already_handled');
    }
    final text = userText.trim();
    if (text.isEmpty ||
        AgentMemoryStore.sensitive(text) ||
        RegExp(
          r'本次|这次|这一次|只在本轮|暂时|不要记|别记|不用记|假设|如果|示例|转述|原文|引用|他说|她说|以下|[“”「」<>`]',
        ).hasMatch(text)) {
      return result('temporary');
    }
    final explicit = RegExp(
      r'记住|记下|更正|改成|修改记忆|更新记忆|调整范围|合并记忆|补充记忆',
    ).hasMatch(text);
    final ref = input['ref'];
    final target = ref == null
        ? null
        : affected.where((l) => l['ref'] == ref).firstOrNull;
    if (ref != null &&
        (!config.recall ||
            target == null ||
            input['revision'] != doc.revision)) {
      return result('changed');
    }
    var lines = [...doc.lines];
    if (tool == 'forget_memory') {
      if (!approved ||
          target == null ||
          !RegExp(r'删除|遗忘|忘掉|忘记|移除').hasMatch(text) ||
          RegExp(r'不要|别忘|不必|不用|别删|不能|不想|不许|无需|不希望').hasMatch(text)) {
        return result('denied');
      }
      lines.remove(target);
    } else {
      if (!config.capture && !(explicit && approved)) return result('denied');
      if (!explicit &&
          (!RegExp(r'我希望|我喜欢|我习惯|我偏好|我叫|以后|今后|请叫我|学.+时|每次').hasMatch(text) ||
              text.contains('?') ||
              text.contains('？'))) {
        return result('temporary');
      }
      final action = input['action'];
      final quote = input['quote'];
      if (quote is! String ||
          quote.trim().isEmpty ||
          !text.contains(quote) ||
          quote.contains('\n') ||
          !const [
            'add',
            'append',
            'correct',
            'merge',
            'move',
          ].contains(action)) {
        return result('invalid');
      }
      if (action == 'add' && target != null) return result('invalid');
      if (action != 'add' && target == null) return result('changed');
      if (target != null && (!explicit && target['origin'] != 'automatic')) {
        return result('protected');
      }
      final destination = switch (input['scope']) {
        'account' => 'account',
        'task' => scope.projectKey,
        'session' => scope.sessionKey,
        _ => null,
      };
      if (destination == null) return result('temporary');
      if (destination != scope.sessionKey &&
          RegExp(r'这个对话|本对话|当前对话|当前会话|这段对话|这个会话').hasMatch(text)) {
        return result('temporary');
      }
      if (destination == 'account' &&
          RegExp(r'本任务|当前任务|这个任务|学.+时|当前对话|这个会话').hasMatch(text)) {
        return result('temporary');
      }
      if ((action == 'move' || action == 'merge') && (!explicit || !approved)) {
        return result('denied');
      }
      if (target != null &&
          destination != target['scope'] &&
          action != 'move') {
        return result('denied');
      }
      int? expires = target?['expires_at'];
      if (input['until'] != null) {
        final end = DateTime.tryParse(input['until'].toString());
        if (end == null || !end.isAfter(clock())) return result('invalid');
        expires = end.millisecondsSinceEpoch;
      }
      final value = quote
          .trim()
          .replaceFirst(RegExp(r'^(请)?(帮我)?记住[，：: ]*'), '')
          .trim();
      if (value.isEmpty) return result('invalid');
      final content = action == 'move'
          ? target!['content'] as String
          : action == 'append'
          ? '${target!['content']}　$value'
          : value;
      final conflict = lines
          .where(
            (l) =>
                l != target &&
                l['scope'] == destination &&
                _topic(l['content']) == _topic(content),
          )
          .firstOrNull;
      if (conflict != null && action != 'move' && action != 'merge') {
        if (conflict['content'] == content) return result('unchanged');
        return result('changed');
      }
      if (action == 'merge' && conflict == null) return result('invalid');
      if (conflict != null) lines.remove(conflict);
      final change = _newLine(
        content,
        destination,
        explicit ? 'explicit' : 'automatic',
        doc.revision + 1,
        lines.length,
        expires: expires,
      );
      if (target == null) {
        final similar = lines.lastIndexWhere(
          (l) =>
              l['scope'] == destination &&
              l['content'] != '' &&
              _theme(l['content']) == _theme(content),
        );
        if (similar >= 0) {
          lines.insert(similar + 1, change);
        } else {
          if (lines.isNotEmpty &&
              lines.last['content'] != '' &&
              lines.any(
                (l) => l['origin'] == 'manual' || l.containsKey('id'),
              )) {
            lines.add(
              _newLine(
                '',
                destination,
                'automatic',
                doc.revision + 1,
                lines.length + 1,
              ),
            );
          }
          lines.add(change);
        }
      } else {
        lines[lines.indexOf(target)] = {
          ...change,
          'ref': target['ref'],
          'revision': target['revision'] + 1,
        };
      }
    }
    lines = _organize(lines, doc.revision + 1);
    if (MemoryDocument(0, lines).length > MemoryDocument.limit) {
      final seen = <String>{};
      lines = lines
          .where(
            (l) =>
                l['origin'] != 'automatic' ||
                seen.add(
                  jsonEncode([l['scope'], l['expires_at'], l['content']]),
                ),
          )
          .map(
            (l) => l['origin'] == 'automatic'
                ? <String, dynamic>{
                    ...l,
                    'content': l['content']
                        .toString()
                        .replaceFirst(RegExp(r'^(请帮我记住|请记住)[，：: ]*'), '')
                        .trim(),
                  }
                : l,
          )
          .toList();
    }
    if (MemoryDocument(0, lines).length > MemoryDocument.limit) {
      return result('full');
    }
    check();
    final next = await _put(tx, MemoryDocument(doc.revision + 1, lines));
    final outcome = {
      'status': tool == 'forget_memory' ? 'deleted' : 'saved',
      'revision': next.revision,
    };
    await tx.insert('agent_memory_sources', {
      'owner': owner,
      'fingerprint': fingerprint,
    });
    await tx.insert('agent_memory_receipts', {
      'owner': owner,
      'operation': key,
      'receipt': jsonEncode(outcome),
    });
    check();
    return outcome;
  });
  String _scopeName(String scope) => scope == 'account'
      ? 'account'
      : scope.startsWith('session:')
      ? 'session'
      : 'task';
}
