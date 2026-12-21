import 'dart:convert';
import 'note_templates.dart';

/// Advertised in addition to note_editor_protocol. Existing clients can keep
/// using the same note/editor operations without receiving unknown embeds.
const noteCanvasProtocol = 1;

/// Keeping the source in a note is different from asking for a separate
/// picture. The caller still checks actual attachments, selected tools,
/// protocol versions and any explicit image target before taking this path.
bool isInlineNoteArt(String text, {required bool canvas}) {
  if (RegExp(
    r'另[外做存需]|单独|独立图片|生成图片|生图|图像生成|壁纸|图像文件|导出|\.png\b|\.jpe?g\b|\b(?:separate|standalone|image file)\b',
    caseSensitive: false,
  ).hasMatch(text))
    return false;
  if (!RegExp('照片|封面').hasMatch(text)) return true;
  return canvas &&
      text.contains('笔记') &&
      RegExp('图[片像中里]|照片|相片').hasMatch(text) &&
      RegExp('圈[出起一下住]|画圈|划线|画线|批注|标[记注出]|框[出起]|加箭头').hasMatch(text) &&
      !RegExp('(?:设置|更换|生成|设计|做|换).{0,9}封面|设为封面').hasMatch(text);
}

bool needsNoteProof(Map request) {
  if (request['action'] != 'create' || request['blocks'] is! List) return false;
  return request['note_template'] != null ||
      (request['blocks'] as List).whereType<Map>().any(
        (e) => const {'table', 'cues', 'figure', 'formula', 'wrong'}.contains(e['kind']),
      );
}

const noteElementKinds = ['sticky', 'sticker', 'textbox', 'formula', 'divider', 'focus'];
const noteStickers = ['重点', '易错', '待复习', '已掌握', '疑问', '记住', '再练一次', '好问题'];
const notePatterns = ['solid', 'dashed', 'dotted'];
const noteEnds = ['none', 'dot', 'arrow'];
const noteNibs = ['pen', 'ball', 'pencil', 'marker', 'shape'];
const noteShapes = [
  'freehand',
  'line',
  'arrow',
  'elbow',
  'curve',
  'rectangle',
  'ellipse',
  'triangle',
];
const noteCanvasFields = [
  'occurrence',
  'element_index',
  'element_patch',
  'before_offset',
  'remove',
  'strokes',
  'stroke_ids',
  'stroke_change',
  'part',
  'media_index',
  'caption_position',
  'caption_alignment',
];

bool replacesNoteContent(Map input) =>
    input['remove'] == true ||
    input['element_patch'] is Map && (input['element_patch'] as Map).containsKey('text');

void _choice(Map data, String key, Iterable<String> allowed) {
  if (data.containsKey(key) && !allowed.contains(data[key])) {
    throw FormatException('请检查 $key，可用选项为 ${allowed.join("、")}');
  }
}

void _number(Map data, String key, num min, num max) {
  if (!data.containsKey(key)) return;
  final n = data[key];
  if (n is! num || !n.isFinite || n < min || n > max) {
    throw FormatException('$key 应在 $min 到 $max 之间');
  }
}

void checkElementFields(Map data, {bool patch = false}) {
  if (data.isEmpty ||
      data.keys.any(
        (k) => ![
          if (!patch) 'kind',
          'text',
          'color',
          'width',
          'alignment',
          'pattern',
          'gap',
        ].contains(k),
      ))
    throw const FormatException('请只传元素文字和样式，不能指定文件、笔迹数据或内部标识');
  final kind = data['kind'];
  final text = data['text'];
  if (!patch && !noteElementKinds.contains(kind)) throw const FormatException('未知笔记元素');
  if (data.containsKey('text') || !patch && kind != 'divider') {
    if (text is! String ||
        text.trim().isEmpty ||
        text.length > (kind == 'formula' ? 480 : 1000)) {
      throw const FormatException('请填写简短的元素内容');
    }
    if (kind == 'sticker' && !noteStickers.contains(text))
      throw FormatException('贴纸文字可选 ${noteStickers.join("、")}');
    if (kind == 'divider') throw const FormatException('分隔线请省略文字');
  }
  if (kind != null && kind != 'divider' && data.containsKey('pattern')) {
    throw const FormatException('只有分隔线可以设置线型');
  }
  _number(data, 'width', .35, 1);
  _number(data, 'gap', 0, 40);
  _choice(data, 'color', notePalette.keys);
  _choice(data, 'alignment', const ['left', 'center', 'right']);
  _choice(data, 'pattern', notePatterns);
}

void _style(Map data) {
  _number(data, 'weight', 1, 28);
  _choice(data, 'color', notePalette.keys);
  _choice(data, 'pattern', notePatterns);
  _choice(data, 'head', noteEnds);
  _choice(data, 'tail', noteEnds);
  if (data.containsKey('filled') && data['filled'] is! bool) {
    throw const FormatException('填充开关必须是布尔值');
  }
}

void checkNoteCanvas(Map input) {
  final action = input['action'];
  final remove = input['remove'];
  if (remove != null &&
      (remove is! bool || !const ['edit_stroke', 'edit_element'].contains(action))) {
    throw const FormatException('移除操作仅用于指定笔迹或元素');
  }
  if (action == 'inspect_layout' ||
      action == 'edit_stroke' ||
      action == 'edit_element' ||
      action == 'layout_figure' ||
      (action == 'draw' && input['strokes'] != null)) {
    if (input['revision'] is! String ||
        (input['revision'] as String).isEmpty ||
        input['note_id'] is! int ||
        (input['note_id'] as int) <= 0) {
      throw const FormatException('请先 read 读取笔记的 note_id 和 revision');
    }
  }
  if (action == 'layout_figure') {
    final index = input['figure_index'];
    if (index is! int ||
        index < 0 ||
        input['caption_position'] == null && input['caption_alignment'] == null) {
      throw const FormatException('请指定图解序号及图注位置或对齐方式');
    }
    _choice(input, 'caption_position', const ['above', 'below']);
    _choice(input, 'caption_alignment', const ['left', 'center', 'right']);
  }
  if (action == 'inspect_layout') {
    final query = input['query'];
    if (query != null && (query is! String || query.trim().isEmpty || query.length > 240)) {
      throw const FormatException('定位时请使用原文中的短语');
    }
    if (input['part'] != null &&
        (input['part'] is! String ||
            (input['part'] as String).trim().isEmpty ||
            (input['part'] as String).length > 36 ||
            input['media_index'] is! int ||
            (input['media_index'] as int) < 0)) {
      throw const FormatException('图片定位需要 media_index 和简短的部位名称');
    }
  }
  if (action == 'edit_element') {
    final index = input['element_index'];
    final patch = input['element_patch'];
    final offset = input['before_offset'];
    if (index is! int ||
        index < 0 ||
        offset != null && (offset is! int || offset < 0) ||
        patch != null && patch is! Map ||
        (remove == true) == (patch != null || offset != null)) {
      throw const FormatException('指定 element_index，选择调整样式、位置，或单独移除');
    }
    if (patch is Map) checkElementFields(patch, patch: true);
  }
  const style = ['weight', 'color', 'pattern', 'head', 'tail', 'filled'];
  if (action == 'edit_stroke') {
    final ids = input['stroke_ids'];
    final change = input['stroke_change'];
    if (ids is! List ||
        ids.isEmpty ||
        ids.length > 64 ||
        ids.toSet().length != ids.length ||
        ids.any((id) => id is! String || id.isEmpty || id.length > 128) ||
        (remove == true ? change != null : change is! Map || change.isEmpty)) {
      throw const FormatException('请从最新布局选择 1 至 64 条笔迹，再调整或单独移除');
    }
    if (change is Map) {
      if (change.keys.any(
        (k) => ![...style, 'dx', 'dy', 'scale', 'group', 'layer'].contains(k),
      )) {
        throw const FormatException('不支持该笔迹属性');
      }
      _style(change);
      _number(change, 'dx', -720, 720);
      _number(change, 'dy', -32000, 32000);
      _number(change, 'scale', .1, 8);
      _choice(change, 'group', const ['join', 'split']);
      _choice(change, 'layer', const ['front', 'back']);
      if (change['group'] == 'join' && ids.length < 2)
        throw const FormatException('至少选择两条笔迹后再组合');
    }
  }
  final strokes = input['strokes'];
  if (strokes == null) return;
  if (action != 'draw' ||
      strokes is! List ||
      strokes.isEmpty ||
      strokes.length > 24 ||
      jsonEncode(strokes).length > 48000 ||
      input['circle'] != null ||
      input['points'] != null) {
    throw const FormatException('一次绘制 1 至 24 项，不能同时指定单项圈画');
  }
  for (final item in strokes) {
    if (item is! Map ||
        item.keys.any((k) => ![...style, 'points', 'shape', 'nib'].contains(k))) {
      throw const FormatException('只接受纸面坐标和笔迹样式');
    }
    _style(item);
    _choice(item, 'shape', noteShapes);
    _choice(item, 'nib', noteNibs);
    final points = item['points'];
    if (points is! List ||
        points.length < 2 ||
        points.length > 1000 ||
        points.any(
          (p) =>
              p is! List ||
              p.length != 2 ||
              p.any((v) => v is! num || !v.isFinite || v < 0) ||
              (p.first as num) > 720 ||
              (p.last as num) > 32000,
        )) {
      throw const FormatException('笔迹需要纸面范围内的坐标对');
    }
    if (item['filled'] == true &&
        !const ['ellipse', 'rectangle', 'triangle'].contains(item['shape'])) {
      throw const FormatException('只能填充封闭图形');
    }
  }
}
