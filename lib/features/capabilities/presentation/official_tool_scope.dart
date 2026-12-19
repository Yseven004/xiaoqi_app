import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pi_resources/builtin_catalog.dart';

import '../data/capability_cloud_sync.dart';

export 'package:pi_resources/builtin_catalog.dart';

/// Shared by routes and overlays above the navigator. Action callbacks read
/// again without subscribing, since an open menu may outlive its permission.
class OfficialToolScope
    extends InheritedNotifier<ValueListenable<Map<String, bool>>> {
  const OfficialToolScope({
    super.key,
    required super.notifier,
    required super.child,
  });

  static bool allows(BuildContext context, String id) => officialToolEnabled(
    context
            .dependOnInheritedWidgetOfExactType<OfficialToolScope>()
            ?.notifier
            ?.value ??
        CapabilityCloudSync.instance.officialTools.value,
    id,
  );

  static ValueListenable<Map<String, bool>> policy(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OfficialToolScope>()?.notifier ??
      CapabilityCloudSync.instance.officialTools;

  static bool canUse(BuildContext context, String id) =>
      context.mounted && officialToolEnabled(policy(context).value, id);
}
