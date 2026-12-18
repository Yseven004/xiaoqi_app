import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../services/home_chat_model_preferences.dart';

const _ink = Color(0xFF202124);
const _mutedInk = Color(0xFF686D73);
const _modelMenuGap = 11.0;
const _menuBackgroundHeight = 240.0;
const _modelMenuRadius = BorderRadius.all(Radius.circular(20));
const _modelMenuHeading = TextStyle(
  color: Color(0xFF626D79),
  fontSize: 17,
  fontWeight: FontWeight.w600,
);
const homeChatThinkingIconAsset =
    'assets/images/reading_companion_model_brain.svg';

class HomeChatReasoningSelector extends StatefulWidget {
  const HomeChatReasoningSelector({
    super.key,
    required this.selection,
    required this.onChanged,
    this.onOpen,
    this.onVisibilityChanged,
    this.enabled = true,
  });

  final HomeChatModelSelection selection;
  final ValueChanged<HomeChatModelSelection> onChanged;
  final VoidCallback? onOpen;
  final ValueChanged<bool>? onVisibilityChanged;
  final bool enabled;

  @override
  State<HomeChatReasoningSelector> createState() =>
      _HomeChatReasoningSelectorState();
}

class _HomeChatReasoningSelectorState extends State<HomeChatReasoningSelector>
    with WidgetsBindingObserver {
  final _anchorKey = GlobalKey();
  OverlayEntry? _entry;
  bool _overlayRefreshScheduled = false;
  bool _isPressed = false;

  bool get _isOpen => _entry != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() => _scheduleOverlayRefresh();

  @override
  void didUpdateWidget(covariant HomeChatReasoningSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _isOpen) {
      _closeMenu();
    }
    _scheduleOverlayRefresh();
  }

  void _scheduleOverlayRefresh() {
    final entry = _entry;
    if (entry == null || _overlayRefreshScheduled) return;
    _overlayRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlayRefreshScheduled = false;
      if (!mounted || !identical(entry, _entry)) return;
      entry.markNeedsBuild();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _removeEntry();
    super.dispose();
  }

  void _toggleMenu() {
    if (_isOpen) {
      _closeMenu();
      return;
    }
    widget.onOpen?.call();
    _entry = OverlayEntry(builder: _buildOverlay);
    Overlay.of(context, rootOverlay: true).insert(_entry!);
    widget.onVisibilityChanged?.call(true);
    setState(() {});
  }

  void _removeEntry() {
    final entry = _entry;
    _entry = null;
    if (entry == null) return;
    entry.remove();
    entry.dispose();
  }

  void _closeMenu() {
    _removeEntry();
    widget.onVisibilityChanged?.call(false);
    if (mounted) setState(() {});
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    final anchorObject = _anchorKey.currentContext?.findRenderObject();
    if (anchorObject is! RenderBox || !anchorObject.hasSize) {
      return const SizedBox.shrink();
    }
    final overlayObject = Overlay.of(
      context,
      rootOverlay: true,
    ).context.findRenderObject();
    final globalOrigin = anchorObject.localToGlobal(Offset.zero);
    final localOrigin = overlayObject is RenderBox
        ? overlayObject.globalToLocal(globalOrigin)
        : globalOrigin;
    final anchorRect = localOrigin & anchorObject.size;
    final media = MediaQuery.of(overlayContext);
    final viewport = media.size;
    final phone = viewport.shortestSide < 600;
    final width = math.max(
      1.0,
      math.min(
        HomeChatReasoningMenu.maxWidth(compact: phone),
        viewport.width - 24,
      ),
    );
    final safeTop = media.padding.top + 8;
    final availableHeight = math.max(
      0.0,
      anchorRect.top - safeTop - _modelMenuGap,
    );
    final centerX = phone
        ? (viewport.width + media.padding.left - media.padding.right) / 2
        : anchorRect.center.dx;
    final left = (centerX - width / 2)
        .clamp(12.0, viewport.width - width - 12)
        .toDouble();
    final bottom = viewport.height - anchorRect.top + _modelMenuGap;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeMenu,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: left,
            bottom: bottom,
            width: width,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, 7 * (1 - value)),
                  child: child,
                ),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: availableHeight),
                child: HomeChatReasoningMenu(
                  compact: phone,
                  selection: widget.selection,
                  onChanged: (level) =>
                      widget.onChanged(widget.selection.withReasoning(level)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final iconSize = MediaQuery.sizeOf(context).shortestSide < 600
        ? 17.1
        : 19.0;
    return PopScope<Object?>(
      canPop: !_isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isOpen) _closeMenu();
      },
      child: SizedBox.expand(
        child: Semantics(
          button: true,
          enabled: widget.enabled,
          expanded: _isOpen,
          label: '思考强度 ${widget.selection.reasoningLevel.label}',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              onHighlightChanged: (pressed) {
                if (!widget.enabled) return;
                if (_isPressed != pressed) setState(() => _isPressed = pressed);
              },
              onTap: widget.enabled ? _toggleMenu : null,
              child: Center(
                child: AnimatedOpacity(
                  opacity: widget.enabled ? 1 : .45,
                  duration: const Duration(milliseconds: 120),
                  child: SizedBox(
                    key: _anchorKey,
                    width: double.infinity,
                    height: 40,
                    child: AnimatedScale(
                      scale: _isPressed ? .985 : 1,
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      child: Center(
                        child: SvgPicture.asset(
                          homeChatThinkingIconAsset,
                          width: iconSize,
                          height: iconSize,
                          colorFilter: ColorFilter.mode(
                            Theme.of(context).colorScheme.onSurface,
                            BlendMode.srcIn,
                          ),
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeChatReasoningMenuSurface extends StatelessWidget {
  const _HomeChatReasoningMenuSurface({
    required this.child,
    required this.compact,
  });
  final bool compact;
  BorderRadius get radius =>
      compact ? BorderRadius.circular(15) : _modelMenuRadius;

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: radius,
      boxShadow: [
        BoxShadow(
          color: Color(0x1A65717E),
          blurRadius: 16,
          offset: Offset(0, 4),
        ),
      ],
    ),
    foregroundDecoration: BoxDecoration(
      borderRadius: radius,
      border: Border.fromBorderSide(BorderSide(color: Color(0xFFDCE2E8))),
    ),
    child: ClipRRect(
      borderRadius: radius,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Preserve the source highlight and corner proportions in short menus.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _menuBackgroundHeight,
            child: SvgPicture.asset(
              'assets/images/home_model_picker_panel.svg',
              fit: BoxFit.fill,
              excludeFromSemantics: true,
            ),
          ),
          child,
        ],
      ),
    ),
  );
}

class HomeChatReasoningMenu extends StatelessWidget {
  static double maxWidth({required bool compact}) => compact ? 240 : 320;

  const HomeChatReasoningMenu({
    super.key,
    required this.selection,
    required this.onChanged,
    this.compact = false,
  });

  final bool compact;
  final HomeChatModelSelection selection;
  final ValueChanged<HomeChatReasoningLevel> onChanged;

  @override
  Widget build(BuildContext context) => _HomeChatReasoningMenuSurface(
    compact: compact,
    child: SingleChildScrollView(
      primary: false,
      padding: compact
          ? const EdgeInsets.fromLTRB(13, 8, 13, 1)
          : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '思考强度',
            style: compact
                ? _modelMenuHeading.copyWith(fontSize: 14, height: 18 / 14)
                : _modelMenuHeading,
          ),
          if (!compact) const SizedBox(height: 4),
          _ReasoningLevelControl(
            compact: compact,
            selection: selection,
            onChanged: onChanged,
          ),
        ],
      ),
    ),
  );
}

class _ReasoningLevelControl extends StatelessWidget {
  const _ReasoningLevelControl({
    required this.selection,
    required this.onChanged,
    required this.compact,
  });

  final bool compact;
  final HomeChatModelSelection selection;
  final ValueChanged<HomeChatReasoningLevel> onChanged;

  @override
  Widget build(BuildContext context) {
    const levels = HomeChatReasoningLevel.values;
    final selectedIndex = selection.reasoningLevel.index;

    void selectAt(double x, double width) {
      final index = (x / (width / levels.length))
          .floor()
          .clamp(0, levels.length - 1)
          .toInt();
      final level = levels[index];
      if (level != selection.reasoningLevel) {
        onChanged(level);
      }
    }

    return SizedBox(
      height: 48,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final segmentWidth = width / levels.length;
          return Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: width,
              height: 48,
              child: Semantics(
                container: true,
                slider: true,
                label: '思考强度',
                value: levels[selectedIndex].label,
                decreasedValue: selectedIndex > 0
                    ? levels[selectedIndex - 1].label
                    : null,
                increasedValue: selectedIndex < levels.length - 1
                    ? levels[selectedIndex + 1].label
                    : null,
                onDecrease: selectedIndex > 0
                    ? () => onChanged(levels[selectedIndex - 1])
                    : null,
                onIncrease: selectedIndex < levels.length - 1
                    ? () => onChanged(levels[selectedIndex + 1])
                    : null,
                child: ExcludeSemantics(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) =>
                        selectAt(details.localPosition.dx, width),
                    onHorizontalDragStart: (details) =>
                        selectAt(details.localPosition.dx, width),
                    onHorizontalDragUpdate: (details) =>
                        selectAt(details.localPosition.dx, width),
                    child: SizedBox.expand(
                      child: Center(
                        child: SizedBox(
                          height: compact
                              ? (MediaQuery.textScalerOf(context).scale(13) *
                                        1.4)
                                    .clamp(31.0, 48.0)
                              : 41,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: SvgPicture.asset(
                                  'assets/images/home_model_reasoning_track.svg',
                                  fit: BoxFit.fill,
                                  excludeFromSemantics: true,
                                ),
                              ),
                              AnimatedPositioned(
                                left: segmentWidth * selectedIndex + 2,
                                top: 2,
                                bottom: 2,
                                width: segmentWidth - 4,
                                duration: const Duration(milliseconds: 190),
                                curve: Curves.easeInOutCubic,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: const BoxDecoration(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(24),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Color(0x1465717E),
                                          blurRadius: 4,
                                          offset: Offset(0, 1),
                                        ),
                                      ],
                                    ),
                                    child: SvgPicture.asset(
                                      'assets/images/home_model_reasoning_thumb.svg',
                                      fit: BoxFit.fill,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  for (
                                    var index = 0;
                                    index < levels.length;
                                    index++
                                  )
                                    Expanded(
                                      child: Center(
                                        child: Text(
                                          levels[index].label,
                                          style: TextStyle(
                                            color: index == selectedIndex
                                                ? _ink
                                                : _mutedInk,
                                            fontSize: compact ? 13 : 15,
                                            fontWeight: index == selectedIndex
                                                ? FontWeight.w500
                                                : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
