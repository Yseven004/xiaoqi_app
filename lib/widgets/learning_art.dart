import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../models/library_art.dart';
import '../config/book_flow_theme.dart';
import 'learning_controls.dart' show LearningAction, isLearningTablet;

/// Shared artwork slot and creation prompt for empty learning collections.
class LearningCreationEmpty extends StatelessWidget {
  const LearningCreationEmpty({
    super.key,
    required this.art,
    required this.title,
    required this.description,
    required this.label,
    required this.onCreate,
  });

  final ArtTile art;
  final String title, description, label;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    final width = tablet
        ? (MediaQuery.sizeOf(context).height * .42).clamp(230.0, 490.0)
        : 263.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 42),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: width, height: width * 418 / 472, child: art),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: BookFlowTheme.ink,
              fontWeight: FontWeight.bold,
              fontSize: tablet ? 21 : 23,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: BookFlowTheme.inkSecondary,
              fontSize: tablet ? 18 : 14,
            ),
          ),
          const SizedBox(height: 23),
          LearningAction(label, onCreate, plus: true, large: true),
        ],
      ),
    );
  }
}

/// A single decoded asset is shared by every cover on the shelf.
class ArtTile extends StatefulWidget {
  const ArtTile(
    this.asset,
    this.region, {
    super.key,
    this.path,
    this.frame = const Framing(),
    this.onSize,
    this.fit = BoxFit.cover,
  });
  factory ArtTile.empty(int i) => ArtTile(
    'piempties',
    const [
      Rect.fromLTWH(57, 50, 550, 545),
      Rect.fromLTWH(635, 50, 580, 540),
      Rect.fromLTWH(112, 710, 428, 420),
    ][i],
    fit: BoxFit.contain,
  );
  factory ArtTile.notebook(int i) => ArtTile(
    'pifolio12',
    Rect.fromLTWH(105 + 405.0 * (i % 3), 53 + 524.0 * (i ~/ 3), 357, 504),
    fit: BoxFit.contain,
  );
  final String asset;
  final String? path;
  final Rect region;
  final Framing frame;
  final BoxFit fit;
  final ValueChanged<Size>? onSize;
  @override
  State<ArtTile> createState() => _TileState();
}

class _TileState extends State<ArtTile> {
  ImageStream? stream;
  ImageInfo? info;
  bool fallback = false;
  late final listener = ImageStreamListener(
    (image, sync) {
      final old = info;
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => info = image);
      old?.dispose();
      widget.onSize?.call(region!.size);
    },
    onError: (Object e, StackTrace? stack) {
      if (!fallback && mounted) _listen(true);
    },
  );
  Rect? get region => info == null
      ? null
      : fallback
      ? widget.region
      : Rect.fromLTWH(
          0,
          0,
          info!.image.width.toDouble(),
          info!.image.height.toDouble(),
        );
  void _listen(bool usePreset) {
    stream?.removeListener(listener);
    info?.dispose();
    info = null;
    fallback = usePreset;
    final ImageProvider source = usePreset
        ? AssetImage('assets/images/${widget.asset}.webp')
        : ResizeImage(
            FileImage(File(widget.path!)),
            width: 1920,
            height: 1920,
            policy: ResizeImagePolicy.fit,
          );
    stream = source.resolve(ImageConfiguration.empty)..addListener(listener);
  }

  @override
  void initState() {
    super.initState();
    _listen(widget.path?.isNotEmpty != true);
  }

  @override
  void didUpdateWidget(ArtTile old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.asset != widget.asset) {
      _listen(widget.path?.isNotEmpty != true);
    }
    if (region != null) widget.onSize?.call(region!.size);
  }

  @override
  void dispose() {
    stream?.removeListener(listener);
    info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tile = CustomPaint(
      painter: info == null
          ? null
          : _TilePaint(info!.image, region!, widget.frame, widget.fit),
      child: const SizedBox.expand(),
    );
    return widget.asset == 'pifolio12'
        ? ClipPath(
            clipper: _NotebookContour(widget.region.top > 504),
            child: tile,
          )
        : tile;
  }
}

// Coordinates within the 357 × 504 artwork, excluding the paper backdrop.
class _NotebookContour extends CustomClipper<Path> {
  const _NotebookContour(this.lowerRow);
  final bool lowerRow;
  @override
  Path getClip(Size size) {
    final dst = (size.aspectRatio - 357 / 504).abs() < .01
        ? Offset.zero & size
        : Alignment.center.inscribe(
            applyBoxFit(BoxFit.contain, const Size(357, 504), size).destination,
            Offset.zero & size,
          );
    final x = dst.width / 357, y = dst.height / 504;
    final p = Path()
      ..addRRect(
        RRect.fromRectXY(
          Rect.fromLTRB(12 * x, 10 * y, 344 * x, (lowerRow ? 464 : 457) * y),
          20 * x,
          20 * y,
        ),
      );
    // Wind clockwise like the rounded cover so the overlap stays filled.
    p.moveTo(44 * x, 456 * y);
    p.lineTo(59 * x, 456 * y);
    p.lineTo(59 * x, 499 * y);
    p.lineTo(52 * x, 493 * y);
    p.lineTo(44 * x, 499 * y);
    p.close();
    return p.shift(dst.topLeft);
  }

  @override
  bool shouldReclip(_NotebookContour old) => old.lowerRow != lowerRow;
}

class _TilePaint extends CustomPainter {
  const _TilePaint(this.image, this.source, this.frame, this.fit);
  final ui.Image image;
  final Rect source;
  final Framing frame;
  final BoxFit fit;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final fitted = applyBoxFit(fit, source.size, size);
    final src = Alignment(
      frame.x,
      frame.y,
    ).inscribe(fitted.source / frame.zoom, source);
    canvas.drawImageRect(
      image,
      src,
      Alignment.center.inscribe(fitted.destination, Offset.zero & size),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_TilePaint old) =>
      old.image != image ||
      old.source != source ||
      old.frame != frame ||
      old.fit != fit;
}

// The arch is above the midpoint of the architectural print. Use its
// focal point for the untouched banner and the first drag alike.
Framing _displayFrame(
  BuildContext context,
  LibraryArt art,
  String? path,
  bool banner,
) {
  if (!banner) return art.cover;
  final frame = art.banner;
  if (art.index == 0 &&
      path == null &&
      frame.x == 0 &&
      frame.y == 0 &&
      frame.zoom == 1 &&
      MediaQuery.sizeOf(context).shortestSide >= 600) {
    return const Framing(0, -.57);
  }
  return frame;
}

// The editor and detail page must frame the same part of the image.
double _coverAspect(BuildContext context, bool banner) {
  if (!banner) return 1.42;
  return isLearningTablet(context) ? 3.88 : 2.5;
}

class BoundCover extends StatelessWidget {
  const BoundCover(
    this.art, {
    this.path,
    this.banner = false,
    this.compact = false,
    this.onSize,
    super.key,
  });
  final LibraryArt art;
  final String? path;
  final bool banner, compact;
  final ValueChanged<Size>? onSize;
  @override
  Widget build(BuildContext context) {
    final i = art.index;
    final tablet = isLearningTablet(context);
    final radius = BorderRadius.circular(
      tablet ? (banner ? 12 : (compact ? 7 : 10)) : (banner ? 7 : 5),
    );
    return AspectRatio(
      aspectRatio: _coverAspect(context, banner),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xfff3f1eb),
          borderRadius: radius,
          boxShadow: banner || compact
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x20000000),
                    blurRadius: 9,
                    offset: Offset(0, 3),
                  ),
                  BoxShadow(
                    color: Color(0x16000000),
                    blurRadius: 2,
                    offset: Offset(0, 1),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ArtTile(
                'kbtextures',
                Rect.fromLTWH(
                  2.0 + 627 * (i % 2),
                  2.0 + 418 * (i ~/ 2),
                  623,
                  414,
                ),
                path: path,
                frame: _displayFrame(context, art, path, banner),
                onSize: onSize,
              ),
              if (path != null)
                const Opacity(
                  opacity: .16,
                  child: ArtTile(
                    'piempties',
                    Rect.fromLTWH(718, 705, 440, 440),
                  ),
                ),
              if (!banner && !compact)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Color(0x61000000),
                        Color(0x55ffffff),
                        Color(0x12000000),
                        Color(0x41000000),
                        Color(0x35ffffff),
                        Color(0x00000000),
                      ],
                      stops: [0, .014, .047, .058, .07, .085],
                    ),
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0x14000000)),
                  borderRadius: radius,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CoverViewport extends StatefulWidget {
  const CoverViewport({
    super.key,
    required this.art,
    required this.banner,
    required this.path,
    required this.onChange,
  });
  final LibraryArt art;
  final String? path;
  final bool banner;
  final ValueChanged<Framing> onChange;
  @override
  State<CoverViewport> createState() => _ViewportState();
}

class _ViewportState extends State<CoverViewport> {
  Size image = const Size(623, 414);
  late Framing start;
  late Offset origin;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final size = Size(
        box.maxWidth,
        box.maxWidth / _coverAspect(context, widget.banner),
      );
      final fitted =
          image *
          math.max(size.width / image.width, size.height / image.height);
      return GestureDetector(
        onScaleStart: (d) {
          start = _displayFrame(
            context,
            widget.art,
            widget.path,
            widget.banner,
          );
          origin = d.localFocalPoint;
        },
        onScaleUpdate: (d) {
          final zoom = (start.zoom * d.scale).clamp(1.0, 5.0);
          double axis(
            double old,
            double length,
            double window,
            double anchor,
            double current,
          ) {
            final excess = length * zoom - window;
            if (excess < .001) return 0;
            final anchored =
                ((old + 1) * (length * start.zoom - window) / 2 + anchor) *
                    zoom /
                    start.zoom -
                current;
            return (2 * anchored / excess - 1).clamp(-1.0, 1.0);
          }

          widget.onChange(
            Framing(
              axis(
                start.x,
                fitted.width,
                size.width,
                origin.dx,
                d.localFocalPoint.dx,
              ),
              axis(
                start.y,
                fitted.height,
                size.height,
                origin.dy,
                d.localFocalPoint.dy,
              ),
              zoom,
            ),
          );
        },
        child: BoundCover(
          widget.art,
          path: widget.path,
          banner: widget.banner,
          onSize: (size) => image = size,
        ),
      );
    },
  );
}
