import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:yaml/yaml.dart';

import '../data/capability_cloud_sync.dart';
import '../data/capability_models.dart';
import '../data/capability_store.dart';
import '../../../widgets/app_toast.dart';
import 'market_authoring_ui.dart';
import 'market_ui.dart';
import 'skill_presentation.dart';

enum ExtensionCreationResult { draftSaved, published }

enum _DraftFeedback {
  none,
  saving,
  saved,
  syncing,
  pending,
  conflict,
  deleted,
  saveFailed,
}

/// Bridge used by the creation shell to own the embedded import action.
/// The import form still owns validation and network work; the shell owns
/// where the action is presented.
class MarketImportController {
  Future<void> Function()? read;
  Future<void> Function()? pick;
  VoidCallback? invalidateSource;
  bool ready = false;
  bool busy = false;
  bool attempted = false;
  bool hasSource = false;
  VoidCallback? onChanged;

  Future<void> run() async => await read?.call();

  void sync({bool? ready, bool? busy, bool? attempted}) {
    if (ready != null) this.ready = ready;
    if (busy != null) this.busy = busy;
    if (attempted != null) this.attempted = attempted;
    onChanged?.call();
  }
}

/// Called only after the server has checked these exact bytes and archive root.
CapabilityDraft skillDraftFromUpload({
  required String fileName,
  required List<int> bytes,
  required String root,
  required Map<String, dynamic> policy,
}) {
  final files = <String, String>{};
  String content;
  if (fileName.toLowerCase().endsWith('.md')) {
    content = utf8.decode(bytes);
  } else {
    final lower = fileName.toLowerCase();
    final archive = lower.endsWith('.tgz') || lower.endsWith('.tar.gz')
        ? TarDecoder().decodeBytes(
            GZipDecoder().decodeBytes(bytes, verify: true),
            verify: true,
          )
        : ZipDecoder().decodeBytes(bytes, verify: true);
    final prefix = root.isEmpty || root == '.'
        ? ''
        : '${root.replaceAll(RegExp(r'/+$'), '')}/';
    var total = 0;
    final maxFiles = (policy['max_files'] as num).toInt();
    final maxFile = (policy['max_file_bytes'] as num).toInt();
    final maxTotal = (policy['max_expanded_bytes'] as num).toInt();
    for (final file in archive.files) {
      if (!file.name.startsWith(prefix)) continue;
      if (file.isSymbolicLink) throw const FormatException('技能包不能包含链接文件');
      if (!file.isFile) continue;
      final path = file.name.substring(prefix.length);
      if (path.isEmpty ||
          path.startsWith('/') ||
          RegExp(r'[\\:\x00-\x1f]').hasMatch(path) ||
          path.split('/').any((p) => p.isEmpty || p == '.' || p == '..'))
        throw const FormatException('技能包包含不安全的路径');
      total += file.size;
      if (file.size > maxFile ||
          total > maxTotal ||
          files.length >= maxFiles ||
          files.containsKey(path))
        throw const FormatException('技能包超过文件限制或包含重复路径');
      final data = file.readBytes();
      if (data == null || data.length != file.size)
        throw const FormatException('技能包文件内容不完整');
      files[path] = base64Encode(data);
    }
    final main = files.remove('SKILL.md');
    if (main == null) throw const FormatException('所选技能没有 SKILL.md');
    content = utf8.decode(base64Decode(main));
  }
  final match = RegExp(
    r'^---\s*\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)',
  ).firstMatch(content);
  if (match == null) throw const FormatException('SKILL.md 缺少 YAML 信息');
  final metadata = loadYaml(match.group(1)!);
  if (metadata is! Map ||
      metadata['name'] is! String ||
      metadata['description'] is! String)
    throw const FormatException('技能缺少名称或描述');
  return CapabilityDraft(
    id: CapabilityStore.instance.newDraftId(),
    name: metadata['name'] as String,
    description: metadata['description'] as String,
    content: content,
    files: files,
    updatedAt: DateTime.now(),
  );
}

/// Account-scoped authoring with local drafts and checked content imports.
class MarketSkillEditor extends StatefulWidget {
  const MarketSkillEditor({
    this.draft,
    this.record,
    this.kind = CapabilityKind.skill,
    this.contentBuilder,
    this.importController,
    this.cloud,
    this.openMcp,
    this.openPreview,
    super.key,
  });

  final CapabilityKind kind;
  final CapabilityDraft? draft;
  final CapabilityRecord? record;
  final CapabilityCloudSync? cloud;
  final VoidCallback? openMcp;
  final Future<bool?> Function(BuildContext, CapabilityDraft)? openPreview;
  final Widget Function(
    BuildContext,
    Future<bool> Function(CapabilityDraft),
    ValueChanged<bool>,
  )?
  contentBuilder;
  final MarketImportController? importController;
  @override
  State<MarketSkillEditor> createState() => _MarketSkillEditorState();
}

class _MarketSkillEditorState extends State<MarketSkillEditor> {
  final _authoring = MarketAuthoringFields();
  MarketAuthoringTab _authoringTab = MarketAuthoringTab.content;
  bool _authoringMcpUrlEdited = false;
  bool _importBusy = false, _showPackageFileContents = false;
  bool get _locked => _busy || _testingMcp || _importBusy;
  final _mcpUrl = TextEditingController(), _mcpToken = TextEditingController();
  bool _testingMcp = false, _mcpDetected = false;
  String? _mcpResult,
      _mcpError,
      _mcpUrlError,
      _mcpTokenError,
      _privateConnectionId;
  final _body = TextEditingController(), _title = TextEditingController();
  Map<String, dynamic> _icon = {'icon_asset': 'file-text', 'icon_data': ''};
  CapabilityRecord? _record;
  _DraftFeedback _feedback = _DraftFeedback.none;
  bool get _draftConflict =>
      _feedback == _DraftFeedback.conflict ||
      _feedback == _DraftFeedback.deleted;
  bool get _syncFailed => _draftConflict || _feedback == _DraftFeedback.pending;
  bool _savedInSession = false;
  int _syncGeneration = 0;
  Future<void> _syncWork = Future<void>.value();
  String? _syncHint;
  final _store = CapabilityStore.instance;
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  final _scaffold = GlobalKey<ScaffoldState>();
  late CapabilityDraft _base;
  bool get _isPlugin => _base.kind == CapabilityKind.plugin;
  String get _kindLabel => _isPlugin ? '插件' : '技能';
  String get _defaultIcon => _isPlugin ? 'plugs' : 'file-text';
  late String _mainFile;

  String _resolveMainFile() {
    if (!_isPlugin) return 'SKILL.md';
    const paths = [
      'plugin.json',
      '.claude-plugin/plugin.json',
      '.codex-plugin/plugin.json',
    ];
    final manifest = _base.importSource['manifest_path'];
    if (manifest is String &&
        paths.contains(manifest) &&
        _files.containsKey(manifest)) {
      return manifest;
    }
    if (_base.content.isNotEmpty) {
      final encoded = base64Encode(utf8.encode(_base.content));
      for (final path in paths) {
        if (_files[path] == encoded) return path;
      }
    }
    return paths.firstWhere(_files.containsKey, orElse: () => 'plugin.json');
  }
  final Map<String, String> _files = {};
  String _active = 'SKILL.md';
  bool _dirty = false, _busy = false, _allowPop = false, _ready = false;
  String? _error;
  static const _maxFiles = 128,
      _maxFileBytes = 2 * 1024 * 1024,
      _maxTotalBytes = 2 * 1024 * 1024;
  static final _frontmatter = RegExp(
    r'^---\s*\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)',
  );
  @override
  void initState() {
    super.initState();
    widget.importController?.onChanged = () {
      if (mounted) setState(() {});
    };
    widget.importController?.invalidateSource = () {
      if (mounted)
        setState(() {
          _dirty = true;
          _error = null;
        });
    };
    final record = widget.record;
    _record = record;
    _base =
        widget.draft ??
        CapabilityDraft(
          id: _store.newDraftId(),
          kind: record?.kind ?? widget.kind,
          name: record?.name ?? '',
          description: record?.description ?? '',
          content: record?.currentVersion?.content ?? '',
          files: record?.currentVersion?.files ?? {},
          targetCapabilityId: record?.id,
          cloudOwnerEmail: record?.localOwnerEmail,
          presentation: record?.presentation ?? const {},
          updatedAt: DateTime.now(),
        );
    _applyDraft(_base);
    widget.importController?.ready =
        _base.content.trim().isNotEmpty || _base.files.isNotEmpty;
    for (final controller in [_body, _title, ..._authoring.controllers]) {
      controller.addListener(_changed);
    }
    unawaited(
      _restoreDraft().catchError((Object _) {
        if (mounted && !_dirty) {
          setState(() => _error = '暂时无法读取本机草稿。');
        }
      }),
    );
  }

  void _applyDraft(CapabilityDraft draft) {
    _ready = false;
    _base = draft;
    _title.text = _base.presentation['title']?.toString() ?? _base.name;
    _icon = {
      'icon_asset': _base.presentation['icon_asset'] ?? _defaultIcon,
      'icon_data': _base.presentation['icon_data'] ?? '',
      if (_base.presentation['asset_path'] != null)
        'asset_path': _base.presentation['asset_path'],
    };
    _files
      ..clear()
      ..addAll(_base.files);
    _mainFile = _resolveMainFile();
    _active = _mainFile;
    final source = _record?.source ?? const <String, dynamic>{};
    _authoring.restore(
      _base.presentation,
      description: _base.description,
      initialDeveloper: source['author']?.toString() ?? '',
      initialVersion:
          source['package_version']?.toString() ??
          _record?.currentVersion?.number.toString() ??
          '',
      initialSource: switch (_base.importSource['type']) {
        'github' => 'GitHub',
        'document' => '本地文件',
        'archive' => '本地压缩包',
        _ => source['source_url'] != null ? 'GitHub' : '',
      },
      initialWebsite: source['homepage']?.toString() ?? '',
    );
    final storedMain = _files[_mainFile];
    final text = _base.content.isEmpty && storedMain != null
        ? utf8.decode(base64Decode(storedMain))
        : _base.content;
    _files[_mainFile] = base64Encode(utf8.encode(text));
    _body.text = text;
    if (_isPlugin) _restoreMcpFields();
    _ready = true;
  }

  Future<void> _restoreDraft() async {
    final owner = await _cloud.signedInAccountId;
    if (!mounted) return;
    if (_base.cloudOwnerEmail != null && _base.cloudOwnerEmail != owner) {
      setState(() => _error = '这份草稿属于其他账号，请切换到原账号');
      return;
    }
    final candidates = await _store.authoringDrafts(owner);
    if (!mounted || _dirty) return;
    final saved = widget.record != null
        ? null
        : candidates
              .where(
                (d) =>
                    d.kind == _base.kind &&
                    d.creationMode == _base.creationMode &&
                    d.id == _base.id,
              )
              .firstOrNull;
    setState(() {
      _applyDraft((saved ?? _base).copyWith(cloudOwnerEmail: owner));
      if (saved != null)
        _feedback = switch (saved.syncIssue) {
          DraftSyncIssue.conflict => _DraftFeedback.conflict,
          DraftSyncIssue.deleted => _DraftFeedback.deleted,
          DraftSyncIssue.network => _DraftFeedback.pending,
          DraftSyncIssue.none =>
            saved.lastSyncedHash == skillDraftFingerprint(saved)
                ? _DraftFeedback.saved
                : _DraftFeedback.pending,
        };
    });
    widget.importController?.sync(
      ready: _base.content.trim().isNotEmpty || _base.files.isNotEmpty,
    );
    final token = await _store.draftMcpToken(_base, url: _mcpUrl.text.trim());
    if (mounted && !_dirty && token != null) _mcpToken.text = token;
  }

  String get _identifier {
    final name = _base.name;
    if (name.length <= 64 &&
        RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(name)) {
      return name;
    }
    final seed = _base.id.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return 'skill-${seed.substring(0, seed.length.clamp(0, 32).toInt())}';
  }

  Map<String, dynamic> get _presentation => {
    ..._base.presentation,
    ..._icon,
    'title': _title.text.trim(),
    ..._authoring.presentation,
  };

  void _changed() {
    if (_ready && mounted) setState(() => _dirty = true);
  }

  @override
  void dispose() {
    widget.importController?.onChanged = null;
    widget.importController?.invalidateSource = null;
    _mcpUrl.dispose();
    _mcpToken.clear();
    _mcpToken.dispose();
    _body.dispose();
    _title.dispose();
    _authoring.dispose();
    super.dispose();
  }

  void _flush() {
    if (_textFile(_active))
      _files[_active] = base64Encode(utf8.encode(_body.text));
  }

  bool _textFile(String path) => RegExp(
    r'\.(md|txt|json|ya?ml|py|js|ts|csv|html|css|xml|sh)$',
    caseSensitive: false,
  ).hasMatch(path);
  bool _safePath(String name) =>
      name.isNotEmpty &&
      name.length <= 240 &&
      !name.startsWith('/') &&
      !name.endsWith('/') &&
      !RegExp(r'[\\:\x00-\x1f]').hasMatch(name) &&
      name
          .split('/')
          .every((part) => part.isNotEmpty && part != '.' && part != '..');
  String? get _validation {
    if (_title.text.trim().isEmpty || _title.text.length > 128) {
      return '填写 1–128 字符的展示名称，可以使用中文。';
    }
    final feedback = _validateDisplay();
    if (feedback != null) return feedback;
    if (_isPlugin) {
      try {
        final content = _active == _mainFile
            ? _body.text
            : utf8.decode(base64Decode(_files[_mainFile]!));
        if (jsonDecode(content) is! Map) return '插件清单必须是 JSON 对象。';
      } catch (_) {
        return '请修正插件清单的 JSON 格式，草稿内容已保留。';
      }
      return null;
    }
    try {
      _readSkillHeader(_currentSkill);
    } on FormatException catch (error) {
      return error.message;
    }
    return utf8.encode(_currentSkill).length > _maxFileBytes
        ? '单个文件不能超过 2 MB。'
        : null;
  }

  CapabilityDraft _snapshot() {
    if (!_hasAuthoringContent && widget.importController != null) {
      return _base.copyWith(
        presentation: _presentation,
        updatedAt: DateTime.now(),
      );
    }
    _flush();
    if (_authoringMcpUrlEdited) _writeMcpDeclaration();
    _checkIncoming({});
    final content = _isPlugin
        ? utf8.decode(base64Decode(_files[_mainFile]!))
        : _currentSkill;
    Map metadata = const {};
    try {
      final parsed = _isPlugin
          ? jsonDecode(content)
          : _readSkillHeader(content);
      if (parsed is Map) metadata = parsed;
    } on FormatException {
      // Keep unfinished source in the private draft.
    }
    final files = Map<String, String>.from(_files);
    if (!_isPlugin) files.remove('SKILL.md');
    return _base.copyWith(
      name: metadata['name']?.toString() ?? _identifier,
      description: metadata['description']?.toString() ?? _base.description,
      content: content,
      files: files,
      updatedAt: DateTime.now(),
      presentation: _presentation,
    );
  }

  Future<void> _save() async {
    await _persistDraft(sync: true);
  }

  Future<bool> _persistDraft({
    bool sync = false,
    bool waitForSync = false,
  }) async {
    if (_busy) return false;
    final displayError = _validateDisplay(privateDraft: true);
    if (displayError != null) {
      setState(() {
        _error = displayError;
        if (_authoring.informationError != null) {
          _authoringTab = MarketAuthoringTab.information;
        } else if (_authoring.examplesError != null) {
          _authoringTab = MarketAuthoringTab.examples;
        }
      });
      return false;
    }
    setState(() {
      _busy = true;
      _error = null;
      _feedback = _DraftFeedback.saving;
    });
    try {
      final owner = await _cloud.signedInAccountId;
      if (_base.cloudOwnerEmail != null && _base.cloudOwnerEmail != owner) {
        if (mounted) {
          setState(() {
            _error = '这份草稿属于其他账号，请切换到原账号';
            _feedback = _DraftFeedback.none;
          });
        }
        return false;
      }
      if (!mounted) return false;
      _base = _snapshot().copyWith(cloudOwnerEmail: owner);
      if (_mcpToken.text.trim().isNotEmpty) {
        await _store.saveDraftMcpToken(
          _base,
          _mcpToken.text.trim(),
          url: _mcpUrl.text.trim(),
        );
      }
      await _store.saveAuthoringDraft(_base);
      if (!mounted) return true;
      setState(() {
        _dirty = false;
        _savedInSession = true;
        _feedback = _DraftFeedback.saved;
      });
      if (sync && (!_cloud.keepsLearningDataLocally || waitForSync)) {
        final operation = _syncSavedDraft();
        if (waitForSync) return await operation;
        unawaited(operation);
      }
      return true;
    } catch (error) {
      if (mounted) setState(() => _feedback = _DraftFeedback.saveFailed);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _syncSavedDraft() {
    final sent = _base;
    final session = _cloud.emailSessionRevision.value;
    final url = _mcpUrl.text.trim();
    final bearerToken = _mcpToken.text.trim();
    final name = _title.text.trim();
    final icon = Map<String, dynamic>.from(_icon);
    final generation = ++_syncGeneration;
    if (mounted) setState(() => _feedback = _DraftFeedback.syncing);
    Future<void> checkAccount() async {
      final activeOwner = await _cloud.signedInAccountId;
      if (activeOwner == null ||
          activeOwner != sent.cloudOwnerEmail ||
          _cloud.emailSessionRevision.value != session) {
        throw StateError('请登录原账号后再同步');
      }
    }

    final operation = _syncWork.then((_) async {
      try {
        await checkAccount();
        if (url.isNotEmpty) {
          final connections = await _cloud.listMcpConnections();
          final existing = connections
              .where((c) => c.url == url && c.catalogId == null)
              .firstOrNull;
          if (existing == null || bearerToken.isNotEmpty) {
            await checkAccount();
            final connection = await _cloud.saveMcpConnection(
              id: existing?.id,
              name: name.isEmpty ? Uri.parse(url).host : name,
              url: url,
              bearerToken: bearerToken.isEmpty ? null : bearerToken,
              icon: icon,
            );
            if (mounted && _mcpUrl.text.trim() == url)
              _privateConnectionId = connection.id;
          }
          if (bearerToken.isNotEmpty &&
              await _store.draftMcpToken(sent, url: url) == bearerToken) {
            await _store.clearDraftMcpToken(sent);
          }
          if (mounted && _mcpToken.text.trim() == bearerToken)
            _mcpToken.clear();
        }
        await checkAccount();
        final saved = await _cloud.syncAuthoringDraft(sent);
        final clean = saved.lastSyncedHash == skillDraftFingerprint(saved);
        if (mounted && generation == _syncGeneration)
          setState(() {
            _base = _base.copyWith(
              cloudRevision: saved.cloudRevision,
              lastSyncedHash: saved.lastSyncedHash,
              syncIssue: saved.syncIssue,
            );
            _feedback = clean ? _DraftFeedback.saved : _DraftFeedback.pending;
            _syncHint = null;
          });
        return clean;
      } catch (error) {
        if (session != _cloud.emailSessionRevision.value) return false;
        final issue = error is SkillDraftConflict
            ? error.deleted
                  ? DraftSyncIssue.deleted
                  : DraftSyncIssue.conflict
            : DraftSyncIssue.network;
        try {
          await _store.markDraftSyncIssue(sent, issue);
        } catch (_) {
          // The saved content is retained even if the sync-status write fails.
        }
        if (mounted && generation == _syncGeneration)
          setState(() {
            _feedback = switch (issue) {
              DraftSyncIssue.conflict => _DraftFeedback.conflict,
              DraftSyncIssue.deleted => _DraftFeedback.deleted,
              _ => _DraftFeedback.pending,
            };
            _syncHint = error.toString().contains('登录') ? '请登录个人账号后再同步。' : null;
          });
        return false;
      }
    });
    _syncWork = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation;
  }

  Future<bool> _applyIncoming(CapabilityDraft incoming) async {
    final imported = incoming;
    if (!mounted) return false;
    if (imported.kind != _base.kind) {
      AppToast.show(context, '请选择${_kindLabel}文件，当前草稿已保留');
      return false;
    }
    final hasImportedIcon =
        (imported.presentation['icon_data'] as String?)?.isNotEmpty == true ||
        (imported.presentation['icon_asset'] != null &&
            imported.presentation['icon_asset'] != _defaultIcon);
    if (_base.content.trim().isNotEmpty ||
        _base.files.isNotEmpty ||
        _title.text.trim().isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => MarketDialog(
          title: '替换当前${_kindLabel}内容？',
          children: [
            Text(
              hasImportedIcon
                  ? '导入会替换名称、图标、简介和${_kindLabel}文件。详细介绍和介绍图片会保留。'
                  : '导入会替换名称、简介和${_kindLabel}文件。已有图标、详细介绍和介绍图片会保留。',
            ),
          ],
          actions: [
            marketDialogButton('取消', () => Navigator.pop(ctx, false)),
            marketDialogButton(
              '确认替换',
              () => Navigator.pop(ctx, true),
              primary: true,
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return false;
    }
    final current = _presentation;
    setState(() {
      _applyDraft(
        _base.copyWith(
          name: imported.name,
          description: imported.description,
          content: imported.content,
          files: imported.files,
          importSource: imported.importSource,
          presentation: {
            ...current,
            ...imported.presentation,
            if (_authoring.introduction.text.isNotEmpty)
              'introduction': current['introduction'],
            if (hasImportedIcon) ...{
              'icon_asset': imported.presentation['icon_asset'] ?? _defaultIcon,
              'icon_data': imported.presentation['icon_data'] ?? '',
              'asset_path': null,
            } else ..._icon,
            'title': imported.presentation['title'] ?? imported.name,
            'short_description':
                imported.presentation['short_description'] ??
                imported.description,
          },
        ),
      );
      _dirty = true;
      _error = null;
    });
    widget.importController?.sync(ready: true);
    return true;
  }

  Future<void> _changeIcon() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final icon = await chooseSkillIcon(
      context,
      _icon,
      defaultAsset: _defaultIcon,
    );
    if (icon != null && mounted)
      setState(() {
        _icon = {...icon, 'asset_path': null};
        _dirty = true;
      });
  }

  Future<void> _retrySync() async {
    if (_feedback == _DraftFeedback.syncing || _busy) return;
    await _syncSavedDraft();
  }

  Future<void> _leave() async {
    if (_locked) return;
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_dirty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => MarketDialog(
          title: '有未保存修改',
          onClose: () => Navigator.pop(ctx, 'discard'),
          actions: [
            marketDialogButton('继续编辑', () => Navigator.pop(ctx, 'continue')),
            marketDialogButton(
              '保存后退出',
              () => Navigator.pop(ctx, 'save'),
              primary: true,
            ),
          ],
          children: const [Text('保存后可以稍后继续编辑。')],
        ),
      );
      if (!mounted || choice == null || choice == 'continue') return;
      if (choice == 'save' && !await _persistDraft(sync: true)) return;
      if (!mounted) return;
    }
    setState(() => _allowPop = true);
    Navigator.pop(
      context,
      _savedInSession ? ExtensionCreationResult.draftSaved : null,
    );
  }

  Future<void> _saveConflictCopy() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final current = _snapshot();
      final original = (await _store.authoringDrafts(
        _base.cloudOwnerEmail,
      )).where((draft) => draft.id == _base.id).firstOrNull;
      final copy = CapabilityDraft(
        id: _store.newDraftId(),
        kind: current.kind,
        name: current.name,
        description: current.description,
        content: current.content,
        files: current.files,
        creationMode: current.creationMode,
        importSource: current.importSource,
        presentation: current.presentation,
        cloudOwnerEmail: current.cloudOwnerEmail,
        updatedAt: DateTime.now(),
      );
      await _store.saveAuthoringDraft(copy);
      if (!mounted) return;
      setState(() {
        _applyDraft(copy);
        _record = null;
        _dirty = false;
        _feedback = _DraftFeedback.saved;
        _savedInSession = true;
        _error = null;
      });
      AppToast.show(context, '本机修改已另存为新草稿，云端原版本保留');
      unawaited(_syncSavedDraft());
      if (original != null) unawaited(_restoreOriginalAfterCopy(original));
    } catch (error) {
      if (mounted) setState(() => _error = '另存失败，编辑内容仍保留：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreOriginalAfterCopy(CapabilityDraft original) async {
    try {
      final remote = await _cloud.readAuthoringDraft(original.id);
      if (remote != null)
        await _store.applySyncedAuthoringDraft(original, remote);
    } catch (_) {
      // Keep the original conflict until the current cloud version can be read.
    }
  }

  Future<void> _processDraftSync() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => MarketDialog(
        title: _feedback == _DraftFeedback.deleted ? '云端草稿已删除' : '处理同步',
        children: const [Text('本机内容已保留。你可以另存为新草稿，或查看云端的当前版本。')],
        actions: [
          marketDialogButton('继续编辑', () => Navigator.pop(ctx)),
          if (_feedback != _DraftFeedback.deleted)
            marketDialogButton('查看云端版本', () => Navigator.pop(ctx, 'view')),
          marketDialogButton(
            '另存为新草稿',
            () => Navigator.pop(ctx, 'copy'),
            primary: true,
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'copy') {
      await _saveConflictCopy();
    } else if (action == 'view') {
      await _viewCloudDraft();
    }
  }

  Future<void> _viewCloudDraft() async {
    setState(() => _busy = true);
    try {
      final remote = await _cloud.readAuthoringDraft(_base.id);
      if (!mounted) return;
      if (remote == null) {
        setState(() => _feedback = _DraftFeedback.deleted);
        await _store.markDraftSyncIssue(_base, DraftSyncIssue.deleted);
        return;
      }
      if (remote.cloudOwnerEmail != _base.cloudOwnerEmail) {
        throw StateError('账号已变化，原草稿仍保留');
      }
      final use = await showDialog<bool>(
        context: context,
        builder: (ctx) => MarketDialog(
          title: '云端版本',
          children: [
            Text(
              remote.presentation['title']?.toString() ?? remote.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(remote.description),
            const SizedBox(height: 16),
            SizedBox(
              height: 220,
              child: SingleChildScrollView(
                child: SelectableText(remote.content),
              ),
            ),
          ],
          actions: [
            marketDialogButton('返回', () => Navigator.pop(ctx, false)),
            marketDialogButton(
              '使用云端版本',
              () => Navigator.pop(ctx, true),
              primary: true,
            ),
          ],
        ),
      );
      if (use != true || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => MarketDialog(
          title: '替换本机编辑内容？',
          children: const [
            Text('将使用刚查看的云端版本替换本机草稿和未保存修改。你也可以返回，先把本机内容另存为新草稿。'),
          ],
          actions: [
            marketDialogButton('返回', () => Navigator.pop(ctx, false)),
            marketDialogButton(
              '确认替换',
              () => Navigator.pop(ctx, true),
              primary: true,
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      // Verify the viewed snapshot is still current before replacing local edits.
      final latest = await _cloud.readAuthoringDraft(_base.id);
      if (latest == null ||
          skillDraftFingerprint(latest) != skillDraftFingerprint(remote)) {
        if (mounted) AppToast.show(context, '云端版本再次变化，请重新查看');
        return;
      }
      final replacement = latest.copyWith(
        creationMode: _base.creationMode,
        importSource: _base.importSource,
      );
      await _store.saveAuthoringDraft(replacement);
      if (mounted)
        setState(() {
          _applyDraft(replacement);
          _dirty = false;
          _feedback = _DraftFeedback.saved;
          _savedInSession = true;
        });
    } catch (_) {
      if (mounted) AppToast.show(context, '云端版本暂时无法读取，本机内容已保留');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _draftFeedbackBand() {
    if (_feedback == _DraftFeedback.none) return const SizedBox.shrink();
    var title = switch (_feedback) {
      _DraftFeedback.saving => '正在保存…',
      _DraftFeedback.saveFailed => '未保存成功',
      _DraftFeedback.saved => _dirty ? '有未保存修改' : '草稿已保存',
      _ => '草稿已保存在本机。',
    };
    var detail = switch (_feedback) {
      _DraftFeedback.saving => '正在保存这次修改。',
      _DraftFeedback.syncing => '正在同步，你可以继续编辑。',
      _DraftFeedback.conflict => '云端版本有变化，暂未同步。',
      _DraftFeedback.deleted => '云端草稿已删除，本机内容已保留。',
      _DraftFeedback.pending => _syncHint ?? '暂未同步，联网后可重试。',
      _DraftFeedback.saveFailed => '当前修改仍保留在编辑器中，请重试。',
      _ => _dirty ? '最近修改尚未保存。' : '已同步，可稍后继续编辑。',
    };
    if (_dirty &&
        _feedback != _DraftFeedback.saved &&
        _feedback != _DraftFeedback.saving &&
        _feedback != _DraftFeedback.saveFailed) {
      title = '有未保存修改';
      detail = '最近修改尚未保存。$detail';
    }
    final action = switch (_feedback) {
      _DraftFeedback.conflict || _DraftFeedback.deleted => '处理同步',
      _DraftFeedback.pending => '重试同步',
      _DraftFeedback.saveFailed => '重试保存',
      _ => null,
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('draft-save-feedback'),
        color: const Color(0xFFF7F7F7),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: _feedback == _DraftFeedback.saveFailed
                          ? const Color(0xFFB3261E)
                          : marketInk,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    style: const TextStyle(
                      fontSize: 13,
                      color: marketMuted,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            if (action != null) ...[
              const SizedBox(width: 12),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF0069D9),
                  minimumSize: const Size(48, 48),
                ),
                onPressed: _busy
                    ? null
                    : _draftConflict
                    ? _processDraftSync
                    : _feedback == _DraftFeedback.saveFailed
                    ? _save
                    : _retrySync,
                child: Text(action),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _selectFile(String path, {bool drawer = false}) {
    _flush();
    _ready = false;
    setState(() {
      _active = path;
      _body.text = _textFile(path)
          ? utf8.decode(base64Decode(_files[path]!), allowMalformed: false)
          : '';
    });
    _ready = true;
    if (drawer) Navigator.pop(context);
  }

  Future<void> _newFile() async {
    final controller = TextEditingController();
    String? error;
    final path = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, update) => MarketDialog(
          title: '新建文本文件',
          children: [
            TextField(
              controller: controller,
              autofocus: false,
              decoration: InputDecoration(
                labelText: '文件名',
                hintText: '例如：references/notes.md',
                errorText: error,
              ),
            ),
          ],
          actions: [
            marketDialogButton('取消', () => Navigator.pop(ctx)),
            marketDialogButton('创建', () {
              final name = controller.text.trim();
              if (!_safePath(name) ||
                  !_textFile(name) ||
                  _files.containsKey(name) ||
                  _files.length >= _maxFiles) {
                update(() => error = '使用未占用的相对文本文件路径，最多 128 个文件。');
                return;
              }
              Navigator.pop(ctx, name);
            }, primary: true),
          ],
        ),
      ),
    );
    controller.dispose();
    if (path == null || !mounted) return;
    setState(() {
      _files[path] = '';
      _dirty = true;
    });
    _selectFile(path);
  }

  Future<void> _addFiles({bool directory = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final Map<String, List<int>> incoming = {};
      if (directory) {
        final path = await FilePicker.getDirectoryPath();
        if (path == null) return;
        final root = Directory(path).absolute.path;
        await for (final entity in Directory(
          root,
        ).list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.path
              .substring(root.length + 1)
              .replaceAll('\\', '/');
          if (!_safePath(name)) throw const FormatException('文件夹包含不安全的路径');
          final length = await entity.length();
          if (length > _maxFileBytes)
            throw const FormatException('单个附件不能超过 2 MB');
          incoming[name] = await entity.readAsBytes();
          _checkIncoming(incoming);
        }
      } else {
        final result = await FilePicker.pickFiles();
        if (result.isEmpty) return;
        for (final file in result) {
          final length = await file.length();
          if (!_safePath(file.name) || length == null || length > _maxFileBytes)
            throw const FormatException('附件路径无效或超过 2 MB');
          incoming[file.name] = await file.readAsBytes();
          _checkIncoming(incoming);
        }
      }
      if (incoming.isEmpty || !mounted) return;
      // The main file is edited in place; package replacement uses checked import.
      if (incoming.containsKey(_mainFile))
        throw FormatException('请在正文中编辑 $_mainFile，附件上传不会覆盖主文件');
      final duplicates = incoming.keys.where(_files.containsKey).toList();
      if (duplicates.isNotEmpty) {
        final overwrite = await showDialog<bool>(
          context: context,
          builder: (ctx) => MarketDialog(
            title: '替换同名附件？',
            children: [Text(duplicates.join('\n'))],
            actions: [
              marketDialogButton('取消', () => Navigator.pop(ctx)),
              marketDialogButton(
                '替换',
                () => Navigator.pop(ctx, true),
                primary: true,
              ),
            ],
          ),
        );
        if (overwrite != true) return;
      }
      if (!mounted) return;
      setState(() {
        for (final entry in incoming.entries)
          _files[entry.key] = base64Encode(entry.value);
        _dirty = true;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = '未添加文件：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _checkIncoming(Map<String, List<int>> incoming) {
    if ({..._files.keys, ...incoming.keys}.length > _maxFiles ||
        incoming.values.any((b) => b.length > _maxFileBytes))
      throw const FormatException('最多 128 个文件，单文件最多 2 MB');
    final total =
        incoming.values.fold<int>(0, (sum, bytes) => sum + bytes.length) +
        _files.entries
            .where((entry) => !incoming.containsKey(entry.key))
            .fold<int>(
              0,
              (sum, entry) => sum + base64Decode(entry.value).length,
            );
    if (total > _maxTotalBytes)
      throw const FormatException('技能附件总大小不能超过 10 MB');
    for (final entry in incoming.entries) {
      if (_textFile(entry.key)) utf8.decode(entry.value, allowMalformed: false);
    }
  }

  Widget _filePanel({bool drawer = false}) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                '文件',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
            PopupMenuButton<String>(
              position: PopupMenuPosition.under,
              offset: const Offset(0, 8),
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              tooltip: '添加文件',
              enabled: !_busy,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  border: Border.all(color: marketLine),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    marketIcon('paperclip', size: 18),
                    const SizedBox(width: 8),
                    const Text('上传'),
                  ],
                ),
              ),
              color: Colors.white,
              onSelected: (action) {
                if (drawer) Navigator.pop(context);
                switch (action) {
                  case 'new':
                    unawaited(_newFile());
                  case 'file':
                    unawaited(_addFiles());
                  case 'folder':
                    unawaited(_addFiles(directory: true));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'new', child: Text('新建文本文件')),
                const PopupMenuItem(value: 'file', child: Text('上传文件')),
                const PopupMenuItem(value: 'folder', child: Text('上传文件夹')),
              ],
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView(
          children: _files.keys
              .map(
                (path) => Container(
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: path == _active ? const Color(0xFFF0F0F0) : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: ListTile(
                          dense: true,
                          onTap: _busy
                              ? null
                              : () => _selectFile(path, drawer: drawer),
                          leading: marketIcon('file-text', size: 20),
                          title: Text(
                            path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (path != _mainFile)
                        IconButton(
                          tooltip: '删除 $path',
                          onPressed: _busy
                              ? null
                              : () {
                                  if (_active == path) _selectFile(_mainFile);
                                  setState(() {
                                    _files.remove(path);
                                    _dirty = true;
                                  });
                                },
                          icon: marketIcon('close', size: 15),
                        ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
      ),
      if (drawer) marketButton('返回编辑', () => Navigator.pop(context)),
    ],
  );
  void _restoreMcpFields() {
    _authoringMcpUrlEdited = false;
    _mcpUrl.clear();
    _mcpToken.clear();
    _privateConnectionId = null;
    _mcpResult = _mcpError = _mcpUrlError = _mcpTokenError = null;
    _mcpDetected = false;
    for (final path in ['.mcp.json', 'mcp.json', _mainFile]) {
      try {
        final encoded = _files[path];
        if (encoded == null) continue;
        final config = jsonDecode(utf8.decode(base64Decode(encoded)));
        final servers = config is Map
            ? config['mcpServers'] ?? config['servers']
            : null;
        if (servers is! Map) continue;
        for (final value in servers.values) {
          if (value is Map && value['url'] is String) {
            _mcpUrl.text = value['url'] as String;
            _mcpDetected = true;
            unawaited(_findPrivateConnection(_mcpUrl.text));
            return;
          }
        }
      } catch (_) {
        // Invalid imported files remain editable; publication validates the package.
      }
    }
  }

  Future<void> _findPrivateConnection(String url) async {
    try {
      final connections = await _cloud.listMcpConnections();
      if (!mounted || _mcpUrl.text != url) return;
      final connection = connections
          .where((c) => c.url == url && c.catalogId == null)
          .firstOrNull;
      if (connection != null)
        setState(() => _privateConnectionId = connection.id);
    } catch (_) {
      // The draft remains available offline; saving retries the account request.
    }
  }

  void _writeMcpDeclaration() {
    if (_mcpUrl.text.trim().isEmpty && !_mcpDetected) return;
    // Preserve imported declarations and only update the connection shown here.
    for (final path in ['.mcp.json', 'mcp.json', _mainFile]) {
      final encoded = _files[path];
      if (encoded == null) continue;
      Object? config;
      try {
        config = jsonDecode(utf8.decode(base64Decode(encoded)));
      } on FormatException {
        continue;
      }
      if (config is! Map) continue;
      final servers = config['mcpServers'] ?? config['servers'];
      if (servers is! Map) continue;
      final key = servers.keys
          .where((k) => servers[k] is Map && servers[k]['url'] is String)
          .firstOrNull;
      if (key == null) continue;
      servers[key]['url'] = _mcpUrl.text.trim();
      _files[path] = base64Encode(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(config)),
      );
      if (path == _active) {
        _ready = false;
        _body.text = utf8.decode(base64Decode(_files[path]!));
        _ready = true;
      }
      return;
    }
    _files['.mcp.json'] = base64Encode(
      utf8.encode(
        jsonEncode({
          'mcpServers': {
            'remote': {'type': 'http', 'url': _mcpUrl.text.trim()},
          },
        }),
      ),
    );
  }

  void _mcpChanged(String _) => setState(() {
    _authoringMcpUrlEdited = true;
    _mcpResult = _mcpError = _mcpUrlError = _mcpTokenError = null;
    _dirty = true;
    _privateConnectionId = null;
    _mcpToken.clear();
  });

  Future<void> _testMcp() async {
    if (_testingMcp || _busy) return;
    final validation = validateMcpServerUrl(_mcpUrl.text);
    if (validation != null) {
      setState(() {
        _mcpUrlError = validation;
        _mcpResult = _mcpError = null;
      });
      return;
    }
    setState(() {
      _testingMcp = true;
      _mcpResult = _mcpError = _mcpUrlError = _mcpTokenError = null;
    });
    try {
      if (widget.record != null &&
          _privateConnectionId == null &&
          _mcpToken.text.trim().isEmpty) {
        final connections = await _cloud.listMcpConnections();
        _privateConnectionId = connections
            .where(
              (connection) =>
                  connection.catalogId == null &&
                  connection.url == _mcpUrl.text.trim(),
            )
            .firstOrNull
            ?.id;
      }
      await _cloud.testMcpConnectionDraft(
        id: _privateConnectionId,
        name: _title.text.trim().isEmpty ? 'MCP' : _title.text.trim(),
        url: _mcpUrl.text.trim(),
        bearerToken: _mcpToken.text.trim().isEmpty
            ? null
            : _mcpToken.text.trim(),
      );
      if (mounted) setState(() => _mcpResult = '连接成功');
    } catch (error) {
      if (mounted) {
        setState(() {
          final message = error.toString().toLowerCase();
          if ((message.contains('401') ||
              message.contains('403') ||
              message.contains('token') ||
              message.contains('auth'))) {
            _mcpTokenError = '令牌无效或无权访问该服务器。';
          } else {
            _mcpUrlError = '连接失败，请检查服务器地址或访问权限后重试。';
          }
          _mcpError = error.toString();
        });
      }
    } finally {
      if (mounted) setState(() => _testingMcp = false);
    }
  }

  Future<void> _publishInPlace() async {
    if (_busy || _testingMcp) return;
    final validation = _validation;
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    if (!await _persistDraft(sync: true, waitForSync: true) || !mounted) return;
    if (_syncFailed || _draftConflict) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final snapshot = _base;
      final local = await _store.commitDraft(
        snapshot,
        existingId: snapshot.targetCapabilityId,
      );
      final remote = await _cloud.syncAuthoredSkill(local);
      _record = await _cloud.publishSkill(remote);
      _base = snapshot.copyWith(targetCapabilityId: _record!.id);
      await _store.saveAuthoringDraft(_base);
      if (!mounted) return;
      AppToast.show(context, '${_kindLabel}已发布');
      setState(() => _allowPop = true);
      Navigator.pop(context, ExtensionCreationResult.published);
    } catch (error) {
      if (mounted) setState(() => _error = '发布未完成，草稿已保留，可重试：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _mcpStatus() {
    if (_mcpResult != '连接成功') return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      label: '连接成功',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset(
            '${marketAssets}detail/connection-success.svg',
            width: 24,
            height: 24,
          ),
          const SizedBox(width: 6),
          const Text(
            '连接成功',
            style: TextStyle(
              fontSize: 18,
              color: marketSuccess,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _mcpFieldsContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        '服务器地址',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      SizedBox(height: 8),
      TextField(
        controller: _mcpUrl,
        key: const ValueKey('mcp-server-url'),
        style: TextStyle(
          fontFamily: 'NotoSansCJKSC',
          fontSize: 16,
          color: marketInk,
        ),
        enabled: !_testingMcp && !_busy,
        keyboardType: TextInputType.url,
        onChanged: _mcpChanged,
        decoration: InputDecoration(
          hintText: 'https://',
          errorText: _mcpUrlError,
          filled: true,
          fillColor: marketSoft,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      SizedBox(height: 14),
      Text.rich(
        TextSpan(
          children: [
            const TextSpan(
              text: '访问令牌',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            TextSpan(
              text: ' · 仅本人可见',
              style: const TextStyle(color: marketCreationMuted),
            ),
          ],
        ),
        style: const TextStyle(fontSize: 16),
      ),
      SizedBox(height: 8),
      TextField(
        controller: _mcpToken,
        key: const ValueKey('mcp-token'),
        style: const TextStyle(
          fontFamily: 'NotoSansCJKSC',
          fontSize: 16,
          color: marketCreationMuted,
        ),
        enabled: !_testingMcp && !_busy,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) => setState(() {
          _mcpResult = _mcpError = _mcpTokenError = null;
          _dirty = true;
        }),
        decoration: InputDecoration(
          hintText: '仅在服务器需要时填写；令牌只保存在你的私有连接中',
          errorText: _mcpTokenError,
          filled: true,
          fillColor: marketSoft,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      SizedBox(height: 14),
      Align(
        alignment: Alignment.centerLeft,
        child: _mcpResult == '连接成功'
            ? _mcpStatus()
            : _mcpUrl.text.trim().isNotEmpty
            ? SizedBox(
                width: 160,
                child: marketDialogButton(
                  _testingMcp ? '测试中…' : (_mcpError != null ? '重新测试' : '测试连接'),
                  _testingMcp || _busy ? null : _testMcp,
                ),
              )
            : const SizedBox.shrink(),
      ),
      if (_mcpError != null && _mcpUrlError == null && _mcpTokenError == null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _mcpError!,
            style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13),
          ),
        ),
    ],
  );

  String get _currentSkill => _active == 'SKILL.md'
      ? _body.text
      : utf8.decode(base64Decode(_files['SKILL.md']!));

  Map _readSkillHeader(String content) {
    final match = _frontmatter.firstMatch(content);
    if (match == null) throw const FormatException('SKILL.md 缺少 YAML 文件头');
    Object? yaml;
    try {
      yaml = loadYaml(match.group(1)!);
    } on YamlException {
      throw const FormatException('请修正 SKILL.md 的 YAML 文件头');
    }
    if (yaml is! Map ||
        yaml['name'] is! String ||
        !RegExp(
          r'^[a-z0-9]+(?:-[a-z0-9]+)*$',
        ).hasMatch(yaml['name'] as String) ||
        (yaml['name'] as String).length > 64 ||
        yaml['description'] is! String ||
        (yaml['description'] as String).trim().isEmpty ||
        (yaml['description'] as String).characters.length > 1024) {
      throw const FormatException('请检查 SKILL.md 文件头的 name 和 description');
    }
    return yaml;
  }

  String? _validateDisplay({bool privateDraft = false}) {
    if (_title.text.trim().length > 128) return '展示名称最多 128 个字符。';
    if (privateDraft) {
      if (normalizeMarketSummary(_authoring.summary.text).length > 20000) {
        return '草稿简介最多 20,000 个字符。';
      }
    } else if (_authoring.summaryLength > marketSummaryLimit) {
      return '请将简介精简到 24 字以内。';
    }
    return _authoring.informationError ?? _authoring.examplesError;
  }

  bool get _hasAuthoringContent =>
      _base.content.trim().isNotEmpty || _base.files.isNotEmpty;

  Future<void> _previewCurrent() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (widget.openPreview == null) return;
    final CapabilityDraft snapshot;
    try {
      snapshot = _snapshot();
    } catch (_) {
      setState(() => _error = '无法预览当前内容，请检查文件。');
      return;
    }
    if (await widget.openPreview!(context, snapshot) != true || !mounted)
      return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => MarketDialog(
        title: '发布$_kindLabel',
        children: const [Text('发布后，其他人可以在市场中查看并安装当前版本。')],
        actions: [
          marketAuthoringButton(
            '取消',
            () => Navigator.pop(dialogContext, false),
          ),
          marketAuthoringButton(
            '确认发布',
            () => Navigator.pop(dialogContext, true),
            primary: true,
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _publishInPlace();
  }

  @override
  Widget build(BuildContext context) {
    final loaded = _hasAuthoringContent;
    final controller = widget.importController;
    final defaultTitle =
        '${widget.record != null || widget.draft?.targetCapabilityId != null ? '编辑' : '新建'}$_kindLabel';
    final canRead = !_locked && controller?.hasSource == true;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_locked) unawaited(_leave());
      },
      child: MarketAuthoringFrame(
        scaffoldKey: _scaffold,
        title: defaultTitle,
        kindLabel: _kindLabel,
        icon: _icon,
        catalogId: _record?.source['curated_capability_id']?.toString(),
        defaultIcon: _isPlugin ? 'plugin' : 'skill',
        changeIcon: _changeIcon,
        name: _title,
        fields: _authoring,
        editable: !_locked,
        back: _locked ? null : _leave,
        tab: _authoringTab,
        changeTab: (tab) => setState(() => _authoringTab = tab),
        topAction: widget.openMcp == null
            ? null
            : marketAuthoringButton('连接 MCP', _locked ? null : widget.openMcp),
        drawer: loaded
            ? Drawer(child: SafeArea(child: _filePanel(drawer: true)))
            : null,
        content: loaded
            ? _isPlugin
                  ? _authoringPluginContents()
                  : _authoringFileContents()
            : widget.contentBuilder?.call(context, _applyIncoming, (busy) {
                    if (mounted) setState(() => _importBusy = busy);
                  }) ??
                  const SizedBox.shrink(),
        feedback: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Color(0xFFB3261E)),
                  ),
                ),
              ),
            _draftFeedbackBand(),
          ],
        ),
        actions: loaded
            ? marketAuthoringActions(
                marketAuthoringButton('预览', _locked ? null : _previewCurrent),
                marketAuthoringButton(
                  _busy ? '保存中…' : '保存草稿',
                  _locked ? null : _save,
                  primary: true,
                ),
              )
            : marketAuthoringButton(
                controller?.busy == true ? '读取中…' : '读取内容',
                canRead ? controller!.run : null,
                primary: true,
              ),
      ),
    );
  }

  Widget _authoringPluginContents() {
    final skills = _files.keys
        .where((path) => path.endsWith('/SKILL.md'))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (skills.isNotEmpty) ...[
          const Text('包含的技能', style: marketAuthoringSection),
          const SizedBox(height: 10),
          _authoringGroup([
            for (final path in skills)
              _authoringFileRow(
                _nestedSkillName(path),
                'SKILL.md',
                'skill',
                () => _selectFile(path),
              ),
          ]),
          const SizedBox(height: 18),
        ],
        const Text('插件文件', style: marketAuthoringSection),
        const SizedBox(height: 10),
        _authoringGroup([
          _authoringFileRow(
            '查看包内文件',
            '',
            'folder',
            () => _scaffold.currentState?.openDrawer(),
          ),
        ]),
        if (_mcpDetected) ...[
          const SizedBox(height: 18),
          const Text('包含的 MCP', style: marketAuthoringSection),
          const SizedBox(height: 10),
          _mcpFieldsContent(),
        ],
        if (_active != _mainFile || _showPackageFileContents) ...[
          const SizedBox(height: 16),
          _authoringFileContents(),
        ],
      ],
    );
  }

  String _nestedSkillName(String path) {
    final fallback = path.split('/').reversed.skip(1).first;
    try {
      final source = _active == path
          ? _body.text
          : utf8.decode(base64Decode(_files[path]!));
      final yaml = _readSkillHeader(source);
      return yaml['name'] as String;
    } on FormatException {
      return fallback;
    }
  }

  Widget _authoringGroup(List<Widget> children) => Material(
    color: const Color(0xFFEDF0F3),
    borderRadius: BorderRadius.circular(10),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );

  Widget _authoringFileRow(
    String name,
    String subtitle,
    String icon,
    VoidCallback open,
  ) => ListTile(
    leading: icon == 'skill'
        ? const SkillPresentationIcon({}, size: 42, defaultAsset: 'skill')
        : marketIcon(icon),
    title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: subtitle.isEmpty ? null : Text(subtitle),
    trailing: marketIcon('caret-right', size: 15, color: marketMuted),
    onTap: _locked
        ? null
        : () {
            setState(() => _showPackageFileContents = true);
            open();
          },
  );

  Widget _authoringFileContents() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          marketIcon('file-text', color: marketMuted),
          const SizedBox(width: 10),
          Expanded(child: Text(_active, style: marketAuthoringSection)),
          marketLink(
            _isPlugin ? '文件（${_files.length}）' : '附件（${_files.length - 1}）',
            _locked ? null : () => _scaffold.currentState?.openDrawer(),
            icon: 'paperclip',
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_textFile(_active))
        MarketDocumentEditor(
          key: ValueKey('market-authoring-document-$_active'),
          controller: _body,
          enabled: !_locked,
        )
      else
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text('此文件随包保存，编辑器仅支持文本文件。'),
        ),
    ],
  );
}
