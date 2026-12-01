import 'package:http/http.dart' as http;

import '../../core/failure.dart';
import '../../core/rate_limiter.dart';
import '../../core/result.dart';
import '../http/json_get.dart';

/// What Wikidata knows about a work (not an edition).
final class WorkFacts {
  const WorkFacts({
    required this.wikidataId,
    this.series,
    this.seriesNumber,
    this.firstPublished,
    this.genres = const <String>[],
    this.wikipediaArticles = const <String, String>{},
  });

  /// e.g. `Q313129`.
  final String wikidataId;
  final String? series;
  final double? seriesNumber;
  final int? firstPublished;
  final List<String> genres;

  /// Wikipedia article URL by language code (`en`, `hi`, `bn`).
  final Map<String, String> wikipediaArticles;
}

/// Wikipedia editions the app reads summaries from: the app's languages.
const List<String> kWikipediaLanguages = <String>['en', 'hi', 'bn'];

/// Wikidata (CC0), queried through its public SPARQL endpoint for a work's
/// series and place in it, first publication year, genres and Wikipedia
/// articles. The work is found by its Open Library id or its Wikidata id;
/// nothing else is sent.
class WikidataClient {
  WikidataClient({
    required this._client,
    required this._limiter,
    this.userAgent,
    this.endpoint = 'https://query.wikidata.org/sparql',
    this.timeout = const Duration(seconds: 20),
  });

  final http.Client _client;
  final RateLimiter _limiter;
  final String? userAgent;
  final String endpoint;
  final Duration timeout;

  static final RegExp _olWork = RegExp(r'^OL\d+W$');
  static final RegExp _qid = RegExp(r'^Q\d+$');

  /// The work with Open Library id [openLibraryWorkId] (`OL20867W`) or
  /// Wikidata id [wikidataId] (`Q313129`). Labels come in [language] when
  /// Wikidata has them, else English.
  Future<Result<WorkFacts>> work({
    String? openLibraryWorkId,
    String? wikidataId,
    String language = 'en',
  }) async {
    final String target;
    if (wikidataId != null && _qid.hasMatch(wikidataId)) {
      target = 'VALUES ?work { wd:$wikidataId }';
    } else if (openLibraryWorkId != null &&
        _olWork.hasMatch(openLibraryWorkId)) {
      target = '?work wdt:P648 "$openLibraryWorkId".';
    } else {
      return const Err<WorkFacts>(NotFoundFailure('work'));
    }
    final lang = kWikipediaLanguages.contains(language) ? language : 'en';
    final wikis = <String>[
      for (final l in kWikipediaLanguages)
        'OPTIONAL { ?${l}wiki schema:about ?work; '
            'schema:isPartOf <https://$l.wikipedia.org/> }',
    ].join('\n');
    final query =
        '''
SELECT ?work ?seriesLabel ?ord ?pub ?genreLabel ?enwiki ?hiwiki ?bnwiki WHERE {
  $target
  OPTIONAL { ?work p:P179 ?st. ?st ps:P179 ?series. OPTIONAL { ?st pq:P1545 ?ord } }
  OPTIONAL { ?work wdt:P577 ?pub }
  OPTIONAL { ?work wdt:P136 ?genre }
  $wikis
  SERVICE wikibase:label { bd:serviceParam wikibase:language "$lang,en,mul". }
} LIMIT 60''';
    final uri = Uri.parse(endpoint).replace(
      queryParameters: <String, String>{'query': query, 'format': 'json'},
    );
    final r = await getJson(
      _client,
      uri,
      limiter: _limiter,
      headers: <String, String>{
        'Accept': 'application/sparql-results+json',
        ...userAgentHeader(userAgent),
      },
      timeout: timeout,
    );
    return switch (r) {
      Ok(:final value) => switch (parseWorkFacts(value)) {
        final WorkFacts f => Ok<WorkFacts>(f),
        null => const Err<WorkFacts>(NotFoundFailure('work')),
      },
      Err(:final failure) => Err<WorkFacts>(failure),
    };
  }
}

/// Reads SPARQL JSON results; null when no work matched.
WorkFacts? parseWorkFacts(Object? json) {
  if (json is! Map<String, Object?>) return null;
  final results = json['results'];
  if (results is! Map<String, Object?>) return null;
  final bindings = results['bindings'];
  if (bindings is! List<Object?>) return null;

  String? work;
  String? series;
  double? seriesNumber;
  int? year;
  final genres = <String>[];
  final articles = <String, String>{};

  String? value(Map<String, Object?> row, String name) {
    final cell = row[name];
    if (cell is! Map<String, Object?>) return null;
    final v = cell['value'];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  // A label that fell back to the bare id ("Q8337") is no label at all.
  bool isLabel(String? s) => s != null && !RegExp(r'^Q\d+$').hasMatch(s);

  for (final row in bindings.whereType<Map<String, Object?>>()) {
    final w = value(row, 'work');
    if (w == null) continue;
    work ??= w;
    if (w != work) continue; // Only the first matching work.

    final s = value(row, 'seriesLabel');
    if (series == null && isLabel(s)) {
      series = s;
      seriesNumber = double.tryParse(value(row, 'ord') ?? '');
    }
    final y = int.tryParse(
      RegExp(r'^-?\d{4}').stringMatch(value(row, 'pub') ?? '') ?? '',
    );
    if (y != null && (year == null || y < year)) year = y;
    final g = value(row, 'genreLabel');
    if (isLabel(g) && !genres.contains(g) && genres.length < 3) genres.add(g!);
    for (final l in kWikipediaLanguages) {
      final a = value(row, '${l}wiki');
      if (a != null) articles.putIfAbsent(l, () => a);
    }
  }
  if (work == null) return null;
  final id = work.substring(work.lastIndexOf('/') + 1);
  return WorkFacts(
    wikidataId: id,
    series: series,
    seriesNumber: seriesNumber,
    firstPublished: year,
    genres: genres,
    wikipediaArticles: articles,
  );
}
