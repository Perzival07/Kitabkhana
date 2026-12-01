/// Where a book can be read or heard for free.
enum FreeSource {
  /// Project Gutenberg: public-domain ebooks.
  gutenberg,

  /// Standard Ebooks: carefully produced public-domain ebooks.
  standardEbooks,

  /// Open Library / Internet Archive: read online, or borrow for free.
  openLibrary,

  /// LibriVox: public-domain audiobooks.
  librivox,
}

/// One place to read or listen. [isSearch] when the link is a search on that
/// site rather than the book's own page (we could not check, or the site has
/// no way to ask).
final class FreeLink {
  const FreeLink({
    required this.source,
    required this.url,
    this.isSearch = false,
    this.isBorrow = false,
  });

  factory FreeLink.fromJson(Map<String, Object?> json) => FreeLink(
    source: FreeSource.values.byName(json['source']! as String),
    url: json['url']! as String,
    isSearch: json['isSearch'] == true,
    isBorrow: json['isBorrow'] == true,
  );

  final FreeSource source;
  final String url;
  final bool isSearch;

  /// An Internet Archive loan rather than a free copy.
  final bool isBorrow;

  Map<String, Object?> toJson() => <String, Object?>{
    'source': source.name,
    'url': url,
    'isSearch': isSearch,
    'isBorrow': isBorrow,
  };

  @override
  bool operator ==(Object other) =>
      other is FreeLink &&
      other.source == source &&
      other.url == url &&
      other.isSearch == isSearch &&
      other.isBorrow == isBorrow;

  @override
  int get hashCode => Object.hash(source, url, isSearch, isBorrow);
}

/// What the open catalogues say about a book beyond its own record: a
/// Wikipedia summary, facts from Wikidata, and free copies.
final class BookExtras {
  const BookExtras({
    this.summary,
    this.wikipediaUrl,
    this.series,
    this.seriesNumber,
    this.firstPublished,
    this.genres = const <String>[],
    this.links = const <FreeLink>[],
  });

  factory BookExtras.fromJson(Map<String, Object?> json) => BookExtras(
    summary: json['summary'] as String?,
    wikipediaUrl: json['wikipediaUrl'] as String?,
    series: json['series'] as String?,
    seriesNumber: (json['seriesNumber'] as num?)?.toDouble(),
    firstPublished: json['firstPublished'] as int?,
    genres: (json['genres'] as List<Object?>? ?? const <Object?>[])
        .whereType<String>()
        .toList(),
    links: (json['links'] as List<Object?>? ?? const <Object?>[])
        .whereType<Map<String, Object?>>()
        .map(FreeLink.fromJson)
        .toList(),
  );

  /// The opening of the Wikipedia article (CC BY-SA, shown with a link).
  final String? summary;
  final String? wikipediaUrl;
  final String? series;
  final double? seriesNumber;
  final int? firstPublished;
  final List<String> genres;
  final List<FreeLink> links;

  bool get isEmpty =>
      summary == null &&
      series == null &&
      firstPublished == null &&
      genres.isEmpty &&
      links.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'summary': summary,
    'wikipediaUrl': wikipediaUrl,
    'series': series,
    'seriesNumber': seriesNumber,
    'firstPublished': firstPublished,
    'genres': genres,
    'links': links.map((l) => l.toJson()).toList(),
  };
}
