import 'package:flutter/material.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/database_service.dart';
import 'learning_controls.dart';
import 'pi_press_theme.dart';

Future<bool> confirmNoteRecycle(
  BuildContext context, {
  String target = '这条笔记',
}) async {
  final revisions = CapabilityCloudSync.instance.emailSessionRevision;
  final revision = revisions.value;
  final days = DatabaseService.deletedNotebookRetention.inDays;
  final confirmed = await showLearningDialog<bool>(
    context: context,
    builder: (dialog) => PiPressTheme(
      child: AlertDialog(
        title: Text('将$target移入回收站？'),
        content: Text('$days 天内可在回收站恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text('移入回收站', style: TextStyle(color: Colors.red.shade800)),
          ),
        ],
      ),
    ),
  );
  return confirmed == true && context.mounted && revision == revisions.value;
}
