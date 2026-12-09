import 'store.dart';

/// Owns the lifetime of the temporary task API response in CloudStore.
/// Genkit snapshots and resource objects can outlive the delivery response.
class TaskDeliveryRetention {
  TaskDeliveryRetention(this.store, {int Function()? now})
    : _now = now ?? _unixSeconds;

  final CloudStore store;
  final int Function() _now;
  static const _prefix = 'task-delivery-expiry/';
  static const _completed = {'completed', 'partially_completed'};
  static const lifetimeSeconds = 24 * 60 * 60;

  void recordCompletion(String key) {
    store.writeTransaction(() {
      final document = store.get(key);
      if (document == null || !_completed.contains(document.value['status'])) {
        return;
      }
      final task = document.value;
      final previous = task['_delivery_due'] as String?;
      if (previous != null &&
          task['_delivery_snapshot'] == task['agent_snapshot_id'] &&
          task['_delivery_attempt'] == task['attempt']) {
        return;
      }
      if (previous != null) store.delete(previous);
      final expires = _now() + lifetimeSeconds;
      final due = '$_prefix${expires.toString().padLeft(12, '0')}/$key';
      final timed = {
        ...task,
        '_delivery_due': due,
        '_delivery_snapshot': task['agent_snapshot_id'],
        '_delivery_attempt': task['attempt'],
        'delivery_expires_at': expires,
      }..remove('delivery_removed_at');
      store.put(key, timed, document.revision);
      store.put(due, {'task': key, 'due': expires}, null);
    });
  }

  bool acknowledgePlainReply(String key, String snapshotId) {
    return store.writeTransaction(() {
      final task = store.get(key);
      if (task == null ||
          !_sameCompletion(task.value) ||
          task.value['status'] != 'completed' ||
          task.value['agent_snapshot_id'] != snapshotId ||
          const [
            'artifacts',
            'draft_files',
            'learning_notes',
            'material_evidence',
            'reading_evidence',
          ].any((key) => _hasContent(task.value[key]))) {
        return false;
      }
      final due = task.value['_delivery_due'];
      if (due is! String) return false;
      _removeReply(key, task, due);
      return true;
    });
  }

  void sweep() {
    final now = _now();
    // The ordered index contains only small deadline records.
    for (final (index, entry) in store.list(_prefix, limit: 32)) {
      if ((entry.value['due'] as int) > now) break;
      final key = entry.value['task'] as String;
      store.writeTransaction(() {
        final task = store.get(key);
        if (task != null &&
            task.value['_delivery_due'] == index &&
            _sameCompletion(task.value)) {
          _removeReply(key, task, index);
        } else {
          store.delete(index);
        }
      });
    }
  }

  bool isExpired(Map<String, dynamic> task) =>
      _sameCompletion(task) &&
      (task['delivery_removed_at'] != null ||
          (task['delivery_expires_at'] as int? ?? _now() + 1) <= _now());

  bool _sameCompletion(Map<String, dynamic> task) =>
      _completed.contains(task['status']) &&
      task['_delivery_snapshot'] == task['agent_snapshot_id'] &&
      task['_delivery_attempt'] == task['attempt'];

  void _removeReply(String key, StoredDocument task, String index) {
    if (task.value['delivery_removed_at'] != null) return;
    final events = (task.value['events'] as List? ?? const []).whereType<Map>();
    final lastSeq = events.lastOrNull?['seq'] as int?;
    store.put(
      key,
      {
        ...task.value,
        'delivery_removed_at': _now(),
        'events': [
          if (lastSeq != null)
            {
              'type': 'status',
              'seq': lastSeq,
              'status': task.value['status'],
              'created_at': _now(),
            },
        ],
      }..remove('result'),
      task.revision,
    );
    store.delete(index);
  }

  static bool _hasContent(Object? value) => switch (value) {
    null => false,
    List() => value.isNotEmpty,
    Map() => value.isNotEmpty,
    _ => true,
  };
  static int _unixSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;
}
