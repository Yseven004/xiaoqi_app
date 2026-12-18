import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:share_plus/share_plus.dart';

import '../features/ai_study_annotation/data/chat_share.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../widgets/app_toast.dart';
import '../widgets/chat_share_content.dart';
import '../widgets/companion_annotation_sheet.dart'
    show guardPrivateAnnotationContent;
import '../widgets/learning_controls.dart';
import '../widgets/learning_glyph.dart';
import 'chat_share_preview.dart';

class ChatSharePage extends StatefulWidget {
  const ChatSharePage({
    super.key,
    required this.rounds,
    required this.initialId,
    required this.links,
  });

  final List<ChatShareRound> rounds;
  final String initialId;
  final ChatShareLinks links;

  @override
  State<ChatSharePage> createState() => _ChatSharePageState();
}

enum _Action { image, copy, wechat, more }

class _ChatSharePageState extends State<ChatSharePage> {
  final _pivot = UniqueKey();
  final _scroll = ScrollController(keepScrollOffset: false);
  late final _start = widget.rounds.indexWhere(
    (r) => r.messageId == widget.initialId,
  );
  late final _selected = {widget.initialId};
  final _revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  _Action? _busy;

  bool get _all => _selected.length == widget.rounds.length;
  bool get _locked => _busy != null;
  bool get _sameAccount =>
      _revision == CapabilityCloudSync.instance.emailSessionRevision.value;

  @override
  void initState() {
    super.initState();
    // Show a little previous context without leaving a blank band above a
    // short conversation. The selected group is the zero scroll offset.
    if (_start > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        final position = _scroll.position;
        _scroll.jumpTo(
          (-position.viewportDimension * .3).clamp(
            position.minScrollExtent,
            0.0,
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _perform(_Action action, Rect origin) async {
    if (_locked || _selected.isEmpty) return;
    final rounds = widget.rounds
        .where((r) => _selected.contains(r.messageId))
        .toList();
    if (action == _Action.image) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => guardPrivateAnnotationContent(
            _revision,
            ChatSharePreview(rounds: rounds),
          ),
        ),
      );
      return;
    }
    if (rounds.length > 50) {
      AppToast.show(context, '一次最多分享 50 组问答');
      return;
    }
    setState(() => _busy = action);
    try {
      final url = await widget.links.publish(rounds);
      if (!mounted || !_sameAccount) return;
      if (action == _Action.copy) {
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted && _sameAccount) AppToast.show(context, '链接已复制');
        return;
      }
      if (action == _Action.wechat && Platform.isAndroid) {
        try {
          final opened = await const MethodChannel(
            'xiaoqi_app/runtime_config',
          ).invokeMethod<bool>('shareToWechat', {'url': url});
          if (opened == true) return;
        } on MissingPluginException {
          // Older Android shells still support the system chooser.
        } on PlatformException {
          // No matching activity in this Android profile.
        }
      }
      if (!mounted || !_sameAccount) return;
      if (action == _Action.wechat) AppToast.show(context, '请在系统分享面板中选择微信');
      await SharePlus.instance.share(
        ShareParams(text: url, sharePositionOrigin: origin),
      );
    } catch (_) {
      if (mounted && _sameAccount) {
        AppToast.show(context, '分享失败，请重试');
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _item(int index) {
    final round = widget.rounds[index];
    final checked = _selected.contains(round.messageId);
    void toggle() => setState(() {
      if (!_selected.remove(round.messageId)) _selected.add(round.messageId);
    });
    return Semantics(
      checked: checked,
      label: '第 ${index + 1} 组问答',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _locked ? null : toggle,
        child: Padding(
          padding: const EdgeInsets.only(left: 8, right: 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _Check(checked),
              ),
              Expanded(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: IgnorePointer(
                        child: ChatShareContent(round: round),
                      ),
                    ),
                    const Divider(
                      height: 1,
                      thickness: .7,
                      color: Color(0xffe4e4e4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    return LearningTheme(
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xff191919),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          leadingWidth: 96,
          leading: Semantics(
            checked: _all,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: Colors.black,
              ),
              onPressed: _locked
                  ? null
                  : () => setState(() {
                      if (_all) {
                        _selected.clear();
                      } else {
                        _selected.addAll(widget.rounds.map((r) => r.messageId));
                      }
                    }),
              child: Row(
                children: [
                  _Check(_all),
                  const Text('全选', style: TextStyle(fontSize: 16)),
                ],
              ),
            ),
          ),
          title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '已选 ${_selected.length} 组',
              style: TextStyle(
                fontSize: tablet ? 20 : 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(context),
              child: const Text('取消', style: TextStyle(fontSize: 16)),
            ),
            const SizedBox(width: 6),
          ],
          shape: const Border(bottom: BorderSide(color: Color(0xffeeeeee))),
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  Expanded(
                    child: CustomScrollView(
                      center: _pivot,
                      controller: _scroll,
                      slivers: [
                        if (_start > 0)
                          SliverList.builder(
                            itemCount: _start,
                            itemBuilder: (_, i) => _item(_start - i - 1),
                          ),
                        SliverList.builder(
                          key: _pivot,
                          itemCount: widget.rounds.length - _start,
                          itemBuilder: (_, i) => _item(_start + i),
                        ),
                      ],
                    ),
                  ),
                  const Divider(
                    height: 1,
                    thickness: .7,
                    color: Color(0xffe7e7e7),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      children: [
                        for (final action in _Action.values)
                          Expanded(
                            child: Builder(
                              builder: (anchor) => _ActionButton(
                                action: action,
                                busy: _busy == action,
                                onTap: _locked || _selected.isEmpty
                                    ? null
                                    : () {
                                        final box =
                                            anchor.findRenderObject()!
                                                as RenderBox;
                                        _perform(
                                          action,
                                          box.localToGlobal(Offset.zero) &
                                              box.size,
                                        );
                                      },
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check(this.selected);
  final bool selected;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 48,
    child: Center(
      child: Container(
        height: 21,
        width: 21,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? const Color(0xff222222) : Colors.white,
          border: selected
              ? null
              : Border.all(width: 1.3, color: const Color(0xffc9c9c9)),
        ),
        child: selected
            ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
            : null,
      ),
    ),
  );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.action,
    required this.busy,
    required this.onTap,
  });
  final _Action action;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final size = isLearningTablet(context) ? 50.0 : 44.0;
    final (label, icon) = switch (action) {
      _Action.image => (
        '生成图片',
        SvgPicture.asset(
          'assets/images/home_attachment_image.svg',
          width: 22,
          height: 22,
        ),
      ),
      _Action.copy => ('复制链接', const LearningGlyph(Mark.link, size: 21)),
      _Action.wechat => (
        '分享到微信',
        SvgPicture.asset(
          'assets/images/home_attachment_wechat.svg',
          width: 26,
          height: 26,
          colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
        ),
      ),
      _Action.more => ('更多分享', const Icon(Icons.more_horiz, size: 24)),
    };
    return Opacity(
      opacity: onTap == null && !busy ? .45 : 1,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          foregroundColor: const Color(0xff202020),
        ),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: action == _Action.wechat
                    ? const Color(0xff2aae67)
                    : const Color(0xfff5f5f5),
              ),
              child: icon,
            ),
            const SizedBox(height: 7),
            Text(
              busy ? '准备中…' : label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: isLearningTablet(context) ? 15 : 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
