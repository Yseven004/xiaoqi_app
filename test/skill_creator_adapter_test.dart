import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/data/skill_creator_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bundles the local workflow and only the pinned writing guidance',
    () async {
      final workflow = await rootBundle.loadString(
        'assets/builtin_plugins/skill_creator/skills/create-skill/SKILL.md',
      );
      final source = await rootBundle.loadString(
        'third_party/anthropic-skill-creator/SKILL.md',
      );
      final writing = source
          .substring(
            source.indexOf('### Skill Writing Guide'),
            source.indexOf('### Test Cases'),
          )
          .trim();

      final prompt = await SkillCreatorAdapter.creationPrompt();

      expect(prompt, startsWith(workflow.trim()));
      expect(prompt, endsWith(writing));
      expect(prompt, isNot(contains('### Test Cases')));
    },
  );
}
