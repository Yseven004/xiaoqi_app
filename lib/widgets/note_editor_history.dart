import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../models/note.dart';
import '../services/database_service.dart';

class NoteEditorHistory extends StatefulWidget {
  const NoteEditorHistory({
    required this.current,
    required this.versions,
    required this.onClose,
    required this.onPreview,
    required this.onRestore,
    this.previewBuilder,
    this.loading = false,
    this.restoring = false,
    this.error,
    super.key,
  });

  final Note current;
  final List<NoteBodyVersion> versions;
  final VoidCallback onClose;
  final Future<Note> Function(NoteBodyVersion) onPreview;
  final Future<void> Function(NoteBodyVersion) onRestore;
  final Widget Function(BuildContext, Note)? previewBuilder;
  final bool loading;
  final bool restoring;
  final String? error;

  @override
  State<NoteEditorHistory> createState() => _NoteEditorHistoryState();
}

class _NoteEditorHistoryState extends State<NoteEditorHistory> {
  Note? _preview;
  NoteBodyVersion? _selected;
  bool _previewLoading = false;
  String? _previewError;
  String? _restoreError;

  void _showVersion(Note note, {NoteBodyVersion? version}) {
    setState(() {
      _preview = note;
      _selected = version;
      _previewError = null;
      _previewLoading = false;
      _restoreError = null;
    });
  }

  Future<void> _loadVersion(NoteBodyVersion version) async {
    setState(() {
      _selected = version;
      _previewError = null;
      _previewLoading = true;
    });
    try {
      final note = await widget.onPreview(version);
      if (mounted && _previewLoading && _selected == version) {
        _showVersion(note, version: version);
      }
    } catch (_) {
      if (mounted && _previewLoading && _selected == version) {
        setState(() {
          _previewLoading = false;
          _previewError = '历史版本读取失败，请重试';
        });
      }
    }
  }

  void _returnToList() {
    setState(() {
      _preview = null;
      _restoreError = null;
    });
  }

  Future<void> _restore() async {
    final version = _selected;
    if (version == null || widget.restoring) return;
    final confirmed = await _confirmRestore(context);
    if (!mounted || !confirmed || widget.restoring) return;
    setState(() => _restoreError = null);
    try {
      await widget.onRestore(version);
    } on StateError catch (error) {
      if (mounted) setState(() => _restoreError = error.message);
    } catch (_) {
      if (mounted) setState(() => _restoreError = '恢复失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final preview = _preview;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final width = math.min(
          416.0 * scale,
          constraints.maxWidth * (.51 + (scale - 1).clamp(0.0, 1.0) * .24),
        );
        return Align(
          alignment: AlignmentDirectional.topEnd,
          child: SizedBox(
            width: preview == null ? width : constraints.maxWidth,
            height: constraints.maxHeight,
            child: Material(
              color: colors.surface,
              elevation: 5,
              shadowColor: colors.shadow.withValues(alpha: .15),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: colors.outlineVariant),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
              ),
              child: preview == null
                  ? _buildList(colors)
                  : _buildPreview(colors, preview),
            ),
          ),
        );
      },
    );
  }

  Widget _buildList(ColorScheme colors) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, end: 4, top: 2),
          child: Row(
            children: [
              Expanded(child: _heading(colors, '版本历史')),
              IconButton(
                tooltip: '关闭版本历史',
                icon: const Icon(PhosphorIconsRegular.x, size: 18),
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
        Divider(
          height: 1,
          indent: 12,
          endIndent: 12,
          color: colors.outlineVariant,
        ),
        if (_previewLoading) _status(colors, '正在读取版本'),
        if (_previewError case final error?) _status(colors, error),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            itemCount: widget.loading || widget.error != null
                ? 1
                : widget.versions.length + (widget.versions.isEmpty ? 2 : 1),
            itemBuilder: (context, index) {
              if (widget.loading || widget.error != null) {
                return _status(colors, widget.error ?? '正在读取版本');
              }
              if (index == 0) {
                return _versionRow(colors, widget.current.updatedAt);
              }
              if (widget.versions.isEmpty) {
                return _status(colors, '暂无历史版本');
              }
              final version = widget.versions[index - 1];
              return _versionRow(colors, version.updatedAt, version: version);
            },
          ),
        ),
      ],
    );
  }

  Widget _heading(ColorScheme colors, String title) => Semantics(
    header: true,
    child: Text(
      title,
      style: TextStyle(
        color: colors.onSurface,
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _status(ColorScheme colors, String message) => Padding(
    padding: const EdgeInsets.all(12),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
      ),
    ),
  );

  Widget _versionRow(
    ColorScheme colors,
    String updatedAt, {
    NoteBodyVersion? version,
  }) {
    final selected = version != null && _selected?.id == version.id;
    final radius = BorderRadius.circular(8);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.surfaceContainerHighest : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: version == null
              ? () => _showVersion(widget.current)
              : _previewLoading && selected
              ? null
              : () => _loadVersion(version),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _versionTime(updatedAt),
                          style: TextStyle(
                            fontSize: 14,
                            color: colors.onSurface,
                          ),
                        ),
                        if (version == null)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 3,
                              ),
                              child: Text(
                                '当前版本',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (selected)
                    Icon(
                      PhosphorIconsRegular.check,
                      size: 17,
                      color: colors.onSurface,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(ColorScheme colors, Note note) {
    final version = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回版本列表',
                icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 18),
                onPressed: widget.restoring ? null : _returnToList,
              ),
              Expanded(child: _heading(colors, _versionTime(note.updatedAt))),
            ],
          ),
        ),
        Divider(height: 1, color: colors.outlineVariant),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            children: [
              if (note.title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Semantics(
                    header: true,
                    child: Text(
                      note.title,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ),
              if (widget.previewBuilder case final builder?)
                builder(context, note)
              else
                Text(
                  note.content,
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 16,
                    height: 1.6,
                  ),
                ),
            ],
          ),
        ),
        if (_restoreError case final error?) _status(colors, error),
        if (version != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              style: _confirmStyle(colors),
              onPressed: widget.restoring ? null : _restore,
              child: Text(widget.restoring ? '正在恢复' : '恢复此版本'),
            ),
          ),
      ],
    );
  }
}

String _versionTime(String date) {
  final parsed = DateTime.tryParse(date)?.toLocal();
  if (parsed == null) return '时间未知';
  final now = DateTime.now();
  final day = DateUtils.dateOnly(parsed);
  final today = DateUtils.dateOnly(now);
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  final label = switch (day) {
    _ when day == today => '今天',
    _ when day == yesterday => '昨天',
    _ when parsed.year == now.year => '${parsed.month} 月 ${parsed.day} 日',
    _ => '${parsed.year} 年 ${parsed.month} 月 ${parsed.day} 日',
  };
  final hour = parsed.hour.toString().padLeft(2, '0');
  final minute = parsed.minute.toString().padLeft(2, '0');
  return '$label $hour:$minute';
}

ButtonStyle _confirmStyle(ColorScheme colors) => FilledButton.styleFrom(
  backgroundColor: colors.onSurface,
  foregroundColor: colors.surface,
  minimumSize: const Size(48, 48),
  padding: const EdgeInsets.symmetric(horizontal: 8),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
);

Future<bool> _confirmRestore(BuildContext context) async {
  final colors = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        barrierColor: colors.scrim.withValues(alpha: .32),
        builder: (dialogContext) => AlertDialog(
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          constraints: const BoxConstraints(maxWidth: 360),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: Text(
            '恢复此版本？',
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            '当前内容会保留为一个历史版本。',
            style: TextStyle(color: colors.onSurface, fontSize: 14),
          ),
          actions: [
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: _confirmStyle(colors).copyWith(
                      backgroundColor: WidgetStatePropertyAll(
                        colors.surfaceContainerHighest,
                      ),
                      foregroundColor: WidgetStatePropertyAll(colors.onSurface),
                    ),
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: _confirmStyle(colors),
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('恢复'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ) ??
      false;
}
