import 'dart:async';

import 'package:flutter/material.dart';

import '../data/capability_cloud_sync.dart';
import '../data/capability_models.dart' show toolMenuVisible;
import 'official_tool_scope.dart';
import 'ui_extension_web_view.dart';

class UiExtensionEntry {
  const UiExtensionEntry._(
    this.capabilityId,
    this.versionId,
    this.extensionId,
    this.slot,
    this.renderer,
    this.component,
    this.title,
    this.text,
    this.action,
    this.webHtml,
    this.pluginName,
  );

  final String capabilityId,
      versionId,
      extensionId,
      slot,
      renderer,
      component,
      title;
  final String? text, action, webHtml, pluginName;

  static UiExtensionEntry? parse(Map<String, dynamic> row) {
    if (row['authorized'] != true || row['component_version'] != 1) return null;
    for (final key in [
      'capability_id',
      'version_id',
      'extension_id',
      'slot',
      'renderer',
      'component',
      'title',
    ]) {
      if (row[key] is! String || (row[key] as String).isEmpty) return null;
    }
    if (row['text'] != null && row['text'] is! String ||
        row['action'] != null && row['action'] is! String ||
        row['web_html'] != null && row['web_html'] is! String) {
      return null;
    }
    final valid = switch ((row['renderer'], row['component'], row['slot'])) {
      ('native', 'reader.annotation.toolbar', 'reader.toolbar') ||
      ('native', 'reader.annotation.overlay', 'reader.overlay') ||
      ('native', 'reader.annotation.sidebar', 'reader.sidebar') ||
      ('native', 'host.action', 'chat.action' || 'workspace.panel') ||
      (
        'schema',
        'host.card',
        'reader.toolbar' ||
            'reader.overlay' ||
            'reader.sidebar' ||
            'workspace.panel' ||
            'chat.action' ||
            'chat.message' ||
            'task.status',
      ) ||
      ('web', 'web.view', 'workspace.panel') => true,
      _ => false,
    };
    if (!valid) return null;
    final action = row['action'];
    if (!const {
      null,
      'workspace.open',
      'reader.annotate',
      'chat.select',
    }.contains(action)) {
      return null;
    }
    final name = row['plugin_id'];
    if (action == 'chat.select' &&
        (row['slot'] != 'chat.action' || name is! String || name.isEmpty)) {
      return null;
    }
    return UiExtensionEntry._(
      row['capability_id'],
      row['version_id'],
      row['extension_id'],
      row['slot'],
      row['renderer'],
      row['component'],
      row['title'],
      row['text'],
      row['action'],
      row['web_html'],
      name is String ? name : null,
    );
  }

  String get identity => '$capabilityId/$versionId/$extensionId';
}

typedef UiExtensionAuthorize = Future<bool> Function();
typedef UiExtensionNativeBuilder =
    Widget Function(BuildContext, UiExtensionEntry, UiExtensionAuthorize);

/// A single in-memory directory shared by all slots, including modal routes.
class UiExtensionHost extends StatefulWidget {
  const UiExtensionHost({super.key, required this.child, this.cloud});
  final Widget child;
  final CapabilityCloudSync? cloud;

  @override
  State<UiExtensionHost> createState() => _UiExtensionHostState();
}

class _UiExtensionHostState extends State<UiExtensionHost>
    with WidgetsBindingObserver {
  late final cloud = widget.cloud ?? CapabilityCloudSync.instance;
  List<UiExtensionEntry> entries = const [];
  int generation = 0;
  Timer? refresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cloud.uiExtensionsRevision.addListener(_invalidate);
    _start();
  }

  void _start() {
    refresh?.cancel();
    refresh = Timer.periodic(const Duration(minutes: 1), (_) => _reload());
    unawaited(_reload());
  }

  void _invalidate() {
    if (refresh?.isActive != true) return;
    setState(() => entries = const []);
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final request = ++generation;
    unawaited(
      cloud.loadBuiltinSkillSettings().catchError((Object _) {
        // Retain the last known policy during temporary network failures.
      }),
    );
    List<UiExtensionEntry> next;
    try {
      final rows = await cloud.listUiExtensions();
      next = rows
          .map(UiExtensionEntry.parse)
          .whereType<UiExtensionEntry>()
          .toList();
    } catch (_) {
      next = const [];
    }
    if (mounted &&
        request == generation &&
        (entries.isNotEmpty || next.isNotEmpty)) {
      setState(() => entries = next);
    }
  }

  bool _visible(UiExtensionEntry entry) {
    final overrides = cloud.menuOverrides.value;
    if (entry.slot.startsWith('reader.') &&
        !cloud.toolAvailable(readingPluginId)) {
      return false;
    }
    return overrides != null &&
        toolMenuVisible('cap:${entry.capabilityId}', overrides);
  }

  Future<bool> authorize(UiExtensionEntry entry) async {
    if (!_visible(entry) ||
        entry.action == null ||
        !entries.any((e) => e.identity == entry.identity)) {
      return false;
    }
    final session = cloud.emailSessionRevision.value;
    final revision = cloud.uiExtensionsRevision.value;
    try {
      await cloud.authorizeUiExtensionAction(
        capabilityId: entry.capabilityId,
        versionId: entry.versionId,
        extensionId: entry.extensionId,
        action: entry.action!,
      );
      return mounted &&
          session == cloud.emailSessionRevision.value &&
          revision == cloud.uiExtensionsRevision.value &&
          _visible(entry) &&
          entries.any((e) => e.identity == entry.identity);
    } catch (_) {
      if (mounted) _invalidate();
      return false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => entries = const []);
      _start();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      refresh?.cancel();
      generation++;
      if (entries.isNotEmpty) setState(() => entries = const []);
    }
  }

  @override
  void dispose() {
    refresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    cloud.uiExtensionsRevision.removeListener(_invalidate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = cloud.emailSessionRevision.value;
    return OfficialToolScope(
      notifier: cloud.officialTools,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          cloud.officialTools,
          cloud.menuOverrides,
        ]),
        builder: (context, _) => UiExtensionDirectory(
          session: session,
          entries: entries.where(_visible).toList(growable: false),
          authorize: (entry) => cloud.emailSessionRevision.value == session
              ? authorize(entry)
              : Future.value(false),
          child: widget.child,
        ),
      ),
    );
  }
}

class UiExtensionDirectory extends InheritedWidget {
  const UiExtensionDirectory({
    super.key,
    required this.entries,
    required this.authorize,
    this.session = 0,
    required super.child,
  });
  final List<UiExtensionEntry> entries;
  final int session;
  final Future<bool> Function(UiExtensionEntry) authorize;
  @override
  bool updateShouldNotify(UiExtensionDirectory oldWidget) =>
      session != oldWidget.session ||
      entries != oldWidget.entries ||
      authorize != oldWidget.authorize;
}

class UiExtensionSlot extends StatelessWidget {
  const UiExtensionSlot({
    super.key,
    required this.slot,
    this.nativeBuilder,
    this.onSelectCapability,
    this.capabilityId,
    this.status,
    this.renderer,
  });
  final String slot;
  final String? capabilityId, status, renderer;
  final UiExtensionNativeBuilder? nativeBuilder;
  final ValueChanged<Map<String, Object?>>? onSelectCapability;

  @override
  Widget build(BuildContext context) {
    final directory = context
        .dependOnInheritedWidgetOfExactType<UiExtensionDirectory>();
    if (directory == null) return const SizedBox.shrink();
    final children = <Widget>[];
    for (final entry in directory.entries.where(
      (e) =>
          e.slot == slot &&
          (renderer == null || renderer == e.renderer) &&
          (capabilityId == null || capabilityId == e.capabilityId),
    )) {
      Future<bool> authorize() => directory.authorize(entry);
      Future<void> selectCapability() async {
        if (!await authorize() || !context.mounted) return;
        onSelectCapability?.call({
          'type': 'plugin',
          'id': entry.capabilityId,
          'version_id': entry.versionId,
          'name': entry.pluginName,
          'display_name': entry.pluginName,
        });
      }

      Future<void> openWorkspace() async {
        if (slot == 'workspace.panel' && capabilityId != null) return;
        if (entry.action == 'workspace.open') {
          if (!await authorize() || !context.mounted) return;
        } else if (slot != 'workspace.panel') {
          return;
        }
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _WorkspacePage(
              openerId: entry.identity,
              session: directory.session,
            ),
          ),
        );
      }

      if (entry.action == 'chat.select' && onSelectCapability == null) continue;
      final onTap = switch (entry.action) {
        'chat.select' => selectCapability,
        'workspace.open' => openWorkspace,
        _ => null,
      };
      Widget? child;
      if (entry.renderer == 'native' && entry.component.startsWith('reader.')) {
        child = nativeBuilder?.call(context, entry, authorize);
      } else if (entry.renderer == 'web' && entry.webHtml != null) {
        child = capabilityId == null
            ? TextButton(onPressed: openWorkspace, child: Text(entry.title))
            : UiExtensionWebView(
                html: entry.webHtml!,
                title: entry.title,
                authorize: authorize,
              );
      } else if (entry.renderer == 'schema') {
        child = ListTile(
          dense: true,
          title: Text(
            entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: entry.text != null || status != null
              ? Text(
                  [?entry.text, ?status].join(' · '),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                )
              : null,
          onTap: onTap,
        );
      } else if (entry.component == 'host.action') {
        child = TextButton(onPressed: onTap, child: Text(entry.title));
      }
      if (child != null) {
        children.add(KeyedSubtree(key: ValueKey(entry.identity), child: child));
      }
    }
    if (children.isEmpty) return const SizedBox.shrink();
    if (slot == 'chat.action' || slot == 'task.status') {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 64),
        child: SingleChildScrollView(
          primary: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );
    }
    if (children.length == 1) return children.single;
    return Column(mainAxisSize: MainAxisSize.min, children: children);
  }
}

class _WorkspacePage extends StatelessWidget {
  const _WorkspacePage({required this.openerId, required this.session});
  final String openerId;
  final int session;

  @override
  Widget build(BuildContext context) {
    final directory = context
        .dependOnInheritedWidgetOfExactType<UiExtensionDirectory>();
    final entry = directory?.session == session
        ? directory!.entries.where((e) => e.identity == openerId).firstOrNull
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(entry?.title ?? '插件面板')),
      body: entry == null
          ? const Center(child: Text('此插件面板已关闭'))
          : ListView(
              children: [
                UiExtensionSlot(
                  slot: 'workspace.panel',
                  capabilityId: entry.capabilityId,
                ),
              ],
            ),
    );
  }
}
