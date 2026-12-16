import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/ai_study_annotation/domain/inline_question.dart';
import '../services/speech_recognition_service.dart';

class _QuestionIcon extends StatelessWidget {
  const _QuestionIcon();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Stack(
      alignment: Alignment.center,
      children: const [
        Icon(PhosphorIcons.chatCircle, size: 18),
        Icon(PhosphorIcons.questionMark, size: 11),
      ],
    ),
  );
}

/// The task and its stream remain active. This panel only edits a local draft.
class InlineQuestionPanel extends StatefulWidget {
  const InlineQuestionPanel({
    super.key,
    required this.initial,
    required this.onAction,
  });
  final InlineQuestion initial;
  final void Function(String action, Map<String, Object?> data) onAction;

  @override
  State<InlineQuestionPanel> createState() => _InlineQuestionPanelState();
}

class _InlineQuestionPanelState extends State<InlineQuestionPanel>
    with WidgetsBindingObserver {
  late InlineQuestion _group = widget.initial;
  final _focus = FocusNode();
  final _editor = TextEditingController();
  final _speech = SpeechRecognitionService.instance;
  bool _recording = false;
  bool _busy = false;
  bool _keyboardVisible = false;
  String? _error;
  double _drag = 0;
  Map<String, Object?> get _question => _group.questions[_group.index];
  String get _id => _question['id'] as String;
  Map get _entry => _group.draft[_id] as Map? ?? const {};
  List<String> get _selected =>
      (_entry['selected_options'] as List? ?? const [])
          .whereType<String>()
          .toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreText();
  }

  void _restoreText() {
    final text = _entry['custom_text']?.toString() ?? '';
    _editor.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  void didChangeMetrics() {
    final view = View.maybeOf(context);
    if (view == null) return;
    final wasVisible = _keyboardVisible;
    _keyboardVisible = view.viewInsets.bottom > 0;
    if (wasVisible && !_keyboardVisible && _editor.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_keyboardVisible && _editor.text.isEmpty) {
          _focus.unfocus();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _recording) _stopRecording();
  }

  void _stopRecording() {
    if (_speech.ownsSession(this)) unawaited(_speech.cancelSession(this));
    if (mounted) setState(() => _recording = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_speech.ownsSession(this)) unawaited(_speech.cancelSession(this));
    _focus.dispose();
    _editor.dispose();
    super.dispose();
  }

  Future<void> _toggleVoice() async {
    _focus.unfocus();
    if (_busy) return;
    if (!_recording && !_speech.acquireSession(this)) {
      setState(() => _error = '语音正在使用中，请稍后再试');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_recording) {
        await _speech.prepareRecognition(owner: this);
        if (!mounted || !_speech.ownsSession(this)) return;
        await _speech.startRecording(owner: this);
        if (mounted && _speech.ownsSession(this)) {
          setState(() => _recording = true);
        }
      } else {
        final words = await _speech.stopAndRecognize(this);
        if (!mounted || !_speech.ownsSession(this)) return;
        _speech.releaseSession(this);
        _recording = false;
        if (words.trim().isEmpty) {
          _error = '没有听清，请再试一次';
        } else {
          _editor.text = [
            _editor.text.trim(),
            words.trim(),
          ].where((s) => s.isNotEmpty).join(' ');
          _save();
        }
      }
    } catch (error) {
      if (!mounted) return;
      _error = _speech.messageForException(error);
      _stopRecording();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _emit(String action) => widget.onAction(action, {
    'current_index': _group.index,
    'draft': _group.draft,
  });

  void _save({List<String>? selected, bool skip = false}) {
    setState(() {
      _error = null;
      _group = _group.update(
        draft: {
          ..._group.draft,
          _id: skip
              ? {'skipped': true}
              : {
                  'selected_options': selected ?? _selected,
                  'custom_text': _editor.text,
                },
        },
      );
    });
    _emit('question_draft');
  }

  void _navigate(int index) {
    if (index < 0 || index >= _group.questions.length || _busy || _recording) {
      return;
    }
    _focus.unfocus();
    setState(() {
      _group = _group.update(index: index);
      _restoreText();
      _error = null;
    });
    _emit('question_draft');
  }

  void _skip() {
    _focus.unfocus();
    _save(skip: true);
    _restoreText();
    final count = _group.questions.length;
    for (var i = 1; i < count; i++) {
      final next = (_group.index + i) % count;
      final nextId = _group.questions[next]['id'];
      final entry = _group.draft[nextId];
      if (_group.answers.containsKey(nextId) ||
          (entry is Map && entry['skipped'] == true)) {
        continue;
      }
      _navigate(next);
      return;
    }
    _emit('question_collapse');
  }

  void _select(String choice) {
    _focus.unfocus();
    final multiple = _question['selection_mode'] == 'multiple';
    if (multiple) {
      final selected = _selected;
      if (!selected.remove(choice)) selected.add(choice);
      _save(selected: selected);
    } else {
      _save(selected: [choice]);
      _navigate(_group.index + 1);
    }
  }

  Widget _header(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final multi = _group.questions.length > 1;
    final nav = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final delta in [-1, 1])
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(48, 48),
            ),
            onPressed:
                _busy ||
                    _recording ||
                    _group.index + delta < 0 ||
                    _group.index + delta >= _group.questions.length
                ? null
                : () => _navigate(_group.index + delta),
            child: Text(delta == -1 ? '上一题' : '下一题'),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            multi && box.maxWidth < MediaQuery.textScalerOf(context).scale(275);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Row(
                  children: [
                    IconTheme(
                      data: IconThemeData(color: color),
                      child: const _QuestionIcon(),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '问题',
                        style: TextStyle(color: color, fontSize: 14),
                      ),
                    ),
                    IconButton(
                      tooltip: '收起问题',
                      onPressed: () {
                        _focus.unfocus();
                        _emit('question_collapse');
                      },
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
                if (multi && !compact) nav,
              ],
            ),
            if (compact) FittedBox(fit: BoxFit.scaleDown, child: nav),
          ],
        );
      },
    );
  }

  Widget _body(BuildContext context) {
    final saved = _group.answers[_id];
    final options = _question['options'] as List<String>;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _drag = 0,
      onHorizontalDragUpdate: (d) => _drag += d.delta.dx,
      onHorizontalDragEnd: (d) {
        if (_drag.abs() > 36 || d.velocity.pixelsPerSecond.dx.abs() > 400) {
          _navigate(_group.index + (_drag < 0 ? 1 : -1));
        }
      },
      child: Padding(
        padding: const EdgeInsets.only(right: 12, top: 6, bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              header: true,
              child: Text(
                '${_question['question']}${_question['selection_mode'] == 'multiple' ? '（可多选）' : ''}',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 10),
            if (saved != null)
              Text('你的回答　${InlineQuestion.answerText(saved)}')
            else
              for (final (i, option) in options.indexed)
                _Option(
                  question: _question,
                  index: i,
                  selected: _selected.contains(option),
                  onTap: _busy || _recording ? null : () => _select(option),
                ),
            if (_error != null)
              Semantics(liveRegion: true, child: Text(_error!)),
          ],
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final enabled = !_group.answers.containsKey(_id) && !_busy && !_recording;
    final colors = Theme.of(context).colorScheme;
    final editor = Row(
      children: [
        Icon(
          PhosphorIcons.pencilSimple,
          size: 17,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            key: const ValueKey('inline-question-editor'),
            enabled: enabled,
            focusNode: _focus,
            controller: _editor,
            minLines: 1,
            maxLines: 3,
            onTapOutside: (_) => _focus.unfocus(),
            onChanged: (_) => _save(),
            decoration: InputDecoration(
              hintText: _recording
                  ? '正在聆听，点一下结束'
                  : _busy
                  ? '正在处理语音'
                  : '也可以自己写',
              hintStyle: TextStyle(
                fontSize: 14,
                color: colors.onSurfaceVariant,
              ),
              border: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: _recording ? '结束语音输入' : '语音输入',
          onPressed: _busy || _group.answers.containsKey(_id)
              ? null
              : _toggleVoice,
          icon: Icon(
            _recording ? PhosphorIcons.stopCircle : PhosphorIcons.microphone,
            size: 19,
          ),
        ),
        OutlinedButton(
          onPressed: enabled ? _skip : null,
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: colors.outlineVariant),
            padding: const EdgeInsets.symmetric(horizontal: 13),
            minimumSize: const Size(52, 34),
          ),
          child: const Text('跳过'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _busy || _recording || _group.pendingAnswers.isEmpty
              ? null
              : () {
                  _focus.unfocus();
                  _emit('question_submit');
                },
          style: FilledButton.styleFrom(
            disabledBackgroundColor: colors.onSurface.withValues(alpha: .41),
            disabledForegroundColor: colors.surface,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            minimumSize: const Size(52, 34),
          ),
          child: const Text('发送'),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(right: 12, bottom: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(300)) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                editor,
                FittedBox(fit: BoxFit.scaleDown, child: actions),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: editor),
              actions,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 16, right: 4),
    child: LayoutBuilder(
      builder: (context, box) {
        if (box.maxHeight < MediaQuery.textScalerOf(context).scale(240)) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [_header(context), _body(context), _footer(context)],
            ),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(context),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey(_id),
                child: _body(context),
              ),
            ),
            _footer(context),
          ],
        );
      },
    ),
  );
}

/// Shown at the original insertion point only while the panel is closed.
class InlineQuestionPrompt extends StatelessWidget {
  const InlineQuestionPrompt({
    super.key,
    required this.group,
    required this.onOpen,
  });
  final InlineQuestion group;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onOpen,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: colors.outlineVariant, width: 2),
          ),
        ),
        padding: const EdgeInsets.only(left: 14, top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final q in group.questions) ...[
              Text(
                q['question'] as String,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (group.answers.containsKey(q['id']))
                Text(
                  '你的回答　${InlineQuestion.answerText(group.answers[q['id']])}',
                )
              else
                for (var i = 0; i < (q['options'] as List).length; i++)
                  _Option(question: q, index: i, inline: true),
              const SizedBox(height: 4),
            ],
            OutlinedButton.icon(
              onPressed: onOpen,
              icon: const _QuestionIcon(),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 32),
                foregroundColor: colors.onSurface,
                side: BorderSide(color: colors.outlineVariant),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              label: const Text('回答问题'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.question,
    required this.index,
    this.selected = false,
    this.inline = false,
    this.onTap,
  });
  final Map<String, Object?> question;
  final int index;
  final bool selected;
  final bool inline;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final options = question['options'] as List<String>;
    final details = question['option_details'] as List? ?? const [];
    final detail = index < details.length ? details[index] as String : '';
    final colors = Theme.of(context).colorScheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (inline)
            Text('${index + 1}.', style: const TextStyle(fontSize: 15))
          else
            Container(
              alignment: Alignment.center,
              constraints: const BoxConstraints(minWidth: 21, minHeight: 21),
              decoration: BoxDecoration(
                color: selected ? colors.onSurface : colors.surfaceContainerLow,
                border: Border.all(
                  color: selected ? colors.onSurface : colors.outlineVariant,
                ),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  color: selected ? colors.surface : colors.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      options[index],
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (!inline && question['recommended_index'] == index)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 1,
                          horizontal: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '推荐',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
                if (detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      detail,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(alignment: Alignment.centerLeft, child: content),
        ),
      ),
    );
  }
}
