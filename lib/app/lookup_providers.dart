import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../core/rate_limiter.dart';
import '../data/cache/drift_lookup_cache_store.dart';
import '../data/db/database_provider.dart';
import '../data/free_reading/free_reading_clients.dart';
import '../data/google_books/google_books_client.dart';
import '../data/inventaire/inventaire_client.dart';
import '../data/open_library/open_library_client.dart';
import '../data/wikidata/wikidata_client.dart';
import '../data/wikipedia/wikipedia_client.dart';
import '../features/book/application/book_extras_service.dart';
import '../features/library/application/book_lookup_service.dart';
import '../features/library/application/fallback_book_info_source.dart';
import '../features/library/domain/book_info_source.dart';
import 'app_config.dart';
import 'app_config_provider.dart';
import 'providers.dart';

part 'lookup_providers.g.dart';

@Riverpod(keepAlive: true)
http.Client httpClient(Ref ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
}

/// `User-Agent` for the catalogues; null on the web, where browsers forbid it.
String? _userAgent(AppConfig config) => kIsWeb ? null : config.userAgent;

/// Open Library first; Google Books only when it has no answer; Inventaire
/// (open data, built on Wikidata) last, for ISBNs neither knows.
@Riverpod(keepAlive: true)
BookInfoSource bookInfoSource(Ref ref) {
  final config = ref.watch(appConfigProvider);
  final client = ref.watch(httpClientProvider);
  final clock = ref.watch(clockProvider);
  return FallbackBookInfoSource(
    primary: OpenLibraryClient(
      client: client,
      limiter: ref.watch(openLibraryRateLimiterProvider),
      clock: clock,
      userAgent: _userAgent(config),
    ),
    fallback: FallbackBookInfoSource(
      primary: GoogleBooksClient(
        client: client,
        limiter: RateLimiter(rate: 1, burst: 3, clock: clock),
        apiKey: kGoogleBooksKey,
        appHeaders: googleAppHeaders(config),
      ),
      fallback: ref.watch(inventaireClientProvider),
    ),
  );
}

@Riverpod(keepAlive: true)
InventaireClient inventaireClient(Ref ref) => InventaireClient(
  client: ref.watch(httpClientProvider),
  limiter: RateLimiter(rate: 1, burst: 3, clock: ref.watch(clockProvider)),
  userAgent: _userAgent(ref.watch(appConfigProvider)),
);

/// A book's Wikipedia summary, Wikidata facts and free copies, fetched only
/// when the reader asks on the book page.
@Riverpod(keepAlive: true)
BookExtrasService bookExtrasService(Ref ref) {
  final client = ref.watch(httpClientProvider);
  final clock = ref.watch(clockProvider);
  final ua = _userAgent(ref.watch(appConfigProvider));
  RateLimiter limiter() => RateLimiter(rate: 1, burst: 3, clock: clock);
  return BookExtrasService(
    cache: ref.watch(lookupCacheStoreProvider),
    clock: clock,
    ebooks: OpenLibraryEbookClient(
      client: client,
      // Shares Open Library's limit with the catalogue lookups.
      limiter: ref.watch(openLibraryRateLimiterProvider),
      userAgent: ua,
    ),
    wikidata: WikidataClient(client: client, limiter: limiter(), userAgent: ua),
    wikipedia: WikipediaClient(
      client: client,
      limiter: limiter(),
      userAgent: ua,
    ),
    inventaire: ref.watch(inventaireClientProvider),
    gutendex: GutendexClient(client: client, limiter: limiter(), userAgent: ua),
    librivox: LibriVoxClient(client: client, limiter: limiter(), userAgent: ua),
    canCallNoCorsServices: !kIsWeb,
  );
}

/// What Google checks for a key restricted to this app.
Map<String, String> googleAppHeaders(AppConfig config) {
  if (kIsWeb) return const <String, String>{};
  const id = 'com.kitabkhana.kitabkhana';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => <String, String>{
      // The dev flavor installs side by side under its own id.
      'X-Android-Package': config.isDev ? '$id.dev' : id,
      'X-Android-Cert': kReleaseCertSha1,
    },
    // iOS has no flavors yet (docs/IOS_FLAVORS.md): one bundle id.
    TargetPlatform.iOS => const <String, String>{'X-Ios-Bundle-Identifier': id},
    _ => const <String, String>{},
  };
}

@Riverpod(keepAlive: true)
LookupCacheStore lookupCacheStore(Ref ref) =>
    DriftLookupCacheStore(ref.watch(appDatabaseProvider));

@Riverpod(keepAlive: true)
BookLookupService bookLookupService(Ref ref) => BookLookupService(
  source: ref.watch(bookInfoSourceProvider),
  cache: ref.watch(lookupCacheStoreProvider),
  clock: ref.watch(clockProvider),
);
