import 'package:flutter/material.dart';

import '../data/capability_models.dart';
import 'capability_inline_label.dart';
import 'skill_presentation.dart';

enum ComposerQuickAction {
  createSkill(
    'create-skill',
    createSkillDisplayName,
    '技能',
    '把你的学习方法变成技能，方便自己重复使用，也能分享给别人',
  ),
  createImage('create-image', '创建图像', '图像工具'),
  visualize(
    noteVisualizationSkillId,
    noteVisualizationDisplayName,
    '技能',
    '把复杂的文字变成直观的图解，帮你轻松理解',
  ),
  drawing('drawing', drawingDisplayName, '绘图', '把难以用文字表达的想法画给 AI 看');

  const ComposerQuickAction(
    this.id,
    this.label,
    this.role, [
    this.summary = '',
  ]);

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
          kind: this == drawing ? 'plugin' : 'skill',
        );
}
