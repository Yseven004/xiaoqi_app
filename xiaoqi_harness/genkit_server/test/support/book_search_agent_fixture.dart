import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/experimental.dart' show SessionSnapshot;
import 'package:genkit/experimental_client.dart' show remoteAgent;
import 'package:genkit/genkit.dart';
import 'package:shelf/shelf.dart' show Request;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:sqlite3/sqlite3.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/attachment_service.dart';
import 'package:xiaoqi_genkit_server/src/book_search_plugin.dart';
import 'package:xiaoqi_genkit_server/src/book_search_service.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/official_tools.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

Future<void> main(List<String> args) async {
  final temp = await Directory.systemTemp.createTemp('xiaoqi-book-agent-');
  final store = CloudStore(root: temp.path);
  if (args.firstOrNull != 'reasoning') {
    OfficialTools(store).setEnabled('online-book-search', true, 0);
  }
  const owner = 'device/personal/book-search-test';
  const search = 'test-book-search-turn';
  const task = 'book-search-agent-turn';
  const userText = '帮我找《Hello 算法》1.2.0';
  store.put(owner, {}, null);
  store.put('task/personal/$task', {
    'status': 'running',
    'artifacts': [],
  }, null);
  var attempts = 0;
  var acquisitions = 0;
  final ordinary = args.contains('ordinary');
  final alternate = args.contains('alternate');
  final downloadable = alternate || args.contains('downloadable');
  final correction = args.contains('correction');
  final plugin = BookSearchPlugin(
    store,
    find: (query, cancellation) async* {
      attempts++;
      if (correction) {
        cancellation.report({
          'source': 'books.example',
          'stage': 'extract',
          'reason': 'no_matching_book_file_evidence',
        });
      }
      if (alternate && attempts > 1) return;
      yield BookSearchCandidate(
        id: alternate ? 'verified-alternate' : 'catalog-$attempts',
        title: 'Hello 算法',
        author: '靳宇栋',
        language: '简体中文',
        edition: alternate ? '1.3.0' : query.edition,
        format: downloadable ? 'pdf' : '',
        sourceName: '测试书目',
        sourceUri: Uri.https('books.example', '/catalog/$attempts'),
        availability: downloadable ? null : '仅查到书目，未取得完整文件',
        downloadUri: downloadable
            ? Uri.https('books.example', '/book.pdf')
            : null,
        alternateEdition: alternate,
      );
    },
    inspect: correction
        ? (source, query, cancellation) async* {
            if (source != Uri.https('books.example', '/catalog/1')) {
              throw StateError('Unexpected source');
            }
            yield BookSearchCandidate(
              id: 'checked-release',
              title: 'Hello 算法',
              author: '靳宇栋',
              language: '简体中文',
              edition: query.edition,
              format: 'pdf',
              sourceName: '测试原始来源',
              sourceUri: source,
              downloadUri: Uri.https('books.example', '/verified.pdf'),
            );
          }
        : null,
    acquire: (_, _) async {
      acquisitions++;
      final directory = await Directory.systemTemp.createTemp(
        'book-agent-file-',
      );
      return File('${directory.path}/book.pdf')
        ..writeAsBytesSync(List<int>.filled(256, 1));
    },
  );
  final attachments = args.firstOrNull == 'full-file-recall'
      ? AttachmentService(store)
      : null;
  final runtime = GenkitXiaoqiAgentRuntime(
    store,
    ImageService(store),
    attachments: attachments,
    bookSearch: plugin,
  );
  final events = <Map<String, Object?>>[];
  try {
    if (args.firstOrNull == 'evidence-recall' ||
        args.firstOrNull == 'full-file-recall') {
      final records = await _followEvidenceBranch(
        store,
        runtime,
        attachments: attachments,
      );
      stdout.writeln('RESULT:${jsonEncode(records)}');
      return;
    }
    if (args.firstOrNull == 'tag-submissions') {
      final records = <Map>[];
      for (final (id, label) in [
        ('create-skill', '创建技能'),
        ('conversation-notes', '超级笔记'),
        ('memory-management', '记忆管理'),
        ('source', '不'),
        ('find-skills', 'Find Skills'),
      ]) {
        final events = <Map>[];
        store.put('task/personal/$id', {'status': 'running'}, null);
        final result = await runtime.runAgentTurn(
          tenantId: 'personal',
          taskId: id,
          request: {
            '_authenticated_device_key': owner,
            'model_id': 'deepseek-flash',
            'intent_mode': 'capability_only',
            'current_turn_text': '',
            if (id != 'source')
              'capability': {
                'type': id.startsWith('create-') ? 'action' : 'builtin_skill',
                'id': id,
              },
          },
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: '继续查上一份资料')],
            ),
            Message(
              role: Role.model,
              content: [
                ToolRequestPart(
                  toolRequest: ToolRequest(
                    name: 'old_lookup',
                    ref: 'past',
                    input: {'query': 'PRIVATE_PRIOR_RESULT'},
                  ),
                ),
              ],
            ),
            Message(
              role: Role.tool,
              content: [
                ToolResponsePart(
                  toolResponse: ToolResponse(
                    name: 'old_lookup',
                    ref: 'past',
                    output: 'PRIVATE_PRIOR_RESULT',
                  ),
                ),
              ],
            ),
            Message(
              role: Role.model,
              content: [TextPart(text: '好的')],
            ),
            Message(
              role: Role.user,
              content: [TextPart(text: label)],
            ),
          ],
          onChunk: (_) {},
          onProcessEvent: events.add,
          cancellation: CancellationController().token,
        );
        records.add({
          'saved': result.messages.last.content.single.text,
          'id': id,
          'text': result.text,
          'events': events,
          'awaiting': result.waitingForUser,
        });
      }
      const question = '生成表格我看看';
      const id = 'no-subject';
      final events = <Map>[];
      store.put('task/personal/$id', {'status': 'running'}, null);
      final format = await runtime.runAgentTurn(
        tenantId: 'personal',
        taskId: id,
        request: {
          '_authenticated_device_key': owner,
          'model_id': 'deepseek-flash',
          'current_turn_text': question,
          'device_file_lookup': true,
          'materials': [
            {
              'id': 'reading-book-auto',
              'name': '默认书籍',
              'reading_book_id': 'auto',
            },
          ],
        },
        messages: [
          Message(
            role: Role.user,
            content: [TextPart(text: question)],
          ),
        ],
        onChunk: (_) {},
        onProcessEvent: events.add,
        cancellation: CancellationController().token,
      );
      stdout.writeln(
        'RESULT:' +
            jsonEncode({
              'records': records,
              'format': format.text,
              'format_events': events,
            }),
      );
      return;
    }
    if (args.firstOrNull == 'reading-citations') {
      const account = 'fixture-account';
      const bookId = 'ready-book';
      const referenceId = 'reference-book';
      final bookOwner = readingBookOwner('personal', account);
      _seedReadyBook(store, bookOwner, bookId);
      _seedReadyBook(
        store,
        bookOwner,
        referenceId,
        bookKey: 'c' * 64,
        version: 'd' * 64,
      );
      final captured = <Map<String, Object?>>[];
      const questions = [
        '把“花园小径”翻成英文。',
        '请按书里情节解释“花园小径”。',
        '请核对“花园小径”的原文出处。',
        '请核对知识库参考书里的“花园小径”的原文出处。',
      ];
      for (final (index, question) in questions.indexed) {
        final usesReference = index == questions.length - 1;
        final taskId = 'citation-$index';
        store.put('task/personal/$taskId', {
          'status': 'running',
          'annotation_account': account,
        }, null);
        final turnEvents = <Map<String, Object?>>[];
        final result = await runtime.runAgentTurn(
          tenantId: 'personal',
          taskId: taskId,
          request: {
            '_authenticated_device_key': owner,
            '_reading_discussion': true,
            'reading_companion_book': 'a' * 64,
            if (usesReference) 'learning_task_id': 3,
            'reasoning_level': 'low',
            'current_turn_text': question,
            'materials': [
              {
                'id': usesReference
                    ? 'learning-7-reading-book-$referenceId'
                    : 'fixture-material',
                'reading_book_id': usesReference ? referenceId : bookId,
                'kind': 'document',
                'name': usesReference ? '参考用书' : '测试用书',
                if (usesReference)
                  'local_knowledge': {
                    'version': 'd' * 64,
                    'candidates': [
                      {'page': 21},
                    ],
                  },
                if (usesReference) 'knowledge_reference': true,
              },
            ],
          },
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: question)],
            ),
          ],
          onChunk: (_) {},
          onProcessEvent: turnEvents.add,
          cancellation: CancellationController().token,
        );
        captured.add({'text': result.text, 'events': turnEvents});
      }
      stdout.writeln('RESULT:${jsonEncode({'turns': captured})}');
      return;
    }
    if (args.firstOrNull == 'reasoning') {
      final turns = (jsonDecode(args[1]) as List).cast<Map>();
      final answers = <String>[];
      for (final (index, turn) in turns.indexed) {
        final taskId = 'reasoning-$index';
        const prompt = '请解释一句话。';
        store.put('task/personal/$taskId', {'status': 'running'}, null);
        final result = await runtime.runAgentTurn(
          tenantId: 'personal',
          taskId: taskId,
          request: {
            '_authenticated_device_key': owner,
            'current_turn_text': prompt,
            ...turn.cast<String, Object?>(),
          },
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: prompt)],
            ),
          ],
          onChunk: (_) {},
          onProcessEvent: (_) {},
          cancellation: CancellationController().token,
        );
        answers.add(result.text);
      }
      stdout.writeln('RESULT:${jsonEncode({'answers': answers})}');
      return;
    }
    final result = await runtime.runAgentTurn(
      tenantId: 'personal',
      taskId: task,
      request: {
        '_authenticated_device_key': owner,
        if (!ordinary) 'book_search_id': search,
        'model_id': 'deepseek-flash',
        'current_turn_text': userText,
      },
      messages: [
        Message(
          role: Role.user,
          content: [TextPart(text: userText)],
        ),
      ],
      onChunk: (_) {},
      onProcessEvent: events.add,
      cancellation: CancellationController().token,
    );
    final operations = store
        .get('task/personal/$task')
        ?.value['scope_operations'];
    stdout.writeln(
      'RESULT:${jsonEncode({'text': result.text, if (!ordinary) 'search': runtime.bookSearch.searches.read(owner: owner, id: search), 'starts': events.where((event) => event['type'] == 'tool_started' && event['tool'] == 'find_book_material').length, 'attempts': attempts, 'acquisitions': acquisitions, 'operation_count': (operations as Map?)?.length})}',
    );
  } finally {
    store.close();
    await temp.delete(recursive: true);
  }
}

Future<Map<String, Object?>> _followEvidenceBranch(
  CloudStore store,
  GenkitXiaoqiAgentRuntime runtime, {
  AttachmentService? attachments,
}) async {
  final fullFile = attachments != null;
  const token = 'evidence-fixture-token';
  const accountEmail = 'evidence-reader@example.invalid';
  const tenant = 'personal';
  final account = sha256.convert(utf8.encode(accountEmail)).toString();
  final owner = readingBookOwner(tenant, account);
  final bookKey = 'a' * 64;
  const original = 'evidence-original-book';
  const replacement = 'evidence-replacement-book';
  if (!fullFile) {
    _seedReadyBook(store, owner, original, bookKey: bookKey);
    _seedReadyBook(
      store,
      owner,
      replacement,
      bookKey: bookKey,
      version: 'd' * 64,
    );
  }
  store.put('device/${sha256.convert(utf8.encode(token))}', {
    'tenant_id': tenant,
    'device_id': 'evidence-reader',
    'auth_method': 'email',
    'account_email': accountEmail,
  }, null);
  final api = XiaoqiApi(store, runtime, attachments: attachments);
  final server = await shelf_io.serve(
    api.handler,
    InternetAddress.loopbackIPv4,
    0,
  );
  final route = fullFile ? 'chat' : 'reading-discussion';
  final reader = remoteAgent<Map<String, dynamic>>(
    url: 'http://127.0.0.1:${server.port}/v1/agent/$route',
    headers: () async => {
      'authorization': 'Bearer $token',
      'x-xiaoqi-contract': apiContractVersion,
    },
  );
  try {
    String? attachmentId;
    Future<String> turn(
      String label,
      String text, {
      String? parent,
      String book = original,
      List<String>? workContext,
    }) async {
      final result = await reader
          .chat(snapshotId: parent)
          .send(
            message: Message(
              role: Role.user,
              content: [TextPart(text: text)],
              metadata: {
                'xiaoqi_agent_turn': {
                  'task_id': 'evidence-$label',
                  'workflow_id': 'evidence-discussion',
                  'user_message_id': 'message-$label',
                  if (workContext != null)
                    'work_context_message_ids': [
                      ...workContext,
                      'message-$label',
                    ],
                  if (!fullFile) 'reading_companion_book': bookKey,
                  'materials': [
                    {
                      'id': 'task-document',
                      'kind': 'document',
                      'name': '读本',
                      if (!fullFile) 'reading_book_id': book,
                      if (fullFile) 'attachment_id': attachmentId,
                    },
                  ],
                },
              },
            ),
          );
      return result.snapshotId!;
    }

    if (fullFile) {
      // Use the client-prepared document path, which carries the actual file
      // digest while requiring no external parser in this fixture.
      const passage = '潮汐记录显示清晨五点涨潮。';
      final url = Uri.parse('http://localhost/v1/attachments');
      final uploaded = await api.attachments.upload(
        Request(
          'POST',
          url,
          headers: {
            'content-type': 'text/plain',
            'x-xiaoqi-filename': 'tide.txt',
          },
          body: utf8.encode(passage),
        ),
        tenant,
      );
      attachmentId = jsonDecode(await uploaded.readAsString())['id'] as String;
      final prepared = await api.attachments.submitSegments(
        Request(
          'PUT',
          url,
          body: jsonEncode({
            'full': true,
            'segments': [
              {'index': 0, 'locator': '记录一', 'text': passage},
            ],
          }),
        ),
        tenant,
        attachmentId,
      );
      if (prepared.statusCode != 200)
        throw StateError(await prepared.readAsString());
      final root = await turn('first', '开始这次讨论。');
      final full = await turn('full', '请逐页分析全文。', parent: root);
      final sessions = CloudSessionStore(store);
      final context = {'tenant_id': tenant};
      final snapshot = (await sessions.getSnapshot(
        snapshotId: full,
        context: context,
      ))!;
      // A persisted snapshot from before the change has the receipt in custom
      // but never had a source-snapshot pointer on its assistant messages.
      final legacy = snapshot.toJson();
      final state = legacy['state'] as Map;
      for (final message in state['messages'] as List) {
        (message['metadata'] as Map?)?.remove(
          'xiaoqi_material_source_snapshot',
        );
      }
      await sessions.saveSnapshot(
        full,
        (_) => SessionSnapshot.fromJson(legacy),
        context: context,
      );
      final middle = await turn('middle', '今天先谈谈别的话题。', parent: full);
      await turn(
        'follow',
        '回读刚才记录的原文。',
        parent: middle,
        workContext: ['message-full', 'message-middle'],
      );
      await turn(
        'excluded',
        '当前工作范围还有已读出处吗？',
        parent: middle,
        workContext: ['message-middle'],
      );
      await turn('sibling', '另一个分支有哪些已读出处？', parent: root);
      final (key, doc) = store.list('attachment/').single;
      store.put(key, {...doc.value, 'expires_at': 1}, doc.revision);
      await turn('expired', '附件过期后有哪些已读出处？', parent: middle);
      return {
        'snapshot_messages': state['messages'],
        'snapshot_receipt': state['custom']['material_evidence'],
        'version': sha256.convert(utf8.encode(passage)).toString(),
        for (final id in ['full', 'middle', 'follow', 'sibling', 'expired'])
          id:
              store
                  .get('task/$tenant/evidence-$id')
                  ?.value['material_evidence'] ??
              [],
      };
    }

    final root = await turn('first', '开始这次讨论。');
    var tip = await turn('lookup', '查一下花园小径的段落。', parent: root);
    final firstSource =
        (store.get('task/$tenant/evidence-lookup')!.value['material_evidence']
                    as List)
                .single
            as Map;
    // Ensure the source read is old enough to leave the middleware's recent window.
    for (var i = 0; i < 5; i++) {
      tip = await turn('filler-$i', '讨论其他问题 $i。', parent: tip);
    }
    await turn(
      'follow',
      '请重读上一段的原页。',
      parent: tip,
      workContext: [
        'message-lookup',
        for (var i = 0; i < 5; i++) 'message-filler-$i',
      ],
    );
    await turn('sibling', '同一书在另一分支读过哪页？', parent: root);
    await turn('edition', '换版后旧出处还可用吗？', parent: tip, book: replacement);
    await turn(
      'replay',
      '请按旧版引用 ID ${firstSource['id']} 重读。',
      parent: tip,
      book: replacement,
    );
    await store.progressiveBooks.revoke(owner, original);
    await turn('revoked', '撤销资料后旧出处还可用吗？', parent: tip);
    return {
      for (final id in ['lookup', 'follow', 'sibling', 'edition', 'revoked'])
        id:
            store
                .get('task/$tenant/evidence-$id')
                ?.value['material_evidence'] ??
            [],
    };
  } finally {
    await reader.close();
    await server.close(force: true);
    await api.close();
  }
}

void _seedReadyBook(
  CloudStore store,
  String tenant,
  String bookId, {
  String? bookKey,
  String? version,
}) {
  // Stay independent of the optional Python worker while exercising the real
  // SQLite search, authorization and evidence projection on the runtime path.
  store.progressiveBooks.status(tenant, bookId);
  final db = sqlite3.open(store.database.path);
  try {
    final catalog = jsonEncode({
      'units': [
        {'id': 21, 'page': 21, 'locator': 'PDF 第 21 页'},
      ],
    });
    final sourceVersion = version ?? 'b' * 64;
    db.execute(
      '''
      INSERT INTO reading_book_sources
        (id, tenant, book_key, version, format, sha256, original_key,
         generation, status, catalog, updated)
      VALUES (?, ?, ?, ?, 'pdf', ?, 'fixture.pdf', 'test', 'complete', ?, 0)
    ''',
      [
        bookId,
        tenant,
        bookKey ?? 'a' * 64,
        sourceVersion,
        sourceVersion,
        catalog,
      ],
    );
    db.execute(
      '''
      INSERT INTO reading_book_units (source, unit, state, bytes)
      VALUES (?, 21, 'ready', 100)
    ''',
      [bookId],
    );
    db.execute(
      '''
      INSERT INTO reading_book_passages (source, unit, part, locator, quote, searchable)
      VALUES (?, 21, 0, 'PDF 第 21 页', '沿着花园小径走到了门口。', '沿着花园小径走到了门口。')
    ''',
      [bookId],
    );
  } finally {
    db.close();
  }
}
