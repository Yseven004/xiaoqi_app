part of 'extension_market_page.dart';

/// Routes are built under Navigator, not under the previous page. Carry the
/// original account revision across the full detail stack, including source
/// and MCP pages whose data may already have completed loading.
class _DetailSession extends InheritedWidget {
  const _DetailSession(this.session, this.revision, {required super.child});
  final ValueListenable<int> session;
  final int revision;
  @override
  bool updateShouldNotify(_DetailSession old) =>
      old.session != session || old.revision != revision;
}

MaterialPageRoute<void> _privateDetailRoute(
  BuildContext source, {
  ValueListenable<int>? session,
  required WidgetBuilder builder,
}) {
  final previous = source.getInheritedWidgetOfExactType<_DetailSession>();
  final account =
      session ?? previous?.session ?? CapabilityCloudSync.instance.emailSessionRevision;
  final revision = session == null && previous != null ? previous.revision : account.value;
  return MaterialPageRoute<void>(
    builder: (_) => ValueListenableBuilder<int>(
      valueListenable: account,
      child: _DetailSession(account, revision, child: Builder(builder: builder)),
      builder: (_, value, child) => value == revision
          ? child!
          : Scaffold(
              appBar: _detailAppBar('详情'),
              body: const Center(child: Text('账号已切换，请重新打开')),
            ),
    ),
  );
}

/// The directory is bound to the version being inspected. Nothing here
/// resolves a filesystem path, follows a link or executes a package script.
class _SkillFiles {
  _SkillFiles({this.session}) : revision = session?.value;
  final ValueListenable<int>? session;
  final int? revision;
  final entries = <String, Future<Widget> Function()>{};
  final labels = <String, String>{};
  bool get current => session == null || session!.value == revision;

  static _SkillFiles notes() {
    final files = _SkillFiles();
    for (final entry in noteSkillFiles().entries) {
      if (entry.key == 'SKILL.md') continue;
      files.entries[entry.key] = () async =>
          _SkillSourcePage(source: entry.value, title: entry.key.split('/').last);
    }
    for (final t in NoteTemplate.values) {
      final preview = '${t.examplePath}.png';
      files.entries[preview] = () async => _image(
        t.label,
        Image.asset(
          t.previewAsset,
          semanticLabel: '${t.label}，${t.title}',
          fit: BoxFit.contain,
        ),
      );
      files.labels[preview] = '${t.label} · 示范图';
      files.labels['${t.examplePath}.json'] = '${t.label} · 可编辑结构';
    }
    return files;
  }

  static _SkillFiles? fromPackage(
    Map<String, String> local,
    String prefix,
    Map? projection,
    _MarketEntry owner,
    CapabilityCloudSync? cloud,
  ) {
    final result = _SkillFiles(session: cloud?.emailSessionRevision);
    final record = owner.record;
    final version = record?.currentVersion;
    final directory = projection?['directory'];
    final root = projection?['reference_root'];
    if (cloud != null &&
        record != null &&
        version != null &&
        directory is Map &&
        root is String &&
        (prefix.isEmpty ? root.isEmpty : root == prefix)) {
      for (final item in directory.entries) {
        final path = item.key;
        if (path is! String || !canDisplaySkillReference(path)) continue;
        result.entries[path] = () async {
          if (!result.current) throw StateError('账号已切换');
          final file = await cloud.readInstalledCapabilityDocuments(
            record.id,
            versionId: version.id,
            reference: '$root$path',
          );
          if (!result.current) throw StateError('账号已切换');
          if (!isSkillRaster(path) && file['text'] is String) {
            return _SkillSourcePage(
              title: path.split('/').last,
              source: file['text'] as String,
            );
          }
          return _openEncoded(path, file['image_base64'] as String);
        };
      }
    }
    for (final entry in local.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final path = entry.key.substring(prefix.length);
      if (!canDisplaySkillReference(path)) continue;
      result.entries[path] = () => _openEncoded(path, entry.value);
    }
    return result.entries.isEmpty ? null : result;
  }

  static Future<Widget> _openEncoded(String path, String value) async {
    final image = isSkillRaster(path);
    final limit = image ? maxSkillImageBytes : maxSkillTextBytes;
    if (value.length > 4 * ((limit + 2) ~/ 3)) throw const FormatException();
    final bytes = base64Decode(value);
    if (bytes.isEmpty || bytes.length > limit) throw const FormatException();
    final title = path.split('/').last;
    if (image) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final info = await ui.ImageDescriptor.encoded(buffer);
        try {
          if (info.width * info.height > 20000000) throw const FormatException();
        } finally {
          info.dispose();
        }
      } finally {
        buffer.dispose();
      }
      return _image(
        title,
        Image.memory(
          bytes,
          fit: BoxFit.contain,
          semanticLabel: title,
          errorBuilder: (_, _, _) => const Text('图片无法显示'),
        ),
      );
    }
    final source = readSkillReferenceText(bytes);
    if (source == null) throw const FormatException();
    return _SkillSourcePage(title: title, source: source);
  }

  static Widget _image(String title, Image image) => Scaffold(
    backgroundColor: Colors.white,
    appBar: _detailAppBar(title),
    body: SafeArea(
      child: Center(child: InteractiveViewer(maxScale: 6, child: image)),
    ),
  );

  Widget guarded(Widget child) {
    final listenable = session;
    if (listenable == null) return child;
    return ValueListenableBuilder<int>(
      valueListenable: listenable,
      child: child,
      builder: (_, value, body) => value == revision
          ? body!
          : Scaffold(
              appBar: _detailAppBar('技能详情'),
              body: const Center(child: Text('账号已切换，请重新打开')),
            ),
    );
  }
}

class _OperationList extends StatelessWidget {
  const _OperationList(this.title, this.items);
  final String title;
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) => _DetailSection(
    title,
    Material(
      color: _detailGroupColor,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14, thickness: 0.5),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.$1,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  if (item.$2.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.$2,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.46,
                        color: Color(0xff4e5258),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    ),
    itemCount: items.length,
  );
}

class _NoteOperationDetails extends StatelessWidget {
  const _NoteOperationDetails();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _DetailSection(
        '资料与权限',
        Text(
          '只使用当前账号在这台设备上的笔记和本次获准使用的资料。新建复杂笔记时，π 可查看草稿排版。修改已有内容前先核对版本，覆盖或删除需要确认。停用后仍可在这里查看说明。',
        ),
      ),
      _OperationList('具体操作', [
        for (final op in noteToolOperations(editor: true, canvas: true, drawing: true).values)
          (op.name, op.use),
      ]),
    ],
  );
}

class _AppOperationDetails extends StatelessWidget {
  const _AppOperationDetails(this.actions);
  final List<AppAction> actions;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final area in actions.map((a) => a.area).toSet())
        _OperationList('应用操作 · ${area.title}', [
          for (final a in actions.where((action) => action.area == area))
            (
              a.title,
              '${a.usage}  ${switch (a.effect) {
                AppEffect.read => '仅查看',
                AppEffect.present => '需要你在设备上操作',
                AppEffect.write => '写入当前账号，涉及覆盖或扩大授权时先确认',
                AppEffect.confirm => '执行前确认',
              }}',
            ),
        ]),
    ],
  );
}

/// Expose only declared action alternatives. Never render defaults, examples,
/// API credentials or a raw schema supplied by a connector.
class _DeclaredOperations extends StatelessWidget {
  const _DeclaredOperations(this.properties);
  final Map properties;

  @override
  Widget build(BuildContext context) {
    final actions = <String, String>{};
    for (final field in ['action', 'operation', 'command', 'method']) {
      final property = properties[field];
      if (property is! Map) continue;
      void add(Object? key, Object? description) {
        if (key is! String ||
            key.length > 96 ||
            key.isEmpty ||
            key.contains(RegExp(r'[\\/?:=@#\s]')) ||
            displaySkillText(key) != key) {
          return;
        }
        actions[key] = displaySkillText(_marketField(description) ?? '按该工具的授权范围执行，服务未提供单独说明。');
      }

      final values = property['enum'];
      if (values is List) {
        final hints = property['enumDescriptions'];
        for (final (index, value) in values.indexed) {
          add(value, hints is List && index < hints.length ? hints[index] : null);
        }
      }
      for (final variant in [
        ..._detailMaps(property['oneOf']),
        ..._detailMaps(property['anyOf']),
      ]) {
        add(variant['const'], variant['description'] ?? variant['title']);
      }
    }
    if (actions.isEmpty) return const SizedBox.shrink();
    return _OperationList('具体操作', [
      for (final pair in actions.entries) (pair.key, pair.value),
    ]);
  }
}

class _SkillDirectory extends StatelessWidget {
  const _SkillDirectory(this.files);
  final _SkillFiles files;

  @override
  Widget build(BuildContext context) => _DetailSection(
    '技能目录',
    Material(
      color: _detailGroupColor,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: Column(children: _level(context, '', files.entries.keys.toList()..sort())),
      ),
    ),
  );

  List<Widget> _level(BuildContext context, String root, List<String> paths) {
    final byName = <String, List<String>>{};
    for (final path in paths) {
      final name = path.substring(root.length).split('/').first;
      (byName[name] ??= []).add(path);
    }
    return [
      for (final entry in byName.entries)
        if (entry.value.first == '$root${entry.key}')
          ListTile(
            leading: Icon(
              isSkillRaster(entry.value.first)
                  ? Icons.image_outlined
                  : Icons.description_outlined,
              size: 21,
            ),
            title: Text(
              files.labels[entry.value.first] ?? entry.key,
              style: const TextStyle(fontSize: 15),
            ),
            trailing: marketIcon('caret-right', size: 14),
            onTap: () => _open(context, entry.value.first),
          )
        else
          ExpansionTile(
            key: PageStorageKey('directory-$root${entry.key}'),
            leading: const Icon(Icons.folder_open_outlined, size: 21),
            title: Text(switch (entry.key) {
              'guides' => 'guides · 排版指南',
              'cases' => 'cases · 案例',
              'examples' => 'examples · 示例',
              'references' => 'references · 参考资料',
              'assets' => 'assets · 素材',
              _ => entry.key,
            }, style: const TextStyle(fontSize: 15)),
            childrenPadding: const EdgeInsets.only(left: 12),
            children: _level(context, '$root${entry.key}/', entry.value),
          ),
    ];
  }

  Future<void> _open(BuildContext context, String path) async {
    if (!files.current) return;
    var view = files.entries[path]!();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => files.guarded(
          StatefulBuilder(
            builder: (context, setLocal) => FutureBuilder<Widget>(
              future: view,
              builder: (_, snapshot) =>
                  snapshot.data ??
                  Scaffold(
                    appBar: _detailAppBar(path.split('/').last),
                    body: Padding(
                      padding: const EdgeInsets.all(20),
                      child: snapshot.hasError
                          ? TextButton(
                              onPressed: () => setLocal(() => view = files.entries[path]!()),
                              child: const Text('暂时无法查看此文件，点此重试'),
                            )
                          : const _SkillSourcePlaceholder(),
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
  }
}
