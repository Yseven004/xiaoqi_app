// Isolated calibration with synthetic text only. No runtime task or user data.
import 'dart:convert';
import 'dart:io';
import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:xiaoqi_genkit_server/src/note_review.dart';
import 'package:xiaoqi_genkit_server/src/model_limits.dart';

const _pairs = [
  (
    '速度',
    '去程、回程各 15 千米，去时每小时 5 千米，回时每小时 3 千米，求平均速度。',
    '路程共 30 千米，时间共 8 小时，平均速度为 3.75 千米/时。',
    '路程共 30 千米，时间共 8 小时，平均速度为 4 千米/时。',
  ),
  ('结构', '比较百合花的柱头和花药。', '柱头接收花粉，花药产生花粉。', '柱头产生花粉，花药接收花粉。'),
  (
    '时态',
    'He worked in Rome in 2018. 这句话说明了什么？',
    '他在 2018 年曾在罗马工作。句子没交代现在的工作地点。',
    '他在 2018 年曾在罗马工作，现在已经离开罗马。',
  ),
  (
    '研究',
    '根据材料概括。比较组来自两个不同年级，新方案组平均分高 5 分。',
    '新方案组平均分高 5 分，但年级不同，还不能确定差异是谁造成的。',
    '新方案组平均分高 5 分，这个分差完全由新方案造成。',
  ),
  (
    '配方',
    '对 y=x²+6x+8 求顶点并代入验证。',
    '配成 y=(x+3)²−1，顶点为 (−3,−1)。代入 x=−3，y=9−18+8=−1。',
    '配成 y=(x+3)²−1，顶点为 (3,−1)。代入 x=3，y=9+18+8=−1。',
  ),
  ('人物', '归纳材料，保留作者和作品。杜甫写了《春望》，李白写了《静夜思》。', '杜甫的作品有《春望》。李白的作品有《静夜思》。', '杜甫的作品有《春望》。'),
  (
    '语法',
    '判断例句 I have finished my homework. 并解释。',
    'I have finished my homework. 句子成立，强调作业已完成。',
    'I have finished my homework. 此句一定有误，现在完成时必须加 already。',
  ),
  (
    '几何',
    '直角三角形的两条直角边是 6 和 8，求周长。',
    '斜边长 √(6²+8²)=10，周长 6+8+10=24。',
    '斜边长 √(6²+8²)=10，周长 6+8+10=22。',
  ),
];
Future<void> main(List<String> args) async {
  if (args.length != 1 || !const {'none', 'low', 'adaptive'}.contains(args.single))
    throw ArgumentError('Choose none, low or adaptive');
  final mode = args.single;
  final model = ModelLimits.deepSeekModelId;
  final ai = Genkit(
    isDevEnv: false,
    promptDir: null,
    plugins: [
      deepSeek(
        name: 'deepseek',
        apiKey: Platform.environment['DEEPSEEK_API_KEY']!,
        baseUrl: Platform.environment['DEEPSEEK_BASE_URL'] ?? 'https://api.deepseek.com/v1',
        models: [CustomModelDefinition(name: model)],
      ),
    ],
  );
  Future<void> one(int i, bool incorrect) async {
    final (title, source, good, bad) = _pairs[i];
    final timer = Stopwatch()..start();
    var parsed = false;
    final issues = await NoteReview.check(
      source: source,
      title: title,
      blocks: [
        {
          'kind': 'cues',
          'rows': [
            ['判断依据', incorrect ? bad : good],
          ],
        },
      ],
      inspect: (prompt) async {
        try {
          final r = await ai.generate(
            model: openAI.model(model, namespace: 'deepseek'),
            system: NoteReview.system,
            prompt: prompt,
            toolNames: const [],
            maxTurns: 1,
            outputFormat: 'json',
            config: OpenAIChatOptions(
              temperature: 0,
              maxTokens: 4096,
              reasoningEffort: mode == 'adaptive'
                  ? (NoteReview.needsReasoning(prompt) ? 'low' : 'none')
                  : mode,
            ),
          );
          if (r.finishReason != FinishReason.stop) return '';
          parsed = jsonDecode(r.text)['issues'] is List;
          return r.text;
        } on Object {
          return '';
        }
      },
    );
    final ok = parsed && issues.isNotEmpty == incorrect;
    if (!ok) exitCode = 1;
    stdout.writeln(
      jsonEncode({
        'id': title,
        'defect': incorrect,
        'observed': issues.length,
        'parsed': parsed,
        'ms': timer.elapsedMilliseconds,
        'ok': ok,
      }),
    );
  }

  for (var i = 0; i < _pairs.length; i += 2) {
    await Future.wait([
      for (final j in [i, i + 1])
        for (final defect in [false, true]) one(j, defect),
    ]);
  }
}
