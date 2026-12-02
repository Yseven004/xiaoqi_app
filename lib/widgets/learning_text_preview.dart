import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_toast.dart';

class LearningTextPreview extends StatelessWidget {
  const LearningTextPreview({
    super.key,
    required this.title,
    required this.text,
    this.locator = '',
    this.sourceUrl,
  });

  final String title;
  final String text;
  final String locator;
  final Uri? sourceUrl;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title),
      actions: [
        if (sourceUrl case final url?)
          IconButton(
            tooltip: '打开原网页',
            onPressed: () async {
              try {
                if (await launchUrl(
                  url,
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (_) {
                // The saved copy remains visible if the browser cannot open.
              }
              if (context.mounted) AppToast.show(context, '暂时无法打开原网页');
            },
            icon: const Icon(Icons.open_in_new),
          ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [if (locator.isNotEmpty) Text(locator), SelectableText(text)],
    ),
  );
}
