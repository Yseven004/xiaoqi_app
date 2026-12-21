import 'dart:math' as math;

/// Geometry used both before the edit is authorized and when the graph is
/// drawn or described to a screen reader.
({double x, double y}) quadraticVertex(List<num> abc) {
  final x = -abc[1] / (2 * abc[0]);
  return (x: x, y: abc[2] - abc[0] * x * x);
}

List<double> quadraticIntercepts(List<num> abc) {
  final vertex = quadraticVertex(abc);
  final squared = -vertex.y / abc.first;
  if (squared < 0) return const [];
  if (squared == 0) return [vertex.x];
  final d = math.sqrt(squared);
  return [vertex.x - d, vertex.x + d];
}

const _number = r'\d+(?:\.\d+)?';
final _point = RegExp('顶点(?:坐标)?(?:是|为|在|位于|:)?\\(([+-]?$_number),([+-]?$_number)\\)');
final _vertexForm = RegExp(
  'y=([+-]?(?:$_number)?)\\(x([+-]$_number)\\)²([+-]$_number)?(?=[,。；、:)或的图]|\$)',
);
final _expandedForm = RegExp(
  'y=([+-]?(?:$_number)?)x²(?:([+-](?:$_number)?)x)?([+-]$_number)?(?=[,。；、:)或的图]|\$)',
);
num _factor(String? raw) => switch (raw) {
  null => 0,
  '' || '+' => 1,
  '-' => -1,
  _ => num.parse(raw),
};
bool _same(num a, num b) => (a - b).abs() < 1e-7;

/// Only check explicit, unambiguous claims in the proposed figure itself.
/// A question and wrong answer elsewhere may intentionally have other values.
/// No evaluation of user text, no rewriting or silently rounding an answer.
void verifyGraphCaption(List<num> abc, String? caption) {
  if (caption == null || caption.length > 160) return;
  final value = caption
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('−', '-')
      .replaceAll('＋', '+')
      .replaceAll('－', '-')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll('，', ',')
      .replaceAll('＝', '=')
      .replaceAll('：', ':')
      .replaceAll('^2', '²');
  final vertex = quadraticVertex(abc);
  for (final match in _point.allMatches(value)) {
    if (!_same(_factor(match[1]), vertex.x) || !_same(_factor(match[2]), vertex.y)) {
      throw FormatException(
        '尚未保存。按当前 coefficients 绘制的顶点为 (${vertex.x}, ${vertex.y})，与图注不符。请按原题复核展开式与系数后重新提交完整内容。',
      );
    }
  }
  for (final match in _vertexForm.allMatches(value)) {
    if (!_same(abc[0], _factor(match[1])) ||
        !_same(vertex.x, -_factor(match[2])) ||
        !_same(vertex.y, _factor(match[3]))) {
      throw const FormatException('尚未保存。图注中的顶点式与图形不符，先按原题展开 a(x−h)²+k，核对三个系数 [a,−2ah,ah²+k]。');
    }
  }
  for (final match in _expandedForm.allMatches(value)) {
    if ([0, 1, 2].any((index) => !_same(abc[index], _factor(match[index + 1])))) {
      throw const FormatException('尚未保存。图注中的二次函数与图形不符，请对照原题核对 coefficients 的 [a,b,c]。');
    }
  }
}
