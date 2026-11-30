import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:uuid/uuid.dart';

import 'capability_import_service.dart';
import 'store.dart';

class CapabilityImportJobs {
  CapabilityImportJobs(this.store, this.imports);

  final CloudStore store;
  final CapabilityImportService imports;
  final _cancellations = <String, CancellationController>{};

  bool atCapacity(String tenant) =>
      store
          .list('import-job/$tenant/', limit: 1000)
          .where((entry) => entry.$2.value['status'] == 'running')
          .length >=
      2;

  void recoverInterrupted() {
    for (final (key, doc) in store.list('import-job/', limit: 1000)) {
      if (doc.value['status'] != 'running') continue;
      store.put(key, {
        ...doc.value,
        'status': 'failed',
        'message': '服务器重启中断了操作，请先核对实际安装结果再重试。',
      }, doc.revision);
    }
  }

  Map<String, dynamic>? cancel(String tenant, String id) {
    final key = 'import-job/$tenant/$id';
    final job = store.get(key)?.value;
    if (job == null) return null;
    _cancellations[key]?.cancel();
    return {'status': job['status'], 'cancel_requested': true};
  }

  ({String id, Future<Map<String, dynamic>> result}) start(
    String tenant, {
    required bool install,
    required Future<Map<String, dynamic>> Function(CancellationToken) work,
    CancellationToken? parent,
    String? operationId,
  }) {
    final id = operationId ?? const Uuid().v4();
    final key = 'import-job/$tenant/$id';
    final prior = store.get(key);
    if (prior != null) return (id: id, result: Future.value(prior.value));
    if (atCapacity(tenant)) throw StateError('已有导入或安装进行中，请稍后重试');
    final cancellation = CancellationController();
    store.put(key, {
      'id': id,
      'status': 'running',
      'operation': install ? 'install' : 'inspect',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, null);
    _cancellations[key] = cancellation;
    final unlink = parent?.link(cancellation);
    return (
      id: id,
      result: () async {
        Map<String, dynamic>? result;
        try {
          cancellation.token.throwIfCancelled();
          result = await work(cancellation.token);
          if (!install) cancellation.token.throwIfCancelled();
          // A cancellation after the install committed cannot undo it.
          return _finish(key, 'completed', result);
        } on Object catch (error) {
          final inspected = result?['inspection'];
          if (inspected is Map && inspected['id'] is String) {
            imports.discardInspection(tenant, inspected['id'] as String);
          }
          final cancelled = cancellation.token.isCancelled;
          return _finish(key, cancelled ? 'cancelled' : 'failed', {
            'message': cancelled
                ? '操作已取消。请查看实际安装状态。'
                : switch (error) {
                    FormatException() => error.message,
                    StateError() => error.message,
                    HttpException() => error.message,
                    _ => '操作失败，请先核对当前安装状态。',
                  },
          });
        } finally {
          unlink?.call();
          _cancellations.remove(key);
        }
      }(),
    );
  }

  Map<String, dynamic> _finish(
    String key,
    String status,
    Map<String, dynamic> result,
  ) {
    final current = store.get(key)!;
    return store.put(key, {
      ...current.value,
      'status': status,
      ...result,
    }, current.revision).value;
  }
}
