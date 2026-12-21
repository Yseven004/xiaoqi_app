part of 'extension_market_page.dart';

// Keep the current version separate from the publisher's latest version.
// This is display data only. Nothing here selects or authorizes a tool.
class _MarketContents {
  _MarketContents(
    this.entry, {
    Map<String, dynamic>? documents,
    CapabilityDraft? draft,
    CapabilityCloudSync? cloud,
  }) {
    final record = entry.record;
    final version = record?.currentVersion;
    final projection = record == null ? entry.publication : documents;
    draft ??= entry.awaitingSync || record == null ? entry.draft : null;
    final files = draft?.files ?? version?.files ?? const <String, String>{};
    final release = draft != null
        ? _draftRelease(files)
        : record == null
        ? (entry.publication?['capability_release'])
        : version?.capabilityRelease ??
              (record.versions.length == 1
                  ? record.source['capability_release']
                  : null);
    final parts = version?.components ?? const <Map<String, dynamic>>[];
    final declared = parts.isEmpty && record?.versions.length == 1
        ? _detailMaps(record?.compatibility['components']).toList()
        : parts;
    final fallback = _detailMaps(projection?['market_components']);
    final components = [
      ...declared,
      for (final part in fallback)
        if (!declared.any(
          (local) =>
              local['type'] == part['type'] && local['name'] == part['name'],
        ))
          part,
      // Older installations keep connector declarations in compatibility.
      if (parts.isNotEmpty &&
          !parts.any((p) => p['type'] == 'mcp') &&
          !fallback.any((p) => p['type'] == 'mcp') &&
          record!.versions.length == 1)
        ..._detailMaps(
          record.compatibility['components'],
        ).where((p) => p['type'] == 'mcp'),
    ];
    final plugin = entry.kind == ExtensionKind.plugin;
    for (final part in components) {
      final type = part['type'];
      final name =
          _marketField(part['display_name']) ?? _detailText(part['name']);
      final unsupported = part['status'] == 'unsupported';
      switch (type) {
        case 'tool':
          if (!unsupported) _addTool(part);
        case 'mcp' when plugin:
          connectors.add(part);
        case 'command' || 'hook' || 'agent' || 'ui' when plugin:
          final kind = switch (type) {
            'command' => '插件命令',
            'hook' => '事件钩子',
            'agent' => '插件助手',
            _ => '界面扩展',
          };
          modules.add((
            name.isEmpty ? kind : name,
            unsupported
                ? '$kind · 当前版本不支持'
                : _marketField(part['description']) ?? kind,
          ));
      }
    }
    if (record == null) {
      for (final t in _detailMaps(projection?['tools'])) {
        _addTool(t);
      }
    }
    if (release is Map) {
      for (final name in _strings(release['required_tools'])) {
        if (!tools.containsKey(name)) {
          (plugin ? requirements : tools)[name] = _hostTool(name);
        }
      }
    }
    if (!plugin) {
      if (entry.kind == ExtensionKind.skill) {
        references = _SkillFiles.fromPackage(
          files,
          '',
          projection,
          entry,
          cloud,
        );
      }
      source = _marketField(draft?.content) != null
          ? draft!.content
          : _marketField(version?.content) != null
          ? version!.content
          : projection?['skill_content'] is String
          ? projection!['skill_content'] as String
          : null;
      if (components.any(
        (p) =>
            (p['type'] == null || p['type'] == 'skill') &&
            p['has_scripts'] == true,
      )) {
        modules.add(('技能脚本', '这项技能附带脚本，能否运行取决于环境和授权。'));
      }
      return;
    }
    final declaredSkills = components
        .where((part) => part['type'] == null || part['type'] == 'skill')
        .toList();
    final byRoot = <String, Map<String, dynamic>>{
      for (final part in declaredSkills)
        if (_marketField(part['root']) case final String root) root: part,
    };
    final byId = {
      for (final part in declaredSkills)
        if (_marketField(part['id']) case final String id) id: part,
    };
    final documentsBySkill = _detailMaps(projection?['skills']).toList();
    final matched = <Map<String, dynamic>>{};
    for (final item in documentsBySkill) {
      final id = _marketField(item['id']);
      final path = _marketField(item['root']);
      final name = _marketField(item['name']);
      var local = byId[id] ?? byRoot[path];
      // Older packages can omit IDs and the document response omits paths.
      // Only join unique names, never override conflicting identifiers.
      if (local == null &&
          name != null &&
          path == null &&
          documentsBySkill.where((s) => s['name'] == name).length == 1) {
        final candidates = declaredSkills.where((s) => s['name'] == name);
        if (candidates.length == 1 &&
            (id == null || _marketField(candidates.single['id']) == null)) {
          local = candidates.single;
        }
      }
      final root =
          _marketField(local?['root']) ??
          path ??
          _marketField(
            item['reference_root'],
          )?.replaceFirst(RegExp(r'/$'), '') ??
          _marketField(local?['id']) ??
          id ??
          name ??
          '';
      if (root.isNotEmpty) {
        if (local != null) matched.add(local);
        byRoot[root] = {
          ...?local,
          for (final field in item.entries)
            if (field.value != null) field.key: field.value,
          'root': root,
        };
      }
    }
    for (final file in files.entries) {
      if (!file.key.endsWith('/SKILL.md')) continue;
      final root = file.key.substring(0, file.key.length - '/SKILL.md'.length);
      if (byId.isNotEmpty && !byRoot.containsKey(root)) continue;
      final original = _decodeMarketFile(file.value);
      final header = _skillMetadata(original);
      byRoot[root] = {
        'root': root,
        'name': _marketField(header?['name']) ?? root.split('/').last,
        'description': _marketField(header?['description']),
        ...?byRoot[root],
        'skill_content': ?original,
      };
    }
    for (final p in declaredSkills) {
      if (_marketField(p['root']) == null && !matched.contains(p)) {
        byRoot[_detailText(p['id'] ?? p['name'])] = p;
      }
    }
    final releaseVersion = release is Map
        ? release['version']
        : version?.versionLabel;
    for (final data in byRoot.values) {
      final skill = _MarketSkill(
        entry,
        data,
        releaseVersion,
        references: _SkillFiles.fromPackage(
          files,
          '${data['root']}/',
          data,
          entry,
          cloud,
        ),
        personal:
            projection?['internal_mcp'] == true && data['name'] == 'operation',
      );
      if (skill.key.isEmpty) continue;
      skills.add(skill);
      // A package manifest can repeat tools already accounted for by a skill.
      // Keep only dependencies that have no more specific attribution.
      for (final name in skill.tools.keys) {
        requirements.remove(name);
      }
    }
    if (connectors.isEmpty && files.isNotEmpty) {
      _draftConnectors(files);
    }
  }

  final _MarketEntry entry;
  final skills = <_MarketSkill>[];
  final connectors = <Map<String, dynamic>>[];
  final tools = <String, Map<String, dynamic>>{};
  final requirements = <String, Map<String, dynamic>>{};
  final modules = <(String, String)>[];
  String? source;
  _SkillFiles? references;

  bool get isEmpty =>
      skills.isEmpty &&
      connectors.isEmpty &&
      modules.isEmpty &&
      tools.isEmpty &&
      requirements.isEmpty;

  Map? _draftRelease(Map<String, String> files) {
    final content = _decodeMarketFile(files['xiaoqi-capability.json']);
    if (content == null) return null;
    try {
      final release = jsonDecode(content);
      return release is Map ? release : null;
    } on FormatException {
      return null;
    }
  }

  void _addTool(Map<String, dynamic> value) {
    final name = _detailText(value['name']);
    if (name.isEmpty) return;
    tools.putIfAbsent(
      name,
      () => {
        ...value,
        'name': name,
        'description':
            _marketField(value['description']) ??
            _declaredToolPurposes[name] ??
            '作者尚未提供这项工具的用途。',
      },
    );
  }

  void _draftConnectors(Map<String, String> files) {
    for (final path in [
      '.mcp.json',
      'plugin.json',
      '.claude-plugin/plugin.json',
      '.codex-plugin/plugin.json',
    ]) {
      final content = _decodeMarketFile(files[path]);
      if (content == null) continue;
      try {
        final raw = jsonDecode(content);
        if (raw is! Map) continue;
        final declarations =
            raw['mcpServers'] ?? (path == '.mcp.json' ? raw : null);
        if (declarations is! Map) continue;
        for (final name in declarations.keys.whereType<String>()) {
          if (declarations[name] is! Map ||
              connectors.any((p) => p['name'] == name)) {
            continue;
          }
          connectors.add({
            'type': 'mcp',
            'name': name,
            'remote': declarations[name]['url'] is String,
          });
        }
      } on FormatException {
        // Drafts can be incomplete. Never interpret a command or a URL here.
      }
    }
  }

  List<_DetailRow> toolRows(BuildContext context) => [
    for (final t in tools.values)
      _DetailRow.tool(
        context,
        t,
        provider: t['host'] == true
            ? 'π 通用工具'
            : _marketField(t['provider']) ?? entry.name,
      ),
  ];

  List<_DetailRow> requirementRows(BuildContext context) => [
    for (final t in requirements.values)
      _DetailRow.tool(context, t, provider: 'π 通用工具'),
  ];

  List<_DetailRow> skillRows(BuildContext context) => [
    for (final skill in skills) skill.row(context),
  ];
}

String? _decodeMarketFile(String? data) {
  if (data == null) return null;
  try {
    return utf8.decode(base64Decode(data));
  } on FormatException {
    return null;
  }
}

Map? _skillMetadata(String? source) {
  if (source == null) return null;
  final header = _skillHeader.firstMatch(source)?.group(1);
  if (header == null) return null;
  try {
    final value = loadYaml(header);
    return value is Map ? value : null;
  } on YamlException {
    return null;
  }
}

Iterable<String> _strings(Object? input) sync* {
  if (input is List) {
    for (final s in input.whereType<String>()) {
      if (s.trim().isNotEmpty) yield s.trim();
    }
  }
}

Map<String, dynamic> _hostTool(String name) => {
  'name': name,
  'host': true,
  'description': _declaredToolPurposes[name] ?? '当前版本声明需要这项工具，使用前仍需检查可用性。',
};

// allowed-tools describes eligibility, not actual use or current authorization.
List<_DetailRow> _skillDeclarations(
  BuildContext context,
  String? source,
  Iterable<String> used,
) {
  final raw = _skillMetadata(source)?['allowed-tools'];
  // Do not turn options inside a tool restriction into independent tool names.
  final names = raw is String
      ? raw.replaceAll(RegExp(r'\([^()]*\)'), '').split(RegExp(r'[\s,]+'))
      : _strings(raw).map((value) => value.split('(').first.trim());
  return [
    for (final name in names.toSet().difference(used.toSet()))
      if (RegExp(r'^[a-zA-Z0-9_.:-]{1,128}$').hasMatch(name))
        _DetailRow.tool(context, {
          'name': name,
          'description':
              _declaredToolPurposes[name] ?? '技能作者允许使用此工具，是否可用取决于运行环境与授权。',
        }),
  ];
}

class _MarketSkill {
  _MarketSkill(
    this.plugin,
    this.data,
    Object? version, {
    required bool personal,
    this.references,
  }) {
    final name = _detailText(data['name']);
    key = _marketField(data['id']) ?? _marketField(data['root']) ?? name;
    final curatedId =
        plugin.record?.source['curated_capability_id'] ??
        plugin.publication?['curated_capability_id'];
    final knownSkill =
        marketComponentCatalogId(curatedId, _detailText(data['root'])) ??
        marketComponentCatalogId(curatedId, key) ??
        marketComponentCatalogId(curatedId, name);

    final reference = version == '1.0.0'
        ? _builtinById[knownSkill == 'conversation-notes-skill'
              ? notesDetailId
              : knownSkill]
        : null;
    tools.addAll({
      for (final name in _strings(data['required_tools']))
        name: _hostTool(name),
      for (final tool in _detailMaps(data['tools']))
        if (_marketField(tool['name']) case final String name) name: tool,
    });
    // The curated 1.0.0 package has its own instructions for locating a
    // previous drawing. They do not apply to the current built-in skill.
    if (reference != null) {
      for (final (tool, description) in reference.tools) {
        tools.putIfAbsent(
          tool,
          () => {
            'name': tool,
            'description': description,
            'provider': tool == 'manage_notes' ? plugin.name : 'π 通用工具',
          },
        );
      }
      if (knownSkill == noteVisualizationSkillId) {
        tools.putIfAbsent(
          'list_task_files',
          () => _hostTool('list_task_files'),
        );
      }
    }

    if (personal) {
      tools['personal_tool'] = {
        'name': 'personal_tool',
        'description': '用你提供的材料运行这个个人工具。',
        'provider': 'π 通用工具',
      };
    }
    source = data['skill_content'] is String
        ? data['skill_content'] as String
        : null;
    final examples = _marketExamples(
      data['examples'] ?? _skillExamples(source),
    );
    final original =
        _marketField(data['description']) ??
        _marketField(_skillMetadata(source)?['description']) ??
        _marketField(data['introduction']) ??
        (personal ? plugin.description : null);
    final task = original == null ? null : marketTaskCopy(original);
    // The generic operation name can arrive before its version document.
    // A display fallback must never establish a personal tool binding.
    final displayName =
        _marketField(data['display_name']) ?? _marketField(name);
    final title =
        reference?.name ??
        (displayName == null || displayName.toLowerCase() == 'operation'
            ? task?.skillName ?? plugin.name
            : displayName);
    final purpose =
        task?.skillPurpose ??
        (task?.summary == title ? task?.introduction : task?.summary);
    final description =
        reference?.description ??
        marketIntro(
          purpose ?? original ?? '',
          shortDescription: data['short_description'],
        );
    final fullText = _marketField(task?.introduction ?? original);
    final introduction =
        fullText != null && normalizeMarketSummary(fullText) != description
        ? fullText
        : null;
    child = _MarketEntry(
      id: '${plugin.id}/$key',
      name: title,
      description: description,
      kind: ExtensionKind.skill,
      artworkCatalogId: knownSkill,
      author: plugin.author,
      displayVersion: plugin.displayVersion,
      introduction:
          _marketField(data['introduction']) ??
          reference?.introduction ??
          introduction ??
          (source == null
              ? '这项技能包含在「${plugin.name}」中。当前版本未提供技能原文。'
              : '这项技能包含在「${plugin.name}」中。可以在下方查看作者的使用说明和材料要求。'),
      examples: examples.isNotEmpty
          ? examples
          : personal
          ? plugin.examples
          : reference?.examples ??
                (source == null
                    ? const []
                    : ['我想用「$title」复习这周的课程。根据技能说明，我需要先准备哪些材料？']),
    );
  }

  final _MarketEntry plugin;
  final _SkillFiles? references;
  final Map<String, dynamic> data;
  late final String key;
  late final String? source;
  late final _MarketEntry child;
  final tools = <String, Map<String, dynamic>>{};

  _DetailRow row(BuildContext context) {
    return _DetailRow(
      name: child.name,
      description: child.description,
      icon: 'skill',
      presentation: child.presentation,
      onTap: () {
        final declarations = _skillDeclarations(context, source, tools.keys);
        Navigator.of(context).push<void>(
          _privateDetailRoute(
            context,
            builder: (route) => _UnifiedDetailPage(
              entry: child,
              source: source,
              references: references,
              tools: [
                for (final t in tools.values)
                  _DetailRow.tool(
                    route,
                    t,
                    provider: t['host'] == true
                        ? 'π 通用工具'
                        : _marketField(t['provider']) ?? plugin.name,
                  ),
              ],
              declarations: declarations,
              toolNotice: tools.isEmpty && declarations.isEmpty
                  ? '当前版本没有提供工具清单。'
                  : null,
              modules: [
                if (data['has_scripts'] == true)
                  ('技能脚本', '这项技能附带脚本，能否运行取决于环境和授权。'),
              ],
            ),
          ),
        );
      },
    );
  }
}

// The parent describes connections. Read an account's catalog only after
// opening that particular MCP, never from a preview or a shared snapshot.
typedef _ReadMarketTools =
    Future<List<Map<String, dynamic>>> Function(String, {String? toolName});

List<_DetailRow> _connectorRows(
  BuildContext context,
  _MarketContents contents, {
  List<McpConnectionRecord> connections = const [],
  _ReadMarketTools? read,
  CapabilityCloudSync? cloud,
}) {
  final rows = <_DetailRow>[];
  for (final part in contents.connectors) {
    final url = _marketField(part['url']);
    final id = _marketField(part['connection_id']);
    final name = _marketField(part['name']) ?? 'MCP';
    final unsupported = part['status'] == 'unsupported';
    final endpoint = url == null ? null : Uri.tryParse(url);
    final matches = [
      if (!unsupported && endpoint != null && endpoint.host.isNotEmpty)
        for (final c in connections)
          if (Uri.tryParse(c.url) == endpoint && (id == null || c.id == id)) c,
    ];
    final hint = switch (part) {
      _ when unsupported => '当前版本不支持此连接。',
      _ when url != null || part['remote'] == true => '安装插件并连接服务后，可查看已授权的工具。',
      _ => '这个服务随插件运行。工具清单取决于实际运行环境。',
    };
    for (final c in <McpConnectionRecord?>[
      if (matches.isEmpty) null,
      ...matches,
    ]) {
      final label = c == null || name == c.name ? name : '$name · ${c.name}';
      final title =
          c != null && matches.where((item) => item.name == c.name).length > 1
          ? '$label · 连接 ${matches.indexOf(c) + 1}'
          : label;
      final summary = c == null ? hint : _mcpNotice(c);
      final entry = c == null
          ? _MarketEntry(
              id: '${contents.entry.id}/$name',
              kind: ExtensionKind.mcp,
              name: name,
              description: summary,
              author: contents.entry.author,
              displayVersion: contents.entry.displayVersion,
            )
          : _MarketEntry.fromMcp(null, c);
      rows.add(
        _DetailRow(
          name: title,
          description: summary,
          icon: 'mcp',
          presentation: entry.presentation,
          onTap: () => Navigator.of(context).push<void>(
            _privateDetailRoute(
              context,
              builder: (_) => c == null || read == null || cloud == null
                  ? _UnifiedDetailPage(entry: entry, toolNotice: hint)
                  : _PluginMcpPage(entry: entry, read: read, cloud: cloud),
            ),
          ),
        ),
      );
    }
  }
  return rows;
}

class _PluginMcpPage extends StatefulWidget {
  const _PluginMcpPage({
    required this.entry,
    required this.read,
    required this.cloud,
  });
  final _MarketEntry entry;
  final _ReadMarketTools read;
  final CapabilityCloudSync cloud;

  @override
  State<_PluginMcpPage> createState() => _PluginMcpPageState();
}

class _PluginMcpPageState extends State<_PluginMcpPage> {
  late final _session = widget.cloud.emailSessionRevision.value;
  McpConnectionRecord get _connection => widget.entry.connection!;
  Future<List<Map<String, dynamic>>>? _tools;

  @override
  void initState() {
    super.initState();
    widget.cloud.emailSessionRevision.addListener(_closeOnAccountChange);
    if (_connection.isUsable) _tools = _read(_connection.id);
  }

  @override
  void dispose() {
    widget.cloud.emailSessionRevision.removeListener(_closeOnAccountChange);
    super.dispose();
  }

  void _closeOnAccountChange() {
    if (mounted && _session != widget.cloud.emailSessionRevision.value) {
      setState(() => _tools = null);
    }
  }

  Future<List<Map<String, dynamic>>> _read(
    String id, {
    String? toolName,
  }) async {
    if (!mounted ||
        _session != widget.cloud.emailSessionRevision.value ||
        !_connection.isUsable) {
      return const [];
    }
    final result = await widget.read(id, toolName: toolName);
    if (!mounted || _session != widget.cloud.emailSessionRevision.value) {
      return const [];
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    if (_session != widget.cloud.emailSessionRevision.value) {
      return Scaffold(
        appBar: _detailAppBar('MCP 详情'),
        body: const Center(child: Text('账号已切换，请返回市场重新查看。')),
      );
    }
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _tools,
      builder: (context, snapshot) {
        final complete = snapshot.connectionState == ConnectionState.done;
        final tools = complete ? snapshot.data : null;
        return _UnifiedDetailPage(
          entry: widget.entry,
          connected: _connection.isUsable,
          tools: _mcpRows(context, widget.entry, tools, _read),
          discoveredTools: tools,
          retryTools:
              complete &&
                  (snapshot.hasError || _incompleteCatalog(_connection, tools))
              ? () => setState(() {
                  _tools = _read(_connection.id);
                  _tools!.ignore();
                })
              : null,
          toolNotice: _mcpNotice(_connection, tools),
        );
      },
    );
  }
}

bool _incompleteCatalog(
  McpConnectionRecord? c,
  List<Map<String, dynamic>>? complete,
) => complete != null && complete.length < (c?.toolCount ?? 0);

String _mcpNotice(
  McpConnectionRecord? c, [
  List<Map<String, dynamic>>? complete,
]) {
  if (c == null) return '连接后可查看服务提供的工具';
  if (!c.enabled) return '连接已停用，重新启用后可查看工具';
  if (c.needsLogin || c.authMode == 'bearer' && !c.hasBearerToken) {
    return '需要授权后才能查看工具';
  }
  if (!c.isReady) {
    return switch (c.status) {
      McpInstallationState.failed => '连接失败，请检查连接设置后重试',
      McpInstallationState.unsupported => '当前版本不支持此连接',
      _ => '连接完成后可查看工具',
    };
  }
  if (complete != null && complete.isEmpty && c.hasVerifiedTools) {
    return '本次未读到已授权的工具，请重新检查连接。';
  }
  final count = complete?.length ?? c.toolCount ?? c.tools.length;
  return count == 0 ? '服务未提供工具' : '已发现 $count 个工具';
}

List<_DetailRow> _mcpRows(
  BuildContext context,
  _MarketEntry entry,
  List<Map<String, dynamic>>? complete,
  _ReadMarketTools? read,
) {
  final connection = entry.connection;
  if (connection == null || !connection.isUsable) return const [];
  final rows = <_DetailRow>[];
  final seen = <String>{};
  for (final tool in complete ?? connection.tools) {
    final name = _detailText(tool['name']);
    if (name.isEmpty || !seen.add(name)) continue;
    final raw = _detailText(tool['description']);
    final purpose = connection.catalogId == _githubCatalogId
        ? _githubReadOnlyTools.where((t) => t.$1 == name).firstOrNull?.$2
        : RegExp(r'[\u3400-\u9fff]').hasMatch(raw)
        ? null
        : _studyReadTool(name)?.$1;
    rows.add(
      _DetailRow.tool(
        context,
        {
          ...tool,
          'purpose': ?purpose,
          if (raw.isEmpty) 'description': purpose ?? '服务没有提供这项工具的用途说明。',
        },
        provider: entry.name,
        read: read == null
            ? null
            : () async {
                final tools = await read(connection.id, toolName: name);
                return tools.singleWhere(
                  (item) => _detailText(item['name']) == name,
                );
              },
      ),
    );
  }
  return rows;
}
