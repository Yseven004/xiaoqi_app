// Opt in with PI_PHOTO_RUN for a live Genkit session against one bundled
// illustration. By default test device measurement with a fixed detector.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/study_notes/note_canvas_ops.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/widgets/conversation_note_action.dart';
import 'support/isolated_device_flow.dart';
import 'super_note_render_test.dart' hide main;
import 'super_note_proof_test.dart' show proofHost;

const _run = String.fromEnvironment('PI_PHOTO_RUN');
const _live = _run != '';
const _part = '粉色封面的笔记本';
const _prompt = '帮我修改名为「图册练习」的笔记。用红色画笔圈出第一张图片里的粉色封面的笔记本，保留原图和正文。';
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    sqfliteFfiInit();
    await loadFonts();
  });
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  testWidgets('only the requested photo is sent; reopen the independent red circle', (
    t,
  ) async {
    const size = bool.fromEnvironment('PI_PROOF_TABLET') ? tablet : phone;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.capabilities.device_token.v1': 'fixture-only',
      'xiaoqi.auth.email.v1': 'genkit-annotation-fixture@invalid.local',
    });
    if (_live) expect(RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(_run), isTrue);
    final folder = _live
        ? Directory('$lab/$_run/spot')
        : Directory.systemTemp.createTempSync('note-photo');
    if (_live) {
      expect(folder.existsSync(), isFalse);
      folder.createSync(recursive: true);
    }
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => folder.absolute.path);
    final store = DatabaseService();
    final file = '${folder.absolute.path}/photo.sqlite';
    Database? fixture;
    void save(String name, Object value) {
      if (_live) {
        File(
          '${folder.path}/$name.json',
        ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(value));
      }
    }

    addTearDown(() async {
      store.useDatabaseForTesting(null);
      await fixture?.close();
      messenger.setMockMethodCallHandler(channel, null);
      if (!_live) await folder.delete(recursive: true);
    });
    await t.pumpWidget(proofHost());
    await t.pumpAndSettle();
    final context = t.element(find.byType(Scaffold));
    final data = await t.runAsync(() async {
      fixture = await databaseFactoryFfiNoIsolate.openDatabase(file);
      store.useDatabaseForTesting(fixture);
      await store.createForTesting(fixture!);
      final scope = (await DatabaseService.currentPrivateNoteScope())!;
      final attachment = await stageEditorFile(
        File('assets/images/pifolio12.webp'),
        name: '图册.png',
        kind: 'image',
        mimeType: 'image/png',
      );
      const body = '课堂观察记录，正文不应出现在图片中。';
      final res = await ConversationNotesService().run(
        {'action': 'create', 'operation_id': 'source', 'title': '图册练习', 'body': body},
        conversationId: 'fixture',
        expectedAccountScope: scope,
        explicitRequest: true,
        attachments: [ConversationNoteMedia(attachment: attachment)],
      );
      final id = res['note']['id'] as int;
      final current = await store.getNoteById(id);
      final address = {'note_id': id, 'revision': current!.updatedAt};
      final locate = {'action': 'inspect_layout', ...address, 'media_index': 0, 'part': _part};
      var count = 0;
      Map? region;
      Future<Map> perform(
        Map interrupt,
        String task,
        String ref, {
        String text = _prompt,
      }) async {
        if (!context.mounted) throw StateError('editor closed');
        final result = await runConversationNoteAction(
          context: context,
          interrupt: interrupt,
          cloud: CapabilityCloudSync.instance,
          authorization: 'fixture-only',
          conversationId: 'fixture',
          operationId: '$task/$ref',
          learningTaskId: null,
          userText: text,
          isCurrent: () => true,
          chatAttachments: const [],
          renderFrame: () async {
            await t.pump(const Duration(milliseconds: 16));
          },
          reviewer: (png, partial) async {
            expect(partial, isFalse);
            expect(++count, 1);
            final header = ByteData.sublistView(png);
            expect(header.getUint32(16) / header.getUint32(20), closeTo(1.2, .08));
            if (!_live) {
              return {
                'status': 'located',
                'box': [378, 510, 620, 907],
              };
            }
            await File('${folder.path}/proof-1.png').writeAsBytes(png, flush: true);
            final proof = await IsolatedDeviceFlow().call({
              'task_id': task,
              'ref': ref,
              'run': _run,
              'sample': 'spot',
              'attempt': '1',
              'partial': false,
            }, proof: true);
            save('visual', proof);
            return Map<String, dynamic>.from(proof);
          },
        );
        if (result['part']?['status'] == 'located') region = result;
        return result;
      }

      final interrupt = {'note_proof': 1, 'operation': locate};
      expect(
        (await perform(interrupt, 'pre', 'deny', text: '不要上传这张图片中的$_part'))['ok'],
        isFalse,
      );
      expect(count, 0);
      if (_live) {
        Map input = {
          'message': _prompt,
          'device_fixture': true,
          'reasoning_level': 'low',
          ...capabilityRequestFields(superNotesSelection(null)),
        };
        final flow = IsolatedDeviceFlow();
        for (int turn = 0; turn < 9; turn++) {
          final answer = await flow.call(input);
          save('turn-$turn', answer);
          final requests = answer['device_requests'];
          if (requests is! List || requests.isEmpty) {
            expect(answer['task_status'], 'completed');
            break;
          }
          final replies = <String, dynamic>{};
          for (final d in requests) {
            final op = d['input']['operation'];
            expect(d['name'], 'manage_notes');
            expect(
              op['action'],
              isIn(['search', 'notebooks', 'read', 'check_topic', 'inspect_layout', 'draw']),
            );
            if (op['action'] == 'draw') {
              expect(region, isNotNull, reason: 'Attempted to guess photo coordinates');
            }
            replies[d['ref']] = await perform(d['input'], answer['task_id'], d['ref']);
          }
          save('receipts-$turn', replies);
          input = {...answer['resume_input'] as Map, 'device_replies': replies};
        }
      } else {
        final proof = await perform(interrupt, 'test', 'inspect');
        expect(proof['part']?['status'], 'located', reason: '$proof');
        final box = proof['part']['box'] as List;
        final response = await perform(
          {
            'operation': {
              'action': 'draw',
              ...address,
              'strokes': [
                {
                  'color': 'red',
                  'shape': 'ellipse',
                  'points': [box.take(2).toList(), box.skip(2).toList()],
                },
              ],
            },
          },
          'test',
          'draw',
        );
        expect(response['status'], 'saved', reason: '$response');
      }
      expect(count, 1);
      expect(region, isNotNull);
      await fixture!.close();
      fixture = await databaseFactoryFfiNoIsolate.openDatabase(file);
      store.useDatabaseForTesting(fixture);
      final reopened = (await store.getNoteById(id))!;
      expect(reopened.contentDelta, current.contentDelta);
      final strokes = await describePageInk(NotePaper.decode(reopened.paperJson), []);
      save('ink', strokes);
      expect(strokes['strokes'], hasLength(1));
      final stroke = (strokes['strokes'] as List).single;
      expect(stroke['shape'], 'ellipse');
      expect(stroke['color'], '#ae312e');
      final b = stroke['bounds'] as List;
      final area = region!['media_region'] as List;
      double relative(num x, int axis) => (x - area[axis]) / (area[axis + 2] - area[axis]);
      expect(relative((b[0] + b[2]) / 2, 0), closeTo(.5, .06));
      expect(relative((b[1] + b[3]) / 2, 1), closeTo(.71, .07));
      expect(relative(b[0], 0), inInclusiveRange(.28, .41));
      expect(relative(b[2], 0), inInclusiveRange(.59, .73));
      expect(relative(b[1], 1), inInclusiveRange(.39, .57));
      expect(relative(b[3], 1), inInclusiveRange(.84, 1.08));
      return id;
    });
    if (data == null) fail('${t.takeException()}');
    await openPage(t, data, size);
    final photo = find.byWidgetPredicate((w) => w is Image && w.image is FileImage);
    for (int i = 0; i < 120 && photo.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 16)));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(photo, findsOneWidget, reason: 'Attachment did not reappear in editor');
    await t.pumpAndSettle();
    final rect = t.getRect(photo);
    expect(rect.width / rect.height, closeTo(1.2, .05));
    if (_live) await writePng(t, paperKey, File('${folder.path}/reopened.png'));
    await unmount(t);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
