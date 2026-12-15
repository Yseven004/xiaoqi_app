import 'package:flutter/material.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import 'agent_evaluation_report.dart';
import 'agent_memory_page.dart';
import 'extension_market_page.dart';
import 'local_knowledge_search_page.dart';

enum _Component {
  capabilities('能力运行时', 'Capability Runtime', '管理已安装的技能、插件和 MCP 连接', 'gear'),
  ui('界面扩展', 'UI Extension Runtime', '查看插件挂载的位置、渲染方式和授权状态', 'table'),
  context('上下文管理', 'Context Manager', '查看当前模型的上下文预算', 'code'),
  memory('跨会话记忆', 'Memory Service', '管理本机记忆和自动提取设置', 'database'),
  knowledge('知识检索', 'Knowledge Service', '搜索本机资料并打开原文位置', 'search'),
  state('会话与任务', 'Session & State Manager', '查看当前任务状态和恢复规则', 'file-text'),
  security('权限与安全', 'Permission & Security Center', '管理插件权限和外部工具连接', 'info'),
  observability(
    '监控与评测',
    'Observability & Evaluation',
    '查看任务、模型调用和已报告用量',
    'research',
  ),
  review('安全审核', 'Safety Review', '添加、更新或发布工具时，自动检查它会访问什么、执行哪些操作。', 'info');

  const _Component(this.title, this.english, this.description, this.icon);
  final String title, english, description, icon;

  bool matches(String term) => [
    title,
    english,
    description,
  ].any((field) => field.toLowerCase().contains(term));
}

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

  static Iterable<_Component> _matching(String query) {
    final term = query.trim().toLowerCase();
    if (title.toLowerCase().contains(term)) return _Component.values;
    return _Component.values.where((component) => component.matches(term));
  }

  static bool matchesSearch(String query) => _matching(query).isNotEmpty;

  void _open(BuildContext context, _Component component) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => switch (component) {
          _Component.memory => const AgentMemoryPage(),
          _Component.knowledge => const LocalKnowledgeSearchPage(),
          _ => _ComponentPage(component, cloud ?? CapabilityCloudSync.instance),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MarketCatalogGrid(
    children: [
      for (final component in _matching(
        query,
      ).take(limit ?? _Component.values.length))
        MarketCatalogRow(
          key: ValueKey('agent-component-${component.name}'),
          name: component.title,
          description: component.description,
          icon: component == _Component.review
              ? const Icon(
                  Icons.verified_user_rounded,
                  color: Color(0xFF31A756),
                  size: 33,
                )
              : SkillPresentationIcon({
                  'asset_path': '${marketAssets}detail/${component.icon}.svg',
                }, size: MarketCatalogRow.iconSize),
          action: MarketRowSwitch.alwaysOn(name: component.title),
          onTap: component == _Component.review
              ? null
              : () => _open(context, component),
        ),
    ],
  );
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

class _ComponentPage extends StatelessWidget {
  const _ComponentPage(this.component, this.cloud);
  final _Component component;
  final CapabilityCloudSync cloud;

  Widget _marketLink(BuildContext context, ExtensionKind kind, String title) =>
      ListTile(
        title: Text(title),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ExtensionMarketPage(
              initialKind: kind,
              initialInstalled: true,
              canReturnToComposer: false,
              cloud: cloud,
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(component.title)),
    body: SafeArea(
      child: ListView(
        children: [
          if (component == _Component.observability)
            ValueListenableBuilder<int>(
              valueListenable: cloud.emailSessionRevision,
              builder: (_, revision, _) =>
                  AgentEvaluationReportTile(key: ValueKey(revision)),
            ),
          if (component == _Component.capabilities ||
              component == _Component.security ||
              component == _Component.ui) ...[
            _marketLink(
              context,
              ExtensionKind.plugin,
              component == _Component.capabilities ? '已安装的插件' : '查看和更改插件授权',
            ),
            if (component == _Component.capabilities)
              _marketLink(context, ExtensionKind.skill, '已安装的技能'),
            if (component != _Component.ui)
              _marketLink(context, ExtensionKind.mcp, '管理 MCP 连接'),
          ],
          if (component == _Component.state)
            const ListTile(
              title: Text('中断后的恢复'),
              subtitle: Text('仍获授权的只读任务可从检查点自动继续。涉及外部写入的任务需回到原会话确认继续。'),
            ),
          if (component != _Component.capabilities &&
              component != _Component.security)
            ValueListenableBuilder<int>(
              valueListenable: cloud.emailSessionRevision,
              builder: (context, revision, _) => _LiveDetails(
                key: ValueKey(revision),
                component: component,
                cloud: cloud,
              ),
            ),
        ],
      ),
    ),
  );
}

class _LiveDetails extends StatefulWidget {
  const _LiveDetails({super.key, required this.component, required this.cloud});
  final _Component component;
  final CapabilityCloudSync cloud;

  @override
  State<_LiveDetails> createState() => _LiveDetailsState();
}

class _LiveDetailsState extends State<_LiveDetails> {
  late Future<Map<String, dynamic>?> _snapshot = _read();

  @override
  void initState() {
    super.initState();
    if (widget.component == _Component.ui) {
      widget.cloud.uiExtensionsRevision.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    widget.cloud.uiExtensionsRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<Map<String, dynamic>?> _read() async {
    if (!await widget.cloud.hasLocalEmailSession) return null;
    if (widget.component == _Component.ui) {
      final items = await widget.cloud.listUiExtensions();
      return {'items': items, 'supported': widget.cloud.supportsUiExtensions};
    }
    return widget.cloud.agentObservability();
  }

  void _refresh() => setState(() => _snapshot = _read());

  Widget _row(String label, Object? value) =>
      ListTile(title: Text(label), subtitle: Text(value?.toString() ?? '暂无数据'));

  Widget _task(Map task) {
    final id = task['task_id'];
    return ExpansionTile(
      title: Text('任务 $id', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [task['last_model_id'], task['status']].nonNulls.join(' · '),
      ),
      children: [
        for (final (label, key) in const [
          ('任务标识', 'task_id'),
          ('请求标识', 'request_id'),
          ('会话标识', 'session_id'),
          ('模型调用', 'model_calls'),
          ('耗时（毫秒）', 'duration_ms'),
          ('错误类型', 'error_type'),
        ])
          if (task[key] != null)
            ListTile(
              title: Text(label),
              subtitle: SelectableText(task[key].toString()),
            ),
      ],
    );
  }

  List<Widget> _details(Map<String, dynamic> data) {
    if (data['supported'] == false && widget.component != _Component.ui) {
      return [const ListTile(title: Text('当前服务版本尚未提供运行数据，服务更新后可刷新查看'))];
    }
    switch (widget.component) {
      case _Component.ui:
        final items = data['items'] as List;
        if (data['supported'] == false) {
          return [const ListTile(title: Text('当前服务版本暂不支持界面扩展'))];
        }
        return [
          if (items.isEmpty) const ListTile(title: Text('尚无可用的界面扩展')),
          for (final item in items.whereType<Map>())
            ListTile(
              title: Text('${item['title']}'),
              subtitle: Text(
                "${item['slot']} · ${item['renderer']}\n${item['version_id']} · ${item['authorized'] == true ? '已授权' : '待授权'}",
              ),
            ),
        ];
      case _Component.context:
        final limits = data['context'] as Map? ?? const {};
        return [
          _row('当前模型', limits['model']),
          _row(
            limits['application_budget'] == true
                ? '应用上下文预算（token）'
                : '上下文窗口（token）',
            limits['context_tokens'],
          ),
          _row('最大输出（token）', limits['max_output_tokens']),
        ];
      case _Component.state:
        final statuses = data['task_statuses'] as Map? ?? const {};
        const names = {
          'running': '进行中',
          'completed': '已完成',
          'failed': '失败',
          'cancelled': '已停止',
          'aborted': '已中止',
          'queued': '排队中',
          'interrupted': '已中断',
          'awaiting_user': '等待回复',
          'awaiting_network_permission': '等待网络授权',
        };
        return [
          _row('有运行记录的任务', data['tasks']),
          for (final entry in statuses.entries)
            _row(names[entry.key] ?? entry.key.toString(), entry.value),
        ];
      case _Component.observability:
        return [
          _row('模型调用', data['model_calls']),
          _row('有用量记录的调用', data['usage_samples']),
          _row('输入 token', data['input_tokens']),
          _row('输出 token', data['output_tokens']),
          _row('可估算费用的调用', data['cost_samples']),
          _row('估算费用（美元）', data['estimated_cost_usd']),
          if (data['recent_tasks'] case final List recent
              when recent.isNotEmpty) ...[
            const ListTile(title: Text('最近任务')),
            for (final task in recent.whereType<Map>()) _task(task),
          ],
        ];
      default:
        return [];
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
    future: _snapshot,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const ListTile(title: Text('正在读取…'));
      }
      if (snapshot.hasError) {
        return ListTile(
          title: const Text('暂时无法读取组件状态'),
          trailing: TextButton(onPressed: _refresh, child: const Text('重试')),
        );
      }
      final data = snapshot.data;
      if (data == null) {
        return const ListTile(title: Text('登录后可查看当前账号的状态'));
      }
      return Column(
        children: [
          ..._details(data),
          TextButton(onPressed: _refresh, child: const Text('刷新')),
        ],
      );
    },
  );
}
