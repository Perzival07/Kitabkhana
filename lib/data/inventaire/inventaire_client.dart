import 'package:http/http.dart' as http;

import '../../core/failure.dart';
import '../../core/rate_limiter.dart';
import '../../core/result.dart';
import '../../core/text/isbn.dart';
import '../../features/library/domain/book_info.dart';
import '../../features/library/domain/book_info_source.dart';
import '../http/json_get.dart';

/// An Inventaire edition: the book as [BookInfo], plus the Wikidata id of its
/// work (`Q313129`) when the work lives on Wikidata.
final class InventaireEdition {
  const InventaireEdition({required this.info, this.workWikidataId});

  final BookInfo info;
  final String? workWikidataId;
}

/// Inventaire (inventaire.io), an open-source, CC0 book catalogue built on
/// Wikidata. Asked last for an ISBN, after Open Library and Google Books, and
/// used to find a book's Wikidata work when Open Library has no key for it.
///
/// One request per ISBN: `entities?action=by-uris` with the edition's work and
/// authors included as relatives. Sends nothing but the ISBN.
class InventaireClient implements BookInfoSource {
  InventaireClient({
    required this._client,
    required this._limiter,
    this.userAgent,
    this.baseUrl = 'https://inventaire.io',
    this.timeout = const Duration(seconds: 15),
  });

  final http.Client _client;
  final RateLimiter _limiter;
  final String? userAgent;
  final String baseUrl;
  final Duration timeout;

  @override
  Future<Result<BookInfo>> lookupIsbn(Isbn13 isbn) async {
    final r = await edition(isbn);
    return switch (r) {
      Ok(:final value) => Ok<BookInfo>(value.info),
      Err(:final failure) => Err<BookInfo>(failure),
    };
  }

  /// Inventaire has no title search worth asking; the other catalogues cover
  /// it. Always an empty list.
  @override
  Future<Result<List<BookInfo>>> searchTitle(
    String title, {
    String? author,
    int limit = 10,
  }) async => const Ok<List<BookInfo>>(<BookInfo>[]);

  /// The edition with this ISBN, or `NotFoundFailure`.
  Future<Result<InventaireEdition>> edition(Isbn13 isbn) async {
    final uri = Uri.parse('$baseUrl/api/entities').replace(
      queryParameters: <String, String>{
        'action': 'by-uris',
        'uris': 'isbn:${isbn.value}',
        'relatives': 'wdt:P629|wdt:P50',
      },
    );
    final r = await getJson(
      _client,
      uri,
      limiter: _limiter,
      headers: userAgentHeader(userAgent),
      timeout: timeout,
    );
    return switch (r) {
      Ok(:final value) => switch (parseInventaireEdition(
        value,
        isbn,
        baseUrl: baseUrl,
      )) {
        final InventaireEdition e => Ok<InventaireEdition>(e),
        null => const Err<InventaireEdition>(NotFoundFailure('book')),
      },
      Err(:final failure) => Err<InventaireEdition>(failure),
    };
  }
}

/// Reads an `entities?action=by-uris` answer. Null when the ISBN is unknown
/// or the edition has no title.
InventaireEdition? parseInventaireEdition(
  Object? json,
  Isbn13 isbn, {
  String baseUrl = 'https://inventaire.io',
}) {
  if (json is! Map<String, Object?>) return null;
  final entities = json['entities'];
  if (entities is! Map<String, Object?>) return null;
  final redirects = json['redirects'];
  final key = 'isbn:${isbn.value}';
  final uri = redirects is Map<String, Object?> && redirects[key] is String
      ? redirects[key]! as String
      : key;
  final edition = entities[uri];
  if (edition is! Map<String, Object?>) return null;

  final claims = _claims(edition);
  final work = _entity(entities, _first(claims['wdt:P629']));
  final workClaims = work == null ? const <String, Object?>{} : _claims(work);

  final title =
      _firstString(claims['wdt:P1476']) ??
      (work == null ? null : _label(work)) ??
      _label(edition);
  if (title == null || title.trim().isEmpty) return null;

  final authors = <String>[
    for (final a in _list(workClaims['wdt:P50']))
      if (_entity(entities, a) case final Map<String, Object?> e)
        if (_label(e) case final String name) name,
  ];

  final pages = _first(claims['wdt:P1104']);
  final date = _firstString(claims['wdt:P577']) ?? '';
  final year = int.tryParse(RegExp(r'^\d{4}').stringMatch(date) ?? '');

  String? cover;
  final image = edition['image'];
  if (image is Map<String, Object?> && image['url'] is String) {
    final url = image['url']! as String;
    // Edition covers are Inventaire's own; work images are Commons pictures
    // (a portrait, a first edition), not this book's cover.
    if (url.startsWith('/img/')) cover = '$baseUrl$url';
  }

  final workUri = _first(claims['wdt:P629']);
  final subtitle = _firstString(claims['wdt:P1680'])?.trim();
  return InventaireEdition(
    info: BookInfo(
      title: title.trim(),
      subtitle: subtitle == null || subtitle.isEmpty ? null : subtitle,
      authors: authors,
      pages: pages is int && pages > 0 ? pages : null,
      isbn13: isbn,
      coverUrl: cover,
      year: year,
    ),
    workWikidataId: workUri is String && workUri.startsWith('wd:Q')
        ? workUri.substring(3)
        : null,
  );
}

Map<String, Object?> _claims(Map<String, Object?> entity) =>
    entity['claims'] is Map<String, Object?>
    ? entity['claims']! as Map<String, Object?>
    : const <String, Object?>{};

Map<String, Object?>? _entity(Map<String, Object?> entities, Object? uri) {
  final e = uri is String ? entities[uri] : null;
  return e is Map<String, Object?> ? e : null;
}

List<Object?> _list(Object? v) => v is List<Object?> ? v : const <Object?>[];

Object? _first(Object? v) => _list(v).firstOrNull;

String? _firstString(Object? v) => switch (_first(v)) {
  final String s => s,
  _ => null,
};

/// English, then the language-neutral label, then any.
String? _label(Map<String, Object?> entity) {
  final labels = entity['labels'];
  if (labels is! Map<String, Object?>) return null;
  for (final lang in <String>['en', 'mul', 'fromclaims']) {
    if (labels[lang] case final String s when s.trim().isNotEmpty) {
      return s.trim();
    }
  }
  return labels.values.whereType<String>().firstOrNull;
}
