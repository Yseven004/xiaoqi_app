/// Each entry names a host implementation verified to perform a read. Plugin,
/// network, script, approval and newly registered tools require foreground use.
const backgroundReadTools = {
  'read_task_material',
  'read_task_text_file',
  'search_task_text',
  'list_task_files',
  'get_task_status',
  'delegate_to_reading_companion',
};

bool canContinueAgentRead(Map task) =>
    task['background_read_only'] == true &&
    task['background_effectful'] != true &&
    task['cancel_requested'] != true &&
    task['status'] == 'running' &&
    (task['scope_operations'] as Map? ?? const {}).values.every(
      (op) =>
          op is Map &&
          op['effect'] == 'read' &&
          const {
            'running',
            'succeeded',
            'failed',
            'not_submitted',
          }.contains(op['status']),
    ) &&
    (task['uncertain_network_scopes'] as Map? ?? const {}).isEmpty &&
    (task['steering_instructions'] as List? ?? const []).whereType<Map>().every(
      (i) => !const {'received', 'applying'}.contains(i['status']),
    );
