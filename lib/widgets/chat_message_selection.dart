import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show cupertinoTextSelectionHandleControls;

import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../features/capabilities/presentation/official_tool_scope.dart';
import '../models/chat_annotation.dart';
import '../models/chat_note_capture.dart';
import 'chat_annotation_controls.dart';
import 'chat_excerpt_action.dart';
import 'message_selection_action_card.dart';

class ChatMessageSelection extends StatefulWidget {
  const ChatMessageSelection({
    super.key,
    required this.taskId,
    required this.conversationId,
    required this.message,
    required this.editEnabled,
    required this.onCopySelectedText,
    required this.onEditMessage,
    required this.annotations,
    this.highlight,
    required this.annotationNumbers,
    required this.onAnnotate,
    required this.onSelectionAreaChanged,
    required this.child,
  });

  final int? taskId;
  final String conversationId;
  final AiConversationMessage message;
  final bool editEnabled;
  final Future<void> Function(String) onCopySelectedText;
  final ValueChanged<AiConversationMessage> onEditMessage;
  final List<ChatAnnotation> annotations;
  final ChatAnnotation? highlight;
  final Map<String, int> annotationNumbers;
  final Future<void> Function(ChatAnnotation, Offset) onAnnotate;
  final void Function(ChatMessageSelectionState, bool) onSelectionAreaChanged;
  final Widget child;

  @override
  State<ChatMessageSelection> createState() => ChatMessageSelectionState();
}

class ChatMessageSelectionState extends State<ChatMessageSelection> {
  final _selectionAreaKey = GlobalKey<SelectionAreaState>();
  final _selectionListener = SelectionListenerNotifier();
  final _selectionFocus = FocusNode();
  final _choosingNote = ValueNotifier(false);
  late final _handles = _ChatHandles(_choosingNote, materialTextSelectionHandleControls);
  late final _iosHandles = _ChatHandles(_choosingNote, cupertinoTextSelectionHandleControls);
  String _selectedText = '';
  String? _exportText;

  String _selectionForExport() {
    final root = _selectionAreaKey.currentContext?.findRenderObject();
    if (widget.message.isUser || root == null) return _selectedText;
    return _exportText ??= chatSelectionForExport(
      root,
      _selectedText,
      _selectionListener.registered
          ? _selectionListener.selection.range?.startOffset
          : null,
    );
  }
  bool _hasSelection = false;
  ChatAnnotation? _annotationDraft;

  Future<void> _editAnnotation(ChatAnnotation annotation, Offset anchor) async {
    setState(() => _annotationDraft = annotation);
    try {
      await widget.onAnnotate(annotation, anchor);
    } finally {
      if (mounted) setState(() => _annotationDraft = null);
    }
  }

  void clearSelection() {
    final region = _selectionAreaKey.currentState?.selectableRegion;
    if (region != null) {
      region.hideToolbar();
      region.clearSelection();
      return;
    }
    if (!_hasSelection) return;
    _selectedText = '';
    setState(() => _hasSelection = false);
    widget.onSelectionAreaChanged(this, false);
  }

  @override
  void dispose() {
    widget.onSelectionAreaChanged(this, false);
    _selectionListener.dispose();
    _selectionFocus.dispose();
    _choosingNote.dispose();
    super.dispose();
  }

  Widget _buildContextMenu(BuildContext context, SelectableRegionState region) {
    if (_selectedText.isEmpty) return const SizedBox.shrink();

    final anchors = region.contextMenuAnchors;
    final isUserMessage = widget.message.isUser;
    return ValueListenableBuilder<bool>(
      valueListenable: _choosingNote,
      builder: (_, hidden, child) => Offstage(offstage: hidden, child: child),
      child: TextSelectionToolbar(
        anchorAbove: anchors.primaryAnchor,
        anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
        toolbarBuilder: (context, child) => child,
        children: [
          MessageSelectionActionCard(
            noteAction: OfficialToolScope.canUse(this.context, noteEditorId)
                ? ChatExcerptAction(
                    selectionFocus: _selectionFocus,
                    onChoosing: (value) {
                      if (mounted) _choosingNote.value = value;
                    },
                    taskId: widget.taskId,
                    conversationId: widget.conversationId,
                    owner: () => mounted ? this.context : null,
                    snapshot: () {
                      final range = _selectionListener.registered
                          ? _selectionListener.selection.range
                          : null;
                      return (
                        request: ChatNoteCaptureRequest(
                          conversationId: widget.conversationId,
                          messageId: widget.message.id,
                          kind: ChatNoteCaptureKind.selection,
                          capturedAt: DateTime.now(),
                          text: _selectionForExport(),
                        ),
                        start: range?.startOffset,
                        end: range?.endOffset,
                        hash: sha256.convert(utf8.encode(widget.message.text)).toString(),
                      );
                    },
                    onCaptured: () {
                      if (mounted) clearSelection();
                    },
                  )
                : null,
            primaryLabel: isUserMessage ? '修改' : '注释',
            primaryAsset: isUserMessage
                ? 'assets/images/home_message_edit.svg'
                : 'assets/icons/chat_annotations/comment.svg',
            primaryEnabled: !isUserMessage || widget.editEnabled,
            onPrimaryAction: () {
              if (isUserMessage) {
                region.hideToolbar();
                region.clearSelection();
                widget.onEditMessage(widget.message);
                return;
              }
              final quote = _selectedText;
              final range = _selectionListener.registered
                  ? _selectionListener.selection.range
                  : null;
              final annotation = ChatAnnotation(
                id: 'text_${DateTime.now().microsecondsSinceEpoch}',
                messageId: widget.message.id,
                quote: quote,
                startOffset: range?.startOffset,
                endOffset: range?.endOffset,
                sourceHash: sha256.convert(utf8.encode(widget.message.text)).toString(),
              );
              region.hideToolbar();
              region.clearSelection();
              unawaited(
                _editAnnotation(annotation, anchors.secondaryAnchor ?? anchors.primaryAnchor),
              );
            },
            onCopy: () {
              final selectedText = _selectionForExport();
              region.hideToolbar();
              region.clearSelection();
              unawaited(widget.onCopySelectedText(selectedText));
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasSelection,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _hasSelection) clearSelection();
      },
      child: ChatTextAnnotationLayer(
        annotations: widget.annotations,
        draft: _annotationDraft,
        highlight: widget.highlight,
        annotationNumbers: widget.annotationNumbers,
        onTapAnnotation: (annotation, anchor) =>
            unawaited(_editAnnotation(annotation, anchor)),
        child: SelectionArea(
          key: _selectionAreaKey,
          focusNode: _selectionFocus,
          selectionControls: switch (Theme.of(context).platform) {
            TargetPlatform.android || TargetPlatform.fuchsia => _handles,
            TargetPlatform.iOS => _iosHandles,
            _ => null,
          },
          contextMenuBuilder: _buildContextMenu,
          onSelectionChanged: (content) {
            _exportText = null;
            _selectedText = content?.plainText ?? '';
            final hasSelection = _selectedText.isNotEmpty;
            if (_hasSelection == hasSelection) return;
            setState(() => _hasSelection = hasSelection);
            widget.onSelectionAreaChanged(this, hasSelection);
          },
          child: SelectionListener(selectionNotifier: _selectionListener, child: widget.child),
        ),
      ),
    );
  }
}

// Flutter puts selection handles in the root overlay, above modal routes.
// Retain the original endpoints while the picker covers them so cancelling
// can return to the same words, including multi-line selections.
class _ChatHandles extends MaterialTextSelectionControls with TextSelectionHandleControls {
  _ChatHandles(this.choosing, this.native);
  final ValueNotifier<bool> choosing;
  final TextSelectionControls native;

  @override
  Size getHandleSize(double height) => native.getHandleSize(height);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double height) =>
      native.getHandleAnchor(type, height);

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double height, [
    VoidCallback? onTap,
  ]) => ValueListenableBuilder<bool>(
    valueListenable: choosing,
    builder: (_, hidden, child) => Offstage(offstage: hidden, child: child),
    child: native.buildHandle(context, type, height, onTap),
  );
}
