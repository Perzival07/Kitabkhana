import 'package:http/http.dart' as http;

import '../../core/failure.dart';
import '../../core/rate_limiter.dart';
import '../../core/result.dart';
import '../http/json_get.dart';
import '../wikidata/wikidata_client.dart' show kWikipediaLanguages;

/// The opening of a Wikipedia article. Text is CC BY-SA: show it with a link
/// back to [articleUrl].
final class WikiSummary {
  const WikiSummary({required this.extract, required this.articleUrl});

  final String extract;
  final String articleUrl;
}

/// Wikipedia's REST summary endpoint, for articles Wikidata pointed to. Only
/// the article's own address is requested.
class WikipediaClient {
  WikipediaClient({
    required this._client,
    required this._limiter,
    this.userAgent,
    this.timeout = const Duration(seconds: 15),
  });

  final http.Client _client;
  final RateLimiter _limiter;
  final String? userAgent;
  final Duration timeout;

  /// Summary of the article at [articleUrl]
  /// (`https://en.wikipedia.org/wiki/Middlemarch`).
  Future<Result<WikiSummary>> summary(String articleUrl) async {
    final article = Uri.tryParse(articleUrl);
    final host = article?.host ?? '';
    final lang = host.split('.').first;
    if (article == null ||
        article.scheme != 'https' ||
        host != '$lang.wikipedia.org' ||
        !kWikipediaLanguages.contains(lang) ||
        article.pathSegments.length != 2 ||
        article.pathSegments.first != 'wiki') {
      return const Err<WikiSummary>(NotFoundFailure('article'));
    }
    final title = article.pathSegments[1];
    final uri = Uri(
      scheme: 'https',
      host: host,
      pathSegments: <String>['api', 'rest_v1', 'page', 'summary', title],
    );
    final r = await getJson(
      _client,
      uri,
      limiter: _limiter,
      headers: userAgentHeader(userAgent),
      timeout: timeout,
    );
    return switch (r) {
      Ok(:final value) => switch (parseWikiSummary(value, articleUrl)) {
        final WikiSummary s => Ok<WikiSummary>(s),
        null => const Err<WikiSummary>(NotFoundFailure('article')),
      },
      Err(:final failure) => Err<WikiSummary>(failure),
    };
  }
}

/// Null for disambiguation pages and empty extracts.
WikiSummary? parseWikiSummary(Object? json, String articleUrl) {
  if (json is! Map<String, Object?>) return null;
  if (json['type'] == 'disambiguation') return null;
  final extract = json['extract'];
  if (extract is! String || extract.trim().isEmpty) return null;
  return WikiSummary(extract: extract.trim(), articleUrl: articleUrl);
}
