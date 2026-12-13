import 'dart:io';

import 'package:flutter/material.dart';

import 'learning_art.dart';
import '../models/notebook.dart';

/// Renders the chosen photo or the notebook's preset cover.
class NotebookCover extends StatelessWidget {
  const NotebookCover({
    super.key,
    required this.notebook,
    this.showTitle = true,
    this.previewImage,
  });

  final Notebook notebook;
  final bool showTitle;
  final ImageProvider<Object>? previewImage;

  static const radius = BorderRadius.only(
    topLeft: Radius.circular(8),
    bottomLeft: Radius.circular(8),
    topRight: Radius.circular(5),
    bottomRight: Radius.circular(5),
  );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: '${notebook.name}封面',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final index = notebook.coverIndex.abs() % 6;
          final preset = ArtTile.notebook(index);
          final image =
              previewImage ??
              (notebook.coverPath.isEmpty
                  ? null
                  : FileImage(File(notebook.coverPath)));
          if (image == null) return preset;
          // Keep the photo in the same sprite coordinates as ArtTile.notebook.
          return FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: 357,
              height: 504,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  preset,
                  Positioned(
                    left: 40,
                    top: 12,
                    width: 302,
                    height: index < 3 ? 425 : 434,
                    child: ClipPath(
                      clipper: _CoverFace(index),
                      child: Image(
                        image: ResizeImage(
                          image,
                          width: 768,
                          height: 1152,
                          policy: ResizeImagePolicy.fit,
                        ),
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        frameBuilder: (_, child, _, _) =>
                            ColoredBox(color: Colors.white, child: child),
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// Leave the original elastic visible between the two parts of the photo.
class _CoverFace extends CustomClipper<Path> {
  const _CoverFace(this.index);
  final int index;
  @override
  Path getClip(Size size) {
    final strap = const [244.0, 242.0, 241.0, 245.0, 243.0, 243.0][index];
    return Path()
      ..addRect(Rect.fromLTWH(0, 0, strap, size.height))
      ..addRRect(
        BorderRadius.horizontal(
          right: const Radius.circular(19),
        ).toRRect(Rect.fromLTRB(strap + 24, 0, size.width, size.height)),
      );
  }

  @override
  bool shouldReclip(_CoverFace old) => old.index != index;
}
