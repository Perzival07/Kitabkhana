import 'package:http/http.dart' as http;

import '../../core/failure.dart';
import '../../core/rate_limiter.dart';
import '../../core/result.dart';
import '../../core/text/isbn.dart';
import '../http/json_get.dart';

/// Open Library's answer on whether a work can be read online.
final class OpenLibraryEbook {
  const OpenLibraryEbook({
    required this.access,
    required this.workUrl,
    this.firstPublished,
  });

  /// `public` (free to read), `borrowable` (lend through the Internet
  /// Archive), `printdisabled`, or `no_ebook`.
  final String access;

  /// The work's Open Library page, where the Read or Borrow button is.
  final String workUrl;
  final int? firstPublished;

  bool get isPublic => access == 'public';
  bool get isBorrowable => access == 'borrowable';
}

/// Open Library's search, asked only for `ebook_access`. The work is found by
/// its key, else its ISBN, else title and author.
class OpenLibraryEbookClient {
  OpenLibraryEbookClient({
    required this._client,
    required this._limiter,
    this.userAgent,
    this.baseUrl = 'https://openlibrary.org',
    this.timeout = const Duration(seconds: 15),
  });

  final http.Client _client;
  final RateLimiter _limiter;
  final String? userAgent;
  final String baseUrl;
  final Duration timeout;

  Future<Result<OpenLibraryEbook>> check({
    String? workKey,
    Isbn13? isbn,
    String? title,
    String? author,
  }) async {
    final params = <String, String>{
      'fields': 'key,ebook_access,first_publish_year',
      'limit': '1',
    };
    if (workKey != null && RegExp(r'^/works/OL\d+W$').hasMatch(workKey)) {
      params['q'] = 'key:$workKey';
    } else if (isbn != null) {
      params['q'] = 'isbn:${isbn.value}';
    } else if ((title ?? '').trim().isNotEmpty) {
      params['title'] = title!.trim();
      if ((author ?? '').trim().isNotEmpty) params['author'] = author!.trim();
    } else {
      return const Err<OpenLibraryEbook>(NotFoundFailure('work'));
    }
    final r = await getJson(
      _client,
      Uri.parse('$baseUrl/search.json').replace(queryParameters: params),
      limiter: _limiter,
      headers: userAgentHeader(userAgent),
      timeout: timeout,
    );
    return switch (r) {
      Ok(:final value) => switch (parseOpenLibraryEbook(value, baseUrl)) {
        final OpenLibraryEbook e => Ok<OpenLibraryEbook>(e),
        null => const Err<OpenLibraryEbook>(NotFoundFailure('work')),
      },
      Err(:final failure) => Err<OpenLibraryEbook>(failure),
    };
  }
}

OpenLibraryEbook? parseOpenLibraryEbook(Object? json, String baseUrl) {
  if (json is! Map<String, Object?>) return null;
  final docs = json['docs'];
  if (docs is! List<Object?>) return null;
  final doc = docs.whereType<Map<String, Object?>>().firstOrNull;
  if (doc == null) return null;
  final key = doc['key'];
  if (key is! String || !key.startsWith('/works/')) return null;
  final access = doc['ebook_access'];
  final year = doc['first_publish_year'];
  return OpenLibraryEbook(
    access: access is String ? access : 'no_ebook',
    workUrl: '$baseUrl$key',
    firstPublished: year is int ? year : null,
  );
}

/// Project Gutenberg's catalogue through Gutendex (gutendex.com), which only
/// lists public-domain books. Gutendex does not allow browser requests, so the
/// web app links to a Gutenberg search instead.
class GutendexClient {
  GutendexClient({
    required this._client,
    required this._limiter,
    this.userAgent,
    this.baseUrl = 'https://gutendex.com',
    this.timeout = const Duration(seconds: 20),
  });

  final http.Client _client;
  final RateLimiter _limiter;
  final String? userAgent;
  final String baseUrl;
  final Duration timeout;

  /// The Gutenberg page of the book matching [title] and [authors], if any.
  Future<Result<String?>> find(String title, List<String> authors) async {
    final q = <String>[
      mainTitle(title),
      ...authors.map(_surname),
    ].where((s) => s.isNotEmpty).join(' ');
    final r = await getJson(
      _client,
      Uri.parse('$baseUrl/books/')
          .replace(queryParameters: <String, String>{'search': q}),
      limiter: _limiter,
      headers: userAgentHeader(userAgent),
      timeout: timeout,
    );
    return switch (r) {
      Ok(:final value) => Ok<String?>(parseGutendex(value, title, authors)),
      Err(:final failure) => Err<String?>(failure),
    };
  }
}

String? parseGutendex(Object? json, String title, List<String> authors) {
  if (json is! Map<String, Object?>) return null;
  final results = json['results'];
  if (results is! List<Object?>) return null;
  for (final b in results.whereType<Map<String, Object?>>()) {
    final id = b['id'];
    final t = b['title'];
    if (id is! int || t is! String) continue;
    final names = <String>[
      for (final a in (b['authors'] as List<Object?>? ?? const <Object?>[]))
        if (a is Map<String, Object?> && a['name'] is String)
          a['name']! as String,
    ];
    if (sameBook(title, authors, t, names)) {
      return 'https://www.gutenberg.org/ebooks/$id';
    }
  }
  return null;
}

/// LibriVox (librivox.org): free public-domain audiobooks read by volunteers.
/// Its API does not allow browser requests, so the web app links to a search.
class LibriVoxClient {
  LibriVoxClient({
    required this._client,
    required this._limiter,
    this.userAgent,
    this.baseUrl = 'https://librivox.org',
    this.timeout = const Duration(seconds: 20),
  });

  final http.Client _client;
  final RateLimiter _limiter;
  final String? userAgent;
  final String baseUrl;
  final Duration timeout;

  /// The LibriVox page of an audiobook of [title] by [authors], if any.
  Future<Result<String?>> find(String title, List<String> authors) async {
    final r = await getJson(
      _client,
      Uri.parse('$baseUrl/api/feed/audiobooks/').replace(
        queryParameters: <String, String>{
          // `^` asks for titles that start with the words given.
          'title': '^${mainTitle(title)}',
          'format': 'json',
          'fields': '{id,title,authors,url_librivox}',
        },
      ),
      limiter: _limiter,
      headers: userAgentHeader(userAgent),
      timeout: timeout,
    );
    return switch (r) {
      Ok(:final value) => Ok<String?>(parseLibriVox(value, title, authors)),
      // LibriVox answers 404 when nothing matches.
      Err(failure: NotFoundFailure()) => const Ok<String?>(null),
      Err(:final failure) => Err<String?>(failure),
    };
  }
}

String? parseLibriVox(Object? json, String title, List<String> authors) {
  if (json is! Map<String, Object?>) return null;
  final books = json['books'];
  if (books is! List<Object?>) return null;
  for (final b in books.whereType<Map<String, Object?>>()) {
    final t = b['title'];
    final url = b['url_librivox'];
    if (t is! String || url is! String || !url.startsWith('https://')) {
      continue;
    }
    final names = <String>[
      for (final a in (b['authors'] as List<Object?>? ?? const <Object?>[]))
        if (a is Map<String, Object?>)
          '${a['first_name'] ?? ''} ${a['last_name'] ?? ''}'.trim(),
    ];
    if (sameBook(title, authors, t, names)) return url;
  }
  return null;
}

/// True when [candidateTitle] by [candidateAuthors] is the same book as
/// [title] by [authors]: the same main title (before any subtitle), and, when
/// the book has authors, a shared surname.
bool sameBook(
  String title,
  List<String> authors,
  String candidateTitle,
  List<String> candidateAuthors,
) {
  final a = mainTitle(title);
  if (a.isEmpty || a != mainTitle(candidateTitle)) return false;
  final surnames = authors.map(_surname).where((s) => s.length > 1).toSet();
  if (surnames.isEmpty) return true;
  final others = _fold(candidateAuthors.join(' '));
  return surnames.any(
    (s) => RegExp('(^| )${RegExp.escape(s)}( |\$)').hasMatch(others),
  );
}

/// Lower-case title words before any subtitle, without a leading article or
/// punctuation: "The Count of Monte Cristo: Volume 1" → "count of monte cristo".
String mainTitle(String title) {
  final main = title.split(RegExp(r'[:;(\[—–]|, or|, and ')).first;
  return _fold(main).replaceFirst(RegExp(r'^(the|a|an) '), '');
}

String _surname(String author) {
  // "Eliot, George" and "George Eliot" both give "eliot".
  final name = author.contains(',') ? author.split(',').first : author;
  final words = _fold(name).split(' ');
  return words.isEmpty ? '' : words.last;
}

String _fold(String s) {
  const accents = <String, String>{
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ç': 'c',
    'ñ': 'n',
  };
  final lower = s.toLowerCase().split('').map((c) => accents[c] ?? c).join();
  return lower
      .replaceAll(RegExp('[\'’`]'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
}
