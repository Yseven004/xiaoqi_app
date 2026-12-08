import 'package:flutter/material.dart';

enum ComposerQuickAction {
  createSkill('create-skill', '创建技能', '技能', 'create_skill', Color(0xFF57338A)),
  createImage(
    'create-image',
    '创建图像',
    '图像工具',
    'create_image',
    Color(0xFF19498D),
  ),
  visualize(
    'note-visualize',
    '创建可视化',
    '笔记插件',
    'create_image',
    Color(0xFF19498D),
  ),
  drawing('drawing', '绘图', '绘图', 'drawing', Color(0xFF145735));

  const ComposerQuickAction(
    this.id,
    this.label,
    this.role,
    this._assetName,
    this.ink,
  );

  final String id;
  final String label;
  final String role;
  final String _assetName;
  final Color ink;

  String get iconAsset =>
      'assets/icons/capabilities/home_quick_$_assetName.svg';
}
