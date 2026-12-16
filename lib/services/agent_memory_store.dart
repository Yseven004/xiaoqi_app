import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'account_storage.dart';
import 'database_service.dart';

part 'agent_memory_document.dart';

enum AgentMemoryKind {
  profile('个人偏好'),
  semantic('事实'),
  episodic('经历'),
  procedural('做事方式');

  const AgentMemoryKind(this.label);
  final String label;
}

class AgentMemoryEntry {
  AgentMemoryEntry(this.row);
  final Map<String, Object?> row;
  int get id => row['id'] as int;
  int get revision => row['revision'] as int;
  String get scope => row['scope'] as String;
  String get content => row['content'] as String;
  String get origin => row['origin'] as String;
  String get topic => row['topic'] as String;
  AgentMemoryKind get kind =>
      AgentMemoryKind.values.byName(row['kind'] as String);
  DateTime? get expires => row['expires_at'] == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(row['expires_at'] as int);
}

typedef MemorySettings = ({bool capture, bool recall});

class AgentMemoryScope {
  const AgentMemoryScope(this.chat, {this.project, this.work});
  final String chat;
  final String? project;
  final String? work;
  String get sessionKey => 'session:$chat';
  String? get projectKey => project != null
      ? 'project:learning:$project'
      : work != null
      ? 'project:work:$work'
      : null;
}

class AgentMemoryStore {
  AgentMemoryStore(
    this.db,
    this.owner,
    this.checkActive, {
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final Database db;
  final String owner;
  final void Function() checkActive;
  final DateTime Function() clock;

  static Future<AgentMemoryStore?> current() async {
    final account = AccountStorage.current;
    if (account.accountId == null) return null;
    final db = await DatabaseService().database;
    account.checkActive();
    return AgentMemoryStore(db, account.accountId!, account.checkActive);
  }

  /// Local storage availability must not determine whether ordinary chat works.
  static Future<AgentMemoryStore?> forChat() async {
    try {
      return await current();
    } on StateError {
      return null;
    } on DatabaseException {
      return null;
    }
  }

  Future<T> _transaction<T>(Future<T> Function(Transaction) action) async {
    checkActive();
    final result = await db.transaction((tx) async {
      checkActive();
      final result = await action(tx);
      checkActive();
      return result;
    });
    checkActive();
    return result;
  }

  Future<MemorySettings> _settings(DatabaseExecutor tx) async {
    final rows = await tx.query(
      'agent_memory_settings',
      where: 'owner = ?',
      whereArgs: [owner],
    );
    final row = rows.firstOrNull;
    return (
      capture: row == null || row['capture'] == 1,
      recall: row?['recall'] == 1,
    );
  }

  Future<MemorySettings> settings() => _transaction(_settings);

  Future<void> configure({bool? capture, bool? recall}) =>
      _transaction((tx) async {
        if (capture == null && recall == null) return;
        await tx.insert('agent_memory_settings', {
          'owner': owner,
          // Older installations have a database-level default of zero.
          'capture': 1,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await tx.update(
          'agent_memory_settings',
          {
            if (capture != null) 'capture': capture ? 1 : 0,
            if (recall != null) 'recall': recall ? 1 : 0,
          },
          where: 'owner = ?',
          whereArgs: [owner],
        );
      });

  Future<void> _expire(Transaction tx) => tx.delete(
    'agent_memories',
    where: 'owner = ? AND expires_at <= ?',
    whereArgs: [owner, clock().millisecondsSinceEpoch],
  );

  Future<List<AgentMemoryEntry>> entries() => _transaction((tx) async {
    await _expire(tx);
    return (await tx.query(
      'agent_memories',
      where: 'owner = ?',
      whereArgs: [owner],
      orderBy: 'updated_at DESC, id DESC',
    )).map(AgentMemoryEntry.new).toList();
  });

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static final _sensitive = RegExp(
    r'密码|验证码|密钥|令牌|口令|身份证|银行卡|信用卡|手机号|电话|邮箱|住址|家庭地址|病历|诊断|疾病|过敏|患有|用药|服药|药物|抑郁|癌症|艾滋|糖尿病|怀孕|性取向|宗教|政治|password|secret|token|api[ _-]?key|https?://|@|[0-9]{5,}|[a-zA-Z0-9_-]{24,}',
    caseSensitive: false,
  );
  static bool sensitive(String text) => _sensitive.hasMatch(text);
  static String _validate(String value) {
    final text = value.trim();
    if (text.isEmpty ||
        text.length > 160 ||
        text.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const FormatException('请填写 1 到 160 字的单条记忆');
    }
    if (sensitive(text)) throw const FormatException('请移除账号凭据、联系方式或敏感个人信息');
    return text;
  }

  static final _name = RegExp(
    r'^(?:我叫|请叫我|我的名字是)(?:[\u4e00-\u9fff]{1,5}|[A-Za-z][A-Za-z ·-]{0,23})$',
  );
  static final _language = RegExp(
    r'^(?:我(?:希望|喜欢|偏好|习惯)(?:你)?(?:以后)?|以后请|请)(?:都)?用(中文|英文|英语|法语|德语|日语|西班牙语)(?:回答|回复|交流|作答)?$',
  );
  static final _remember = RegExp(r'^(?:请)?(?:帮我)?记住[：:，, ]*');
  static final _projectTechnology = RegExp(
    r'^(?:采用|使用|选用)\s*(?:Flutter|Dart|Python|React|SQLite|TypeScript|Kotlin|Swift|Go|Java)(?:开发)?$',
    caseSensitive: false,
  );
  static final _milestone = RegExp(
    r'^(?:我|我们)?(?:已经|已)?完成了?(?:需求评审|原型设计|接口联调|单元测试|验收测试|资料整理|数据校验)$',
  );
  static bool isSaveRequest(String text) => _remember.hasMatch(text.trim());
  static (String, AgentMemoryKind) _classify(String text) {
    if (_name.hasMatch(text)) return ('profile:name', AgentMemoryKind.profile);
    if (_language.hasMatch(text)) {
      return ('profile:language', AgentMemoryKind.profile);
    }
    if (RegExp(r'^我(?:偏好|喜欢)(?:简短回答|详细说明)$').hasMatch(text)) {
      return ('profile:detail', AgentMemoryKind.profile);
    }
    if (_milestone.hasMatch(text)) {
      return ('entry:${_fingerprint(text)}', AgentMemoryKind.episodic);
    }
    final kind = RegExp(r'^我(?:喜欢|偏好|倾向)').hasMatch(text)
        ? AgentMemoryKind.profile
        : RegExp(r'^我(?:习惯|通常|的流程|的做法)').hasMatch(text)
        ? AgentMemoryKind.procedural
        : RegExp(r'^我(?:已经|刚刚|曾经|完成了)').hasMatch(text)
        ? AgentMemoryKind.episodic
        : AgentMemoryKind.semantic;
    return ('entry:${_fingerprint(text)}', kind);
  }

  /// Only call with a newly submitted, unadorned user message.
  Future<bool> capture(
    AgentMemoryScope context,
    String messageId,
    String input,
  ) async {
    var text = input.trim();
    if (text.length > 175 ||
        RegExp(
          r'[\r\n<>\x60#“”「」"？?]|原文|示例|举例|转述|引用|假设|例如|如果',
        ).hasMatch(text) ||
        sensitive(text)) {
      return false;
    }
    final explicit = _remember.hasMatch(text);
    text = text
        .replaceFirst(_remember, '')
        .replaceFirst(RegExp(r'[。！!]+$'), '')
        .trim();
    if (RegExp(r'[。！!；;]|不要记|别记|不必记').hasMatch(text)) return false;
    var scope = 'account';
    final scoped = RegExp(r'^(本次对话|这个对话|本项目|这个项目)[内中里，,：: ]*').firstMatch(text);
    if (scoped != null) {
      final isSession = scoped.group(1)!.contains('对话');
      if (!isSession && context.projectKey == null) return false;
      scope = isSession ? context.sessionKey : context.projectKey!;
      text = text.substring(scoped.end).trim();
    }
    if (text.isEmpty || text.length > 160) return false;
    final (topic, kind) = _classify(text);
    // Automatic collection uses a closed vocabulary. More general facts require
    // an explicit save so a quoted story or an inferred trait cannot become a profile.
    if (!explicit &&
        topic != 'profile:name' &&
        topic != 'profile:language' &&
        !(scope == context.projectKey &&
            (_projectTechnology.hasMatch(text) || _milestone.hasMatch(text))) &&
        !RegExp(
          r'^我(?:偏好|习惯|喜欢)(?:先列提纲|分步说明|简短回答|详细说明|要点列表|表格对比|先看例子|用例子解释)$',
        ).hasMatch(text)) {
      return false;
    }
    return _transaction((tx) async {
      if (!explicit && !(await _settings(tx)).capture) return false;
      await _expire(tx);
      final source = _fingerprint(jsonEncode([context.chat, messageId]));
      if ((await tx.query(
        'agent_memory_sources',
        where: 'owner = ? AND fingerprint = ?',
        whereArgs: [owner, source],
        limit: 1,
      )).isNotEmpty) {
        return false;
      }
      await tx.insert('agent_memory_sources', {
        'owner': owner,
        'fingerprint': source,
      });
      final prior = (await tx.query(
        'agent_memories',
        where: 'owner = ? AND scope = ? AND topic = ?',
        whereArgs: [owner, scope, topic],
        limit: 1,
      )).firstOrNull;
      if (prior != null && !explicit && prior['origin'] != 'automatic') {
        return false;
      }
      final now = clock().millisecondsSinceEpoch;
      final fields = {
        'kind': kind.name,
        'content': text,
        'origin': explicit ? 'explicit' : 'automatic',
        'source_chat': context.chat,
        'source_message': messageId,
        'updated_at': now,
      };
      if (prior == null) {
        await tx.insert('agent_memories', {
          ...fields,
          'owner': owner,
          'scope': scope,
          'topic': topic,
          'created_at': now,
        });
      } else {
        await tx.update(
          'agent_memories',
          {...fields, 'revision': (prior['revision'] as int) + 1},
          where: 'id = ? AND owner = ?',
          whereArgs: [prior['id'], owner],
        );
      }
      return true;
    });
  }

  Future<void> save(
    String value,
    AgentMemoryKind kind, {
    AgentMemoryEntry? existing,
    DateTime? expires,
  }) => _transaction((tx) async {
    if (existing != null && existing!.row['owner'] != owner) {
      throw StateError('账号已变化');
    }
    await _expire(tx);
    final text = _validate(value);
    final now = clock().millisecondsSinceEpoch;
    final (topic, _) = _classify(text);
    final fields = {
      'content': text,
      'topic': topic,
      'kind': kind.name,
      'origin': 'manual',
      'updated_at': now,
      'expires_at': expires?.millisecondsSinceEpoch,
    };
    if (existing == null) {
      final prior = (await tx.query(
        'agent_memories',
        where: 'owner = ? AND scope = ? AND topic = ?',
        whereArgs: [owner, 'account', topic],
        limit: 1,
      )).firstOrNull;
      if (prior == null) {
        await tx.insert('agent_memories', {
          ...fields,
          'scope': 'account',
          'owner': owner,
          'source_chat': '',
          'source_message': '',
          'created_at': now,
        });
        return;
      }
      existing = AgentMemoryEntry(prior);
    }
    final entry = existing!;
    if (entry.topic != topic &&
        (await tx.query(
          'agent_memories',
          columns: ['id'],
          where: 'owner = ? AND scope = ? AND topic = ? AND id <> ?',
          whereArgs: [owner, entry.scope, topic, entry.id],
          limit: 1,
        )).isNotEmpty) {
      throw const FormatException('此范围内已有相同主题的记忆，请编辑原条目');
    }
    if (await tx.update(
          'agent_memories',
          {...fields, 'revision': entry.revision + 1},
          where: 'owner = ? AND id = ? AND revision = ?',
          whereArgs: [owner, entry.id, entry.revision],
        ) !=
        1) {
      throw StateError('这条记忆已经变更，请刷新后重试');
    }
  });

  Future<void> forget(AgentMemoryEntry entry) => _transaction((tx) async {
    if (entry.row['owner'] != owner) throw StateError('账号已变化');
    if (await tx.delete(
          'agent_memories',
          where: 'owner = ? AND id = ? AND revision = ?',
          whereArgs: [owner, entry.id, entry.revision],
        ) !=
        1) {
      throw StateError('这条记忆已经变更，请刷新后重试');
    }
  });

  Future<void> clear() => _transaction((tx) async {
    final doc = await _readDocument(tx);
    await _put(tx, MemoryDocument(doc.revision + 1, const []));
  });

  static Set<String> _terms(String text) {
    final words = <String>{};
    for (final m in RegExp(
      r'[\u4e00-\u9fff]+|[a-z0-9]+',
    ).allMatches(text.toLowerCase())) {
      final token = m[0]!;
      if (!RegExp(r'[\u4e00-\u9fff]').hasMatch(token)) {
        words.add(token);
        continue;
      }
      for (var i = 1; i < token.length; i++) {
        words.add(token.substring(i - 1, i + 1));
      }
    }
    return words;
  }

  Future<List<String>> recall(AgentMemoryScope context, String query) async {
    try {
      return [
        for (final entry in await recallEntries(context, query)) entry.content,
      ];
    } on DatabaseException {
      checkActive();
      return const [];
    }
  }

  Future<List<AgentMemoryEntry>> recallEntries(
    AgentMemoryScope context,
    String query,
  ) => _transaction((tx) async {
    if (!(await _settings(tx)).recall || query.trim().isEmpty) return [];
    await _expire(tx);
    final scopes = [
      'account',
      context.sessionKey,
      if (context.projectKey != null) context.projectKey!,
    ];
    final rows = await tx.query(
      'agent_memories',
      where:
          'owner = ? AND scope IN (${List.filled(scopes.length, '?').join(',')})',
      whereArgs: [owner, ...scopes],
      orderBy: 'updated_at DESC, id DESC',
    );
    final words = _terms(query);
    final general = RegExp(
      r'我(?:的|有什么|有哪些)?(?:偏好|习惯|记忆)|记得我|记住了什么',
    ).hasMatch(query);
    final candidates = <(AgentMemoryEntry, int)>[];
    for (final row in rows) {
      final entry = AgentMemoryEntry(row);
      var score = _terms(entry.content).intersection(words).length;
      if (entry.topic == 'profile:language' ||
          entry.topic == 'profile:detail') {
        score += 1;
      }
      if (entry.topic == 'profile:name' &&
          RegExp(r'名字|称呼|我是谁|我叫什么').hasMatch(query)) {
        score += 4;
      }
      if (general) score += 2;
      if (score > 0) {
        candidates.add((
          entry,
          score * 2 + (entry.origin == 'automatic' ? 0 : 1),
        ));
      }
    }
    candidates.sort(
      (a, b) => b.$2.compareTo(a.$2) != 0
          ? b.$2.compareTo(a.$2)
          : b.$1.id.compareTo(a.$1.id),
    );
    final top = candidates.take(3);
    for (final (entry, _) in top) {
      await tx.update(
        'agent_memories',
        {'accessed_at': clock().millisecondsSinceEpoch},
        where: 'id = ? AND owner = ?',
        whereArgs: [entry.id, owner],
      );
    }
    return [for (final (entry, _) in top) entry];
  });
}
