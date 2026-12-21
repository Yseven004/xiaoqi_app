import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../capabilities/data/capability_cloud_sync.dart';
import '../../widgets/companion_annotation_sheet.dart' show guardPrivateAnnotationContent;

/// Null result means cancel. A result without a file requests system audio
/// import instead. Only a completed, nonempty recording can leave the sheet.
typedef NoteRecording = ({File? file, String name});

Future<NoteRecording?> recordNoteAudio(BuildContext context) {
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  return showModalBottomSheet<NoteRecording>(
    context: context,
    useSafeArea: true,
    backgroundColor: Colors.white,
    builder: (_) => guardPrivateAnnotationContent(revision, const _RecordingSheet()),
  );
}

Future<void> discardNoteRecording(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Only the app's temporary recording. Never remove a picked file.
  }
}

class _RecordingSheet extends StatefulWidget {
  const _RecordingSheet();
  @override
  State<_RecordingSheet> createState() => _RecordingState();
}

class _RecordingState extends State<_RecordingSheet> with WidgetsBindingObserver {
  AudioRecorder? _recorder;
  final _elapsed = Stopwatch();
  Timer? _timer;
  File? _pending;
  String? _error;
  bool _busy = false, _closed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _elapsed.isRunning) unawaited(_cancel());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _closed = true;
    if (!_busy) unawaited(_release());
    super.dispose();
  }

  Future<void> _release() async {
    _timer?.cancel();
    _elapsed.stop();
    final recorder = _recorder;
    final file = _pending;
    _recorder = null;
    _pending = null;
    try {
      if (file != null) await recorder?.cancel();
    } catch (_) {}
    try {
      await recorder?.dispose();
    } catch (_) {}
    if (file != null) await discardNoteRecording(file);
  }

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() => _busy = true);
    await _release();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final recorder = _recorder ??= AudioRecorder();
      if (_elapsed.isRunning) {
        _timer?.cancel();
        _elapsed.stop();
        final path = await recorder.stop();
        final file = _pending;
        if (file == null ||
            path == null ||
            !(await file.exists()) ||
            await file.length() == 0) {
          throw StateError('没有音频');
        }
        if (_closed || !mounted) return;
        _pending = null;
        final time = DateTime.now();
        String two(int v) => v.toString().padLeft(2, '0');
        final name =
            '录音 ${time.month}月${time.day}日 ${two(time.hour)}-${two(time.minute)}-${two(time.second)}.m4a';
        Navigator.pop<NoteRecording>(context, (file: file, name: name));
      } else {
        if (!await recorder.hasPermission()) {
          if (mounted) setState(() => _error = '未获得麦克风权限。可在系统设置中允许，或选择已有音频。');
          return;
        }
        final dir = await getTemporaryDirectory();
        if (_closed) return;
        _pending = File(p.join(dir.path, 'note-${CapabilityCloudSync.newTaskId()}.m4a'));
        await recorder.start(
          const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1, bitRate: 96000),
          path: _pending!.path,
        );
        if (_closed) return;
        _elapsed
          ..reset()
          ..start();
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() {});
        });
      }
    } catch (_) {
      await _release();
      if (mounted) setState(() => _error = '录音未保存，请检查麦克风和存储空间后重试。');
    } finally {
      if (_closed) {
        await _release();
      } else {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _elapsed.isRunning;
    final seconds = _elapsed.elapsed.inSeconds;
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                active ? '正在录音' : '录音',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  '${(seconds ~/ 60).toString().padLeft(2, "0")}:${(seconds % 60).toString().padLeft(2, "0")}',
                  style: const TextStyle(
                    fontSize: 32,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: Color(0xffa13631))),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                children: [
                  TextButton(onPressed: _busy ? null : _cancel, child: const Text('取消')),
                  FilledButton.icon(
                    onPressed: _busy ? null : _toggle,
                    icon: Icon(active ? Icons.stop : Icons.mic_none),
                    label: Text(active ? '停止并插入' : '开始录音'),
                  ),
                  if (!active)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () =>
                                Navigator.pop<NoteRecording>(context, (file: null, name: '')),
                      child: const Text('已有音频'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
