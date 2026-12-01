import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kitabkhana/core/clock.dart';
import 'package:kitabkhana/core/failure.dart';
import 'package:kitabkhana/core/rate_limiter.dart';
import 'package:kitabkhana/core/result.dart';
import 'package:kitabkhana/core/text/isbn.dart';
import 'package:kitabkhana/data/cache/drift_lookup_cache_store.dart';
import 'package:kitabkhana/data/db/app_database.dart';
import 'package:kitabkhana/data/free_reading/free_reading_clients.dart';
import 'package:kitabkhana/data/inventaire/inventaire_client.dart';
import 'package:kitabkhana/data/wikidata/wikidata_client.dart';
import 'package:kitabkhana/data/wikipedia/wikipedia_client.dart';
import 'package:kitabkhana/features/book/application/book_extras_service.dart';
import 'package:kitabkhana/features/book/domain/book_extras.dart';
import 'package:kitabkhana/features/library/domain/book.dart';

import '../helpers/test_db.dart';

Map<String, Object?> _cell(String v) => <String, Object?>{'value': v};

/// Answers like the real services, by host. [ebook] is Open Library's
/// `ebook_access`; [year] the first publication year Wikidata gives.
http.Response _answer(
  http.Request r, {
  required String ebook,
  required String year,
  bool offline = false,
}) {
  if (offline) throw http.ClientException('offline');
  final body = switch (r.url.host) {
    'openlibrary.org' => <String, Object?>{
      'docs': <Object?>[
        <String, Object?>{'key': '/works/OL20867W', 'ebook_access': ebook},
      ],
    },
    'query.wikidata.org' => <String, Object?>{
      'results': <String, Object?>{
        'bindings': <Object?>[
          <String, Object?>{
            'work': _cell('http://www.wikidata.org/entity/Q313129'),
            'pub': _cell('$year-01-01T00:00:00Z'),
            'genreLabel': _cell('social novel'),
            'seriesLabel': _cell('Provincial Life'),
            'ord': _cell('2'),
            'enwiki': _cell('https://en.wikipedia.org/wiki/Middlemarch'),
          },
        ],
      },
    },
    'en.wikipedia.org' => <String, Object?>{
      'type': 'standard',
      'extract': 'Middlemarch is a novel.',
    },
    'inventaire.io' => <String, Object?>{
      'entities': <String, Object?>{
        'isbn:9780141439549': <String, Object?>{
          'claims': <String, Object?>{
            'wdt:P1476': <Object?>['Middlemarch'],
            'wdt:P629': <Object?>['wd:Q313129'],
          },
        },
      },
    },
    'gutendex.com' => <String, Object?>{
      'results': <Object?>[
        <String, Object?>{
          'id': 145,
          'title': 'Middlemarch',
          'authors': <Object?>[
            <String, Object?>{'name': 'Eliot, George'},
          ],
        },
      ],
    },
    'librivox.org' => <String, Object?>{
      'books': <Object?>[
        <String, Object?>{
          'title': 'Middlemarch',
          'url_librivox': 'https://librivox.org/middlemarch-by-george-eliot/',
          'authors': <Object?>[
            <String, Object?>{'first_name': 'George', 'last_name': 'Eliot'},
          ],
        },
      ],
    },
    _ => throw StateError('unexpected host ${r.url.host}'),
  };
  return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
}

void main() {
  late AppDatabase db;
  late FakeClock clock;
  late List<Uri> asked;

  setUp(() {
    db = createTestDb();
    clock = FakeClock(DateTime(2026, 12, 2, 9));
    asked = <Uri>[];
  });
  tearDown(() => db.close());

  BookExtrasService service({
    String ebook = 'public',
    String year = '1871',
    bool offline = false,
    bool native = true,
  }) {
    final client = MockClient((r) async {
      asked.add(r.url);
      return _answer(r, ebook: ebook, year: year, offline: offline);
    });
    RateLimiter l() => RateLimiter(rate: 100, burst: 100);
    return BookExtrasService(
      cache: DriftLookupCacheStore(db),
      clock: clock,
      ebooks: OpenLibraryEbookClient(client: client, limiter: l()),
      wikidata: WikidataClient(client: client, limiter: l()),
      wikipedia: WikipediaClient(client: client, limiter: l()),
      inventaire: InventaireClient(client: client, limiter: l()),
      gutendex: GutendexClient(client: client, limiter: l()),
      librivox: LibriVoxClient(client: client, limiter: l()),
      canCallNoCorsServices: native,
    );
  }

  Book book({String? olWorkKey = '/works/OL20867W'}) => Book.create(
    id: 'b1',
    title: 'Middlemarch',
    authors: 'George Eliot',
    isbn13: parseIsbn('9780141439549'),
    olWorkKey: olWorkKey,
    now: clock.now(),
  );

  test('a public-domain book: summary, facts and every free copy', () async {
    final r = await service().fetch(book(), 'en');
    final e = (r as Ok<BookExtras>).value;
    expect(e.summary, 'Middlemarch is a novel.');
    expect(e.wikipediaUrl, 'https://en.wikipedia.org/wiki/Middlemarch');
    expect(e.firstPublished, 1871);
    expect(e.series, 'Provincial Life');
    expect(e.seriesNumber, 2);
    expect(e.genres, <String>['social novel']);
    expect(e.links.map((l) => l.source), <FreeSource>[
      FreeSource.openLibrary,
      FreeSource.gutenberg,
      FreeSource.standardEbooks,
      FreeSource.librivox,
    ]);
    expect(e.links[1].url, 'https://www.gutenberg.org/ebooks/145');
    expect(e.links[2].isSearch, isTrue);
    expect(e.links[3].isSearch, isFalse);
  });

  test('a modern book: no title is sent to the public-domain libraries, and '
      'a library loan is offered', () async {
    final r = await service(
      ebook: 'borrowable',
      year: '2013',
    ).fetch(book(), 'en');
    final e = (r as Ok<BookExtras>).value;
    expect(e.links, <FreeLink>[
      const FreeLink(
        source: FreeSource.openLibrary,
        url: 'https://openlibrary.org/works/OL20867W',
        isBorrow: true,
      ),
    ]);
    expect(
      asked.map((u) => u.host),
      isNot(anyOf(contains('gutendex.com'), contains('librivox.org'))),
    );
  });

  test('on the web, Gutendex and LibriVox are linked, never called', () async {
    final r = await service(native: false).fetch(book(), 'en');
    final e = (r as Ok<BookExtras>).value;
    expect(e.links.where((l) => l.isSearch).map((l) => l.source), <FreeSource>[
      FreeSource.gutenberg,
      FreeSource.standardEbooks,
      FreeSource.librivox,
    ]);
    expect(
      asked.map((u) => u.host),
      isNot(anyOf(contains('gutendex.com'), contains('librivox.org'))),
    );
  });

  test(
    'without an Open Library key, Inventaire finds the Wikidata work',
    () async {
      final r = await service().fetch(book(olWorkKey: null), 'en');
      expect((r as Ok<BookExtras>).value.series, 'Provincial Life');
      expect(asked.map((u) => u.host), contains('inventaire.io'));
      final sparql = asked.firstWhere((u) => u.host == 'query.wikidata.org');
      expect(sparql.queryParameters['query'], contains('wd:Q313129'));
    },
  );

  test('saved on the device and shown again without the network', () async {
    final s = service();
    expect(await s.cached(book(), 'en'), isNull);
    await s.fetch(book(), 'en');
    final n = asked.length;
    final again = await s.cached(book(), 'en');
    expect(again?.summary, 'Middlemarch is a novel.');
    expect(again?.links, hasLength(4));
    expect(asked, hasLength(n));
    expect(await s.isStale(book(), 'en'), isFalse);
    clock.set(clock.now().add(const Duration(days: 31)));
    expect(await s.isStale(book(), 'en'), isTrue);
    // Each language keeps its own answer.
    expect(await s.cached(book(), 'hi'), isNull);
  });

  test('offline: a failure, and nothing is saved', () async {
    final s = service(offline: true);
    final r = await s.fetch(book(), 'en');
    expect(r.failureOrNull(), isA<NetworkFailure>());
    expect(await s.cached(book(), 'en'), isNull);
  });
}
