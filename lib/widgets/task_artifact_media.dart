import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'note_editor_media_players.dart';

/// Uses an app-private temporary file, not a bearer URL or a shared download.
/// The player holds the lease through full screen route teardown.
class TaskArtifactMedia extends StatefulWidget {
  const TaskArtifactMedia({
    super.key,
    required this.video,
    required this.load,
    required this.extension,
    required this.download,
  });
  final bool video;
  final Future<Uint8List> Function() load;
  final String extension;
  final Widget download;

  @override
  State<TaskArtifactMedia> createState() => _TaskArtifactMediaState();
}

class _TaskArtifactMediaState extends State<TaskArtifactMedia> {
  File? _media;
  bool _closed = false;

  Future<File> _resolve() async {
    if (_media case final media?) return media;
    final bytes = await widget.load();
    if (!mounted || _closed) throw StateError('预览已关闭');
    final directory = await Directory.systemTemp.createTemp('pi-media-');
    final extension = RegExp(r'^[a-z0-9]{1,10}$').hasMatch(widget.extension)
        ? widget.extension
        : (widget.video ? 'mp4' : 'mp3');
    final file = File('${directory.path}/media.$extension');
    try {
      await file.writeAsBytes(bytes, flush: true);
      if (!mounted || _closed) throw StateError('预览已关闭');
      return _media = file;
    } on Object {
      await _remove(file);
      rethrow;
    }
  }

  Future<void> _remove(File file) async {
    try {
      if (await file.exists()) await file.delete();
      await file.parent.delete();
    } on FileSystemException {
      // A desktop codec can release its file handle after the player.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      try {
        if (await file.exists()) await file.delete();
        await file.parent.delete();
      } on FileSystemException {
        // System temporary storage may already have been cleared.
      }
    }
  }

  void _release() {
    _closed = true;
    if (_media case final file?) unawaited(_remove(file));
    _media = null;
  }

  @override
  Widget build(BuildContext context) => widget.video
      ? ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              NoteEditorVideoPlayer(
                resolve: _resolve,
                onReleased: _release,
                showInlineTimeline: true,
              ),
              Positioned(
                top: 8,
                right: 8,
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: ColoredBox(
                      color: const Color(0x99ffffff),
                      child: SizedBox.square(
                        dimension: 48,
                        child: Center(child: widget.download),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        )
      : Row(
          children: [
            Expanded(
              child: NoteEditorAudioPlayer(
                inline: true,
                onReleased: _release,
                resolve: () async => DeviceFileSource((await _resolve()).path),
              ),
            ),
            widget.download,
          ],
        );
}
