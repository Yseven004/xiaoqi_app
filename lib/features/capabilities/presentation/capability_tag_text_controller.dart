import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'package:pi_resources/note_templates.dart';
import '../data/capability_models.dart';
import 'capability_inline_label.dart';
import 'composer_quick_action.dart';

class CapabilityTextTag {
  CapabilityTextTag({
    required this.offset,
    required Map<String, Object?> data,
    this.isExplicit = true,
  }) : data = Map<String, Object?>.unmodifiable(data);

  /// UTF-16 offset including preceding object markers in the editing value.
  final int offset;
  final Map<String, Object?> data;
  final bool isExplicit;

  CapabilityTextTag copyAt(int value) =>
      CapabilityTextTag(offset: value, data: data, isExplicit: isExplicit);
}

class CapabilityTextSnapshot {
  const CapabilityTextSnapshot({required this.value, this.tag});

  final TextEditingValue value;
  final CapabilityTextTag? tag;
}

class CapabilityTagTextController extends TextEditingController {
  static const objectMarker = '\uFFFC';
  static const _positions = 'composer_tag_positions';
  static const _offset = 'composer_text_offset';

  List<CapabilityTextTag> _tags = [];
  bool _settingTaggedValue = false;

  String get messageText => text.replaceAll(objectMarker, '');
  bool get hasExplicitCapability => _tags.any((tag) => tag.isExplicit);

  CapabilityTextSnapshot snapshot() => CapabilityTextSnapshot(
    value: value,
    tag: _tags.isEmpty
        ? null
        : CapabilityTextTag(
            offset: _tags.first.offset,
            data: messageMetadata()!,
            isExplicit: hasExplicitCapability,
          ),
  );

  void restore(CapabilityTextSnapshot snapshot) {
    _tags = _restoreTags(
      snapshot.value.text.replaceAll(objectMarker, ''),
      snapshot.tag?.data,
      isExplicit: snapshot.tag?.isExplicit ?? true,
    );
    _setTaggedValue(snapshot.value);
  }

  void clearCapabilities() {
    if (_tags.isEmpty) return;
    final oldCaret = value.selection.extentOffset;
    final caret = oldCaret - _tags.where((tag) => tag.offset < oldCaret).length;
    final clean = messageText;
    _tags = [];
    _setTaggedValue(
      TextEditingValue(
        text: clean,
        selection: TextSelection.collapsed(
          offset: caret.clamp(0, clean.length),
        ),
      ),
    );
  }

  final notePicker=ValueNotifier<int>(0);
  bool get hasNoteTag=>_tags.any((t)=>selectedBuiltinId(t.data)==superNotesId);
  NoteTemplate? get noteTemplate=>NoteTemplate.parse(_tags
      .where((t)=>selectedBuiltinId(t.data)==superNotesId).firstOrNull?.data['note_template']);

  void showNotePicker(){
    if(hasNoteTag)notePicker.value++;
  }

  @override
  void dispose(){
    notePicker.dispose();
    super.dispose();
  }

  void chooseNoteTemplate(NoteTemplate? template) {
    final i=_tags.indexWhere((t)=>selectedBuiltinId(t.data)==superNotesId);
    if(i<0)return;
    final old=_tags[i];
    final data=Map<String,Object?>.of(old.data)..remove('note_template')..remove('template_version');
    _tags[i]=CapabilityTextTag(offset:old.offset,data:{...data,...superNotesSelection(template)});
    notifyListeners();
  }

  bool insertCapability(Map<String, Object?> metadata) {
    if(selectedBuiltinId(metadata)==superNotesId) {
      // Opening the template sheet is not an instruction to delete selected
      // draft text. Reselecting the tool retains the chosen template.
      final choice=noteTemplate;
      final ok=_insertCapability(choice==null?metadata:{...metadata,...superNotesSelection(choice)},selection:TextSelection.collapsed(
          offset:value.selection.isValid?value.selection.start:text.length));
      if(ok)showNotePicker();
      return ok;
    }
    return _insertCapability(metadata, selection: value.selection);
  }

  /// Adds a skill and its editable example without replacing selected text.
  bool appendCapabilityExample(Map<String, Object?> metadata, String example) {
    final isNote = selectedBuiltinId(metadata) == superNotesId;
    final choice = isNote ? noteTemplate : null;
    final ok = _appendExample(
      choice == null ? metadata : {...metadata, ...superNotesSelection(choice)},
      example,
    );
    if (ok && isNote) showNotePicker();
    return ok;
  }

  bool _appendExample(Map<String, Object?> metadata, String example) {
    final prompt = example.trim().replaceAll(objectMarker, '');
    final existing = _tags.indexWhere(
      (tag) =>
          tag.data['id'] == metadata['id'] &&
          tag.data['type'] == metadata['type'] &&
          tag.data['component_id'] == metadata['component_id'],
    );
    final containsExample = messageText.contains(prompt);
    if (existing >= 0 && containsExample) {
      final old = _tags[existing];
      if (old.data['version_id'] != metadata['version_id']) {
        return _insertCapability(
          metadata,
          selection: TextSelection.collapsed(offset: old.offset),
        );
      }
      if (!old.isExplicit) {
        _tags[existing] = CapabilityTextTag(offset: old.offset, data: metadata);
        notifyListeners();
      }
      return true;
    }
    if (prompt.isEmpty) {
      return _insertCapability(
        metadata,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    final exampleOffset = containsExample ? text.indexOf(prompt) : -1;
    if (exampleOffset >= 0) {
      return _insertCapability(
        metadata,
        selection: TextSelection.collapsed(offset: exampleOffset),
      );
    }
    return _insertCapability(
      metadata,
      selection: TextSelection.collapsed(offset: text.length),
      prefix: messageText.trim().isEmpty ? '' : '\n\n',
      suffix: containsExample ? '' : ' $prompt',
    );
  }

  bool _insertCapability(
    Map<String, Object?> metadata, {
    required TextSelection selection,
    String prefix = '',
    String suffix = '',
  }) {
    if (isRetiredCapabilityTag(metadata)) return false;
    var caret = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : caret;
    var draft = text.replaceRange(caret, end, '');
    var tags = _afterReplacement(_tags, caret, end, 0);
    // Reselect only the same tool. A built-in and a personal package may
    // share a display name or even an id without sharing an identity.
    final builtin = selectedBuiltinId(metadata);
    for (final tag in List.of(tags.reversed)) {
      final previous = tag.data;
      final samePackage =
          previous['id'] == metadata['id'] &&
          previous['type'] == metadata['type'];
      if ((builtin != null && selectedBuiltinId(previous) == builtin) ||
          (samePackage &&
              (previous['version_id'] != metadata['version_id'] ||
                  previous['component_id'] == null ||
                  metadata['component_id'] == null ||
                  previous['component_id'] == metadata['component_id']))) {
        draft = draft.replaceRange(tag.offset, tag.offset + 1, '');
        tags = _afterReplacement(tags, tag.offset, tag.offset + 1, 0);
        if (tag.offset < caret) caret--;
      }
    }
    final connector = metadata['type'] == 'mcp';
    final count = tags
        .where(
          (tag) =>
              (tag.data['type'] == 'source') ==
                  (metadata['type'] == 'source') &&
              (tag.data['type'] == 'mcp') == connector,
        )
        .length;
    if (count >= (connector ? 8 : 16)) return false;
    final insertion = '$prefix$objectMarker$suffix';
    _tags = [
      ..._afterReplacement(tags, caret, caret, insertion.length),
      CapabilityTextTag(offset: caret + prefix.length, data: metadata),
    ]..sort((a, b) => a.offset.compareTo(b.offset));
    _setTaggedValue(
      TextEditingValue(
        text: draft.replaceRange(caret, caret, insertion),
        selection: TextSelection.collapsed(offset: caret + insertion.length),
      ),
    );
    return true;
  }

  static List<CapabilityTextTag> _afterReplacement(
    List<CapabilityTextTag> tags,
    int start,
    int end,
    int inserted,
  ) => [
    for (final tag in tags)
      if (tag.offset < start)
        tag
      else if (tag.offset >= end)
        tag.copyAt(tag.offset + inserted - (end - start)),
  ];

  void setMessage(
    String message,
    Map<String, Object?>? metadata, {
    bool isExplicit = true,
  }) {
    _tags = _restoreTags(
      message,
      metadata,
      isExplicit: isExplicit,
      forComposer: true,
    );
    var draft = message;
    for (final tag in _tags) {
      // Earlier tags have already been inserted into the string.
      draft = draft.replaceRange(tag.offset, tag.offset, objectMarker);
    }
    _setTaggedValue(
      TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(
          offset: _tags.isEmpty ? draft.length : _tags.last.offset + 1,
        ),
      ),
    );
  }

  static List<CapabilityTextTag> _restoreTags(
    String message,
    Map<String, Object?>? metadata, {
    bool isExplicit = true,
    bool forComposer = false,
  }) {
    if (metadata == null) return [];
    int bounded(Object? value) =>
        value is int ? value.clamp(0, message.length) : 0;
    final origin = bounded(metadata[_offset]);
    final items = [
      for (final key in [
        'selected_capabilities',
        'selected_mcp_connections',
        'selected_sources',
      ])
        if (metadata[key] case final List values)
          for (final item in values.whereType<Map>())
            Map<String, Object?>.from(item),
    ];
    if (items.isEmpty) {
      if (forComposer && isRetiredCapabilityTag(metadata)) return [];
      final data = Map.of(metadata)
        ..remove(_offset)
        ..remove(_positions);
      return [
        CapabilityTextTag(offset: origin, data: data, isExplicit: isExplicit),
      ];
    }
    // A legacy selection put all its extensions at the same text offset.
    final ordered = <CapabilityTextTag>[];
    final used = <int>{};
    if (metadata[_positions] case final List positions) {
      for (final slot in positions.whereType<Map>()) {
        final index = slot['selection'];
        if (index is! int ||
            index < 0 ||
            index >= items.length ||
            !used.add(index)) {
          continue;
        }
        ordered.add(
          CapabilityTextTag(
            offset: bounded(slot['offset']),
            data: items[index],
            isExplicit: isExplicit,
          ),
        );
      }
    }
    for (final (index, item) in items.indexed) {
      if (!used.contains(index)) {
        ordered.add(
          CapabilityTextTag(offset: origin, data: item, isExplicit: isExplicit),
        );
      }
    }
    // A stable tie-break matters for multiple adjacent tags.
    if (forComposer) {
      ordered.removeWhere((tag) => isRetiredCapabilityTag(tag.data));
    }
    final sorted = ordered.indexed.toList()
      ..sort(
        (a, b) => a.$2.offset == b.$2.offset
            ? a.$1.compareTo(b.$1)
            : a.$2.offset.compareTo(b.$2.offset),
      );
    return [
      for (final (index, entry) in sorted.indexed)
        entry.$2.copyAt(entry.$2.offset + index),
    ];
  }

  Map<String, Object?>? messageMetadata() => _metadataForTags(_tags);

  /// The labels submitted by the user, in the order shown in the composer.
  static Iterable<String> submittedLabels(
    String message,
    Map<String, Object?>? metadata,
  ) sync* {
    for (final tag in _restoreTags(message, metadata)) {
      final name =
          builtinSelectionIdentity(tag.data)?.name ??
          (tag.data['display_name'] ?? tag.data['name'])?.toString();
      if (name != null && name.trim().isNotEmpty) yield name;
    }
  }

  static Map<String, Object?>? availableMetadata(
    String message,
    Map<String, Object?>? metadata,
  ) => _metadataForTags(_restoreTags(message, metadata, forComposer: true));

  /// References are local message annotations. Never hand them to the
  /// capability selector, or inherit them when another turn continues work.
  static Map<String, Object?>? toolsOnly(
    String message,
    Map<String, Object?>? metadata,
  ) {
    if (metadata == null || metadata['type'] == 'source') return null;
    if (!metadata.containsKey('selected_sources')) return metadata;
    final tools = <CapabilityTextTag>[];
    var skipped = 0;
    for (final tag in _restoreTags(message, metadata)) {
      if (tag.data['type'] == 'source') {
        skipped++;
        continue;
      }
      tools.add(tag.copyAt(tag.offset - skipped));
    }
    return _metadataForTags(tools);
  }

  void clearSentMessage({required bool keepSources}) {
    final retained = keepSources
        ? _tags.where((tag) => tag.data['type'] == 'source').toList()
        : <CapabilityTextTag>[];
    setMessage(
      '',
      _metadataForTags([
        for (final (index, tag) in retained.indexed) tag.copyAt(index),
      ]),
      isExplicit: retained.isNotEmpty,
    );
  }

  static List<Map<String, Object?>> sources(Map<String, Object?>? metadata) {
    if (metadata == null) return const [];
    if (metadata['selected_sources'] case final List entries) {
      return [
        for (final e in entries.whereType<Map>())
          if (e['type'] == 'source') Map<String, Object?>.from(e),
      ];
    }
    return metadata['type'] == 'source' ? [metadata] : const [];
  }

  static Map<String, Object?>? _metadataForTags(List<CapabilityTextTag> tags) {
    if (tags.isEmpty) return null;
    if (tags.length == 1) {
      return {...tags.first.data, _offset: tags.first.offset};
    }
    final capabilities = tags
        .where(
          (tag) => tag.data['type'] != 'mcp' && tag.data['type'] != 'source',
        )
        .toList();
    final connectors = tags.where((tag) => tag.data['type'] == 'mcp').toList();
    final references = tags
        .where((tag) => tag.data['type'] == 'source')
        .toList();
    final grouped = [...capabilities, ...connectors, ...references];
    final primary = tags.lastWhere(
      (tag) => tag.data['type'] != 'source',
      orElse: () => tags.last,
    );
    return {
      ...primary.data,
      'name': grouped.map((tag) => tag.data['name']).join('、'),
      if (references.isNotEmpty)
        'selected_sources': [for (final tag in references) tag.data],
      if (capabilities.isNotEmpty)
        'selected_capabilities': [for (final tag in capabilities) tag.data],
      if (connectors.isNotEmpty)
        'selected_mcp_connections': [for (final tag in connectors) tag.data],
      _offset: tags.first.offset,
      _positions: [
        for (final (index, tag) in tags.indexed)
          {'selection': grouped.indexOf(tag), 'offset': tag.offset - index},
      ],
    };
  }

  static void normalizeMessageOffsets(
    Map<String, Object?>? metadata,
    String rawText,
    String normalizedText,
  ) {
    if (metadata == null) return;
    final trimmedPrefix = rawText.length - rawText.trimLeft().length;
    int normalize(Object? value) => ((value is int ? value : 0) - trimmedPrefix)
        .clamp(0, normalizedText.length);
    metadata[_offset] = normalize(metadata[_offset]);
    if (metadata[_positions] case final List positions) {
      metadata[_positions] = [
        for (final slot in positions.whereType<Map>())
          {...slot, 'offset': normalize(slot['offset'])},
      ];
    }
  }

  static Map<String, Object?> executionMetadata(Map<String, Object?> data) {
    final result = Map<String, Object?>.of(toolsOnly('', data) ?? const {})
      ..remove(_positions)
      ..remove(_offset)
      ..remove('display_name');
    if (builtinSelectionIdentity(result) case final identity?) {
      result['id'] = builtinExecutionId(result['id']! as String);
      result['name'] = identity.name;
    }
    for (final key in ['selected_capabilities', 'selected_mcp_connections']) {
      if (result[key] case final List values) {
        result[key] = [
          for (final item in values.whereType<Map>())
            executionMetadata(Map<String, Object?>.from(item)),
        ];
      }
    }
    return result;
  }

  @override
  set value(TextEditingValue newValue) {
    if (!_settingTaggedValue) _reconcileTags(value, newValue);
    super.value = newValue;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_tags.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final tag in _tags) {
      if (cursor < tag.offset) {
        _appendText(spans, cursor, tag.offset, style, withComposing);
      }
      spans.add(_tagSpan(tag.data,style,emphasize:true,
        onTap:selectedBuiltinId(tag.data)==superNotesId?showNotePicker:null));
      cursor = tag.offset + 1;
    }
    if (cursor < text.length) {
      _appendText(spans, cursor, text.length, style, withComposing);
    }
    return TextSpan(style: style, children: spans);
  }

  void _appendText(
    List<InlineSpan> spans,
    int start,
    int end,
    TextStyle? style,
    bool withComposing,
  ) {
    final composing = value.composing;
    final hasComposing =
        withComposing && composing.isValid && !composing.isCollapsed;
    final cuts = <int>{start, end};
    if (hasComposing) {
      if (composing.start > start && composing.start < end) {
        cuts.add(composing.start);
      }
      if (composing.end > start && composing.end < end) cuts.add(composing.end);
    }
    final points = cuts.toList()..sort();
    for (var index = 0; index < points.length - 1; index++) {
      final from = points[index];
      final to = points[index + 1];
      final composingPart =
          hasComposing && from >= composing.start && to <= composing.end;
      spans.add(
        TextSpan(
          text: text.substring(from, to),
          style: composingPart
              ? (style ?? const TextStyle()).copyWith(
                  decoration: TextDecoration.underline,
                )
              : style,
        ),
      );
    }
  }

  void _reconcileTags(TextEditingValue oldValue, TextEditingValue nextValue) {
    final oldText = oldValue.text;
    final newText = nextValue.text;
    if (_tags.isEmpty || oldText == newText) return;
    var prefix = 0;
    final sharedLength = oldText.length < newText.length
        ? oldText.length
        : newText.length;
    while (prefix < sharedLength &&
        oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    // Adjacent tags have identical marker characters. Use the caret to tell
    // which one was deleted when the surrounding text alone is ambiguous.
    if (oldValue.selection.isValid && nextValue.selection.isValid) {
      prefix = prefix.clamp(0, oldValue.selection.start);
      prefix = prefix.clamp(0, nextValue.selection.start);
    }
    var oldEnd = oldText.length;
    var newEnd = newText.length;
    while (oldEnd > prefix &&
        newEnd > prefix &&
        oldText.codeUnitAt(oldEnd - 1) == newText.codeUnitAt(newEnd - 1)) {
      oldEnd--;
      newEnd--;
    }
    _tags = _afterReplacement(_tags, prefix, oldEnd, newEnd - prefix);
  }

  void _setTaggedValue(TextEditingValue nextValue) {
    _settingTaggedValue = true;
    try {
      super.value = nextValue;
    } finally {
      _settingTaggedValue = false;
    }
  }
}

class CapabilityMessageText extends StatelessWidget {
  const CapabilityMessageText({
    required this.message,
    required this.metadata,
    required this.textStyle,
    super.key,
  });

  final String message;
  final Map<String, Object?>? metadata;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    final capability = metadata;
    if (capability == null) {
      return Text(message, style: textStyle);
    }
    final tags = CapabilityTagTextController._restoreTags(message, capability);
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final (index, tag) in tags.indexed) {
      final offset = tag.offset - index;
      if (offset > cursor) {
        spans.add(TextSpan(text: message.substring(cursor, offset)));
      }
      if (tag.data['type'] == 'action' && isRetiredCapabilityTag(tag.data)) {
        spans.add(TextSpan(text: tag.data['name']?.toString()));
      } else {
        spans.add(_tagSpan(tag.data, textStyle));
      }
      cursor = offset;
    }
    if (cursor < message.length) {
      spans.add(TextSpan(text: message.substring(cursor)));
    }
    return Text.rich(TextSpan(style: textStyle, children: spans));
  }
}

WidgetSpan _tagSpan(
  Map<String, Object?> data,
  TextStyle? textStyle, {
  bool emphasize = false,
  VoidCallback? onTap,
}) => WidgetSpan(
  alignment: PlaceholderAlignment.baseline,
  baseline: TextBaseline.alphabetic,
  child: CapabilityInlineTag(
    key: ValueKey((
      data['type'],
      data['id'],
      data['version_id'],
      data['component_id'],
    )),
    data: data,
    textStyle: textStyle,
    emphasize: emphasize,
    onTap:onTap,
    inTextSpan: true,
  ),
);

class CapabilityInlineTag extends StatelessWidget {
  const CapabilityInlineTag({
    required this.data,
    this.textStyle,
    this.emphasize = false,
    this.inTextSpan = false,
    this.onTap,
    super.key,
  });

  final Map<String, Object?> data;
  final TextStyle? textStyle;
  final bool emphasize;
  final bool inTextSpan;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final name = data['name']?.toString() ?? '能力';
    final inheritedStyle = textStyle ?? DefaultTextStyle.of(context).style;
    final creator = isBuiltinSkillCreator(data);
    if (data['type'] == 'source') {
      final (role, icon) = switch (data['source_kind']) {
        'base' => ('知识库', PhosphorIconsRegular.folderOpen),
        'notebook' => ('笔记本', PhosphorIconsRegular.notebook),
        'note' => ('笔记', PhosphorIconsRegular.notePencil),
        _ => ('资料', PhosphorIconsRegular.fileText),
      };
      final ink = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff91baff)
          : const Color(0xff155fc2);
      return CapabilityInlineLabel(
        name: name,
        role: role,
        style: inheritedStyle,
        color: ink,
        iconBuilder: (size) => Icon(icon, size: size, color: ink),
        inTextSpan: inTextSpan,
        onTap: onTap,
      );
    }
    if (!creator &&
        const {
          'skill',
          'plugin',
          'mcp',
          'builtin_skill',
          'builtin_plugin',
        }.contains(data['type'])) {
      return InstalledCapabilityInlineLabel(
        selection: data,
        style: inheritedStyle,
        inTextSpan: inTextSpan,
        onTap: onTap,
      );
    }
    final quickAction = creator
        ? ComposerQuickAction.createSkill
        : switch ((data['type'], data['id'])) {
            ('action', 'drawing' || 'drawing-board') =>
              ComposerQuickAction.drawing,
            ('action', noteVisualizationSkillId) =>
              ComposerQuickAction.visualize,
            _ => null,
          };
    final builtIn = switch ((data['type'], data['id'])) {
      ('action', 'revise-skill') => ('修改技能', '技能'),
      ('draft', _) => ('技能草稿', '技能草稿'),
      _ => null,
    };
    final presentation = quickAction == null
        ? builtIn
        : (quickAction.label, quickAction.role);
    if (presentation != null) {
      final (fallback, role) = presentation;
      Widget label(Color ink) => CapabilityInlineLabel(
        name: creator
            ? createSkillDisplayName
            : data['name']?.toString() ?? fallback,
        role: role,
        style: inheritedStyle,
        color: ink,
        inTextSpan: inTextSpan,
        onTap: onTap,
        iconBuilder: (_) =>
            quickAction?.buildIcon() ??
            SvgPicture.asset(
              CapabilityInlineLabel.skillIconAsset,
              colorFilter: const ColorFilter.mode(
                CapabilityInlineLabel.skillInk,
                BlendMode.srcIn,
              ),
            ),
      );
      return quickAction?.withLabelInk(label) ??
          label(CapabilityInlineLabel.skillInk);
    }
    final tagContent = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SvgPicture.asset(
          'assets/images/reading_sidebar_wrench.svg',
          width: 18,
          height: 18,
        ),
        const SizedBox(width: 5),
        Text(
          name,
          style: inheritedStyle.copyWith(
            color: const Color(0xFFB54D76),
            fontSize: emphasize
                ? (inheritedStyle.fontSize ?? 16)
                : (inheritedStyle.fontSize ?? 16) - 1,
            fontWeight: emphasize ? FontWeight.w600 : inheritedStyle.fontWeight,
            height: 1.2,
          ),
        ),
        const SizedBox(width: 6),
      ],
    );
    final tag = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xEFFFFFFF), Color(0xBFFFFFFF)],
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Color(0xB3FFFFFF), width: 0.8),
        boxShadow: [
          BoxShadow(
            color: const Color(0x1F202A44),
            blurRadius: emphasize ? 8 : 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: tagContent,
    );
    return Semantics(
      label: '$name，能力标签',
      button: onTap != null,
      onTap: onTap,
      child: onTap == null
          ? tag
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: tag,
            ),
    );
  }
}
