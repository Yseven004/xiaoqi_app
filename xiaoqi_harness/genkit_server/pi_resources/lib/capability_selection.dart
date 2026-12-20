import 'builtin_catalog.dart';

/// A multi-label message also mirrors one item at its root for older clients.
/// Read the actual items once, without promoting a source to a tool.
Iterable<Map<String, Object?>> selectedTools(Object? selection) sync* {
  if (selection is! Map) return;
  var grouped = false;
  for (final key in ['selected_capabilities', 'selected_mcp_connections']) {
    final list = selection[key];
    if (list is! List || list.isEmpty) continue;
    grouped = true;
    for (final item in list.whereType<Map>()) {
      if (item['type'] != 'source') yield Map<String, Object?>.from(item);
    }
  }
  if (!grouped && selection['type'] != 'source') {
    yield Map<String, Object?>.from(selection);
  }
}

Map<String, Object?>? selectedAction(Object? selection, String id) =>
    selectedTools(
      selection,
    ).where((item) => item['type'] == 'action' && item['id'] == id).firstOrNull;

String? selectedBuiltinId(Map<String, Object?> item) {
  final id = item['id'];
  if (id is! String) return null;
  if (item['type'] == 'builtin_skill') return builtinExecutionId(id);
  return item['type'] == 'action' && id == createSkillId ? id : null;
}

/// Earlier stored receipts used just the package id and version.
bool isInstalledSelection(Map<String, Object?> item) =>
    item['type'] == 'skill' ||
    item['type'] == 'plugin' ||
    item['type'] == null && item['version_id'] is String;

/// Only installed packages belong in the versioned package list. The
/// capability field retains the original built-ins and per-turn actions.
Map<String, Object?> capabilityRequestFields(Map<String, Object?>? selection) {
  final items = selectedTools(selection).toList();
  return {
    if (selection != null && selection['type'] != 'source')
      'capability': selection,
    'selected_capabilities': [
      for (final item in items)
        if (isInstalledSelection(item)) item,
    ],
    'selected_mcp_connections': [
      for (final item in items)
        if (item['type'] == 'mcp') item,
    ],
  };
}

/// A later message may reuse the same skills within its branch. Never turn
/// an image request or a draft revision into a standing instruction.
Map<String, Object?>? followUpSelection(Object? selection) {
  if (selection is! Map) return null;
  final items = selectedTools(selection).toList();
  final reusable = items
      .where(
        (item) => const {
          'skill',
          'plugin',
          'builtin_skill',
          'mcp',
        }.contains(item['type']),
      )
      .toList();
  if (reusable.isEmpty) return null;
  if (reusable.length == items.length)
    return Map<String, Object?>.from(selection);
  if (reusable.length == 1) return reusable.single;
  final tools = reusable.where((item) => item['type'] != 'mcp').toList();
  final connections = reusable.where((item) => item['type'] == 'mcp').toList();
  return {
    ...reusable.last,
    if (tools.isNotEmpty) 'selected_capabilities': tools,
    if (connections.isNotEmpty) 'selected_mcp_connections': connections,
  };
}
