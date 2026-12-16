import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../widgets/pi_page.dart';
import '../widgets/pi_settings_ui.dart';

class AgentEvaluationReport {
  const AgentEvaluationReport(this.cases, this.metrics);
  final int cases;
  final Map<String, ({int samples, double? score})> metrics;
  static const labels = {
    'tool_accuracy': '工具调用准确率',
    'retrieval_recall': '知识检索召回率',
    'citation_precision': '回答引用准确率',
    'memory_recall': '记忆召回率',
    'compression_retention': '上下文压缩保留率',
    'recovery_success': '任务恢复成功率',
  };

  factory AgentEvaluationReport.parse(String text) {
    final json = jsonDecode(text);
    if (json is! Map || json['cases'] is! int) throw const FormatException();
    final cases = json['cases'] as int;
    if (cases < 0) throw const FormatException();
    final metrics = <String, ({int samples, double? score})>{};
    for (final key in labels.keys) {
      final row = json[key];
      if (row is! Map) throw const FormatException();
      final samples = row['samples'], score = row['score'];
      if (samples is! int ||
          samples < 0 ||
          samples > cases ||
          (samples == 0
              ? score != null
              : score is! num || !score.isFinite || score < 0 || score > 1)) {
        throw const FormatException();
      }
      metrics[key] = (samples: samples, score: (score as num?)?.toDouble());
    }
    return AgentEvaluationReport(cases, metrics);
  }
}

class AgentEvaluationReportTile extends StatelessWidget {
  const AgentEvaluationReportTile({super.key});
  @override
  Widget build(BuildContext context) => SettingsGroup(
    children: [
      SettingsRow(
        icon: PhosphorIconsRegular.folder,
        title: '打开本机评测报告',
        detail: '本机导入，不随上方筛选条件变化',
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(
            settings: const RouteSettings(name: '/pi/settings/usage/report'),
            builder: (_) => const _ReportPage(),
          ),
        ),
      ),
    ],
  );
}

class _ReportPage extends StatefulWidget {
  const _ReportPage();
  @override
  State<_ReportPage> createState() => _ReportTileState();
}

class _ReportTileState extends State<_ReportPage> {
  AgentEvaluationReport? _report;
  String? _error;
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final selection = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (!mounted || selection.isEmpty) return;
      final file = selection.single;
      const limit = 64 * 1024;
      final length = await file.length();
      if (length != null && length > limit) throw const FormatException();
      final bytes = <int>[];
      await for (final chunk in file.readAsByteStream()) {
        if (!mounted) return;
        if (bytes.length + chunk.length > limit) throw const FormatException();
        bytes.addAll(chunk);
      }
      final report = AgentEvaluationReport.parse(utf8.decode(bytes));
      if (mounted) {
        setState(() {
          _report = report;
          _error = null;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _report = null;
          _error = '请选择评测工具导出的 JSON 汇总文件（最大 64 KB）。';
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: settingsGround,
    appBar: settingsBar(context, '本机评测报告'),
    body: SettingsBody(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '本机导入',
                      style: TextStyle(color: piPageInk, fontSize: 16),
                    ),
                  ),
                  TextButton(
                    onPressed: _opening ? null : _open,
                    style: TextButton.styleFrom(foregroundColor: piPageInk),
                    child: Text(_opening ? '正在读取…' : '选择文件'),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              Text(
                _error ??
                    (_report == null
                        ? '请选择评测工具导出的 JSON 汇总文件（最大 64 KB）。'
                        : '共 ${_report!.cases} 个评测用例。'),
                style: TextStyle(
                  fontSize: 14,
                  color: _error == null ? settingsMuted : piPageRed,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        if (_report case final report?)
          SettingsGroup(
            title: '评测结果',
            children: [
              for (final entry in report.metrics.entries)
                SettingsValue(
                  AgentEvaluationReport.labels[entry.key]!,
                  entry.value.score == null
                      ? '未测'
                      : '${(entry.value.score! * 100).toStringAsFixed(1)}% · ${entry.value.samples} 个样本',
                ),
            ],
          ),
      ],
    ),
  );
}
