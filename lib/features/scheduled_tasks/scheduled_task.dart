import 'dart:convert';
import 'dart:math';

enum ScheduleRepeat {
  once('仅一次'),
  daily('每天'),
  weekdays('工作日'),
  weekly('每周');

  const ScheduleRepeat(this.title);
  final String title;
}

const weekdayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
String _two(int n) => n.toString().padLeft(2, '0');
String clockText(int minutes) => '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
String dayText(DateTime date) =>
    '${date.year}-${_two(date.month)}-${_two(date.day)}';
const beijingOffset = 8 * 60;
DateTime beijingTime(int ms) => DateTime.fromMillisecondsSinceEpoch(
  ms,
  isUtc: true,
).add(const Duration(minutes: beijingOffset));

String stampText(int ms) {
  final d = beijingTime(ms);
  return '${dayText(d)} ${clockText(d.hour * 60 + d.minute)}';
}

/// The offset is pinned when a schedule is confirmed, even when travelling.
class ScheduleRule {
  const ScheduleRule({
    required this.repeat,
    required this.minute,
    required this.zone,
    required this.day,
    this.weekday = 1,
  });
  final ScheduleRepeat repeat;
  final int minute;
  final int zone;
  final int weekday;
  final String day;
  factory ScheduleRule.fromMap(Map raw) {
    final r = ScheduleRule(
      repeat: ScheduleRepeat.values.byName(raw['repeat'] as String),
      minute: raw['minute'] as int,
      zone: raw['zone'] as int,
      weekday: raw['weekday'] as int,
      day: raw['day'] as String,
    );
    if (r.minute < 0 ||
        r.minute >= 1440 ||
        r.zone < -720 ||
        r.zone > 840 ||
        r.weekday < 1 ||
        r.weekday > 7 ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(r.day) ||
        dayText(DateTime.parse('${r.day}T00:00:00Z')) != r.day) {
      throw const FormatException('定时任务时间无效');
    }
    return r;
  }

  Map<String, dynamic> toMap() => {
    'repeat': repeat.name,
    'minute': minute,
    'zone': zone,
    'weekday': weekday,
    'day': day,
  };

  int _occurrence(int now, {required bool next}) {
    final offset = Duration(minutes: zone);
    final local = DateTime.fromMillisecondsSinceEpoch(
      now,
      isUtc: true,
    ).add(offset);
    var d = repeat == ScheduleRepeat.once
        ? DateTime.parse('${day}T00:00:00Z')
        : DateTime.utc(local.year, local.month, local.day);
    for (var i = 0; i <= 7; i++) {
      final stamp = d
          .add(Duration(minutes: minute))
          .subtract(offset)
          .millisecondsSinceEpoch;
      if ((next ? stamp > now : stamp <= now) &&
          switch (repeat) {
            ScheduleRepeat.weekdays => d.weekday <= 5,
            ScheduleRepeat.weekly => d.weekday == weekday,
            _ => true,
          }) {
        return stamp;
      }
      if (repeat == ScheduleRepeat.once) break;
      d = d.add(Duration(days: next ? 1 : -1));
    }
    return 0;
  }

  int latest(int now) => _occurrence(now, next: false);
  int next(int now) => _occurrence(now, next: true);
  // Project a legacy rule onto the domestic clock without changing its
  // original recurrence, remote revision or authorization.
  int get _shifted => minute + beijingOffset - zone;
  int get beijingMinute => _shifted % 1440;
  int get _dayShift => (_shifted - beijingMinute) ~/ 1440;
  int get beijingWeekday => (weekday - 1 + _dayShift) % 7 + 1;
  String get beijingDay => _dayShift == 0
      ? day
      : dayText(
          DateTime.parse('${day}T00:00:00Z').add(Duration(days: _dayShift)),
        );
  String get repeatLabel => repeat == ScheduleRepeat.weekdays && _dayShift != 0
      ? '${weekdayNames[_dayShift % 7]}至${weekdayNames[(4 + _dayShift) % 7]}'
      : repeat.title;
  String get label {
    final period = switch (repeat) {
      ScheduleRepeat.once => beijingDay,
      ScheduleRepeat.weekly => '每${weekdayNames[beijingWeekday - 1]}',
      _ => repeatLabel,
    };
    return '$period ${clockText(beijingMinute)}';
  }
}

class ScheduleMaterial {
  const ScheduleMaterial({required this.name, this.notebook, this.text});
  final String name;
  final int? notebook;
  final String? text;
  factory ScheduleMaterial.fromMap(Map value) => ScheduleMaterial(
    name: value['name'] as String,
    notebook: value['notebook'] as int?,
    text: value['text'] as String?,
  );
  Map<String, dynamic> toMap() => {
    'name': name,
    'notebook': notebook,
    'text': text,
  };
}

/// Public tool identification and the exact set of parameters approved by the owner.
/// Credentials are never sent to this client.
class ScheduleAction {
  const ScheduleAction({
    required this.label,
    required this.connection,
    required this.tool,
    required this.binding,
    required this.arguments,
  });
  final String label, connection, tool, binding;
  final Map<String, dynamic> arguments;
  factory ScheduleAction.fromMap(Map value) => ScheduleAction(
    label: value['label'],
    connection: value['connection'],
    tool: value['tool'],
    binding: value['binding'],
    arguments: Map<String, dynamic>.from(value['arguments'] ?? const {}),
  );
  Map<String, dynamic> toMap() => {
    'connection': connection,
    'label': label,
    'tool': tool,
    'binding': binding,
    'arguments': arguments,
  };
  String get details =>
      arguments.entries.map((e) => '${e.key}  ${e.value}').join('\n');
}

/// Report-only jobs stay entirely local until their due date. When the user
/// grants a source or an external action, only that job is registered.
class ScheduledTask {
  const ScheduledTask({
    required this.id,
    required this.instruction,
    required this.rule,
    required this.revision,
    required this.updated,
    required this.enabled,
    required this.reasoning,
    this.materials = const [],
    this.action,
    this.reader,
    this.skillId,
    this.skillName,
    this.generateImage = false,
    this.cancelled = false,
  });

  final String id, instruction, reasoning;
  final ScheduleRule rule;
  final int revision, updated;
  final bool enabled, cancelled, generateImage;
  final List<ScheduleMaterial> materials;
  final ScheduleAction? action, reader;
  final String? skillId, skillName;
  bool get registered =>
      enabled &&
      (materials.isNotEmpty ||
          action != null ||
          reader != null ||
          generateImage);
  String get title => instruction.split('\n').first.trim();
  static String newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  ScheduledTask changed({
    required bool enabled,
    required int now,
    bool? cancelled,
    bool revokeMaterials = false,
    bool revokeAction = false,
    bool revokeReader = false,
  }) => ScheduledTask(
    id: id,
    instruction: instruction,
    rule: rule,
    revision: revision + 1,
    updated: now,
    enabled: enabled,
    cancelled: cancelled ?? this.cancelled,
    generateImage: generateImage,
    reasoning: reasoning,
    materials: revokeMaterials ? const [] : materials,
    action: revokeAction ? null : action,
    reader: revokeReader ? null : reader,
    skillId: skillId,
    skillName: skillName,
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'revision': revision,
    'instruction': instruction,
    'rule': rule.toMap(),
    'updated': updated,
    'enabled': enabled,
    if (generateImage) 'generate_image': true,
    'cancelled': cancelled,
    'reasoning': reasoning,
    'materials': materials.map((e) => e.toMap()).toList(),
    'action': action?.toMap(),
    'reader': reader?.toMap(),
    'skill_id': skillId,
    'skill_name': skillName,
  };
  Map<String, dynamic> get request => {'id': id, 'revision': revision};
  Map<String, dynamic> get remote => {
    ...request,
    if (generateImage) 'generate_image': true,
    'rule': rule.toMap(),
    'instruction': instruction,
    'reasoning': reasoning,
    'sources': materials.map((m) => m.name).toList(),
    'action': action?.toMap(),
    'reader': reader?.toMap(),
    'skill_id': skillId,
  };

  factory ScheduledTask.decode(String text) {
    final m = jsonDecode(text) as Map;
    return ScheduledTask(
      id: m['id'],
      revision: m['revision'],
      instruction: m['instruction'],
      rule: ScheduleRule.fromMap(m['rule']),
      updated: m['updated'],
      enabled: m['enabled'],
      generateImage: m['generate_image'] == true,
      reasoning: m['reasoning'],
      cancelled: m['cancelled'] == true,
      materials: [for (final x in m['materials']) ScheduleMaterial.fromMap(x)],
      action: m['action'] == null ? null : ScheduleAction.fromMap(m['action']),
      reader: m['reader'] == null ? null : ScheduleAction.fromMap(m['reader']),
      skillId: m['skill_id'],
      skillName: m['skill_name'],
    );
  }
}

class ScheduledResult {
  const ScheduledResult({
    required this.taskId,
    required this.title,
    required this.due,
    required this.content,
    required this.success,
    required this.read,
    this.preview = '',
    this.synced,
    this.conversation,
    this.attachments = const [],
    this.notebooks = const {},
  });
  final String taskId, title, content;
  final String preview;
  static final _heading = RegExp(r'^\s*#{1,3}\s+(.+?)\s*(?:\r?\n|$)');
  String get _prefix => preview.isEmpty ? content : preview;
  String get reportTitle => success
      ? (_heading.firstMatch(_prefix)?.group(1)?.replaceAll('**', '') ?? title)
      : title;
  String get reportBody =>
      success ? content.replaceFirst(_heading, '') : content;
  String get excerpt => _prefix
      .replaceFirst(_heading, '')
      .replaceAll(RegExp(r'[*#`]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final int due;
  final bool success, read;
  final int? synced;
  final String? conversation;
  final List<ScheduleAttachment> attachments;
  final Map<int, String> notebooks;
  factory ScheduledResult.fromRow(
    Map row, [
    List<ScheduleAttachment> attachments = const [],
    Map<int, String> notebooks = const {},
  ]) => ScheduledResult(
    taskId: row['task'],
    title: row['title'],
    due: row['due'],
    content: row['content'] ?? '',
    preview: row['preview'] ?? '',
    success: row['success'] == 1,
    read: row['seen'] == 1,
    synced: row['synced'],
    conversation: row['conversation'],
    attachments: attachments,
    notebooks: notebooks,
  );
}

class ScheduleAttachment {
  const ScheduleAttachment(this.index, this.mime, this.size, {this.hash});
  final int index, size;
  final String mime;
  final String? hash;
  bool get image => const {
    'image/png',
    'image/jpeg',
    'image/webp',
    'image/gif',
  }.contains(mime);
  // Never forward an upstream path, filename or extension into a save dialog.
  String get name {
    final ext = switch (mime) {
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      'image/gif' => 'gif',
      'text/plain' => 'txt',
      'text/markdown' => 'md',
      'text/csv' => 'csv',
      'text/html' => 'html',
      'application/json' => 'json',
      'application/pdf' => 'pdf',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document' =>
        'docx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' =>
        'xlsx',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation' =>
        'pptx',
      'application/zip' => 'zip',
      'audio/wav' => 'wav',
      'audio/mpeg' => 'mp3',
      'audio/mp4' => 'm4a',
      'video/mp4' => 'mp4',
      'video/webm' => 'webm',
      _ => 'bin',
    };
    return '任务附件-${index + 1}.$ext';
  }
}
