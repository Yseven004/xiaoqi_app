import 'package:flutter/material.dart';

import '../data/capability_models.dart';
import 'capability_inline_label.dart';
import 'skill_presentation.dart';

enum ComposerQuickAction {
  createSkill(
    'create-skill',
    createSkillDisplayName,
    '插件',
    '说说你想做的事，让 π 帮你创建能重复使用的技能、插件或 MCP 工具',
  ),
  createImage('create-image', '创建图像', '图像工具'),
  visualize(
    noteVisualizationSkillId,
    noteVisualizationDisplayName,
    '技能',
    '把复杂的文字变成直观的图解，帮你轻松理解',
  ),
  superNotes(superNotesId, superNotesName, '插件', superNotesIntro),
  drawing('drawing', drawingDisplayName, '绘图', '把难以用文字表达的想法画给 AI 看');

  const ComposerQuickAction(
    this.id,
    this.label,
    this.role, [
    this.summary = '',
  ]);

  String get compactSummary => switch (this) {
    createSkill => '按需创建技能、插件或 MCP 工具',
    visualize => '把复杂的文字转成直观的图解',
    superNotes => '把对话整理成笔记，存入笔记本',
    _ => summary,
  };

  final String summary;
  final String id;
  final String label;
  final String role;
  String? get _catalogId => switch (this) {
    createImage => null,
    drawing => 'drawing-board',
    _ => id,
  };

  Widget withLabelInk(Widget Function(Color) build, {Color? background}) {
    final catalogId = _catalogId;
    if (catalogId == null) return build(const Color(0xFF19498D));
    return FutureBuilder<Color?>(
      key: ValueKey(catalogId),
      future: catalogIconTint(catalogId),
      builder: (context, snapshot) => build(
        readableCapabilityInk(
          snapshot.data,
          background ?? Theme.of(context).scaffoldBackgroundColor,
        ),
      ),
    );
  }

  Widget buildIcon() => this == createImage
      ? marketIconArtwork(
          'assets/icons/capabilities/home_quick_create_image.svg',
        )
      : CapabilityArtwork(
          catalogId: _catalogId,
          kind: this == superNotes || this == drawing ? 'plugin' : 'skill',
        );
}
