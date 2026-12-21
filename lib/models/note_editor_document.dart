import 'dart:convert';

import 'package:pi_resources/note_graph.dart';

import 'note.dart';

export 'package:pi_resources/note_graph.dart' show quadraticVertex, quadraticIntercepts;

typedef NoteOp = Map<String, dynamic>;

const noteElementKey='pi_note_element';
NoteOp noteElementOp(Map data)=>{'insert':{noteElementKey:jsonEncode(data)}};

bool canOpenNoteEditor(Note note) =>
    note.isDeleted == 0 &&
    note.type == 'text' &&
    !const {
      'companion_annotation_snapshot',
      'pdf_ocr_pending',
    }.contains(note.sourceType);

/// A persisted document contains insert operations only. Unknown embeds survive edits.
List<NoteOp> noteOperations(String delta, [String legacyText = '']) {
  if (delta.isEmpty) {
    return [
      {'insert': legacyText.endsWith('\n') ? legacyText : '$legacyText\n'},
    ];
  }
  final raw = jsonDecode(delta);
  if (raw is! List || raw.isEmpty) throw const FormatException('富文本格式无效');
  final ops = <NoteOp>[];
  for (final op in raw) {
    if (op is! Map<String, dynamic> ||
        op.containsKey('delete') ||
        op.containsKey('retain') ||
        (op.containsKey('attributes') && op['attributes'] is! Map) ||
        !(op['insert'] is String ||
            (op['insert'] is Map && (op['insert'] as Map).length == 1))) {
      throw const FormatException('富文本操作无效');
    }
    ops.add(op);
  }
  if (ops.last['insert'] is! String ||
      !(ops.last['insert'] as String).endsWith('\n')) {
    throw const FormatException('富文本缺少末尾换行');
  }
  return ops;
}

String noteSelectionText(List<NoteOp> ops) => ops
    .map((op) => op['insert'] is String ? op['insert'] as String : '\uFFFC')
    .join();

// Whitespace and invisible formatting marks alone do not make a note.
const noteBlankCharacters =
    '\t\n\v\f\r \u0085\u00A0\u1680\u2000\u2001\u2002\u2003\u2004'
    '\u2005\u2006\u2007\u2008\u2009\u200A\u200B\u200C\u200D\u2028'
    '\u2029\u202F\u205F\u2060\u3000\uFEFF';

bool noteHasVisibleText(String text) => text.runes.any(
  (rune) => !noteBlankCharacters.contains(String.fromCharCode(rune)),
);

bool noteHasBody(List<NoteOp> ops) => ops.any((op) {
  final insert = op['insert'];
  return insert is! String || noteHasVisibleText(insert);
});

({String title, String preview}) noteListText(Note note) {
  var body = note.content;
  if (!noteHasVisibleText(body) && note.contentDelta.isNotEmpty) {
    try {
      body = noteSummaryText(noteOperations(note.contentDelta));
    } on FormatException {
      // Keep the row accessible when a legacy document needs repair.
    }
  }
  final preview = noteHasVisibleText(body)
      ? body.trim().replaceAll(RegExp(r'\s+'), ' ')
      : '';
  if (noteHasVisibleText(note.title)) {
    return (title: note.title.trim(), preview: preview);
  }
  return (title: preview.isEmpty ? '未命名笔记' : preview, preview: '');
}

({String key, dynamic value}) noteEmbed(Map embed) {
  if (embed.length != 1) return (key: '', value: null);
  Object? decode(Object? raw) {
    if (raw is! String) return raw;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return raw;
    }
  }

  if (embed.containsKey('custom')) {
    final inner = decode(embed['custom']);
    if (inner is Map && inner.length == 1) {
      return (
        key: inner.keys.single.toString(),
        value: decode(inner.values.single),
      );
    }
  }
  return (
    key: embed.keys.single.toString(),
    value: decode(embed.values.single),
  );
}

/// Media geometry belongs to the document, including while an asynchronous
/// generation replaces a placeholder with its result.
NoteOp withNoteMediaFields(NoteOp op, Map<String, dynamic> fields) {
  final embed = noteEmbed(op['insert'] as Map);
  final raw = embed.value;
  final data = raw is Map ? Map<String, dynamic>.from(raw) : {'source': raw};
  return {
    ...op,
    'insert': {
      embed.key: jsonEncode({...data, ...fields}),
    },
  };
}

NoteOp inheritNoteMediaLayout(NoteOp original, NoteOp replacement) {
  final data = noteEmbed(original['insert'] as Map).value;
  if (data is! Map) return replacement;
  final fields = {
    if (data['layout'] is Map) 'layout': data['layout'],
    if (data['blockId'] is String) 'blockId': data['blockId'],
    if (data['mediaAlignment'] case 'left' || 'center' || 'right')
      'mediaAlignment': data['mediaAlignment'],
    for (final key in ['mediaCropTop', 'mediaCropBottom'])
      if (data[key] case final num fraction when fraction.isFinite)
        key: fraction,
  };
  return fields.isEmpty
      ? replacement
      : withNoteMediaFields(replacement, fields);
}

String formatPlotNumber(double v)=>v.abs()<1e-8?'0':v.toStringAsFixed(3)
    .replaceFirst(RegExp(r'\.?0+$'),'').replaceAll('-','−');

String figureDescription(Map value) {
  final caption=(value['text'] as String? ?? '').trim();
  final abc=value['coefficients'];
  if(value['figure']=='quadratic'&&abc is List&&abc.length==3&&abc.every((n)=>n is num&&n.isFinite)&&abc[0]!=0) {
    final vertex=quadraticVertex(abc.cast<num>());
    final x=formatPlotNumber(vertex.x),y=formatPlotNumber(vertex.y);
    final label='($x, $y)';
    final compact=caption.replaceAll(RegExp(r'\s+'),'').replaceAll('-','−')
        .replaceAll('（','(').replaceAll('）',')').replaceAll('，',',');
    final roots=quadraticIntercepts(abc.cast<num>());
    final crossings=roots.map((n){
      final approx=(n*1000-(n*1000).round()).abs()>1e-7;
      return '${approx?'约':''}(${formatPlotNumber(n)}, 0)';
    });
    final hasRoots=roots.isEmpty
        ?RegExp('无交点|不相交|没有交点').hasMatch(compact)
        :crossings.every((p)=>compact.contains(p.replaceAll(' ','')));
    final extra=[
      if(!compact.contains('($x,$y)'))'顶点 $label',
      if(!compact.contains('对称轴'))'对称轴 x = $x',
      if(!hasRoots) roots.isEmpty?'与 x 轴无交点':'与 x 轴交点 ${crossings.join('、')}',
    ].join('，');
    if(extra.isEmpty)return caption;
    if(caption.isEmpty)return extra;
    final separator=RegExp(r'[。，；！？：.,!?;:]$').hasMatch(caption)?'':'，';
    return '$caption$separator$extra';
  }
  return [if(caption.isNotEmpty)caption,...(value['labels'] as List? ?? const []),
    ...(value['routes'] as List? ?? const [])].whereType<String>().join(' ');
}

String noteSummaryText(List<NoteOp> ops) => ops
    .map((op) {
      final insert = op['insert'];
      if (insert is String) return insert;
      final block = noteEmbed(insert as Map);
      if (block.value case final Map value) {
        final layout = value['layout'];
        if (layout is Map &&
            layout['text'] is String &&
            (layout['text'] as String).isNotEmpty) {
          final label = value['name'] ?? value['title'] ?? '[媒体]';
          return '$label ${layout['text']}';
        }
        if (block.key=='pi_note_table' && value['rows'] is List) {
          return (value['rows'] as List).whereType<List>().map((r)=>r.join('　')).join('\n');
        }
        if(block.key=='pi_note_figure'){
          return figureDescription(value);
        }
        if(block.key==noteElementKey){
          return switch(value['kind']){
            'divider'=>'─',
            'sticker'=>'[${value['text']??'贴纸'}]',
            _=>value['text']?.toString().isNotEmpty==true?value['text'].toString():'[手写便签]',
          };
        }
        final label = value['title'] ?? value['name'];
        if (label is String && label.isNotEmpty) return label;
      }
      return switch (block.key) {
        'pi_note_table' => '[表格]',
        'pi_note_interactive' || 'pi_note_visualization' => '[可视化]',
        'image' => '[图片]',
        'divider' => '─',
        _ => '[内容块]',
      };
    })
    .join()
    .trimRight();

int matchingGenerationBlock(List<NoteOp> ops, String id, int revision) {
  int index = -1;
  for (final (i, op) in ops.indexed) {
    if (op['insert'] case final Map insert) {
      final block = noteEmbed(insert);
      if (block.key == 'pi_note_interactive' &&
          block.value is Map &&
          block.value['blockId'] == id &&
          block.value['blockRevision'] == revision) {
        if (index != -1) return -1;
        index = i;
      }
    }
  }
  return index;
}

typedef NoteCellKey=({int row,int column});
typedef NoteCellFormats=Map<NoteCellKey,Map<String,dynamic>>;

class NoteEditorTable {
  final List<List<String>> rows;
  final List<double> columnWidths;
  final String? style, accent;
  final NoteCellFormats formats;
  NoteEditorTable(this.rows, this.columnWidths,{this.style,this.accent,this.formats=const {}}) {
    if (rows.isEmpty ||
        columnWidths.isEmpty ||
        rows.any((r) => r.length != columnWidths.length) ||
        columnWidths.any((v) => !v.isFinite || v <= 0)) {
      throw const FormatException('表格行列或列宽无效');
    }
  }
  factory NoteEditorTable.decode(dynamic data) {
    final rows = (data is Map ? data['rows'] : data);
    if (rows is! List ||
        rows.isEmpty ||
        rows.first is! List ||
        rows.any((r) => r is! List || r.any((cell) => cell is! String))) {
      throw const FormatException('表格内容无效');
    }
    final widths = data is Map ? data['columnWidths'] : null;
    if (widths != null && (widths is! List || widths.any((n) => n is! num))) {
      throw const FormatException('表格列宽无效');
    }
    final formats=<NoteCellKey,Map<String,dynamic>>{};
    if(data is Map && data['cellFormats'] is List){
      for(final cell in data['cellFormats']){
        if(cell case {'row':final int row,'column':final int column,'attributes':final Map attrs}){
          if(row>=0 && row<rows.length && column>=0 && column<(rows[row] as List).length){
            formats[(row:row,column:column)]=Map<String,dynamic>.from(attrs);
          }
        }
      }
    }
    return NoteEditorTable(
      [for (final r in rows) List<String>.from(r as List)],
      widths == null
          ? List.filled((rows.first as List).length, 1)
          : [for (final n in widths as List) (n as num).toDouble()],
      formats:formats,
      style:data is Map ?data['style'] as String?:null,
      accent:data is Map ?data['accent'] as String?:null,
    );
  }
  NoteOp toInsert() => {
    'insert': {
      'pi_note_table': jsonEncode({
        'schemaVersion': 1,
        'rows': rows,
        'columnWidths': columnWidths,
        if(formats.isNotEmpty)'cellFormats':[
          for(final cell in formats.entries)
            {'row':cell.key.row,'column':cell.key.column,'attributes':cell.value},
        ],
        if(style!=null)'style':style,
        if(accent!=null)'accent':accent,
      }),
    },
  };
}

NoteOp mediaLinkBlock(String kind, Uri uri) {
  if (!{'audio', 'video'}.contains(kind) ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('音视频链接无效');
  }
  return {
    'insert': {
      'pi_note_media_link': jsonEncode({'kind': kind, 'url': uri.toString()}),
    },
  };
}

List<NoteOp> insertNoteOp(List<NoteOp> document, int offset, NoteOp insertion) {
  final result = <NoteOp>[];
  var inserted = false;
  var cursor = 0;
  for (final op in document) {
    final text = op['insert'];
    final length = text is String ? text.length : 1;
    if (!inserted && offset >= cursor && offset < cursor + length) {
      final at = offset - cursor;
      if (at > 0 && text is String) {
        result.add({...op, 'insert': text.substring(0, at)});
      }
      result.add(insertion);
      result.add(
        at > 0 && text is String ? {...op, 'insert': text.substring(at)} : op,
      );
      inserted = true;
    } else {
      result.add(op);
    }
    cursor += length;
  }
  if (!inserted) throw RangeError.value(offset);
  return result;
}
