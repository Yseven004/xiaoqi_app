import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import '../../models/note.dart';
import '../../models/note_editor_document.dart';
import '../../services/note_editor_block_ops.dart';
import '../../widgets/note_editor_canvas.dart';
import '../../widgets/note_editor_host.dart';
import 'note_figure.dart';
import 'note_ink.dart';
import 'note_paper.dart';

class NoteCaptureKeys {
  final paper = GlobalKey();
  final editor = GlobalKey<quill.QuillEditorState>();
  NoteFigureAnchors? anchors;
  NoteInkController? ink;
  final blocks = <String, GlobalKey>{};
  GlobalKey tag(String name) => blocks.putIfAbsent(name, () => GlobalKey());
}

/// One read-only projection for history and the current draft inspection.
class NoteDocumentView extends StatefulWidget {
  const NoteDocumentView({super.key, required this.note, required this.host, this.capture});
  final NoteCaptureKeys? capture;

  final Note note;
  final NoteEditorBlockHost host;

  @override
  State<NoteDocumentView> createState() => NoteDocumentViewState();
}

class NoteDocumentViewState extends State<NoteDocumentView> {
  final _focus = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _ink = NoteInkController(() {});
  final _titleFocus = FocusNode(canRequestFocus: false, skipTraversal: true);
  late final _title = TextEditingController(text: widget.note.title);
  final _scroll = ScrollController();
  quill.QuillController? _controller;
  @override
  void initState() {
    super.initState();
    try {
      _ink.reset(NotePaper.decode(widget.note.paperJson));
      widget.capture?.anchors = _ink.anchors;
      widget.capture?.ink = _ink;
      _controller = quill.QuillController(
        document: noteDocumentFromOps(
          noteOperations(widget.note.contentDelta, widget.note.content),
        ),
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );
    } on FormatException {
      // Plain text remains readable for damaged historical documents.
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _focus.dispose();
    _title.dispose();
    _titleFocus.dispose();
    _ink.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return ListView(
        padding: EdgeInsets.all(noteEditorGutter(context)),
        children: [
          Text(
            widget.note.title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: noteTitleSize),
          ),
          SelectableText(widget.note.content),
        ],
      );
    }
    return NoteEditorCanvas(
      controller: controller,
      focusNode: _focus,
      pageScrollController: _scroll,
      printRoot: widget.capture?.paper,
      editorKey: widget.capture?.editor,
      titleController: _title,
      titleFocusNode: _titleFocus,
      host: widget.host,
      paper: _ink.displayPaper,
      anchors: _ink.anchors,
      pageOverlay: _ink.overlay(
        drawing: false,
        onResolved: () {
          if (mounted) setState(() {});
        },
      ),
      minimumPaperHeight: _ink.minHeight(MediaQuery.sizeOf(context).width),
      readOnly: true,
      richReadOnly: true,
    );
  }
}
