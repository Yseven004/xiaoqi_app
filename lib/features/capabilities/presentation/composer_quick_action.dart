import 'package:flutter/material.dart';

import '../data/capability_models.dart';
import 'capability_inline_label.dart';
import 'skill_presentation.dart';

enum ComposerQuickAction {
  createSkill('create-skill', createSkillDisplayName, '技能'),
  createImage('create-image', '创建图像', '图像工具'),
  visualize(noteVisualizationSkillId, noteVisualizationDisplayName, '技能'),
  drawing('drawing', '绘图', '绘图');

  const ComposerQuickAction(this.id, this.label, this.role);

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
