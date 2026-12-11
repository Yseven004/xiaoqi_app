import 'package:genkit/genkit.dart' show CancellationToken;

import 'agent_capability_catalog.dart';
import 'capability_import_service.dart';
import 'capability_import_jobs.dart';
import 'mcp_connection_service.dart';
import 'official_catalog.dart';
import 'skill_market.dart';
import 'store.dart';

class AgentCapabilityOperations {
  AgentCapabilityOperations(
    this.store,
    this.tenant,
    this.mcp, {
    required this.importJobs,
  });

  final CloudStore store;
  final String tenant;
  final McpConnectionService mcp;
  final CapabilityImportJobs importJobs;
  CapabilityImportService get imports => importJobs.imports;

  static String id(Object? value) {
    if (value is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(value)) {
      throw const FormatException('扩展标识无效，请使用工具返回的准确标识');
    }
    return value;
  }

  static int revision(Object? value) {
    if (value is! int || value < 1) throw const FormatException('请先读取实际版本');
    return value;
  }

  StoredDocument owned(Object? rawId, {bool allowDeleted = false}) {
    final capability = store.get('cap/$tenant/${id(rawId)}');
    if (capability == null ||
        OfficialPackageRetirements(store).isRetiredInstallation(capability.value) ||
        (!allowDeleted && capability.value['deleted_at'] != null)) {
      throw const FormatException('个人扩展不存在，请先查询个人列表');
    }
    return capability;
  }

  List<Map<String, dynamic>> listPersonal(String query) {
    final word = query.trim().toLowerCase();
    final retired = OfficialPackageRetirements(store);
    return [
          for (final (_, doc) in store.list('cap/$tenant/', limit: 200))
            if (doc.value['deleted_at'] == null &&
                !retired.isRetiredInstallation(doc.value))
              personalCapabilitySummary(doc),
        ]
        .where((item) {
          return word.isEmpty ||
              [
                item['name'],
                item['slug'],
                item['id'],
              ].any((name) => name.toString().toLowerCase().contains(word));
        })
        .take(30)
        .toList();
  }

  Map<String, dynamic> market(Object? rawId, Object? expectedRevision) {
    final publicationId = id(rawId);
    final row = SkillMarket(store).publicationFor(tenant, publicationId);
    if (row == null) {
      throw const FormatException('市场条目不可用，请重新搜索');
    }
    if (expectedRevision != row.revision) throw RevisionConflict(publicationId);
    return marketCapabilityCandidate(store, tenant, row);
  }

  Map<String, dynamic> github(Object? rawInspection, Object? rawCandidate) {
    final inspection = imports.getInspection(tenant, id(rawInspection));
    final candidateId = id(rawCandidate);
    final candidate = (inspection['candidates'] as List)
        .whereType<Map>()
        .where((candidate) => candidate['id'] == candidateId)
        .firstOrNull;
    if (inspection['source_type'] != 'github' ||
        candidate == null ||
        candidate['status'] == 'unsupported') {
      throw const FormatException('这个 GitHub 扩展不支持安装');
    }
    return {
      ...Map<String, dynamic>.from(candidate),
      'source': 'github',
      'inspection_id': inspection['id'],
      'candidate_id': candidateId,
      'commit': inspection['commit'],
      'source_url': inspection['source_url'],
      'requested_url': inspection['requested_url'],
      'ref': inspection['ref'],
      'candidate_count': (inspection['candidates'] as List).length,
    };
  }

  Future<Map<String, dynamic>> inspectGithub(
    String url, {
    required CancellationToken cancellation,
  }) async {
    final job = importJobs.start(
      tenant,
      install: false,
      parent: cancellation,
      work: (token) async => {
        'inspection': await imports.inspect(tenant, url, cancellation: token),
      },
    );
    final result = await job.result;
    cancellation.throwIfCancelled();
    if (result['status'] != 'completed')
      throw FormatException(result['message'].toString());
    return {
      ...Map<String, dynamic>.from(result['inspection'] as Map),
      'job_id': job.id,
    };
  }

  Future<Map<String, dynamic>> checkUpdate(
    StoredDocument installed, {
    required CancellationToken cancellation,
  }) async {
    final value = installed.value;
    final source = value['source'] as Map?;
    switch (value['origin']) {
      case 'github':
        final url = source?['requested_url']?.toString() ?? '';
        final inspection = await inspectGithub(url, cancellation: cancellation);
        final candidates = (inspection['candidates'] as List)
            .whereType<Map>()
            .where(
              (candidate) =>
                  candidate['root'] == source?['root'] &&
                  candidate['kind'] == value['kind'],
            );
        if (candidates.length != 1 ||
            candidates.single['status'] == 'unsupported') {
          throw const FormatException('原来源未找到同一扩展，已保留原安装');
        }
        final candidate = github(inspection['id'], candidates.single['id']);
        return {
          'installed': personalCapabilitySummary(installed),
          'candidate': candidate,
          'update_available': candidate['commit'] != source?['commit'],
        };
      case 'market':
        final publicationId = id(source?['publication_id']);
        if (value['curated_capability_id'] != null) {
          await refreshOfficialCapability(store, publicationId);
        }
        cancellation.throwIfCancelled();
        final row = SkillMarket(store).publicationFor(tenant, publicationId);
        if (row == null) throw const FormatException('原市场条目不可用，已保留原安装');
        final candidate = marketCapabilityCandidate(store, tenant, row);
        return {
          'installed': personalCapabilitySummary(installed),
          'candidate': candidate,
          'update_available':
              candidate['version_id'] != value['current_version_id'],
        };
      default:
        return {
          'installed': personalCapabilitySummary(installed),
          'update_available': false,
          'status': value['origin'] == 'upload'
              ? 'new_package_required'
              : 'edit_personal_skill',
        };
    }
  }

  Future<Map<String, dynamic>> install(
    Map<String, dynamic> candidate, {
    StoredDocument? update,
    required CancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    final isMarket = candidate['source'] == 'market';
    final updateId = update == null ? null : id(update.value['id']);
    if (update != null && !matchesSource(update, candidate)) {
      throw const FormatException('更新必须使用同一来源和目录，已保留原安装');
    }
    final saved = isMarket
        ? SkillMarket(store).install(
            tenant,
            id(candidate['publication_id']),
            revision(candidate['publication_revision']),
            expectedInstallationRevision: update?.revision,
          )
        : await imports.install(
            tenant,
            id(candidate['inspection_id']),
            id(candidate['candidate_id']),
            updateId: updateId,
            expectedRevision: update?.revision,
            cancellation: cancellation,
          );
    return capabilityResult(saved, update == null ? 'installed' : 'updated');
  }

  bool matchesSource(StoredDocument record, Map<String, dynamic> candidate) {
    if (record.value['origin'] != candidate['source']) return false;
    final source = record.value['source'] as Map?;
    if (candidate['source'] == 'market') {
      return source?['publication_id'] == candidate['publication_id'];
    }
    return source?['source_url'] == candidate['source_url'] &&
        source?['root'] == candidate['root'] &&
        (source?['ref'] == null || source?['ref'] == candidate['ref']);
  }

  bool hasUniquePersonalName(String name) =>
      listPersonal(name).where((record) => record['name'] == name).length == 1;

  bool hasUniqueMarketName(Map<String, dynamic> candidate) =>
      SkillMarket(store).publicationsFor(tenant).where((item) {
        final record = item.value['record'] as Map;
        final title = (record['presentation'] as Map?)?['title']
            ?.toString()
            .trim();
        return (title?.isNotEmpty == true ? title : record['name']) ==
            candidate['name'];
      }).length ==
      1;

  static bool updateNeedsApproval(StoredDocument current, Map candidate) {
    // Executable package behavior can change without a manifest change.
    if (current.value['kind'] != 'skill' ||
        candidate['kind'] != 'skill' ||
        candidate['source'] != 'github')
      return true;
    bool textOnly(Object? components) =>
        components is List &&
        components.length == 1 &&
        components.single is Map &&
        (components.single as Map)['type'] == 'skill' &&
        (components.single as Map)['status'] == 'supported' &&
        (components.single as Map)['has_scripts'] == false &&
        (components.single as Map)['has_dependencies'] == false;
    return !(textOnly(
          (current.value['compatibility'] as Map?)?['components'],
        ) &&
        textOnly(candidate['components']));
  }

  static Map<String, dynamic> capabilityResult(
    StoredDocument saved,
    String status,
  ) {
    final record = personalCapabilitySummary(saved);
    final activate = record['enabled'] == true && status != 'updated';
    return {
      'status': status,
      'record': record,
      if (activate)
        'task_binding': {
          'id': record['id'],
          'version_id': record['version_id'],
          'type': record['kind'],
          'name': record['name'],
        },
    };
  }

  List<Map<String, Object?>> matchingMcp({String? catalogId, Uri? url}) => [
    for (final connection in mcp.list(tenant))
      if ((catalogId != null && connection['catalog_id'] == catalogId) ||
          (url != null && connection['url'] == url.toString()))
        connection,
  ];

  static bool mcpReady(Map? connection) =>
      connection?['status'] == 'ready' &&
      (connection?['tool_count'] as num? ?? 0) > 0;

  Map<String, Object?> mcpConnection(Object? rawId) {
    final connectionId = id(rawId);
    final connection = mcp
        .list(tenant)
        .where((c) => c['id'] == connectionId)
        .firstOrNull;
    if (connection == null) throw const FormatException('找不到本人连接，请重新选择');
    return connection;
  }
}

/// Only host-owned, successful capability operations may supplement a task.
Iterable<Map<String, dynamic>> completedCapabilityBindings(Map? task) sync* {
  final authority = (task?['turn_scope'] as Map?)?['request_identity'];
  final operations = task?['scope_operations'];
  if (authority is! String || operations is! Map) return;
  for (final operation in operations.values.whereType<Map>()) {
    if (operation['effect'] != 'capability' ||
        operation['request_identity'] != authority ||
        operation['status'] != 'succeeded')
      continue;
    final result = operation['result'] as Map?;
    final binding = result?['task_binding'];
    if (binding is Map && binding['id'] is String) {
      yield Map<String, dynamic>.from(binding);
    }
  }
}
