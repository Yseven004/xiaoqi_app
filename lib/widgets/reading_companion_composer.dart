import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../features/capabilities/data/capability_models.dart';
import '../features/capabilities/presentation/capability_tag_text_controller.dart';
import '../features/capabilities/presentation/skills_plugins_composer_controls.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../models/home_chat_attachment.dart';
import '../services/home_chat_attachment_preparer.dart';
import '../services/home_chat_model_preferences.dart';
import 'home_composer_attachment_tray.dart';
import 'home_composer_menu.dart' show ComposerMenuViewport;
import 'home_chat_model_selector.dart';
import 'learning_controls.dart' show isLearningTablet;
import 'reading_sidebar_host.dart';

part 'reading_companion_composer_menus.dart';

/// Composer and its menus within the reading discussion.
/// The surrounding page owns the draft, reasoning preference and attachments.
class ReadingCompanionComposer extends StatefulWidget {
  const ReadingCompanionComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.reasoningSelection,
    required this.onReasoningChanged,
    this.reasoningEnabled = true,
    required this.onSend,
    required this.onStop,
    this.onContinue,
    this.onSteer,
    required this.onAddAttachment,
    required this.onDrawingSelected,
    required this.onCapabilitySelected,
    required this.onOpenMarket,
    required this.onSaveReviewDraft,
    required this.onReviseReviewDraft,
    required this.onDismissReviewDraft,
    required this.onDeleteReviewDraft,
    this.reviewDraft,
    this.draftHeader,
    this.onSearchFocusChanged,
    required this.signedIn,
    this.requestLogin,
    this.content,
    this.mascot,
    this.hintText = '问问这本书…',
    this.generating = false,
    this.pausing = false,
    this.sendingEnabled = true,
    this.covered = false,
    this.attachments = const [],
    this.attachmentPreparationStates,
    this.onRemoveAttachment,
    this.onRetryAttachment,
    this.onPreviewAttachment,
    this.onVoiceLongPressStart,
    this.onVoiceLongPressMove,
    this.onVoiceLongPressEnd,
    this.onVoiceLongPressCancel,
    this.voiceRecording = false,
    this.voiceCancelArmed = false,
    this.voiceStarting = false,
    this.voiceTranscribing = false,
    this.voiceSoundLevel,
    this.onMenuOpenChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final HomeChatModelSelection reasoningSelection;
  final ValueChanged<HomeChatReasoningLevel> onReasoningChanged;
  final bool reasoningEnabled;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback? onContinue;
  final VoidCallback? onSteer;
  final ValueChanged<int> onAddAttachment;
  final VoidCallback onDrawingSelected;
  final ValueChanged<Map<String, Object?>> onCapabilitySelected;
  final VoidCallback onOpenMarket;
  final CapabilityDraft? reviewDraft;
  final Future<void> Function(CapabilityDraft) onSaveReviewDraft;
  final Future<void> Function(CapabilityDraft) onReviseReviewDraft;
  final VoidCallback onDismissReviewDraft;
  final Future<void> Function(CapabilityDraft) onDeleteReviewDraft;
  final Widget? draftHeader;
  final ValueChanged<bool>? onSearchFocusChanged;
  final bool signedIn;
  final Future<bool> Function()? requestLogin;
  final Widget? content;
  final Widget? mascot;
  final String hintText;
  final bool generating;
  final bool pausing;
  final bool sendingEnabled;
  final bool covered;
  final List<HomeChatAttachment> attachments;
  final ValueListenable<Map<String, AttachmentPreparationState>>?
  attachmentPreparationStates;
  final ValueChanged<HomeChatAttachment>? onRemoveAttachment;
  final ValueChanged<HomeChatAttachment>? onRetryAttachment;
  final ValueChanged<HomeChatAttachment>? onPreviewAttachment;
  final VoidCallback? onVoiceLongPressStart;
  final ValueChanged<double>? onVoiceLongPressMove;
  final VoidCallback? onVoiceLongPressEnd;
  final VoidCallback? onVoiceLongPressCancel;
  final bool voiceRecording;
  final bool voiceCancelArmed;
  final bool voiceStarting;
  final bool voiceTranscribing;
  final ValueListenable<double>? voiceSoundLevel;
  final ValueChanged<bool>? onMenuOpenChanged;

  @override
  State<ReadingCompanionComposer> createState() =>
      _ReadingCompanionComposerState();
}

const _bodyInk = Color(0xFF262626);
const _subtleInk = Color(0xFF686868);
const _controlHeight = 48.0;

enum _CompanionMenu { root, files, imageSource, reasoning }

class _ReadingCompanionComposerState extends State<ReadingCompanionComposer> {
  final _menuTapGroup = Object();
  final _controls = GlobalKey<SkillsPluginsComposerControlsState>();
  _CompanionMenu? _menu;
  bool _sharedOpen = false;
  double _keyboardInset = 0;

  String get _draftText => switch (widget.controller) {
    CapabilityTagTextController controller => controller.messageText,
    final controller => controller.text,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (_keyboardInset > 0 && inset == 0 && _draftText.isEmpty) {
      // A keyboard dismissal can update inherited metrics during layout.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _keyboardInset == 0 && _draftText.isEmpty) {
          widget.focusNode.unfocus();
        }
      });
    }
    _keyboardInset = inset;
  }

  @override
  void didUpdateWidget(covariant ReadingCompanionComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.reasoningEnabled && _menu == _CompanionMenu.reasoning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !widget.reasoningEnabled &&
            _menu == _CompanionMenu.reasoning) {
          _showMenu(null);
        }
      });
    }
    if (widget.covered && !oldWidget.covered && _menu != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.covered) _showMenu(null);
      });
    }
  }

  void _setSharedOpen(bool open) {
    final wasOpen = _menu != null || _sharedOpen;
    if (open) widget.focusNode.unfocus();
    setState(() {
      _sharedOpen = open;
      if (open) _menu = null;
    });
    if (wasOpen != open) widget.onMenuOpenChanged?.call(open);
  }

  void _showMenu(_CompanionMenu? menu) {
    if (_sharedOpen) _controls.currentState?.dismiss();
    if (_menu == menu) return;
    final wasOpen = _menu != null;
    if (menu != null) widget.focusNode.unfocus();
    setState(() => _menu = menu);
    if (wasOpen != (menu != null)) widget.onMenuOpenChanged?.call(menu != null);
  }

  void _activate(VoidCallback callback) {
    _showMenu(null);
    callback();
  }

  @override
  Widget build(BuildContext context) {
    final menu = widget.covered ? null : _menu;
    final compactReasoning =
        menu == _CompanionMenu.reasoning && !isLearningTablet(context);
    final chat = PopScope<Object?>(
      canPop: menu == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && menu != null) {
          _showMenu(switch (menu) {
            _CompanionMenu.imageSource => _CompanionMenu.files,
            _CompanionMenu.files => _CompanionMenu.root,
            _ => null,
          });
        }
      },
      child: CustomMultiChildLayout(
        delegate: _CompanionComposerLayout(
          menu,
          compactReasoning: compactReasoning,
        ),
        children: [
          LayoutId(
            id: _ComposerSlot.conversation,
            child: widget.content ?? const SizedBox.shrink(),
          ),
          if (widget.mascot != null)
            LayoutId(
              id: _ComposerSlot.mascot,
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    constraints.maxHeight == 0 ||
                        menu != null ||
                        _sharedOpen ||
                        widget.covered
                    ? const SizedBox.shrink()
                    : widget.mascot!,
              ),
            ),
          LayoutId(
            id: _ComposerSlot.composer,
            child: Visibility(
              visible: !widget.covered,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: SkillsPluginsComposerControls(
                key: _controls,
                isReadingSpace: true,
                isReadingDiscussion: true,
                isSignedIn: widget.signedIn,
                onRequestLogin: widget.requestLogin,
                onOpenMenu: () => _setSharedOpen(true),
                onCloseMenu: () => _setSharedOpen(false),
                onReturnToAddMenu: () => _showMenu(_CompanionMenu.root),
                onSearchFocusChanged: widget.onSearchFocusChanged,
                dismissMenu: widget.covered || widget.voiceRecording,
                onOpenMarket: widget.onOpenMarket,
                onCapabilitySelected: widget.onCapabilitySelected,
                onDrawingSelected: widget.onDrawingSelected,
                reviewDraft: widget.reviewDraft,
                onSaveReviewDraft: widget.onSaveReviewDraft,
                onReviseReviewDraft: widget.onReviseReviewDraft,
                onDismissReviewDraft: widget.onDismissReviewDraft,
                onDeleteReviewDraft: widget.onDeleteReviewDraft,
                composer: _composer(),
              ),
            ),
          ),
          if (menu != null)
            LayoutId(
              id: _ComposerSlot.menu,
              child: TapRegion(
                groupId: _menuTapGroup,
                onTapOutside: (_) => _showMenu(null),
                child: _buildMenu(menu, compactReasoning: compactReasoning),
              ),
            ),
        ],
      ),
    );
    return ComposerMenuViewport(child: chat);
  }

  Widget _composer() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? const Color(0xFF222426) : Colors.white;
    final border = dark ? const Color(0xFF444648) : const Color(0xFFDDDDDD);
    final focusedBorder = dark
        ? const Color(0xFF858585)
        : const Color(0xFFA8A8A8);
    final ink = dark ? const Color(0xFFECECEC) : _bodyInk;
    final hintInk = dark ? const Color(0xFFB6B6B6) : _subtleInk;
    final recording =
        widget.voiceRecording ||
        widget.voiceStarting ||
        widget.voiceTranscribing;
    final hasVoice =
        widget.onVoiceLongPressStart != null &&
        widget.onVoiceLongPressEnd != null;
    return ListenableBuilder(
      listenable: widget.focusNode,
      builder: (context, child) => Material(
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: widget.focusNode.hasFocus ? focusedBorder : border,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const horizontalPadding = 4.0;
          final controlWidth = _controlHeight * (hasVoice ? 4 : 3);
          final inputWidth =
              constraints.maxWidth - controlWidth - 2 * horizontalPadding;
          final textSize = MediaQuery.textScalerOf(context).scale(15);
          final stacked = inputWidth < textSize * 6 + 12;
          final showTray = widget.attachments.isNotEmpty;
          final trayHeight = showTray ? 115.0 : 0.0;
          final inputPadding = stacked ? 4.0 : 12.0;
          final textLineHeight = textSize * 1.5;
          final availableTextHeight =
              constraints.maxHeight -
              4 -
              inputPadding * 2 -
              (showTray ? trayHeight : 0) -
              (stacked ? _controlHeight + 8 : 0);
          final maxLines = (availableTextHeight / textLineHeight)
              .clamp(1, 3)
              .floor();
          final input = recording
              ? _voiceFeedback(hintInk, border)
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: TextField(
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    minLines: 1,
                    maxLines: maxLines,
                    cursorColor: ink,
                    style: TextStyle(color: ink, fontSize: 15, height: 1.5),
                    onTap: () => _showMenu(null),
                    onTapOutside: (event) =>
                        dismissComposerOnOutsideTap(event, widget.focusNode),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        vertical: inputPadding,
                      ),
                      hintText: widget.hintText,
                      hintStyle: TextStyle(color: hintInk),
                      hintMaxLines: 1,
                      border: InputBorder.none,
                    ),
                  ),
                );
          final add = TapRegion(
            groupId: _menuTapGroup,
            child: _toolbarButton(
              '添加内容',
              'assets/images/home_composer_add.svg',
              expanded: _menu != null && _menu != _CompanionMenu.reasoning,
              onPressed: () => _showMenu(
                _menu == _CompanionMenu.root ? null : _CompanionMenu.root,
              ),
            ),
          );
          return SingleChildScrollView(
            primary: false,
            reverse: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 2,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?widget.draftHeader,
                  if (showTray)
                    HomeComposerAttachmentTray(
                      attachments: widget.attachments,
                      onRemove: widget.onRemoveAttachment ?? (_) {},
                      onPreviewImage: widget.onPreviewAttachment,
                      preparationStates:
                          widget.attachmentPreparationStates ??
                          const AlwaysStoppedAnimation({}),
                      onRetry: widget.onRetryAttachment ?? (_) {},
                    ),
                  if (stacked)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: input,
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      add,
                      if (stacked) const Spacer() else Expanded(child: input),
                      TapRegion(
                        groupId: _menuTapGroup,
                        child: _toolbarButton(
                          '思考强度 ${widget.reasoningSelection.reasoningLevel.label}',
                          homeChatThinkingIconAsset,
                          size: isLearningTablet(context) ? 19 : 17,
                          expanded: _menu == _CompanionMenu.reasoning,
                          onPressed: widget.reasoningEnabled
                              ? () => _showMenu(
                                  _menu == _CompanionMenu.reasoning
                                      ? null
                                      : _CompanionMenu.reasoning,
                                )
                              : null,
                        ),
                      ),
                      if (hasVoice) _voiceButton(),
                      _sendButton(),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sendButton() => ValueListenableBuilder<TextEditingValue>(
    valueListenable: widget.controller,
    builder: (context, _, _) {
      final controller = widget.controller;
      final hasExplicitCapability =
          controller is CapabilityTagTextController &&
          controller.hasExplicitCapability;
      final hasDraft =
          _draftText.trim().isNotEmpty ||
          hasExplicitCapability ||
          widget.attachments.isNotEmpty;
      if (widget.pausing) {
        return _toolbarButton(
          '正在确认进度',
          'assets/images/home_send_stop.svg',
          onPressed: null,
        );
      }
      if (!hasDraft && widget.generating) {
        return _toolbarButton(
          '暂停回复',
          'assets/images/home_send_stop.svg',
          onPressed: widget.onStop,
        );
      }
      if (!hasDraft && widget.onContinue != null) {
        return _toolbarButton(
          '继续回复',
          'assets/images/home_send_resume.svg',
          onPressed: widget.onContinue,
        );
      }
      final send = widget.generating ? widget.onSteer : widget.onSend;
      final enabled = widget.sendingEnabled && hasDraft && send != null;
      return _toolbarButton(
        widget.generating ? '发送追问' : '发送',
        enabled
            ? 'assets/images/home_send_active.svg'
            : 'assets/images/home_send_idle.svg',
        onPressed: enabled ? send : null,
      );
    },
  );

  Color? _toolbarIconTint({bool enabled = true}) =>
      Theme.of(context).brightness == Brightness.dark
      ? enabled
            ? const Color(0xFFECECEC)
            : const Color(0xFF858585)
      : null;

  Widget _toolbarButton(
    String label,
    String asset, {
    double? size,
    bool? expanded,
    VoidCallback? onPressed,
  }) => Semantics(
    expanded: expanded,
    child: IconButton(
      tooltip: label,
      onPressed: onPressed == null
          ? null
          : () {
              widget.focusNode.unfocus();
              onPressed();
            },
      style: ButtonStyle(
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? Theme.of(context).colorScheme.onSurface.withValues(alpha: .10)
              : Colors.transparent,
        ),
      ),
      constraints: const BoxConstraints.tightFor(
        width: _controlHeight,
        height: _controlHeight,
      ),
      padding: EdgeInsets.zero,
      icon: _CompanionIcon(
        asset,
        size: size ?? (isLearningTablet(context) ? 28 : 25.2),
        tint: _toolbarIconTint(enabled: onPressed != null),
      ),
    ),
  );

  Widget _voiceButton() {
    final onStart = widget.onVoiceLongPressStart;
    final onEnd = widget.onVoiceLongPressEnd;
    if (onStart == null || onEnd == null) return const SizedBox.shrink();
    void start() {
      widget.focusNode.unfocus();
      _showMenu(null);
      onStart();
    }

    return Tooltip(
      message: '按住说话',
      child: Semantics(
        label: widget.voiceRecording ? '结束录音' : '语音输入，按住说话',
        button: true,
        onTap: widget.voiceRecording ? onEnd : null,
        onLongPress: start,
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onLongPressStart: (_) => start(),
          onLongPressMoveUpdate: (details) =>
              widget.onVoiceLongPressMove?.call(details.offsetFromOrigin.dy),
          onLongPressEnd: (_) => onEnd(),
          onLongPressCancel: widget.onVoiceLongPressCancel,
          child: SizedBox.square(
            dimension: _controlHeight,
            child: Center(
              child: _CompanionIcon(
                'assets/images/home_composer_microphone.svg',
                size: isLearningTablet(context) ? 28 : 25.2,
                tint: _toolbarIconTint(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _voiceFeedback(Color ink, Color track) {
    final label = widget.voiceCancelArmed
        ? '松开取消'
        : widget.voiceRecording
        ? '松开发送，上滑取消'
        : widget.voiceTranscribing
        ? '正在转写…'
        : '正在启动录音…';
    final soundLevel = widget.voiceSoundLevel;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _controlHeight),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.voiceRecording &&
                !widget.voiceCancelArmed &&
                soundLevel != null) ...[
              ValueListenableBuilder<double>(
                valueListenable: soundLevel,
                builder: (context, level, child) => SizedBox(
                  width: 44,
                  child: LinearProgressIndicator(
                    value: level.clamp(0.0, 1.0).toDouble(),
                    color: ink,
                    backgroundColor: track,
                    minHeight: 2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(label, style: TextStyle(color: ink)),
            ),
          ],
        ),
      ),
    );
  }
}

enum _ComposerSlot { conversation, composer, menu, mascot }

class _CompanionComposerLayout extends MultiChildLayoutDelegate {
  _CompanionComposerLayout(this.menu, {required this.compactReasoning});

  final bool compactReasoning;

  final _CompanionMenu? menu;

  @override
  void performLayout(Size size) {
    final composerSize = layoutChild(
      _ComposerSlot.composer,
      BoxConstraints.tightFor(
        width: size.width,
      ).copyWith(maxHeight: size.height),
    );
    final composerTop = size.height - composerSize.height;
    positionChild(_ComposerSlot.composer, Offset(0, composerTop));
    var gap = 12.0;
    if (hasChild(_ComposerSlot.mascot)) {
      final fits = composerTop >= 120 && size.width >= 96;
      if (fits) gap = 56;
      layoutChild(
        _ComposerSlot.mascot,
        BoxConstraints.tight(fits ? const Size(64, 56) : Size.zero),
      );
      positionChild(
        _ComposerSlot.mascot,
        Offset(
          (size.width * .87 - 32).clamp(0.0, math.max(0.0, size.width - 64)),
          composerTop - gap,
        ),
      );
    }
    layoutChild(
      _ComposerSlot.conversation,
      BoxConstraints.tightFor(
        width: size.width,
        height: math.max(0.0, composerTop - gap),
      ),
    );
    positionChild(_ComposerSlot.conversation, Offset.zero);
    if (menu == null) return;

    final bottom = composerTop - 8;
    final panelWidth = switch (menu) {
      _CompanionMenu.root => math.min(176.0, size.width),
      _CompanionMenu.reasoning => math.min(
        HomeChatReasoningMenu.maxWidth(compact: compactReasoning),
        size.width,
      ),
      _ => size.width,
    };
    const panelLimit = 240.0;
    final panelSize = layoutChild(
      _ComposerSlot.menu,
      BoxConstraints(
        minWidth: panelWidth,
        maxWidth: panelWidth,
        maxHeight: math.max(0.0, math.min(panelLimit, bottom)),
      ),
    );
    positionChild(
      _ComposerSlot.menu,
      Offset(
        menu == _CompanionMenu.reasoning
            ? (size.width - panelWidth) * (compactReasoning ? .5 : 1)
            : 0.0,
        math.max(0.0, bottom - panelSize.height),
      ),
    );
  }

  @override
  bool shouldRelayout(_CompanionComposerLayout oldDelegate) =>
      oldDelegate.menu != menu ||
      oldDelegate.compactReasoning != compactReasoning;
}

class _CompanionIcon extends StatelessWidget {
  const _CompanionIcon(this.asset, {this.size = 17, this.tint});

  final String asset;
  final double size;
  final Color? tint;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    asset,
    width: size,
    height: size,
    colorFilter: tint == null ? null : ColorFilter.mode(tint!, BlendMode.srcIn),
    excludeFromSemantics: true,
  );
}
