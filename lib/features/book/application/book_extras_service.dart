import 'dart:convert';

import '../../../core/clock.dart';
import '../../../core/failure.dart';
import '../../../core/result.dart';
import '../../../data/free_reading/free_reading_clients.dart';
import '../../../data/inventaire/inventaire_client.dart';
import '../../../data/wikidata/wikidata_client.dart';
import '../../../data/wikipedia/wikipedia_client.dart';
import '../../library/domain/book.dart';
import '../../library/domain/book_info_source.dart';
import '../domain/book_extras.dart';

/// Gathers a book's extras from the open catalogues, only when the reader asks
/// (the "Look it up" button on the book page), and keeps the answer on the
/// device so the page shows it offline afterwards.
///
/// What is sent: the book's Open Library work key or ISBN (to Open Library,
/// Wikidata and Inventaire), the article address Wikidata gave (to
/// Wikipedia), and, for public-domain books only, the title and author
/// surnames (to Gutendex and LibriVox). Nothing about the reader.
class BookExtrasService {
  BookExtrasService({
    required this._cache,
    required this._clock,
    required this._ebooks,
    required this._wikidata,
    required this._wikipedia,
    required this._inventaire,
    required this._gutendex,
    required this._librivox,
    required this.canCallNoCorsServices,
  });

  /// Answers are refreshed after this long, when the reader asks again.
  static const Duration ttl = Duration(days: 30);

  final LookupCacheStore _cache;
  final Clock _clock;
  final OpenLibraryEbookClient _ebooks;
  final WikidataClient _wikidata;
  final WikipediaClient _wikipedia;
  final InventaireClient _inventaire;
  final GutendexClient _gutendex;
  final LibriVoxClient _librivox;

  /// False on the web: Gutendex and LibriVox refuse browser requests, so the
  /// web app links to a search on those sites instead.
  final bool canCallNoCorsServices;

  static String cacheKey(Book book, String language) {
    final id =
        book.olWorkKey ?? book.isbn13?.value ?? 'title:${book.titleKey.value}';
    return 'extras:$language:$id';
  }

  /// The saved answer, however old; never touches the network.
  Future<BookExtras?> cached(Book book, String language) =>
      readCached(_cache, book, language);

  /// [cached] without building the service (and its network clients), so a
  /// book page can show a saved answer from the cache store alone.
  static Future<BookExtras?> readCached(
    LookupCacheStore cache,
    Book book,
    String language,
  ) async {
    final entry = await cache.get(cacheKey(book, language));
    if (entry == null) return null;
    try {
      final json = jsonDecode(entry.payloadJson);
      if (json is Map<String, Object?>) return BookExtras.fromJson(json);
    } on FormatException {
      // A corrupt entry is a miss.
    }
    return null;
  }

  /// Whether the saved answer is older than [ttl] (or missing).
  Future<bool> isStale(Book book, String language) async {
    final entry = await _cache.get(cacheKey(book, language));
    return entry == null || _clock.now().difference(entry.fetchedAt) > ttl;
  }

  /// Asks the catalogues and saves the answer. Fails only when every
  /// catalogue was unreachable, so a partial answer is still shown.
  Future<Result<BookExtras>> fetch(Book book, String language) async {
    final authors = book.authors
        .split(',')
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
    final olId = book.olWorkKey?.replaceFirst('/works/', '');

    final ebookFuture = _ebooks.check(
      workKey: book.olWorkKey,
      isbn: book.isbn13,
      title: book.title,
      author: authors.firstOrNull,
    );
    final factsFuture = _facts(olId, book, language);
    final ebookResult = await ebookFuture;
    final factsResult = await factsFuture;

    final ebook = ebookResult.getOrNull();
    final facts = factsResult.getOrNull();
    if (ebook == null && facts == null) {
      final network = <Failure?>[
        ebookResult.failureOrNull(),
        factsResult.failureOrNull(),
      ].whereType<NetworkFailure>().firstOrNull;
      if (network != null) return Err<BookExtras>(network);
    }

    // Wikipedia in the app's language when there is an article, else English.
    final article =
        facts?.wikipediaArticles[language] ?? facts?.wikipediaArticles['en'];
    final summary = article == null
        ? null
        : (await _wikipedia.summary(article)).getOrNull();

    final year = facts?.firstPublished ?? ebook?.firstPublished;
    final publicDomain =
        (ebook?.isPublic ?? false) ||
        (year != null && year > 0 && year <= _clock.now().year - 96);

    final links = <FreeLink>[
      if (ebook != null && (ebook.isPublic || ebook.isBorrowable))
        FreeLink(
          source: FreeSource.openLibrary,
          url: ebook.workUrl,
          isBorrow: !ebook.isPublic,
        ),
      if (publicDomain) ...await _publicDomainLinks(book.title, authors),
    ];

    final extras = BookExtras(
      summary: summary?.extract,
      wikipediaUrl: summary?.articleUrl ?? article,
      series: facts?.series,
      seriesNumber: facts?.seriesNumber,
      firstPublished: year != null && year > 0 ? year : null,
      genres: facts?.genres ?? const <String>[],
      links: links,
    );
    await _cache.put(
      LookupCacheEntry(
        key: cacheKey(book, language),
        payloadJson: jsonEncode(extras.toJson()),
        fetchedAt: _clock.now(),
        isNotFound: extras.isEmpty,
      ),
    );
    return Ok<BookExtras>(extras);
  }

  /// Wikidata by Open Library id; failing that, the ISBN's work on Inventaire
  /// (which knows Wikidata ids for editions Open Library does not link).
  Future<Result<WorkFacts>> _facts(
    String? olId,
    Book book,
    String language,
  ) async {
    Result<WorkFacts> result = const Err<WorkFacts>(NotFoundFailure('work'));
    if (olId != null) {
      result = await _wikidata.work(
        openLibraryWorkId: olId,
        language: language,
      );
      if (result is Ok<WorkFacts>) return result;
    }
    final isbn = book.isbn13;
    if (isbn == null) return result;
    final edition = await _inventaire.edition(isbn);
    final qid = edition.getOrNull()?.workWikidataId;
    if (qid == null) {
      // A network problem says more than "not found", so it wins.
      if (result.failureOrNull() is NetworkFailure) return result;
      return Err<WorkFacts>(
        edition.failureOrNull() ?? const NotFoundFailure('work'),
      );
    }
    return _wikidata.work(wikidataId: qid, language: language);
  }

  Future<List<FreeLink>> _publicDomainLinks(
    String title,
    List<String> authors,
  ) async {
    final query = <String>[title, ...authors].join(' ');
    final links = <FreeLink>[];
    if (canCallNoCorsServices) {
      final gutenberg = (await _gutendex.find(title, authors)).getOrNull();
      if (gutenberg != null) {
        links.add(FreeLink(source: FreeSource.gutenberg, url: gutenberg));
      }
    } else {
      links.add(
        FreeLink(
          source: FreeSource.gutenberg,
          url: Uri.https(
            'www.gutenberg.org',
            '/ebooks/search/',
            <String, String>{'query': query},
          ).toString(),
          isSearch: true,
        ),
      );
    }
    // Standard Ebooks has no free API; its search page is the way in.
    links.add(
      FreeLink(
        source: FreeSource.standardEbooks,
        url: Uri.https('standardebooks.org', '/ebooks', <String, String>{
          'query': title,
        }).toString(),
        isSearch: true,
      ),
    );
    if (canCallNoCorsServices) {
      final audio = (await _librivox.find(title, authors)).getOrNull();
      if (audio != null) {
        links.add(FreeLink(source: FreeSource.librivox, url: audio));
      }
    } else {
      links.add(
        FreeLink(
          source: FreeSource.librivox,
          url: Uri.https('librivox.org', '/search', <String, String>{
            'q': title,
            'search_form': 'advanced',
          }).toString(),
          isSearch: true,
        ),
      );
    }
    return links;
  }
}
