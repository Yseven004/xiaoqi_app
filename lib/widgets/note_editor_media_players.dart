import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import 'note_editor_host.dart';
import 'note_editor_media_layout.dart';

const _videoControlHighlight = Color(0x44FFFFFF);

/// Native audio can finish releasing its source while the event subscription
/// is still shutting down. Keep teardown bounded for temporary chat files.
Future<void> _releaseMedia(
  Future<void> disposal,
  VoidCallback? released,
) async {
  if (released == null) return disposal;
  try {
    await disposal.timeout(const Duration(seconds: 3));
  } on Object {
    // The owner also retries deletion if the codec still holds the handle.
  } finally {
    released();
  }
}

String _mediaTime(Duration value) {
  final seconds = value.inSeconds;
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';
}

mixin _PauseWhenHidden<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _lifecycle;
  bool get presentingFullscreen => false;
  Future<void> pausePlayback();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _pause);
  }

  void _pause() {
    unawaited(pausePlayback().catchError((Object _) {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false && !presentingFullscreen) {
      _pause();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}

class NoteEditorAudioPlayer extends StatefulWidget {
  const NoteEditorAudioPlayer({
    super.key,
    required this.resolve,
    this.inline = false,
    this.onReleased,
  });

  final Future<Source?> Function() resolve;
  final bool inline;
  final VoidCallback? onReleased;

  @override
  State<NoteEditorAudioPlayer> createState() => _NoteEditorAudioPlayerState();
}

class _NoteEditorAudioPlayerState extends State<NoteEditorAudioPlayer>
    with _PauseWhenHidden {
  final _player = AudioPlayer();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _loading = true;
  bool _failed = false;
  bool _playing = false;
  double? _seeking;

  @override
  Future<void> pausePlayback() async {
    if (_playing) await _player.pause();
  }

  @override
  void initState() {
    super.initState();
    _subscriptions.addAll([
      _player.onDurationChanged.listen((value) {
        if (mounted) setState(() => _duration = value);
      }),
      _player.onPositionChanged.listen((value) {
        if (mounted) setState(() => _position = value);
      }),
      _player.onPlayerStateChanged.listen((value) {
        if (mounted) setState(() => _playing = value == PlayerState.playing);
      }),
      _player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _position = Duration.zero);
      }),
    ]);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final source = await widget.resolve();
      if (!mounted) return;
      if (source == null) throw StateError('音频文件缺失');
      await _player.setSource(source);
      if (!mounted) return;
      final duration = await _player.getDuration();
      if (mounted) {
        setState(() {
          _duration = duration ?? _duration;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _toggle() async {
    try {
      if (_playing) {
        await _player.pause();
      } else {
        await _player.resume();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _seek(double value) async {
    try {
      await _player.seek(Duration(milliseconds: value.round()));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _seeking = null);
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    final released = widget.onReleased;
    unawaited(_releaseMedia(_player.dispose(), released));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controls = [
      if (_loading || _failed)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(child: Text(_failed ? '音频暂时无法播放' : '正在打开音频…')),
              if (_failed)
                NoteEditorTextButton(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _failed = false;
                    });
                    unawaited(_open());
                  },
                  label: '重试',
                ),
            ],
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              NoteEditorPressable(
                label: _playing ? '暂停音频' : '播放音频',
                onTap: (_) => _toggle(),
                child: Icon(_playing ? Icons.pause : Icons.play_arrow),
              ),
              Expanded(
                child: Slider(
                  activeColor: noteEditorSelection,
                  value: (_seeking ?? _position.inMilliseconds.toDouble())
                      .clamp(0.0, _duration.inMilliseconds.toDouble()),
                  max: _duration.inMilliseconds.toDouble(),
                  onChanged: _duration == Duration.zero
                      ? null
                      : (value) => setState(() => _seeking = value),
                  onChangeEnd: (value) => unawaited(_seek(value)),
                  semanticFormatterCallback: (value) =>
                      '播放进度 ${_mediaTime(Duration(milliseconds: value.round()))}',
                ),
              ),
              Text(
                '${_mediaTime(_position)} / ${_mediaTime(_duration)}',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
    ];
    return widget.inline
        ? controls.single
        : NoteEditorMenuPanel(width: 312, children: controls);
  }
}

class NoteEditorVideoPlayer extends StatefulWidget {
  const NoteEditorVideoPlayer({
    super.key,
    this.resolve,
    this.uri,
    this.onOpenExternally,
    this.onReleased,
    this.showInlineTimeline = false,
  });

  final Future<File?> Function()? resolve;
  final Uri? uri;
  final VoidCallback? onOpenExternally;
  final VoidCallback? onReleased;
  final bool showInlineTimeline;

  @override
  State<NoteEditorVideoPlayer> createState() => _NoteEditorVideoPlayerState();
}

class _NoteEditorVideoPlayerState extends State<NoteEditorVideoPlayer>
    with _PauseWhenHidden {
  VideoPlayerController? _player;
  MaterialPageRoute<void>? _fullscreenRoute;
  late final int _accountRevision;
  bool _failed = false;
  bool _fullscreen = false;
  bool _initializing = false;
  bool _ready = false;

  @override
  bool get presentingFullscreen => _fullscreen;

  @override
  Future<void> pausePlayback() async {
    if (_player?.value.isPlaying == true) await _player?.pause();
  }

  @override
  void initState() {
    super.initState();
    _accountRevision = CapabilityCloudSync.instance.emailSessionRevision.value;
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    if (_initializing) return;
    _initializing = true;
    try {
      final file = await widget.resolve?.call();
      if (!mounted) return;
      final uri = widget.uri;
      if (file == null && uri == null) throw StateError('视频文件缺失');
      final player = file == null
          ? VideoPlayerController.networkUrl(uri!)
          : VideoPlayerController.file(file);
      _player = player;
      await player.initialize();
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      final player = _player;
      _player = null;
      if (mounted) setState(() => _failed = true);
      if (player != null) unawaited(player.dispose());
    } finally {
      _initializing = false;
    }
  }

  Future<void> _openFullscreen(VideoPlayerController player) async {
    if (_fullscreen ||
        _accountRevision !=
            CapabilityCloudSync.instance.emailSessionRevision.value) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final navigator = Navigator.of(context);
    setState(() => _fullscreen = true);
    final route = MaterialPageRoute<void>(
      builder: (context) => guardPrivateAnnotationContent(
        _accountRevision,
        Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: _VideoSurface(
              player: player,
              fullscreen: true,
              showInlineTimeline: widget.showInlineTimeline,
              onFullscreen: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ),
    );
    _fullscreenRoute = route;
    try {
      await navigator.push<void>(route);
      await route.completed;
    } finally {
      if (mounted) {
        _fullscreenRoute = null;
        setState(() => _fullscreen = false);
      }
    }
  }

  @override
  void dispose() {
    final player = _player;
    final route = _fullscreenRoute;
    final released = widget.onReleased;
    _player = null;
    if (player != null) {
      if (route == null) {
        unawaited(_releaseMedia(player.dispose(), released));
      } else {
        // Keep the texture controller alive through the route teardown. The
        // preview can still be mounted while the owner or account is removed.
        unawaited(player.pause().catchError((Object _) {}));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route.isActive) route.navigator?.removeRoute(route);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
        unawaited(
          route.completed.then(
            (_) => _releaseMedia(player.dispose(), released),
          ),
        );
      }
    } else {
      released?.call();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    if (player != null && _ready) {
      if (_fullscreen) {
        return AspectRatio(
          aspectRatio: player.value.aspectRatio,
          child: const ColoredBox(color: noteEditorBlockFill),
        );
      }
      return NoteMediaContent(
        aspect: player.value.aspectRatio,
        artwork: (_) => VideoPlayer(player),
        child: Builder(
          builder: (context) {
            final viewport = NoteMediaViewport.maybeOf(context);
            final surface = _VideoSurface(
              player: player,
              viewport: viewport,
              showInlineTimeline: widget.showInlineTimeline,
              onFullscreen: () => unawaited(_openFullscreen(player)),
            );
            return viewport == null
                ? AspectRatio(
                    aspectRatio: player.value.aspectRatio,
                    child: surface,
                  )
                : surface;
          },
        ),
      );
    }
    return ColoredBox(
      color: noteEditorBlockFill,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 150),
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _failed ? '视频暂时无法播放' : '正在打开视频…',
                  textAlign: TextAlign.center,
                ),
                if (_failed)
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      NoteEditorTextButton(
                        onPressed: () {
                          NoteMediaControlRegion.clearFrameSelection(
                            context,
                            leaveInput: true,
                          );
                          setState(() => _failed = false);
                          unawaited(_initialize());
                        },
                        label: '重试',
                      ),
                      if (widget.onOpenExternally case final open?)
                        NoteEditorTextButton(
                          onPressed: () {
                            NoteMediaControlRegion.clearFrameSelection(
                              context,
                              leaveInput: true,
                            );
                            open();
                          },
                          label: '打开链接',
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoSurface extends StatefulWidget {
  const _VideoSurface({
    required this.player,
    required this.onFullscreen,
    this.fullscreen = false,
    this.showInlineTimeline = false,
    this.viewport,
  });

  final VideoPlayerController player;
  final VoidCallback onFullscreen;
  final bool fullscreen;
  final bool showInlineTimeline;
  final NoteMediaViewport? viewport;

  @override
  State<_VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<_VideoSurface> {
  double? _seeking;
  bool _actionFailed = false;
  Timer? _hideControls;
  bool _controlsRequested = false;

  void _showControls(bool show) {
    _hideControls?.cancel();
    if (_controlsRequested != show) setState(() => _controlsRequested = show);
    if (!show || MediaQuery.accessibleNavigationOf(context)) return;
    _hideControls = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controlsRequested = false);
    });
  }

  @override
  void dispose() {
    _hideControls?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      if (mounted && _actionFailed) setState(() => _actionFailed = false);
    } catch (_) {
      if (mounted) setState(() => _actionFailed = true);
    }
  }

  void _toggle(bool playing) {
    NoteMediaControlRegion.clearFrameSelection(context);
    FocusManager.instance.primaryFocus?.unfocus();
    _showControls(false);
    unawaited(_run(playing ? widget.player.pause : widget.player.play));
  }

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<VideoPlayerValue>(
    valueListenable: widget.player,
    builder: (context, state, texture) {
      final fullscreen = widget.fullscreen;
      final timeline = fullscreen || widget.showInlineTimeline;
      // Chat videos retain their timeline. Note videos play unobstructed.
      final autoHide = !widget.showInlineTimeline && state.isPlaying;
      final controlsVisible =
          !autoHide ||
          _controlsRequested ||
          _seeking != null ||
          state.hasError ||
          _actionFailed;
      final viewport = widget.viewport;
      final duration = state.duration.inMilliseconds.toDouble();
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: autoHide
                  ? () {
                      NoteMediaControlRegion.clearFrameSelection(
                        context,
                        leaveInput: true,
                      );
                      _showControls(!_controlsRequested);
                    }
                  : state.hasError || viewport?.editable == true
                  ? null
                  : () => _toggle(state.isPlaying),
              child: Semantics(
                label: autoHide
                    ? (controlsVisible ? '隐藏播放控件' : '显示播放控件')
                    : null,
                child:
                    viewport?.cropArtwork(texture!) ??
                    Center(
                      child: AspectRatio(
                        aspectRatio: state.aspectRatio,
                        child: texture!,
                      ),
                    ),
              ),
            ),
            if (state.hasError || _actionFailed)
              const Center(
                child: ColoredBox(
                  color: Colors.black,
                  child: Text('视频播放失败', style: TextStyle(color: Colors.white)),
                ),
              ),
            if (controlsVisible && fullscreen)
              Align(
                alignment: Alignment.topLeft,
                child: NoteEditorPressable(
                  label: '退出全屏',
                  pressedColor: _videoControlHighlight,
                  onTap: (_) => widget.onFullscreen(),
                  child: const Icon(Icons.arrow_back, color: Colors.white),
                ),
              ),
            if (controlsVisible && !timeline && !state.hasError) ...[
              Center(
                child: NoteMediaControlRegion(
                  child: NoteEditorPressable(
                    label: state.isPlaying ? '暂停视频' : '播放视频',
                    pressedColor: _videoControlHighlight,
                    onTap: (_) => _toggle(state.isPlaying),
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        color: Colors.black45,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        state.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 36,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomRight,
                child: NoteMediaControlRegion(
                  child: NoteEditorPressable(
                    label: '全屏播放',
                    pressedColor: _videoControlHighlight,
                    onTap: (context) {
                      NoteMediaControlRegion.clearFrameSelection(
                        context,
                        leaveInput: true,
                      );
                      widget.onFullscreen();
                    },
                    child: const Icon(
                      Icons.fullscreen,
                      size: 24,
                      color: Colors.white,
                      shadows: [Shadow(color: Colors.black87, blurRadius: 4)],
                    ),
                  ),
                ),
              ),
            ],
            if (controlsVisible && timeline)
              Align(
                alignment: Alignment.bottomCenter,
                child: NoteMediaControlRegion(
                  child: ColoredBox(
                    color: const Color(0x99000000),
                    child: LayoutBuilder(
                      builder: (context, bounds) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(12) / 12;
                        final compact = bounds.maxWidth < 260 * textScale;
                        final buttonWidth = math.min(48.0, bounds.maxWidth / 2);
                        final seekHeight = compact
                            ? math.min(20.0, bounds.maxHeight / 3)
                            : 0.0;
                        final buttonHeight = math.min(
                          48.0,
                          bounds.maxHeight - seekHeight,
                        );
                        final iconSize = math.min(
                          24.0,
                          math.min(buttonWidth, buttonHeight),
                        );
                        final showTime = buttonHeight >= 16 * textScale;
                        final showCompactTime =
                            showTime &&
                            bounds.maxWidth - 2 * buttonWidth >= 36 * textScale;
                        final progress = Slider(
                          activeColor: Colors.white,
                          inactiveColor: Colors.white38,
                          max: duration,
                          value:
                              (_seeking ??
                                      state.position.inMilliseconds.toDouble())
                                  .clamp(0.0, duration),
                          onChanged: duration == 0 || state.hasError
                              ? null
                              : (value) => setState(() => _seeking = value),
                          onChangeStart: (_) {
                            NoteMediaControlRegion.clearFrameSelection(
                              context,
                              leaveInput: true,
                            );
                          },
                          onChangeEnd: (value) async {
                            await _run(
                              () => widget.player.seekTo(
                                Duration(milliseconds: value.round()),
                              ),
                            );
                            if (mounted) {
                              setState(() => _seeking = null);
                              if (autoHide) _showControls(true);
                            }
                          },
                          semanticFormatterCallback: (value) =>
                              '播放进度 ${_mediaTime(Duration(milliseconds: value.round()))}',
                        );
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (compact)
                              SizedBox(height: seekHeight, child: progress),
                            SizedBox(
                              height: buttonHeight,
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: buttonWidth,
                                    child: NoteEditorPressable(
                                      pressedColor: _videoControlHighlight,
                                      label: state.isPlaying ? '暂停视频' : '播放视频',
                                      onTap: state.hasError
                                          ? null
                                          : (_) => _toggle(state.isPlaying),
                                      child: Icon(
                                        state.isPlaying
                                            ? Icons.pause
                                            : Icons.play_arrow,
                                        color: state.hasError
                                            ? Colors.white38
                                            : Colors.white,
                                        size: iconSize,
                                      ),
                                    ),
                                  ),
                                  if (!compact) Expanded(child: progress),
                                  if (compact)
                                    Expanded(
                                      child: showCompactTime
                                          ? Text(
                                              _mediaTime(state.position),
                                              maxLines: 1,
                                              overflow: TextOverflow.clip,
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 11,
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  if (!compact && showTime)
                                    Text(
                                      '${_mediaTime(state.position)} / ${_mediaTime(state.duration)}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                  SizedBox(
                                    width: buttonWidth,
                                    child: NoteEditorPressable(
                                      pressedColor: _videoControlHighlight,
                                      label: fullscreen ? '退出全屏' : '全屏播放',
                                      onTap: (context) {
                                        NoteMediaControlRegion.clearFrameSelection(
                                          context,
                                          leaveInput: true,
                                        );
                                        widget.onFullscreen();
                                      },
                                      child: Icon(
                                        fullscreen
                                            ? Icons.fullscreen_exit
                                            : Icons.fullscreen,
                                        color: Colors.white,
                                        size: iconSize,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
    child: VideoPlayer(widget.player),
  );
}
