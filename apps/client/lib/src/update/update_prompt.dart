import 'package:flutter/material.dart';

import 'update_checker.dart';
import 'version.dart';

/// Detects published releases and offers to download the asset for the
/// current platform. The download only happens when the user taps
/// "Update"; the app is never modified automatically.
class UpdatePromptWidget extends StatefulWidget {
  const UpdatePromptWidget({super.key});

  @override
  State<UpdatePromptWidget> createState() => _UpdatePromptWidgetState();
}

class _UpdatePromptWidgetState extends State<UpdatePromptWidget> {
  @override
  void initState() {
    super.initState();
    _checkForUpdate();
  }

  Future<void> _checkForUpdate() async {
    final release = await fetchLatestRelease(kRepo);
    if (!mounted) return;
    if (release == null) return;
    if (compareVersions(release.version, appVersion) <= 0) return;
    final context = this.context;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Update available'),
        content: Text('Version ${release.version} (${release.name}) is available.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Skip')),
          TextButton(
            onPressed: () async {
              Navigator.of(context).pop();
              final asset = selectAssetForPlatform(release.assets);
              if (asset == null) return;
              final path = await downloadRelease(asset);
              if (!context.mounted) return;
              await showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Release downloaded'),
                  content: Text('Release file saved to:\n$path'),
                  actions: [
                    TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK')),
                  ],
                ),
              );
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}
