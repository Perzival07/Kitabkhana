// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'locale_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The language the reader chose in Settings. Changes apply at once and are
/// remembered on this device.

@ProviderFor(LanguageController)
final languageControllerProvider = LanguageControllerProvider._();

/// The language the reader chose in Settings. Changes apply at once and are
/// remembered on this device.
final class LanguageControllerProvider
    extends $NotifierProvider<LanguageController, AppLanguage> {
  /// The language the reader chose in Settings. Changes apply at once and are
  /// remembered on this device.
  LanguageControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'languageControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$languageControllerHash();

  @$internal
  @override
  LanguageController create() => LanguageController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppLanguage value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppLanguage>(value),
    );
  }
}

String _$languageControllerHash() =>
    r'8cc5708971ba5b3df00c7c52fb8f85ba5ccf264e';

/// The language the reader chose in Settings. Changes apply at once and are
/// remembered on this device.

abstract class _$LanguageController extends $Notifier<AppLanguage> {
  AppLanguage build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppLanguage, AppLanguage>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppLanguage, AppLanguage>,
              AppLanguage,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
