import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/failure.dart';
import '../../core/rate_limiter.dart';
import '../../core/result.dart';

/// One GET of a JSON document, for the small read-only catalogues (Inventaire,
/// Wikidata, Wikipedia, Gutendex, LibriVox, Open Library search).
///
/// 404 is [NotFoundFailure]; 429 is rate-limited; other non-200 answers,
/// timeouts and connection errors are [NetworkFailure]s. No retries: these
/// lookups are extras, so a quick "not now" beats a long wait.
Future<Result<Object?>> getJson(
  http.Client client,
  Uri uri, {
  RateLimiter? limiter,
  Map<String, String> headers = const <String, String>{},
  Duration timeout = const Duration(seconds: 15),
}) async {
  await limiter?.acquire();
  try {
    final response = await client
        .get(
          uri,
          headers: <String, String>{'Accept': 'application/json', ...headers},
        )
        .timeout(timeout);
    final status = response.statusCode;
    if (status == 404) return const Err<Object?>(NotFoundFailure());
    if (status == 429) return const Err<Object?>(NetworkFailure.rateLimited());
    if (status != 200) return Err<Object?>(NetworkFailure.server(status));
    return Ok<Object?>(jsonDecode(utf8.decode(response.bodyBytes)));
  } on TimeoutException {
    return const Err<Object?>(NetworkFailure.timeout());
  } on http.ClientException {
    return const Err<Object?>(NetworkFailure.offline());
  } on FormatException {
    return const Err<Object?>(NetworkFailure.server(200));
  }
}

/// `User-Agent` header when one is given (browsers forbid setting it).
Map<String, String> userAgentHeader(String? userAgent) => userAgent == null
    ? const <String, String>{}
    : <String, String>{'User-Agent': userAgent};
