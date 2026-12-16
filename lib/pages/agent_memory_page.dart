import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../services/agent_memory_store.dart';
import '../services/learning_space_store.dart';
import '../widgets/login_input_focus.dart';
import '../widgets/pi_page.dart';
import '../widgets/pi_settings_ui.dart';

class AgentMemoryPage extends StatefulWidget {
  const AgentMemoryPage({super.key, this.store});
  final AgentMemoryStore? store;

  @override
  State<AgentMemoryPage> createState() => _AgentMemoryPageState();
}

class _AgentMemoryPageState extends State<AgentMemoryPage>
    with WidgetsBindingObserver, LoginInputFocus<AgentMemoryPage> {
  final _focus = FocusNode();
  final _text = _MemoryText();
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_focus, _text),
  ];
  AgentMemoryStore? _store;
  late MemorySettings _settings;
  MemoryDocument? _doc;
  String? _error;
  bool _conflict = false, _allowPop = false, _changing = false;
  Timer? _timer, _expiry;
  int _generation = 0;
  Future<bool>? _writing;
  Map<String, String> _tasks = {};
  bool get _dirty => _doc != null && _text.text != _doc!.text;
  int get _count => memoryLength(_text.text);
  @override
  void initState() {
    super.initState();
    CapabilityCloudSync.instance.emailSessionRevision.addListener(
      _changedAccount,
    );
    _load();
  }

  void _changedAccount() {
    _generation++;
    _timer?.cancel();
    _expiry?.cancel();
    _text.clear();
    _focus.unfocus();
    setState(() {
      _store = null;
      _doc = null;
      _tasks = {};
      _error = null;
      _writing = null;
      _conflict = false;
      _changing = false;
    });
    _load();
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _expiry?.cancel();
    CapabilityCloudSync.instance.emailSessionRevision.removeListener(
      _changedAccount,
    );
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = ++_generation;
    try {
      final store = widget.store ?? await AgentMemoryStore.current();
      if (store == null ||
          widget.store == null &&
              await CapabilityCloudSync.instance.signedInAccountId !=
                  store.owner) {
        throw StateError('请先登录');
      }
      final settings = await store.settings();
      final doc = await store.document();
      var tasks = <String, String>{};
      if (widget.store == null) {
        try {
          tasks = {
            for (final t in await (await LearningSpaceStore.open()).tasks())
              'project:learning:${t.id}': t.title,
          };
        } catch (_) {}
      }
      store.checkActive();
      if (!mounted || id != _generation) return;
      setState(() {
        _settings = settings;
        _store = store;
        _tasks = tasks;
        _install(doc);
      });
    } catch (_) {
      if (mounted && id == _generation) {
        setState(() => _error = '暂时无法读取当前账号的本机记忆');
      }
    }
  }

  void _install(MemoryDocument doc, {bool replace = true}) {
    _doc = doc;
    _error = null;
    _conflict = false;
    if (replace && _text.text != doc.text) _text.text = doc.text;
    _expiry?.cancel();
    final times =
        doc.lines.map((l) => l['expires_at']).whereType<int>().toList()..sort();
    if (times.isNotEmpty) {
      final ms = (times.first - _store!.clock().millisecondsSinceEpoch).clamp(
        1,
        86400000,
      );
      _expiry = Timer(Duration(milliseconds: ms), () {
        if (!_dirty && _writing == null) _load();
      });
    }
  }

  void _edit(String value) {
    _timer?.cancel();
    setState(() {
      if (!_conflict) _error = null;
    });
    if (_count <= MemoryDocument.limit && !_conflict) {
      _timer = Timer(const Duration(milliseconds: 650), _save);
    }
  }

  Future<bool> _save() async {
    _timer?.cancel();
    final previous = _writing;
    if (previous != null) {
      if (!await previous || !mounted) return false;
    }
    if (!_dirty) return true;
    if (_conflict || _count > MemoryDocument.limit || _store == null) {
      return false;
    }
    if (_text.value.composing.isValid && !_text.value.composing.isCollapsed) {
      return false;
    }
    final store = _store!;
    final text = _text.text, doc = _doc!;
    final run = _storeText(store, doc, text);
    setState(() {
      _writing = run;
    });
    final done = await run;
    if (mounted && _writing == run) setState(() => _writing = null);
    return done;
  }

  Future<bool> _storeText(
    AgentMemoryStore store,
    MemoryDocument doc,
    String text,
  ) async {
    try {
      final next = await store.saveDocument(text, doc.revision, tasks: _tasks);
      if (!mounted || store != _store) return false;
      setState(() => _install(next, replace: _text.text == text));
      return true;
    } catch (e) {
      if (mounted && store == _store) {
        setState(() {
          _conflict = e is MemoryChanged;
          _error = _conflict
              ? '记忆已在别处更改。草稿仍在，请复制后重新读取。'
              : e is FormatException
              ? e.message
              : '保存失败，草稿仍在';
        });
      }
      return false;
    }
  }

  Future<void> _leave({bool reload = false}) async {
    _focus.unfocus();
    if (_changing) return;
    if (_dirty && !await _save() || _dirty) {
      if (!mounted) return;
      final discard = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('草稿尚未保存'),
          content: Text(_error ?? '请缩短内容后保存，也可以放弃未保存的修改。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('放弃修改'),
            ),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (!mounted) return;
    if (reload) {
      _load();
      return;
    }
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _configure({bool? capture, bool? recall}) async {
    final store = _store!;
    setState(() => _changing = true);
    try {
      await store.configure(capture: capture, recall: recall);
      final settings = await store.settings();
      if (mounted && _store == store) setState(() => _settings = settings);
    } catch (_) {
      if (mounted && _store == store) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设置保存失败，请重试')));
      }
    } finally {
      if (mounted && _store == store) setState(() => _changing = false);
    }
  }

  Future<void> _adjust(int start, int end, bool expiry, Offset anchor) async {
    final selectedText = _text.text;
    final store = _store;
    if (_changing ||
        store == null ||
        !await _save() ||
        !mounted ||
        _dirty ||
        store != _store) {
      return;
    }
    if (_text.text != selectedText) return;
    final doc = _doc!;
    final line = _text.text.substring(0, start).split('\n').length - 1;
    if (line >= doc.lines.length ||
        _text.text.substring(start, end).trim().contains('\n') ||
        doc.lines[line]['content'].toString().trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请只选择一个段落')));
      return;
    }
    _focus.unfocus();
    setState(() => _changing = true);
    try {
      String? scope;
      DateTime? until;
      final original = doc.lines[line];
      if (expiry) {
        final now = store.clock();
        final option = await _lineMenu(anchor, '有效期', const {
          'forever': '长期有效',
          'date': '选择截止日期',
        }, original['expires_at'] == null ? 'forever' : 'date');
        if (!mounted || option == null) return;
        if (option == 'date') {
          final date = await showDatePicker(
            context: context,
            initialDate: now,
            firstDate: now,
            lastDate: DateTime(now.year + 100),
          );
          if (date == null) return;
          until = DateTime(date.year, date.month, date.day + 1);
        }
      } else {
        final chats = widget.store == null
            ? await AiConversationHistoryService.instance.list(allBooks: true)
            : const <AiConversationRecord>[];
        if (!mounted || store != _store) return;
        final options = {
          'account': '全局',
          ..._tasks,
          for (final c in chats) 'session:${c.id}': '会话 · ${c.title}',
        };
        scope = await _lineMenu(
          anchor,
          '整段文字的适用范围',
          options,
          original['scope'],
        );
        if (scope == null || scope == original['scope']) return;
      }
      if (!mounted || store != _store) return;
      final changed = await store.changeLine(
        doc.revision,
        line,
        scope: scope,
        changeExpiry: expiry,
        until: until,
      );
      if (mounted && store == _store) setState(() => _install(changed));
    } catch (_) {
      if (mounted && store == _store) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('段落已变化，请重新读取后再试')));
      }
    } finally {
      if (mounted && store == _store) setState(() => _changing = false);
    }
  }

  Future<String?> _lineMenu(
    Offset position,
    String label,
    Map<String, String> choices,
    Object? selected,
  ) => showPiMenuCard<String>(
    context,
    width: 264,
    globalAnchor: Rect.fromCenter(center: position, width: 256, height: 18),
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        piMenuTitle<String>(ctx, label),
        for (final e in choices.entries)
          piMenuItem(ctx, e.key, e.value, selected: e.key == selected),
      ],
    ),
  );

  Future<void> _options(BuildContext anchor) async {
    final store = _store;
    if (store == null || _changing) return;
    final change = await showPiMenuCard<bool>(
      anchor,
      width: 244,
      builder: (ctx) {
        Widget option(bool capture, String label, bool on) {
          void choose() => Navigator.pop(ctx, capture);
          return MergeSemantics(
            child: InkWell(
              onTap: choose,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 3,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(fontSize: 16, color: piPageInk),
                      ),
                    ),
                    MarketRowSwitch(
                      name: label,
                      value: on,
                      onChanged: (_) => choose(),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            option(true, '自动更新记忆', _settings.capture),
            option(false, '在远程对话中使用', _settings.recall),
          ],
        );
      },
    );
    if (!mounted || store != _store || change == null) return;
    if (change) {
      await _configure(capture: !_settings.capture);
      return;
    }
    if (!_settings.recall) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: const Text('在远程对话中使用记忆？'),
          content: const Text('开启后，π 可将与当前对话相关的记忆片段发送给远程服务。你可以随时关闭。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('允许'),
            ),
          ],
        ),
      );
      if (!mounted || yes != true || store != _store) return;
    }
    await _configure(recall: !_settings.recall);
  }

  Widget _field(bool tablet) => TextField(
    controller: _text,
    focusNode: _focus,
    readOnly: _changing,
    keyboardType: TextInputType.multiline,
    expands: true,
    minLines: null,
    textAlignVertical: TextAlignVertical.top,
    maxLines: null,
    onTapOutside: (_) => _focus.unfocus(),
    onChanged: _edit,
    style: TextStyle(
      fontSize: tablet ? 17 : 16.5,
      height: 1.87,
      color: piPageInk,
    ),
    decoration: InputDecoration(
      hintText: _focus.hasFocus ? null : '可以叫我……\n我习惯……\n最近在做……',
      hintMaxLines: 3,
      hintStyle: const TextStyle(color: Color(0xff74767b), height: 2.05),
      isCollapsed: true,
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: EdgeInsets.zero,
    ),
    contextMenuBuilder: (context, editable) {
      final sel = editable.textEditingValue.selection;
      final anchors = editable.contextMenuAnchors;
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: anchors,
        buttonItems: [
          ...editable.contextMenuButtonItems,
          if (sel.isValid && !sel.isCollapsed)
            for (final expiry in [false, true])
              ContextMenuButtonItem(
                label: expiry ? '有效期' : '适用范围',
                onPressed: () {
                  editable.hideToolbar();
                  _adjust(sel.start, sel.end, expiry, anchors.primaryAnchor);
                },
              ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _focus,
    builder: (ctx, _) {
      final n = _count, tablet = PiPageLayout(context).tablet;
      final over = n > MemoryDocument.limit;
      final count = n >= 1000
          ? '${n ~/ 1000},${(n % 1000).toString().padLeft(3, '0')}'
          : '$n';
      final local =
          _doc?.lines.any(
            (line) =>
                line['scope'] == 'local' &&
                line['layout'] != true &&
                line['content'] != '' &&
                !_MemoryText.headings.contains(line['content']),
          ) ??
          false;
      return PopScope(
        canPop: _allowPop || !_dirty && _writing == null && !_changing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: Scaffold(
          backgroundColor: settingsGround,
          appBar: settingsBar(
            context,
            '记忆系统',
            actions: [
              if (_focus.hasFocus)
                TextFieldTapRegion(
                  child: TextButton(
                    onPressed: () async {
                      _focus.unfocus();
                      await _save();
                    },
                    style: TextButton.styleFrom(foregroundColor: piPageInk),
                    child: const Text('完成', style: TextStyle(fontSize: 16)),
                  ),
                )
              else if (_store != null)
                Builder(
                  builder: (ctx) => IconButton(
                    tooltip: '记忆选项',
                    onPressed: _changing ? null : () => _options(ctx),
                    icon: const Icon(PhosphorIconsRegular.dotsThree, size: 26),
                  ),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    tablet ? 32 : 16,
                    6,
                    tablet ? 32 : 16,
                    16,
                  ),
                  child: Column(
                    children: [
                      if (_store != null)
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(17),
                              border: Border.all(
                                color: over
                                    ? piPageRed
                                    : _focus.hasFocus
                                    ? const Color(0xffa1a5ac)
                                    : settingsEdge,
                              ),
                            ),
                            padding: EdgeInsets.fromLTRB(
                              tablet ? 26 : 20,
                              tablet ? 26 : 18,
                              tablet ? 26 : 20,
                              12,
                            ),
                            child: Column(
                              children: [
                                Expanded(child: _field(tablet)),
                                const SizedBox(height: 10),
                                DefaultTextStyle.merge(
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: over ? piPageRed : settingsMuted,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          over
                                              ? '超出 ${n - MemoryDocument.limit} 字，缩短后可保存'
                                              : _writing != null
                                              ? '保存中…'
                                              : _dirty
                                              ? '未保存'
                                              : '',
                                        ),
                                      ),
                                      Text('$count / 2,000'),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (local &&
                          !_dirty &&
                          _error == null &&
                          !_focus.hasFocus)
                        const Padding(
                          padding: EdgeInsets.only(top: 10),
                          child: Text(
                            '部分段落仅保存在本机。选中文字可设置适用范围。',
                            style: TextStyle(
                              fontSize: 13,
                              color: settingsMuted,
                            ),
                          ),
                        ),
                      if (_error != null) ...[
                        Semantics(liveRegion: true, child: Text(_error!)),
                        TextButton(
                          onPressed: () => _store == null
                              ? _load()
                              : _conflict
                              ? _leave(reload: true)
                              : _save(),
                          child: Text(
                            _store == null || _conflict ? '重新读取' : '重试',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MemoryText extends TextEditingController {
  static const headings = {'关于我', '交流偏好', '学习与工作', '读书笔记', '其他'};
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (value.isComposingRangeValid || !text.contains('\n')) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(
      style: style,
      children: [
        for (final (index, line) in text.split('\n').indexed)
          TextSpan(
            text: '${index == 0 ? '' : '\n'}$line',
            style: headings.contains(line)
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
          ),
      ],
    );
  }
}
