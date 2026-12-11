import 'dart:async';

import 'package:flutter/material.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/agent_memory_store.dart';
import '../widgets/login_input_focus.dart';

class AgentMemoryPage extends StatefulWidget {
  const AgentMemoryPage({super.key, this.store});
  final AgentMemoryStore? store;

  @override
  State<AgentMemoryPage> createState() => _AgentMemoryPageState();
}

class _AgentMemoryPageState extends State<AgentMemoryPage> {
  AgentMemoryStore? _store;
  MemorySettings _settings = (capture: false, recall: false);
  List<AgentMemoryEntry> _entries = [];
  String? _error;
  int _revision = 0;
  bool _busy = false;
  DialogRoute<dynamic>? _dialog;
  Timer? _expiryTimer;

  @override
  void initState() {
    super.initState();
    CapabilityCloudSync.instance.emailSessionRevision.addListener(
      _accountChanged,
    );
    _load();
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    CapabilityCloudSync.instance.emailSessionRevision.removeListener(
      _accountChanged,
    );
    super.dispose();
  }

  void _accountChanged() {
    _expiryTimer?.cancel();
    final dialog = _dialog;
    if (dialog != null && dialog.isActive) {
      dialog.navigator?.removeRoute(dialog);
    }
    setState(() {
      _store = null;
      _settings = (capture: false, recall: false);
      _entries = [];
      _busy = false;
    });
    _load();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    try {
      final store = widget.store ?? await AgentMemoryStore.current();
      if (store == null) throw StateError('请先登录 π');
      if (widget.store == null &&
          await CapabilityCloudSync.instance.signedInAccountId != store.owner) {
        throw StateError('账号已变化');
      }
      final settings = await store.settings();
      final entries = await store.entries();
      store.checkActive();
      if (!mounted || revision != _revision) return;
      _expiryTimer?.cancel();
      final expiries = entries.map((entry) => entry.expires).nonNulls.toList()
        ..sort();
      if (expiries.isNotEmpty) {
        final remaining = expiries.first.difference(store.clock());
        _expiryTimer = Timer(
          remaining.compareTo(const Duration(days: 1)) > 0
              ? const Duration(days: 1)
              : remaining,
          _load,
        );
      }
      setState(() {
        _store = store;
        _settings = settings;
        _entries = entries;
        _error = null;
      });
    } on Object {
      if (mounted && revision == _revision) {
        setState(() {
          _error = '暂时无法读取当前账号的本机记忆';
        });
      }
    }
  }

  Future<void> _change(Future<void> Function(AgentMemoryStore) change) async {
    final store = _store;
    if (store == null || _busy) return;
    setState(() => _busy = true);
    try {
      await change(store);
    } on Object catch (error) {
      if (mounted && identical(_store, store)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FormatException ? error.message : '无法保存变更，请重试',
            ),
          ),
        );
      }
    } finally {
      if (mounted && identical(_store, store)) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  Future<T?> _showEditorDialog<T>(WidgetBuilder builder) async {
    final route = DialogRoute<T>(context: context, builder: builder);
    _dialog = route;
    try {
      return await Navigator.of(context, rootNavigator: true).push(route);
    } finally {
      if (identical(route, _dialog)) _dialog = null;
    }
  }

  Future<void> _edit([AgentMemoryEntry? entry]) async {
    final store = _store;
    final draft = await _showEditorDialog<_MemoryDraft>(
      (_) => _MemoryEditor(entry),
    );
    if (draft == null || !mounted || !identical(store, _store)) return;
    await _change(
      (s) => s.save(
        draft.content,
        draft.kind,
        existing: entry,
        expires: draft.expires,
      ),
    );
  }

  Future<void> _forget([AgentMemoryEntry? entry]) async {
    final store = _store;
    final yes = await _showEditorDialog<bool>(
      (context) => AlertDialog(
        title: Text(entry == null ? '忘记全部记忆？' : '忘记这条记忆？'),
        content: const Text('删除后，后续请求将停止使用这些记忆。原有聊天内容可在对应对话中管理。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('忘记'),
          ),
        ],
      ),
    );
    if (yes == true && mounted && identical(store, _store)) {
      await _change((s) => entry == null ? s.clear() : s.forget(entry));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('本机记忆'),
      actions: [
        IconButton(
          tooltip: '添加记忆',
          onPressed: _store == null || _busy ? null : () => _edit(),
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        SwitchListTile(
          title: const Text('自动提取记忆'),
          subtitle: const Text(
            '从你发送的简短陈述识别称呼、语言、表达偏好和项目进展。说“请记住……”可主动保存，用“请记住本项目……”或“请记住本次对话……”可限定使用范围。',
          ),
          value: _settings.capture,
          onChanged: _store == null || _busy
              ? null
              : (value) => _change((s) => s.configure(capture: value)),
        ),
        SwitchListTile(
          title: const Text('在远程对话中使用'),
          subtitle: const Text(
            '开启后，普通对话每次最多向模型发送三条相关记忆。个人记忆可跨对话使用，项目和会话记忆仅在原范围使用。',
          ),
          value: _settings.recall,
          onChanged: _store == null || _busy
              ? null
              : (value) => _change((s) => s.configure(recall: value)),
        ),
        const Divider(),
        if (_error != null)
          ListTile(
            title: Text(_error!),
            trailing: TextButton(onPressed: _load, child: const Text('重试')),
          )
        else if (_store != null && _entries.isEmpty)
          const ListTile(
            title: Text('还没有保存的记忆'),
            subtitle: Text('可使用右上角的添加按钮保存第一条个人记忆。'),
          ),
        for (final entry in _entries)
          ListTile(
            title: Text(entry.content),
            subtitle: Text(_details(entry)),
            onTap: _busy ? null : () => _edit(entry),
            trailing: IconButton(
              tooltip: '忘记这条记忆',
              onPressed: _busy ? null : () => _forget(entry),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        if (_entries.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _busy ? null : () => _forget(),
              child: const Text('忘记全部记忆'),
            ),
          ),
      ],
    ),
  );

  String _details(AgentMemoryEntry entry) {
    final scope = entry.scope == 'account'
        ? '个人'
        : entry.scope.startsWith('project:')
        ? '项目 ${entry.scope.split(':').last}'
        : '会话 ${entry.scope.substring(8)}';
    final origin = switch (entry.origin) {
      'automatic' => '自动提取',
      'explicit' => '对话中主动保存',
      _ => '手动编辑',
    };
    final source = entry.row['source_chat'] as String;
    final expiry = entry.expires;
    final updated = DateTime.fromMillisecondsSinceEpoch(
      entry.row['updated_at'] as int,
    );
    return [
      '${entry.kind.label} · $scope · $origin',
      if (source.isNotEmpty) '来源会话 $source · 消息 ${entry.row['source_message']}',
      '更新于 ${_date(updated)} · ${expiry == null ? '长期有效' : '${_date(expiry)} 到期'}',
    ].join('\n');
  }
}

String _date(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

typedef _MemoryDraft = ({
  String content,
  AgentMemoryKind kind,
  DateTime? expires,
});

class _MemoryEditor extends StatefulWidget {
  const _MemoryEditor(this.entry);
  final AgentMemoryEntry? entry;
  @override
  State<_MemoryEditor> createState() => _MemoryEditorState();
}

class _MemoryEditorState extends State<_MemoryEditor>
    with WidgetsBindingObserver, LoginInputFocus<_MemoryEditor> {
  late final _text = TextEditingController(text: widget.entry?.content);
  final _focus = FocusNode();
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_focus, _text),
  ];
  late var _kind = widget.entry?.kind ?? AgentMemoryKind.profile;
  late DateTime? _expires = widget.entry?.expires;
  String? _error;

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.entry == null ? '添加个人记忆' : '编辑记忆'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _text,
            focusNode: _focus,
            maxLength: 160,
            decoration: InputDecoration(labelText: '记忆内容', errorText: _error),
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          DropdownButtonFormField<AgentMemoryKind>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: '类型'),
            items: [
              for (final kind in AgentMemoryKind.values)
                DropdownMenuItem(value: kind, child: Text(kind.label)),
            ],
            onChanged: (kind) {
              if (kind != null) setState(() => _kind = kind);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('有效期'),
            subtitle: Text(_expires == null ? '长期有效' : _date(_expires!)),
            trailing: _expires == null
                ? null
                : IconButton(
                    tooltip: '设为长期有效',
                    onPressed: () => setState(() => _expires = null),
                    icon: const Icon(Icons.clear),
                  ),
            onTap: () async {
              final now = DateUtils.dateOnly(DateTime.now());
              final date = await showDatePicker(
                context: context,
                initialDate: _expires?.isAfter(now) == true
                    ? _expires
                    : now.add(const Duration(days: 30)),
                firstDate: now,
                lastDate: DateTime(now.year + 100),
              );
              if (date != null && mounted) {
                setState(
                  () => _expires = DateTime(
                    date.year,
                    date.month,
                    date.day,
                    23,
                    59,
                    59,
                    999,
                  ),
                );
              }
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final content = _text.text.trim();
          if (content.isEmpty || AgentMemoryStore.sensitive(content)) {
            setState(
              () =>
                  _error = content.isEmpty ? '请输入记忆内容' : '请移除账号凭据、联系方式或敏感个人信息',
            );
            return;
          }
          Navigator.pop(context, (
            content: content,
            kind: _kind,
            expires: _expires,
          ));
        },
        child: const Text('保存'),
      ),
    ],
  );
}
