import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/official_tool_scope.dart';
import '../models/chat_note_capture.dart';
import '../models/note.dart';
import '../models/note_editor_document.dart';
import '../services/database_service.dart';
import 'add_chat_note_sheet.dart';
import 'app_toast.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;

typedef ChatExcerptSnapshot = ({
  ChatNoteCaptureRequest request,
  int? start,
  int? end,
  String hash,
});
typedef _Target = ({Note? note, int? notebook});

/// Lives in the selection toolbar. The owner of the actual selection
/// outlives this overlay while a notebook chooser has focus.
class ChatExcerptAction extends StatefulWidget {
  const ChatExcerptAction({
    super.key,
    this.onChoosing,
    this.selectionFocus,
    required this.taskId,
    required this.conversationId,
    required this.snapshot,
    required this.owner,
    required this.onCaptured,
  });
  final int? taskId;
  final ValueChanged<bool>? onChoosing;
  final FocusNode? selectionFocus;
  final String conversationId;
  final ChatExcerptSnapshot Function() snapshot;
  final BuildContext? Function() owner;
  final VoidCallback onCaptured;
  @override
  State<ChatExcerptAction> createState() => _ChatExcerptActionState();
}

class _ChatExcerptActionState extends State<ChatExcerptAction> {
  final _db = DatabaseService();
  final _account = CapabilityCloudSync.instance.emailSessionRevision;
  Note? _target;
  bool _busy = false;
  int _ticket = 0;
  Future<({String scope, Note? note})?>? _restore;

  @override
  void initState() {
    super.initState();
    _account.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(ChatExcerptAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.taskId != oldWidget.taskId ||
        widget.conversationId != oldWidget.conversationId) {
      _refresh();
    }
  }

  @override
  void dispose() {
    _account.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    final revision = ++_ticket;
    final task = widget.taskId;
    setState(() => _target = null);
    _restore = () async {
      try {
        final scope = await DatabaseService.currentPrivateNoteScope();
        if (scope == null || revision != _ticket || !mounted) return null;
        final note = await _db.defaultExcerptNote(scope: scope, taskId: task);
        if (!mounted || revision != _ticket) return null;
        setState(() => _target = note);
        return (scope: scope, note: note);
      } catch (_) {
        return null;
      }
    }();
  }

  Future<_Target?> _choose(BuildContext owner, int? task, int? notebook, int account) async {
    _Target? choice;
    final parent = widget.selectionFocus;
    widget.onChoosing?.call(true);
    await showModalBottomSheet<void>(
      context: owner,
      isScrollControlled: true,
      requestFocus: false,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (sheet) => guardPrivateAnnotationContent(
        account,
        // The search field lives on another route. Tie its focus subtree
        // back to the selection while it is mounted so a search followed
        // by Cancel leaves the chat selection intact.
        Focus(
          parentNode: parent,
          canRequestFocus: false,
          skipTraversal: true,
          child: FocusScope(
            child: Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
              child: FractionallySizedBox(
                heightFactor: .74,
                child: AddChatNoteSheet(
                  choosingTarget: true,
                  taskId: task,
                  initialNotebookId: notebook,
                  onClose: () => Navigator.pop(sheet),
                  onOpenNote: (note) async {
                    choice = (note: note, notebook: note.notebookId);
                    Navigator.pop(sheet);
                  },
                  onCreateNote: ({int? notebookId, int? taskId, int? bookId}) async {
                    choice = (note: null, notebook: notebookId);
                    Navigator.pop(sheet);
                  },
                  onNoteActions: (_, _) async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return choice;
  }

  Future<void> _capture({bool switchNote = false}) async {
    if (_busy) return;
    final origin = widget;
    final snapshot = origin.snapshot();
    final input = snapshot.request;
    if (input.text.isEmpty) return;
    final account = _account.value;
    final ticket = _ticket;
    final owner = origin.owner();
    if (owner == null) return;
    bool current() =>
        ticket == _ticket &&
        account == _account.value &&
        owner.mounted &&
        origin.owner() == owner &&
        OfficialToolScope.canUse(owner, noteEditorId) &&
        origin.snapshot().request.conversationId == input.conversationId &&
        origin.snapshot().request.messageId == input.messageId &&
        origin.snapshot().hash == snapshot.hash;
    setState(() => _busy = true);
    try {
      final saved = await _restore;
      if (!owner.mounted || !current()) return;
      if (saved == null) {
        AppToast.show(owner, '暂时无法读取笔记，请重试');
        if (mounted) _refresh();
        return;
      }
      final task = origin.taskId;
      _Target? choice = (note: saved.note, notebook: saved.note?.notebookId);
      var ask = switchNote || saved.note == null;
      var plain = false;
      while (current()) {
        if (!owner.mounted) return;
        if (ask) {
          choice = await _choose(owner, task, choice?.notebook, account);
          if (choice == null || !owner.mounted || !current()) return;
          ask = false;
        }
        try {
          final result = await _db.captureSelection(
            request: input,
            scope: saved.scope,
            messageHash: snapshot.hash,
            selectionStart: snapshot.start,
            selectionEnd: snapshot.end,
            taskId: task,
            target: choice!.note,
            createInNotebook: choice.notebook,
            allowed: current,
            originalOnly: plain,
          );
          if (!owner.mounted || !current()) return;
          final messenger = ScaffoldMessenger.of(owner);
          final name = noteListText(result.note).title;
          if (mounted) _refresh();
          origin.onCaptured();
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              persist: MediaQuery.accessibleNavigationOf(owner),
              duration: const Duration(seconds: 5),
              content: Text(
                result.replayed ? '这段已记入「$name」' : '已记入「$name」',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              action: result.replayed
                  ? null
                  : SnackBarAction(
                      label: '撤销',
                      onPressed: () async {
                        bool allowed() =>
                            account == _account.value &&
                            owner.mounted &&
                            OfficialToolScope.canUse(owner, noteEditorId);
                        if (!owner.mounted || !allowed()) return;
                        bool ok = false;
                        try {
                          ok = await _db.undoExcerpt(result, allowed: allowed, taskId: task);
                        } catch (_) {
                          /* Never replace an intervening change. */
                        }
                        if (ok && mounted && origin.taskId == widget.taskId) _refresh();
                        if (owner.mounted && allowed()) {
                          AppToast.show(owner, ok ? '已撤销' : '笔记已更改，未撤销');
                        }
                      },
                    ),
            ),
          );
          return;
        } on NoteExcerptUnavailable {
          if (!owner.mounted || !current()) return;
          AppToast.show(owner, '原笔记不可写，请重新选择');
          choice = null;
          ask = true;
        } catch (_) {
          if (!owner.mounted || !current()) return;
          origin.onChoosing?.call(true);
          final retry = await showDialog<String>(
            context: owner,
            requestFocus: false,
            builder: (dialog) => AlertDialog(
              title: const Text('这段还没记入'),
              content: const Text('选中的原文已保留。可以重新整理，或直接按原文记入。'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
                TextButton(
                  onPressed: () => Navigator.pop(dialog, 'plain'),
                  child: const Text('按原文记入'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialog, 'retry'),
                  child: const Text('重试'),
                ),
              ],
            ),
          );
          if (retry == null || !owner.mounted || !current()) return;
          plain = retry == 'plain';
          if (choice?.note case final note?) {
            final fresh = await _db.queryNotesForChatCapture(notebookId: note.notebookId);
            final next = fresh.where((item) => item.id == note.id).firstOrNull;
            ask = next == null;
            choice = (note: next, notebook: note.notebookId);
          }
        }
      }
    } catch (_) {
      if (owner.mounted && current()) AppToast.show(owner, '请重新选择笔记');
    } finally {
      origin.onChoosing?.call(false);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final theme = TextButton.styleFrom(
      foregroundColor: const Color(0xff2b2f36),
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          style: theme,
          onPressed: _busy ? null : _capture,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (MediaQuery.sizeOf(context).width >= 350 || target == null) ...[
                const Icon(PhosphorIconsRegular.notebook, size: 18),
                const SizedBox(width: 5),
              ],
              const Text('记笔记'),
            ],
          ),
        ),
        if (target != null) ...[
          const SizedBox(height: 17, width: 1, child: VerticalDivider(width: 1)),
          TextButton(
            style: theme,
            onPressed: _busy ? null : () => _capture(switchNote: true),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth:
                        (MediaQuery.sizeOf(context).width -
                                (MediaQuery.sizeOf(context).width < 350 ? 258 : 276))
                            .clamp(55.0, 168.0),
                  ),
                  child: Text(
                    noteListText(target).title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(PhosphorIconsRegular.caretDown, size: 14),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
