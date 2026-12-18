import 'package:flutter/material.dart';
import 'package:pi_resources/documents.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import 'agent_document_page.dart';

class AgentSystemComponents extends StatelessWidget {
  const AgentSystemComponents({
    this.query = '',
    this.cloud,
    this.limit,
    super.key,
  });

  final int? limit;
  static int count(String query) => _matching(query).length;

  static const title = 'Agent 系统组件';
  final String query;
  final CapabilityCloudSync? cloud;

  static const _first = [
    'skills',
    'plugins',
    'mcp-tools',
    'capabilities',
    'tool-design',
  ];
  static String _summary(Article a) =>
      a.id == 'capabilities' ? 'π 的 Agent 架构与各组件的协作方式' : a.summary;
  static final _ordered = [
    for (final id in _first) documents.singleWhere((a) => a.id == id),
    ...documents.where((a) => !_first.contains(a.id)),
  ];
  static Iterable<Article> _matching(String query) {
    final q = query.trim().toLowerCase();
    return title.toLowerCase().contains(q)
        ? _ordered
        : _ordered.where(
            (a) => a.matches(q) || _summary(a).toLowerCase().contains(q),
          );
  }

  static bool matchesSearch(String query) => _matching(query).isNotEmpty;

  @override
  Widget build(BuildContext context) => MarketCatalogGrid(
    children: [
      for (final a in _matching(query).take(limit ?? documents.length))
        Semantics(
          button: true,
          label: '${a.title}，${_summary(a)}',
          excludeSemantics: true,
          onTap: () => _open(context, a),
          child: InkWell(
            key: ValueKey('agent-component-${a.id}'),
            onTap: () => _open(context, a),
            child: MarketCatalogRow(
              name: a.title,
              description: _summary(a),
              icon: Builder(
                builder: (context) => SkillPresentationIcon({
                  'asset_path': a.id == 'memory'
                      ? '${marketAssets}detail/database.svg'
                      : '${marketAssets}components/${a.id}.svg',
                }, size: MarketCatalogLayout.of(context).iconSize),
              ),
              action: Builder(
                builder: (context) => Icon(
                  Icons.chevron_right_rounded,
                  color: marketMuted,
                  size:
                      MarketCatalogLayout.of(context) ==
                          MarketCatalogLayout.tablet
                      ? 22
                      : 18,
                ),
              ),
            ),
          ),
        ),
    ],
  );
  void _open(BuildContext context, Article a) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: a.path()),
        builder: (_) => AgentDocumentPage(article: a),
      ),
    );
  }
}

class AgentPlatformPage extends StatelessWidget {
  const AgentPlatformPage({super.key, this.cloud});

  final CapabilityCloudSync? cloud;

  @override
  Widget build(BuildContext context) => Theme(
    data: marketTheme(context),
    child: Scaffold(
      appBar: AppBar(title: const Text(AgentSystemComponents.title)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: AgentSystemComponents(cloud: cloud),
            ),
          ),
        ),
      ),
    ),
  );
}
