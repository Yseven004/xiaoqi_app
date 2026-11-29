import 'dart:convert';
import 'package:flutter/services.dart';

/// Adapts the pinned Anthropic Skill Creator writing guidance to Xiaoqi.
class SkillCreatorAdapter {
  SkillCreatorAdapter._();

  static Future<String>? _guide;

  static Future<String> creationPrompt() => _guide ??= _loadGuide();

  static Future<String> _loadGuide() async {
    const root = 'assets/builtin_plugins/skill_creator/';
    final manifest =
        jsonDecode(await rootBundle.loadString('${root}plugin.json')) as Map;
    final skill = (manifest['skills'] as List).whereType<Map>().singleWhere(
      (value) => value['id'] == 'create-skill',
    );
    final entry = skill['entry'].toString();
    if (entry != 'skills/create-skill/SKILL.md') {
      throw StateError('内置技能创建插件入口无效');
    }
    final creationGuide = await rootBundle.loadString('$root$entry');
    final source = await rootBundle.loadString(
      'third_party/anthropic-skill-creator/SKILL.md',
    );
    // Keep the pinned writing guide intact. Its next section starts an
    // evaluation workflow that runs only at the user's request in Xiaoqi.
    final start = source.indexOf('### Skill Writing Guide');
    final end = source.indexOf('### Test Cases');
    if (start < 0 || end <= start) return creationGuide.trim();
    final writingGuide = source.substring(start, end).trim();
    return '${creationGuide.trim()}\n\n## 编写技能正文时参考\n\n$writingGuide';
  }
}
