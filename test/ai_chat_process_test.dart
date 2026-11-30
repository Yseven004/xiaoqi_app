import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_process.dart';

void main() {
  test(
    'saved DSML is hidden while surrounding prose and source data survive',
    () {
      const raw =
          '前文\n<｜DSML｜calls><｜DSML｜invoke name="set_task_deliverables">'
          '内部参数</｜DSML｜invoke></｜DSML｜calls>\n后文';
      expect(visibleChatAssistantText(raw), '前文\n\n后文');
      expect(raw, contains('set_task_deliverables'));
    },
  );

  test(
    'incomplete streamed control prefixes and parameter tails are hidden',
    () {
      for (final raw in ['正文<｜D', '正文<｜DSML｜calls>内部参数', '正文<|DSML|invoke']) {
        expect(visibleChatAssistantText(raw), '正文');
      }
      expect(
        visibleChatAssistantText('A < B\n<tag>正文</tag>\n'),
        'A < B\n<tag>正文</tag>\n',
      );
    },
  );

  test(
    'private reasoning from old snapshots is filtered at the public boundary',
    () {
      final first = <String, Object?>{
        'step_id': 'native:1',
        'kind': 'reasoning',
        'source': 'model_reasoning',
        'revision': 1,
        'status': 'running',
        'text': '先核对采访。',
      };
      final latest = {
        ...first,
        'revision': 2,
        'text': '先核对采访。\n\nThen compare the dates.',
      };
      final rows = mergeChatProcessDetails([first, latest, first, latest]);
      expect(rows, isEmpty);
      expect(settleChatProcessDetails(rows, status: 'stopped'), isEmpty);
    },
  );
  test(
    'saved old active or missing states follow the message terminal state',
    () {
      for (final state in [null, 'thinking', 'waiting', 'legacy']) {
        expect(savedChatProcessStatus(state, isIncomplete: false), 'completed');
        expect(savedChatProcessStatus(state, isIncomplete: true), 'stopped');
      }
      expect(savedChatProcessStatus('failed', isIncomplete: true), 'failed');
    },
  );
  test(
    'replaying a snapshot updates the same row without losing earlier steps',
    () {
      final started = <String, Object?>{
        'step_id': 'turn:1',
        'kind': 'event',
        'tool': 'web_search',
        'status': 'running',
        'text': '正在联网搜索',
      };
      final completed = {
        ...started,
        'status': 'completed',
        'text': '搜索到 5 个网页',
      };
      final details = mergeChatProcessDetails([
        started,
        completed,
        completed,
        for (var index = 2; index <= 60; index++)
          {
            'step_id': 'turn:$index',
            'kind': 'commentary',
            'text': '第 $index 段公开说明。',
          },
      ]);
      expect(details, hasLength(60));
      expect(details.first['status'], 'completed');
      expect(details.first['text'], '搜索到 5 个网页');
      expect(details.last['step_id'], 'turn:60');
    },
  );

  test('completed answers do not manufacture tool success', () {
    final rows = settleChatProcessDetails([
      {'step_id': '1', 'kind': 'event', 'status': 'running', 'text': '正在读取附件'},
      {
        'step_id': '2',
        'kind': 'event',
        'status': 'completed',
        'text': '已完成联网搜索',
      },
    ], status: 'completed');
    expect(rows.first['status'], 'incomplete');
    expect(rows.first['text'], isNot(startsWith('正在')));
    expect(rows.last['status'], 'completed');
    expect(settleChatProcessDetails(rows, status: 'completed'), rows);
  });

  test(
    'stops and disconnects clear every active state and preserve finished evidence',
    () {
      for (final terminal in ['stopped', 'failed']) {
        final rows = settleChatProcessDetails([
          {'kind': 'event', 'status': 'waiting', 'text': '等待操作确认'},
          {'kind': 'event', 'status': 'failed', 'text': '代码执行未完成'},
        ], status: terminal);
        expect(
          rows.first['status'],
          terminal == 'stopped' ? 'stopped' : 'incomplete',
        );
        expect(rows.last['status'], 'failed');
      }
    },
  );

  test(
    'old histories retain explanations without inventing missing outcomes',
    () {
      final rows = settleChatProcessDetails([
        {'kind': 'event', 'type': 'thinking_update', 'text': '正在梳理问题'},
        {'kind': 'reasoning', 'text': '正在检查回答结构'},
        {'kind': 'reasoning', 'text': '先核对原始采访。', 'raw_log': 'private'},
      ], status: 'completed');
      expect(rows, isEmpty);
    },
  );
}
