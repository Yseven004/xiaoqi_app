import 'dart:async';

import 'package:flutter/material.dart';

import '../models/note.dart';
import '../services/database_service.dart';
import 'note_editor_host.dart';

const _restoreGreen = Color(0xFF16743F);
const _historyButtonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
);

Future<void> showNoteEditorHistory({
  required BuildContext anchor,
  required String currentUpdatedAt,
  required Future<List<NoteBodyVersion>> Function() load,
  required Future<Note> Function(NoteBodyVersion) preview,
  required Widget Function(Note) buildPreview,
  required Future<bool> Function(NoteBodyVersion) restore,
  required Widget Function(Widget child) guard,
}) async {
  final navigator = Navigator.of(anchor);
  Future<List<NoteBodyVersion>> readVersions() => Future.sync(load)..ignore();
  var versions = readVersions();
  while (true) {
    if (!anchor.mounted || !navigator.mounted) return;
    final version = await showNoteEditorPopover<NoteBodyVersion>(
      context: anchor,
      anchor: anchor,
      alignEnd: true,
      builder: (_) => guard(
        _HistoryMenu(
          currentUpdatedAt: currentUpdatedAt,
          initial: versions,
          load: () => versions = readVersions(),
        ),
      ),
    );
    if (version == null || !anchor.mounted || !navigator.mounted) return;

    final historical = Future.sync(() => preview(version))..ignore();
    final route = MaterialPageRoute<bool>(
      builder: (_) => guard(
        _HistoryVersionPage(
          version: version,
          initial: historical,
          preview: () => preview(version),
          buildPreview: buildPreview,
          restore: () => restore(version),
          guard: guard,
        ),
      ),
    );
    final restored = await navigator.push(route);
    if (restored == true) return;
    await route.completed;
  }
}

class _HistoryMenu extends StatefulWidget {
  const _HistoryMenu({
    required this.currentUpdatedAt,
    required this.initial,
    required this.load,
  });

  final String currentUpdatedAt;
  final Future<List<NoteBodyVersion>> initial;
  final Future<List<NoteBodyVersion>> Function() load;

  @override
  State<_HistoryMenu> createState() => _HistoryMenuState();
}

class _HistoryMenuState extends State<_HistoryMenu> {
  late Future<List<NoteBodyVersion>> _versions = widget.initial;

  @override
  Widget build(BuildContext context) => NoteEditorMenuPanel(
    width: 326,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: const Text(
                  '版本历史',
                  style: TextStyle(
                    color: noteEditorInk,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            NoteEditorPressable(
              label: '关闭版本历史',
              onTap: (context) => closeNoteEditorPopover(context),
              child: const Icon(Icons.close, size: 19, color: noteEditorInk),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _versionTime(widget.currentUpdatedAt),
                style: const TextStyle(color: noteEditorInk),
              ),
            ),
            const SizedBox(width: 8),
            const _HistoryTag('当前版本'),
          ],
        ),
      ),
      const Divider(height: 1, color: noteEditorDivider),
      FutureBuilder<List<NoteBodyVersion>>(
        future: _versions,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _HistoryMessage('正在读取版本…');
          }
          if (snapshot.hasError) {
            return _HistoryMessage(
              '历史版本读取失败',
              retry: () => setState(() => _versions = Future.sync(widget.load)),
            );
          }
          final versions = [...snapshot.requireData]..sort(_newestFirst);
          if (versions.isEmpty) return const _HistoryMessage('暂无历史版本');
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, version) in versions.indexed) ...[
                if (index > 0)
                  const Divider(height: 1, color: noteEditorDivider),
                NoteEditorMenuItem(
                  label: _versionTime(version.updatedAt),
                  trailing: const Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: noteEditorMuted,
                  ),
                  onTap: () => closeNoteEditorPopover(context, version),
                ),
              ],
            ],
          );
        },
      ),
    ],
  );
}

class _HistoryVersionPage extends StatefulWidget {
  const _HistoryVersionPage({
    required this.version,
    required this.initial,
    required this.preview,
    required this.buildPreview,
    required this.restore,
    required this.guard,
  });

  final NoteBodyVersion version;
  final Future<Note> initial;
  final Future<Note> Function() preview;
  final Widget Function(Note) buildPreview;
  final Future<bool> Function() restore;
  final Widget Function(Widget child) guard;

  @override
  State<_HistoryVersionPage> createState() => _HistoryVersionPageState();
}

class _HistoryVersionPageState extends State<_HistoryVersionPage> {
  late Future<Note> _note = widget.initial;
  bool _restoring = false;
  bool _restoreFailed = false;

  Future<void> _confirmRestore(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => widget.guard(
        Dialog(
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.all(20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '恢复此版本？',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: noteEditorInk,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '当前内容会保留为一个历史版本。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: noteEditorInk),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: _HistoryButton(
                          label: '取消',
                          onTap: (_) => Navigator.of(dialogContext).pop(false),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Flexible(
                        child: _HistoryButton(
                          label: '恢复',
                          primary: true,
                          onTap: (_) => Navigator.of(dialogContext).pop(true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted || _restoring) return;
    unawaited(_runRestore());
  }

  Future<void> _runRestore() async {
    setState(() {
      _restoring = true;
      _restoreFailed = false;
    });
    bool restored;
    try {
      restored = await widget.restore();
    } catch (_) {
      restored = false;
    }
    if (!mounted) return;
    setState(() {
      _restoring = false;
      _restoreFailed = !restored;
    });
    if (restored) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(true);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_restoring,
    child: Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: FutureBuilder<Note>(
          future: _note,
          builder: (context, snapshot) {
            final ready = snapshot.connectionState == ConnectionState.done;
            final note = ready ? snapshot.data : null;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
                  child: Row(
                    children: [
                      NoteEditorPressable(
                        label: '返回版本列表',
                        onTap: _restoring
                            ? null
                            : (_) => Navigator.of(context).pop(),
                        child: const Icon(
                          Icons.chevron_left,
                          color: noteEditorInk,
                        ),
                      ),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                _versionTime(widget.version.updatedAt),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: noteEditorInk,
                                  fontSize: compactNoteEditor(context)
                                      ? 14
                                      : 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const _HistoryTag('只读'),
                          ],
                        ),
                      ),
                      if (note != null) ...[
                        const SizedBox(width: 8),
                        _HistoryButton(
                          label: _restoring ? '正在恢复…' : '恢复此版本',
                          primary: true,
                          persistent: true,
                          onTap: _restoring ? null : _confirmRestore,
                        ),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1, color: noteEditorDivider),
                Expanded(
                  child: note == null
                      ? _HistoryMessage(
                          ready ? '历史版本读取失败' : '正在读取版本…',
                          retry: ready
                              ? () => setState(
                                  () => _note = Future.sync(widget.preview),
                                )
                              : null,
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final inset = notePageInset(
                              context,
                              constraints.maxWidth,
                            );
                            final gutter = noteEditorGutter(context);
                            return ListView(
                              padding: EdgeInsets.fromLTRB(
                                inset - gutter,
                                22,
                                inset - gutter,
                                24,
                              ),
                              children: [
                                if (note.title.isNotEmpty) ...[
                                  Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: gutter,
                                    ),
                                    child: Text(
                                      note.title,
                                      style: const TextStyle(
                                        color: noteEditorInk,
                                        fontSize: noteTitleSize,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                widget.buildPreview(note),
                              ],
                            );
                          },
                        ),
                ),
                if (_restoreFailed)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      '恢复失败，请重试',
                      style: TextStyle(color: noteEditorDanger),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _HistoryButton extends StatelessWidget {
  const _HistoryButton({
    required this.label,
    required this.onTap,
    this.primary = false,
    this.persistent = false,
  });

  final String label;
  final FutureOr<void> Function(BuildContext)? onTap;
  final bool primary;
  final bool persistent;

  @override
  Widget build(BuildContext context) => NoteEditorPressable(
    shape: _historyButtonShape,
    persistent: persistent,
    onTap: onTap,
    child: Ink(
      decoration: ShapeDecoration(
        color: primary ? _restoreGreen : Colors.white,
        shape: primary
            ? _historyButtonShape
            : _historyButtonShape.copyWith(
                side: const BorderSide(color: noteEditorDivider),
              ),
      ),
      child: Container(
        width: compactNoteEditor(context) ? 96 : 112,
        constraints: BoxConstraints(
          minHeight: compactNoteEditor(context) ? 36 : 40,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        alignment: Alignment.center,
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: primary ? Colors.white : noteEditorInk,
            fontSize: compactNoteEditor(context) ? 13 : 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}

class _HistoryTag extends StatelessWidget {
  const _HistoryTag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: noteEditorMenuHighlight,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        text,
        style: const TextStyle(color: noteEditorInk, fontSize: 12),
      ),
    ),
  );
}

class _HistoryMessage extends StatelessWidget {
  const _HistoryMessage(this.message, {this.retry});

  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(message, style: const TextStyle(color: noteEditorInk)),
        ),
        if (retry != null)
          NoteEditorPressable(
            onTap: (_) => retry!(),
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                '重试',
                style: TextStyle(
                  color: noteEditorInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

int _newestFirst(NoteBodyVersion left, NoteBodyVersion right) {
  final leftTime = DateTime.tryParse(left.updatedAt);
  final rightTime = DateTime.tryParse(right.updatedAt);
  if (leftTime != null && rightTime != null) {
    final byTime = rightTime.compareTo(leftTime);
    if (byTime != 0) return byTime;
  } else if (leftTime != null || rightTime != null) {
    return leftTime == null ? 1 : -1;
  }
  return right.id.compareTo(left.id);
}

String _versionTime(String date) {
  final time = DateTime.tryParse(date)?.toLocal();
  if (time == null) return '时间未知';
  final now = DateTime.now();
  final today = DateUtils.dateOnly(now);
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  final dateLabel = switch (DateUtils.dateOnly(time)) {
    final day when day == today => '今天',
    final day when day == yesterday => '昨天',
    _ when time.year == now.year => '${time.month} 月 ${time.day} 日',
    _ => '${time.year} 年 ${time.month} 月 ${time.day} 日',
  };
  final hours = time.hour.toString().padLeft(2, '0');
  final minutes = time.minute.toString().padLeft(2, '0');
  return '$dateLabel $hours:$minutes';
}
