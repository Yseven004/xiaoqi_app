import 'dart:async';

import 'package:flutter/material.dart';

import '../config/colors.dart';
import '../services/product_messages.dart';
import 'pi_settings_page.dart';

class PiProductMessagesPage extends StatefulWidget {
  const PiProductMessagesPage({super.key, this.messages});

  static const routeName = '/pi/product-messages';

  final ProductMessages? messages;

  @override
  State<PiProductMessagesPage> createState() => _PiProductMessagesPageState();
}

class _PiProductMessagesPageState extends State<PiProductMessagesPage> {
  late final _feed = widget.messages ?? ProductMessages.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_feed.refresh());
  }

  void _open(ProductMessage message) {
    if (ModalRoute.isCurrentOf(context) != true) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(
          name: '${PiProductMessagesPage.routeName}/detail',
        ),
        builder: (_) => _ProductMessageDetail(message: message),
      ),
    );
    unawaited(_feed.markRead(message.id));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _feed,
    builder: (context, _) {
      final messages = _feed.messages;
      return Scaffold(
        backgroundColor: AppColors.card,
        appBar: AppBar(
          backgroundColor: AppColors.card,
          surfaceTintColor: Colors.transparent,
          title: const Text('产品消息'),
          actions: [
            IconButton(
              tooltip: '刷新产品消息',
              icon: const Icon(Icons.refresh),
              onPressed: _feed.loading ? null : _feed.refresh,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  if (_feed.failed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          Text(
                            messages.isEmpty
                                ? '暂时无法读取产品消息'
                                : '暂时无法刷新，正在显示上次读取的消息',
                          ),
                          TextButton(
                            onPressed: _feed.refresh,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  if (messages.isEmpty && !_feed.failed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        _feed.loading ? '正在读取产品消息…' : '暂无产品消息',
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                    ),
                  for (final message in messages) ...[
                    _MessageRow(
                      message: message,
                      unread: _feed.isUnread(message),
                      onTap: () => _open(message),
                    ),
                    const Divider(height: 1),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    required this.message,
    required this.unread,
    required this.onTap,
  });

  final ProductMessage message;
  final bool unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(message.title, style: theme.textTheme.titleMedium),
                    Text(
                      _dateLabel(message.publishedAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      message.body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  if (unread)
                    Padding(
                      padding: const EdgeInsets.only(left: 12, top: 6),
                      child: Semantics(
                        label: '未读',
                        child: const SizedBox.square(
                          dimension: 8,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: AppColors.productMessageUnread,
                              shape: BoxShape.circle,
                            ),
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
    );
  }
}

class _ProductMessageDetail extends StatelessWidget {
  const _ProductMessageDetail({required this.message});

  final ProductMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: AppColors.card,
      appBar: AppBar(
        backgroundColor: AppColors.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('产品消息'),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                Text(message.title, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  _dateLabel(message.publishedAt),
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 20),
                SelectableText(message.body, style: theme.textTheme.bodyLarge),
                if (message.isUpdate) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  const PiCheckUpdateTile(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _dateLabel(DateTime utc) {
  final local = utc.toLocal();
  final year = local.year == DateTime.now().year ? '' : '${local.year}年';
  return '$year${local.month}月${local.day}日';
}
