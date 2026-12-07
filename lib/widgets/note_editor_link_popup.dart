import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'note_editor_host.dart';
import 'note_editor_selection.dart';

/// A compact URL editor positioned next to the selected prose, in the
/// navigator's overlay coordinates.
Future<Uri?> showNoteEditorLinkInput({
  required BuildContext context,
  required Rect anchor,
  String initial = '',
  Widget Function(Widget child)? guard,
}) => showNoteEditorPopoverAt<Uri>(
  context: context,
  anchor: anchor,
  builder: (_) {
    final field = _LinkInput(initial: initial);
    return guard?.call(field) ?? field;
  },
);

class _LinkInput extends StatefulWidget {
  const _LinkInput({required this.initial});
  final String initial;

  @override
  State<_LinkInput> createState() => _LinkInputState();
}

class _LinkInputState extends State<_LinkInput> with WidgetsBindingObserver {
  late final _input = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initial,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.initial.length,
      ),
    ),
  );
  final _focus = FocusNode();
  String? _error;
  double _keyboard = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboard = View.of(context).viewInsets.bottom;
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final keyboard = View.of(context).viewInsets.bottom;
    if (_keyboard > 0 && keyboard == 0 && _input.text.isEmpty) {
      _focus.unfocus();
    }
    _keyboard = keyboard;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _input.text.trim();
    if (value.isEmpty) return;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      setState(() => _error = '请输入有效的 http 或 https 链接');
      return;
    }
    closeNoteEditorPopover(context, uri);
  }

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: Material(
      key: const ValueKey('note-editor-link-input'),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: const Color(0x35000000),
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: noteEditorFrameBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: SizedBox(
        width: 324,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 7),
                    child: Icon(
                      PhosphorIconsRegular.link,
                      size: 17,
                      color: noteEditorMuted,
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      autofocus: true,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.done,
                      style: const TextStyle(
                        fontSize: 15,
                        color: noteEditorInk,
                      ),
                      contextMenuBuilder: noteEditorFieldMenu,
                      selectionControls: noteEditorSelectionHandles,
                      decoration: const InputDecoration(
                        hintText: '粘贴或输入链接',
                        hintStyle: TextStyle(color: noteEditorMuted),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _input,
                    builder: (_, value, _) => NoteEditorPressable(
                      label: '应用链接',
                      onTap: value.text.trim().isEmpty
                          ? null
                          : (_) => _submit(),
                      child: Icon(
                        PhosphorIconsRegular.check,
                        size: 19,
                        color: value.text.trim().isEmpty
                            ? noteEditorMuted
                            : noteEditorInk,
                      ),
                    ),
                  ),
                ],
              ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(7, 0, 7, 7),
                  child: Text(
                    error,
                    style: const TextStyle(
                      fontSize: 13,
                      color: noteEditorDanger,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
