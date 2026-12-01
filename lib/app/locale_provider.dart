import 'dart:async';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../features/settings/domain/app_settings.dart';
import '../l10n/app_localizations.dart';
import '../l10n/app_localizations_en.dart';
import 'providers.dart';
import 'settings_providers.dart';

part 'locale_provider.g.dart';

/// The language the reader chose in Settings. Changes apply at once and are
/// remembered on this device.
@Riverpod(keepAlive: true)
class LanguageController extends _$LanguageController {
  Future<void>? _loading;

  @override
  AppLanguage build() {
    _loading = _load();
    return AppLanguage.system;
  }

  /// Completes once the saved choice is in [state]; start-up waits for it so
  /// the first screen is already in the right language.
  Future<void> ready() => _loading ?? Future<void>.value();

  Future<void> _load() async {
    try {
      final s = await ref.read(settingsRepositoryProvider).load();
      if (ref.mounted) state = s.language;
    } on Object catch (e) {
      ref
          .read(appLoggerProvider)
          .warn('Reading language failed: ${e.runtimeType}');
    }
  }

  void set(AppLanguage language) {
    state = language;
    unawaited(ref.read(settingsRepositoryProvider).setLanguage(language));
  }
}

/// The locale to force on the app, or null to follow the device.
Locale? localeFor(AppLanguage language) =>
    language == AppLanguage.system ? null : Locale(language.name);

/// The app's messages outside the widget tree (notifications): the chosen
/// language, else the device's, else English.
AppLocalizations l10nFor(AppLanguage language) {
  try {
    return lookupAppLocalizations(
      localeFor(language) ?? PlatformDispatcher.instance.locale,
    );
  } on Object {
    return AppLocalizationsEn();
  }
}
