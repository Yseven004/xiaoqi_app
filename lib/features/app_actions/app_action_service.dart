import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:characters/characters.dart';
import '../../models/note.dart';
import '../../models/book_library_query.dart';
import '../../models/library_art.dart';
import '../../models/chat_note_capture.dart';
import '../../services/book_learning_preferences.dart';
import '../ai_study_annotation/domain/ai_chat_process.dart';
import '../../models/note_editor_document.dart';
import '../../services/agent_memory_store.dart';
import '../../services/home_chat_model_preferences.dart';
import '../../services/pi_profile_store.dart';
import '../../services/product_messages.dart';
import '../capabilities/data/capability_models.dart' show toolMenuVisible, builtinAgentCatalog;
import '../scheduled_tasks/scheduled_task.dart';
import '../../services/account_preferences.dart';
import '../../services/companion_annotation_store.dart';
import '../../services/reading_companion_preferences.dart';
import '../../services/reader_pagination_preferences.dart';
import '../../models/reader_pagination.dart' show FlowReaderAnchor, PdfReaderAnchor;
import 'package:pi_resources/app_actions.dart';

import '../../services/account_storage.dart';
import '../../services/book_library_service.dart';
import '../../services/database_service.dart';
import '../../services/learning_space_store.dart';
import '../ai_study_annotation/data/ai_conversation_history.dart';
import '../capabilities/data/capability_cloud_sync.dart';
import '../scheduled_tasks/scheduled_tasks.dart';

part 'learning_actions.dart';
part 'book_actions.dart';
part 'reading_actions.dart';
part 'notebook_actions.dart';
part 'chat_actions.dart';
part 'plan_actions.dart';
part 'preference_actions.dart';

typedef _Data = Map<String, dynamic>;
typedef ConfirmAppAction = Future<bool> Function(String title, String details);
typedef PresentAppPage = Future<bool> Function(AppPage page, int? id);

/// The business service owns every object. This record is only an in-memory
/// description for approval and a deferred call, never a second task history.
class _Prepared {
  _Prepared.read(this.data) : detail = '', revision = null, confirm = false, apply = null;
  _Prepared.write(this.detail, this.apply, {this.revision, this.confirm = false})
    : data = null;
  final _Data? data;
  final String detail;
  final Object? revision;
  final bool confirm;
  final Future<_Data> Function()? apply;
  String get identity => jsonEncode([detail, revision, confirm]);
}

class _Cancelled implements Exception {}

class _Unavailable implements Exception {
  const _Unavailable(this.message);
  final String message;
}

Never _missing([String message = '目标不存在或当前账号无权访问，请重新查找。']) => throw _Unavailable(message);
Never _invalid([String message = '请核对操作参数。']) => throw FormatException(message);

/// Construct once per official interrupt. Scope comes from login, task + ref
/// from the SDK. Never accept a tenant, permission or receipt ID from the LLM.
class AppActionService {
  AppActionService({
    required this.active,
    required this.enabled,
    required this.confirm,
    required this.present,
    required this.conversationId,
    required this.cloud,
    required this.books,
    required this.history,
    this.schedules,
    this.deleteChat,
    this.isChatBusy,
    this.onChanged,
    this.shareNotePdf,
    this.learningTaskId,
    this.previousAnswer,
    PiProfileStore? profiles,
    ProductMessages? messages,
  }) : profiles = profiles ?? PiProfileStore.instance,
       messages = messages ?? ProductMessages.instance;

  final bool Function() active;
  final bool Function(String id) enabled;
  final ConfirmAppAction confirm;
  final PresentAppPage present;
  final void Function(AppAction)? onChanged;
  final Future<void> Function(AiConversationRecord)? deleteChat;
  final bool Function(AiConversationRecord record)? isChatBusy;
  final Future<bool?> Function(int id, String revision)? shareNotePdf;
  final String conversationId;
  final int? learningTaskId;
  final AiConversationMessage? previousAnswer;
  final CapabilityCloudSync cloud;
  final PiProfileStore profiles;
  final ProductMessages messages;
  final BookLibraryService books;
  final AiConversationHistoryService history;
  final ScheduledTasks? schedules;

  Future<Map<String, dynamic>> execute(AppCommand command, {required String operationId}) async {
    _Data result(String status, {String? message, _Data? values}) => {
      'area': command.action.area.name,
      'action': command.action.name,
      'ok': const {'completed', 'opened'}.contains(status),
      'status': status,
      'message': ?message,
      ...?values,
    };
    bool allowed() => active() && command.available(enabled);
    if (!allowed() || operationId.trim().isEmpty || operationId.length > 512) {
      return result('unavailable', message: '当前会话或工具不可用。');
    }
    var reserved = false;
    try {
      return await AccountStorage.runScoped(() async {
        final scope = await DatabaseService.currentPrivateNoteScope();
        if (scope == null || !allowed()) return result('unavailable');
        final service = DatabaseService();
        final work = _Operation(this, command, service);
        if (command.action.effect == AppEffect.read) {
          final plan = await work.prepare();
          if (plan.data == null || !allowed()) return result('unavailable');
          return result('completed', values: plan.data);
        }
        final db = await service.database;
        final digest = sha256
            .convert(utf8.encode(jsonEncode([conversationId, command.canonical])))
            .toString();
        const lookup = 'scope = ? AND operation_id = ?';
        final selector = [scope, operationId];
        // Reserve even while a confirmation is up. A second delivery cannot
        // present another dialog or start another mutation. Unknown stays
        // unknown after a crash; only a read-back can establish the outcome.
        final previous = await db.transaction((tx) async {
          if (!allowed()) return result('unavailable');
          final old = (await tx.query(
            'app_action_receipts',
            where: lookup,
            whereArgs: selector,
          )).firstOrNull;
          if (old != null) {
            if (old['digest'] != digest) return result('stale', message: '请求编号对应的操作已变化。');
            final saved = old['result'];
            if (saved is! String) {
              return result('unknown', message: '当前操作可能正在处理，请核实实际结果，勿重复发起。');
            }
            return <String, dynamic>{...jsonDecode(saved) as Map, 'replayed': true};
          }
          await tx.insert('app_action_receipts', {
            'scope': scope,
            'operation_id': operationId,
            'digest': digest,
          });
          return null;
        });
        if (previous != null) return allowed() ? previous : result('unavailable');
        reserved = true;
        Future<_Data> finish(_Data data) async {
          if (await db.update(
                'app_action_receipts',
                {'result': jsonEncode(data)},
                where: '$lookup AND digest=? AND result IS NULL',
                whereArgs: [...selector, digest],
              ) !=
              1) {
            return result('unknown', message: '请核对操作结果。');
          }
          return active() ? data : result('unavailable');
        }

        if (!allowed()) return await finish(result('unavailable'));
        var started = false;
        try {
          var plan = await work.prepare();
          if (!allowed() || plan.apply == null) return await finish(result('unavailable'));
          if (command.action.effect == AppEffect.confirm || plan.confirm) {
            if (!await confirm(command.action.title, plan.detail)) {
              return await finish(
                result(
                  'cancelled',
                  message: command.action == AppAction.shareNotePdf
                      ? '你在导出前取消了确认。笔记仍保留，本次未生成 PDF，未打开系统分享页，未发送。不再重试。'
                      : '你在执行前取消了确认，未执行此项，不再重试。',
                  values: {'stage': 'confirmation', 'started': false},
                ),
              );
            }
            if (!allowed()) return await finish(result('unavailable'));
            final checked = await work.prepare();
            if (checked.identity != plan.identity) {
              return await finish(result('stale', message: '确认期间内容有变化，请重新查看。'));
            }
            plan = checked;
          }
          if (!allowed()) return await finish(result('unavailable'));
          started = true;
          final values = await plan.apply!();
          final output = await finish(
            result(
              command.action.effect == AppEffect.present ? 'opened' : 'completed',
              values: values,
            ),
          );
          if (active()) onChanged?.call(command.action);
          return output;
        } on _Cancelled {
          return await finish(result('cancelled', message: '已取消，未发送。'));
        } on _Unavailable catch (e) {
          return await finish(result('unavailable', message: e.message));
        } on FormatException {
          return await finish(result('invalid', message: '目标或参数不符合当前页面要求，请核对后再操作。'));
        } catch (_) {
          return await finish(
            started
                ? result('unknown', message: '请先核对实际结果，不要重复提交。')
                : result('unavailable', message: '目标状态变化或暂时无法访问。'),
          );
        }
      });
    } on _Unavailable catch (e) {
      return result('unavailable', message: e.message);
    } on FormatException {
      return result('invalid', message: '请核对参数和目标。');
    } catch (_) {
      return result(reserved ? 'unknown' : 'unavailable', message: '请检查账号和实际状态，不要重复提交。');
    }
  }
}

class _Operation {
  _Operation(this.service, this.command, this.db);
  final AppActionService service;
  final AppCommand command;
  final DatabaseService db;

  AppAction get action => command.action;
  _Data get args => command.args;
  int get id => args['id'] as int;
  String get key => args['key'] as String;
  bool get enabled => args['enabled'] as bool;
  String get title => (args['title'] as String).trim();
  int get offset => args['offset'] as int? ?? 0;
  String get query => (args['query'] as String? ?? '').trim().toLowerCase();
  void ensureActive() {
    if (!service.active() || !command.available(service.enabled)) _missing('当前会话或权限已变化。');
    AccountStorage.current.checkActive();
  }

  _Prepared pageText(String text, {_Data? extra}) {
    final characters = text.characters;
    return _Prepared.read({
      ...?extra,
      'text': characters.skip(offset).take(4000).toString(),
      if (characters.length > offset + 4000) 'next_offset': offset + 4000,
    });
  }

  _Prepared list(Iterable<_Data> entries, {_Data? extra}) {
    const size = 25;
    final rows = entries
        .where(
          (entry) =>
              query.isEmpty ||
              entry.values.whereType<String>().any((v) => v.toLowerCase().contains(query)),
        )
        .skip(offset)
        .take(size + 1)
        .toList();
    return _Prepared.read({
      'items': rows.take(size).toList(),
      if (rows.length > size) 'next_offset': offset + size,
      ...?extra,
    });
  }

  _Prepared change(
    String detail,
    Future<void> Function() run, {
    Object? revision,
    bool confirm = false,
    _Data? values,
  }) => _Prepared.write(
    detail,
    () async {
      ensureActive();
      await run();
      return values ?? const {};
    },
    revision: revision,
    confirm: confirm,
  );

  Future<_Prepared> prepare() async => switch (action.area) {
    AppArea.tasks || AppArea.knowledge => learning(),
    AppArea.books => books(),
    AppArea.reading => reading(),
    AppArea.notes => notes(),
    AppArea.chats => chats(),
    AppArea.plans => plans(),
    AppArea.preferences || AppArea.extensions => preferences(),
    AppArea.screens => _Prepared.write(command.page!.title, () async {
      ensureActive();
      if (!await service.present(command.page!, args['id'] as int?)) _missing('此页面暂时无法打开。');
      return {'page': command.page!.name, 'message': '仅打开页面，后续在界面操作。'};
    }),
  };
}
