import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:share_plus/share_plus.dart';

import '../features/ai_study_annotation/data/chat_share.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/image_gallery_save.dart';
import '../widgets/app_toast.dart';
import '../widgets/chat_share_content.dart';
import '../widgets/chat_share_image.dart';
import '../widgets/learning_controls.dart';
import '../widgets/learning_glyph.dart';

class ChatSharePreview extends StatefulWidget {
  const ChatSharePreview({super.key, required this.rounds});
  final List<ChatShareRound> rounds;

  @override
  State<ChatSharePreview> createState() => _ChatSharePreviewState();
}

class _ChatSharePreviewState extends State<ChatSharePreview> {
  final _key = GlobalKey();
  final _revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  bool _busy = false;

  bool get _active =>
      mounted &&
      _revision == CapabilityCloudSync.instance.emailSessionRevision.value &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<Uint8List> _png() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!_active) throw StateError('预览已关闭');
    final bytes = await ChatShareImage.capture(_key.currentContext!);
    if (!_active) throw StateError('预览已关闭');
    return bytes;
  }

  Future<void> _export({required bool save, Rect? origin}) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    final name = 'pi-${DateTime.now().microsecondsSinceEpoch}.png';
    try {
      if (save) {
        final saved = await saveImageToGallery(loadImage: _png, filename: name);
        if (_active) AppToast.show(context, saved ? '已保存到相册' : '请允许访问相册后再保存');
      } else {
        final image = await _png();
        if (!_active) return;
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(image, mimeType: 'image/png', name: name)],
            fileNameOverrides: [name],
            sharePositionOrigin: origin,
          ),
        );
      }
    } catch (_) {
      if (_active) AppToast.show(context, save ? '保存失败，请重试' : '分享失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const paper = Color(0xffeff0f3);
    const ink = Color(0xff242424);
    final tablet = isLearningTablet(context);
    final buttonStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 48),
      foregroundColor: ink,
      side: const BorderSide(color: ink, width: .8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );
    return LearningTheme(
      child: Scaffold(
        backgroundColor: paper,
        appBar: AppBar(
          centerTitle: true,
          backgroundColor: paper,
          foregroundColor: ink,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          leading: const LearningBack(),
          title: Text(
            '图片预览',
            style: TextStyle(
              fontSize: tablet ? 20 : 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: ChatShareImage(
                          key: _key,
                          child: ColoredBox(
                            color: Colors.white,
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                tablet ? 28 : 16,
                                28,
                                tablet ? 28 : 16,
                                20,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final round in widget.rounds)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 24,
                                      ),
                                      child: IgnorePointer(
                                        child: ChatShareContent(round: round),
                                      ),
                                    ),
                                  Row(
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          '内容由 AI 生成，仅供参考',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Color(0xff707070),
                                          ),
                                        ),
                                      ),
                                      SvgPicture.asset(
                                        'assets/images/chat_share_footer.svg',
                                        width: 42,
                                        height: 34,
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Builder(
                            builder: (anchor) => OutlinedButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () {
                                      final box =
                                          anchor.findRenderObject()!
                                              as RenderBox;
                                      _export(
                                        save: false,
                                        origin:
                                            box.localToGlobal(Offset.zero) &
                                            box.size,
                                      );
                                    },
                              icon: SvgPicture.asset(
                                'assets/images/home_reply_share.svg',
                                width: 18,
                                height: 18,
                                colorFilter: const ColorFilter.mode(
                                  ink,
                                  BlendMode.srcIn,
                                ),
                              ),
                              label: const Text('分享'),
                              style: buttonStyle.copyWith(
                                backgroundColor: const WidgetStatePropertyAll(
                                  Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _busy ? null : () => _export(save: true),
                            icon: const Icon(Icons.download_outlined, size: 22),
                            label: const Text('保存图片'),
                            style: buttonStyle.copyWith(
                              backgroundColor: const WidgetStatePropertyAll(
                                ink,
                              ),
                              foregroundColor: const WidgetStatePropertyAll(
                                Colors.white,
                              ),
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
