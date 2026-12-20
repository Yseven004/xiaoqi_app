/// Identifiers match the approved transparent WebP clips in assets/pi/.
enum PiPose {
  idle,
  found,
  cloud,
  type,
  stroke,
  stack,
  wink,
  wave,
  box,
  peek,
  read,
  code,
  flash,
  inspect,
  experiment,
  organize,
  listen,
  create,
  magic,
  infinite,
  happy,
  think,
  surprise,
  love,
  sleep,
  tired,
  idea;

  String get asset => 'assets/pi/$name.webp';

  String get stillAsset => switch (this) {
    found || read => 'assets/pi/$name.png',
    _ => asset,
  };

  PiPose? get response => switch (this) {
    type || code => wink,
    stroke || create => wave,
    stack || organize || read => peek,
    _ => null,
  };
}

/// A projection of the public progress rows. Never infers tool use from chat
/// content or a previous reply.
class PiActivity {
  const PiActivity({this.pose, this.foundStep, this.interrupted = false});

  final PiPose? pose;
  final String? foundStep;
  final bool interrupted;

  static PiActivity fromProgress({
    required bool generating,
    required String status,
    required String phase,
    required List<Map<String, Object?>> events,
    bool listening = false,
    bool preparing = false,
    bool drawing = false,
  }) {
    if (listening) return const PiActivity(pose: PiPose.listen);
    if (!generating && preparing) return const PiActivity(pose: PiPose.think);
    // A stop can clear generating in the same frame as the terminal status.
    if (const {
          'failed',
          'incomplete',
          'cancelled',
          'stopped',
          'waiting',
          'blocked',
          'paused',
          'permission',
          'waiting_for_user',
        }.contains(status) ||
        phase == 'waiting_permission') {
      return const PiActivity(interrupted: true);
    }
    if (!generating) return const PiActivity();
    String? found;
    PiPose? working;
    for (final row in events.reversed) {
      final tool = row['tool'];
      final count = row['source_count'];
      if (tool == 'web_search' &&
          row['status'] == 'completed' &&
          count is num &&
          count.isFinite &&
          count > 0) {
        found ??= row['step_id']?.toString();
      }
      if (row['status'] != 'running' || tool == null) continue;
      working ??= switch (tool) {
        'browser_action' ||
        'capture_webpage' ||
        'resolve_intent' ||
        'web_search' ||
        'find_book_material' ||
        'search_task_text' ||
        'inspect_book_source' ||
        'search_capability_market' => PiPose.inspect,
        'web_fetch' ||
        'read_task_material' ||
        'read_task_text_file' ||
        'read_skill_resource' ||
        'read_mcp_resource' => PiPose.read,
        'execute_python' || 'execute_shell' => PiPose.code,
        'execute_skill_script' => PiPose.experiment,
        'generate_image' => PiPose.create,
        'list_task_files' || 'task_plan' => PiPose.organize,
        'edit_task_text_file' || 'write_task_text_file' => PiPose.type,
        'use_skill' || 'run_plugin_command' => PiPose.magic,
        'prepare_task_dependencies' => PiPose.stack,
        _ => null,
      };
    }
    if (status == 'completed') return PiActivity(foundStep: found);
    return PiActivity(
      foundStep: found,
      pose:
          working ??
          (drawing
              ? PiPose.create
              : switch (phase) {
                  'reading_web' || 'reading_material' => PiPose.read,
                  'searching' => PiPose.inspect,
                  'generating_image' => PiPose.create,
                  'executing' => PiPose.code,
                  'answer' => PiPose.type,
                  _ => PiPose.think,
                }),
    );
  }
}
