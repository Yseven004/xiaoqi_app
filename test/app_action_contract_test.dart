import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/app_actions.dart';

void main() {
  test('每项应用操作和页面均有名称、适用范围、影响和参数清单', () {
    final rows = File(
      'docs/engineering/app-actions.md',
    ).readAsLinesSync().where((line) => line.startsWith('| `')).toList();
    String columns(List<String> keys) => keys.isEmpty ? '—' : keys.join('、');
    const effects = {
      AppEffect.read: '读取',
      AppEffect.write: '写入',
      AppEffect.confirm: '确认',
      AppEffect.present: '打开',
    };
    final expected = [
      for (final item in AppAction.values)
        '| `${item.name}` | ${item.title} | ${item.usage} | ${effects[item.effect]} | '
            '${columns(item.requiredKeys)} | ${columns(item.optionalKeys)} |',
      for (final page in AppPage.values) '| `${page.name}` | ${page.title} |',
    ];
    expect(rows, unorderedEquals(expected));
    expect(AppAction.values.map((a) => a.title).toSet(), hasLength(AppAction.values.length));
  });
}
