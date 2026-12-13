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
          final preset = ArtTile.notebook(notebook.coverIndex.abs() % 6);
          final image =
              previewImage ??
              (notebook.coverPath.isEmpty
                  ? null
                  : FileImage(File(notebook.coverPath)));
          if (image == null) return preset;
          return ClipRRect(
            borderRadius: radius,
            child: Image(
              image: ResizeImage(
                image,
                width: 768,
                height: 1152,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => preset,
            ),
          );
        },
      ),
    );
  }
}
