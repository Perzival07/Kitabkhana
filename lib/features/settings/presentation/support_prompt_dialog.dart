import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_config.dart';
import '../../../app/settings_providers.dart';
import '../../../l10n/app_localizations.dart';

enum _Choice { support, later, never }

/// Call after the reader marks a book finished. Every second finished book
/// it asks, once, whether they would like to support the app on Ko-fi.
Future<void> maybeAskForSupport(BuildContext context, WidgetRef ref) async {
  final prompt = ref.read(supportPromptProvider);
  final launcher = ref.read(externalLauncherProvider);
  if (!await prompt.recordFinish() || !context.mounted) return;

  final choice = await showDialog<_Choice>(
    context: context,
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      return AlertDialog(
        icon: const Icon(Icons.local_cafe_outlined),
        title: Text(l10n.supportPromptTitle),
        content: Text(l10n.supportPromptBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.never),
            child: Text(l10n.supportPromptNever),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.later),
            child: Text(l10n.supportPromptLater),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_Choice.support),
            child: Text(l10n.supportPromptSupport),
          ),
        ],
      );
    },
  );

  switch (choice) {
    case _Choice.support:
      await launcher.open(Uri.parse(kDonateUrl));
    case _Choice.never:
      await prompt.turnOff();
    case _Choice.later || null:
      break;
  }
}
