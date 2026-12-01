import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kitabkhana/core/failure.dart';
import 'package:kitabkhana/core/rate_limiter.dart';
import 'package:kitabkhana/core/result.dart';
import 'package:kitabkhana/core/text/isbn.dart';
import 'package:kitabkhana/data/free_reading/free_reading_clients.dart';
import 'package:kitabkhana/data/inventaire/inventaire_client.dart';
import 'package:kitabkhana/data/wikidata/wikidata_client.dart';
import 'package:kitabkhana/data/wikipedia/wikipedia_client.dart';

/// A trimmed real answer from inventaire.io for 9780141439549.
final Map<String, Object?> _inventaire = <String, Object?>{
  'entities': <String, Object?>{
    'wd:Q138515760': <String, Object?>{
      'type': 'edition',
      'labels': <String, Object?>{'mul': 'Middlemarch'},
      'claims': <String, Object?>{
        'wdt:P1476': <Object?>['Middlemarch'],
        'wdt:P629': <Object?>['wd:Q313129'],
        'wdt:P1104': <Object?>[853],
        'wdt:P577': <Object?>['2003-03-25'],
      },
      'image': <String, Object?>{'url': '/img/entities/670ef79c'},
    },
    'wd:Q313129': <String, Object?>{
      'type': 'work',
      'labels': <String, Object?>{'en': 'Middlemarch'},
      'claims': <String, Object?>{
        'wdt:P50': <Object?>['wd:Q131333'],
      },
      'image': <String, Object?>{
        'url': 'https://commons.wikimedia.org/wiki/Special:FilePath/x.jpg',
      },
    },
    'wd:Q131333': <String, Object?>{
      'type': 'human',
      'labels': <String, Object?>{'en': 'George Eliot'},
    },
  },
  'redirects': <String, Object?>{'isbn:9780141439549': 'wd:Q138515760'},
};

Map<String, Object?> _cell(String v) => <String, Object?>{'value': v};

final Map<String, Object?> _sparql = <String, Object?>{
  'results': <String, Object?>{
    'bindings': <Object?>[
      <String, Object?>{
        'work': _cell('http://www.wikidata.org/entity/Q43361'),
        'seriesLabel': _cell('Q8337'), // No label in any asked language.
        'pub': _cell('1997-06-26T00:00:00Z'),
        'genreLabel': _cell('fantasy'),
        'enwiki': _cell('https://en.wikipedia.org/wiki/Harry_Potter_1'),
      },
      <String, Object?>{
        'work': _cell('http://www.wikidata.org/entity/Q43361'),
        'seriesLabel': _cell('Harry Potter'),
        'ord': _cell('1'),
        'pub': _cell('1998-09-01T00:00:00Z'),
        'genreLabel': _cell('fantasy'),
        'hiwiki': _cell('https://hi.wikipedia.org/wiki/HP1'),
      },
      <String, Object?>{
        'work': _cell('http://www.wikidata.org/entity/Q999'), // A 2nd match.
        'genreLabel': _cell('cookbook'),
      },
    ],
  },
};

void main() {
  final isbn = parseIsbn('9780141439549')!;
  RateLimiter limiter() => RateLimiter(rate: 100, burst: 100);

  group('Inventaire', () {
    test('reads the edition, its work and authors, and the Wikidata id', () {
      final e = parseInventaireEdition(_inventaire, isbn)!;
      expect(e.info.title, 'Middlemarch');
      expect(e.info.authors, <String>['George Eliot']);
      expect(e.info.pages, 853);
      expect(e.info.year, 2003);
      expect(e.info.isbn13, isbn);
      expect(e.info.coverUrl, 'https://inventaire.io/img/entities/670ef79c');
      expect(e.workWikidataId, 'Q313129');
    });

    test('an unknown ISBN is not found', () async {
      final client = InventaireClient(
        client: MockClient(
          (_) async => http.Response('{"entities":{},"redirects":{}}', 200),
        ),
        limiter: limiter(),
      );
      final r = await client.lookupIsbn(isbn);
      expect(r.failureOrNull(), isA<NotFoundFailure>());
      expect(await client.searchTitle('Middlemarch'), isA<Ok<List<Object?>>>());
    });

    test('sends only the ISBN', () async {
      late Uri sent;
      final client = InventaireClient(
        client: MockClient((r) async {
          sent = r.url;
          return http.Response('{}', 200);
        }),
        limiter: limiter(),
      );
      await client.lookupIsbn(isbn);
      expect(sent.host, 'inventaire.io');
      expect(sent.queryParameters['uris'], 'isbn:9780141439549');
    });
  });

  group('Wikidata', () {
    test('keeps the first work, a real series label, the earliest year', () {
      final f = parseWorkFacts(_sparql)!;
      expect(f.wikidataId, 'Q43361');
      expect(f.series, 'Harry Potter');
      expect(f.seriesNumber, 1);
      expect(f.firstPublished, 1997);
      expect(f.genres, <String>['fantasy']);
      expect(f.wikipediaArticles, <String, String>{
        'en': 'https://en.wikipedia.org/wiki/Harry_Potter_1',
        'hi': 'https://hi.wikipedia.org/wiki/HP1',
      });
    });

    test('no rows is no work', () {
      expect(
        parseWorkFacts(<String, Object?>{
          'results': <String, Object?>{'bindings': <Object?>[]},
        }),
        isNull,
      );
    });

    test(
      'ids that are not Open Library or Wikidata ids are never sent',
      () async {
        var calls = 0;
        final client = WikidataClient(
          client: MockClient((_) async {
            calls++;
            return http.Response('{}', 200);
          }),
          limiter: limiter(),
        );
        for (final bad in <String>['OL1W" } DROP', 'Q1 }', '']) {
          expect(
            (await client.work(
              openLibraryWorkId: bad,
              wikidataId: bad,
            )).failureOrNull(),
            isA<NotFoundFailure>(),
          );
        }
        expect(calls, 0);
      },
    );

    test('asks by Open Library id, in the app language', () async {
      late Uri sent;
      final client = WikidataClient(
        client: MockClient((r) async {
          sent = r.url;
          return http.Response('{"results":{"bindings":[]}}', 200);
        }),
        limiter: limiter(),
      );
      await client.work(openLibraryWorkId: 'OL20867W', language: 'bn');
      final q = sent.queryParameters['query']!;
      expect(q, contains('wdt:P648 "OL20867W"'));
      expect(q, contains('"bn,en,mul"'));
    });
  });

  group('Wikipedia', () {
    test('reads the extract; disambiguation pages are not summaries', () {
      const url = 'https://en.wikipedia.org/wiki/Middlemarch';
      expect(
        parseWikiSummary(<String, Object?>{
          'type': 'standard',
          'extract': ' A novel. ',
        }, url)?.extract,
        'A novel.',
      );
      expect(
        parseWikiSummary(<String, Object?>{
          'type': 'disambiguation',
          'extract': 'May refer to',
        }, url),
        isNull,
      );
    });

    test('only the app languages’ Wikipedias are asked', () async {
      final asked = <Uri>[];
      final client = WikipediaClient(
        client: MockClient((r) async {
          asked.add(r.url);
          return http.Response('{"extract":"x"}', 200);
        }),
        limiter: limiter(),
      );
      for (final bad in <String>[
        'https://evil.example/wiki/X',
        'http://en.wikipedia.org/wiki/X',
        'https://fr.wikipedia.org/wiki/X',
        'https://en.wikipedia.org/w/index.php',
      ]) {
        expect((await client.summary(bad)).isErr, isTrue, reason: bad);
      }
      expect(asked, isEmpty);
      await client.summary('https://bn.wikipedia.org/wiki/মিডলমার্চ');
      expect(
        asked.single.toString(),
        startsWith('https://bn.wikipedia.org/api/rest_v1/page/summary/'),
      );
    });
  });

  group('free copies', () {
    test('Open Library ebook access and the work page', () {
      final e = parseOpenLibraryEbook(<String, Object?>{
        'docs': <Object?>[
          <String, Object?>{
            'key': '/works/OL20867W',
            'ebook_access': 'public',
            'first_publish_year': 1871,
          },
        ],
      }, 'https://openlibrary.org')!;
      expect(e.isPublic, isTrue);
      expect(e.workUrl, 'https://openlibrary.org/works/OL20867W');
      expect(e.firstPublished, 1871);
    });

    test('Gutendex: the matching title by the same author', () {
      final json = <String, Object?>{
        'results': <Object?>[
          <String, Object?>{
            'id': 1,
            'title': 'Middlemarch: A Study Guide',
            'authors': <Object?>[
              <String, Object?>{'name': 'Someone, Else'},
            ],
          },
          <String, Object?>{
            'id': 145,
            'title': 'Middlemarch',
            'authors': <Object?>[
              <String, Object?>{'name': 'Eliot, George'},
            ],
          },
        ],
      };
      expect(
        parseGutendex(json, 'Middlemarch', <String>['George Eliot']),
        'https://www.gutenberg.org/ebooks/145',
      );
      expect(parseGutendex(json, 'Daniel Deronda', <String>[]), isNull);
    });

    test('LibriVox: first and last names', () {
      final json = <String, Object?>{
        'books': <Object?>[
          <String, Object?>{
            'title': "Jo's Boys",
            'url_librivox':
                'https://librivox.org/jos-boys-by-louisa-may-alcott/',
            'authors': <Object?>[
              <String, Object?>{
                'first_name': 'Louisa May',
                'last_name': 'Alcott',
              },
            ],
          },
        ],
      };
      expect(
        parseLibriVox(json, "Jo's Boys, and How They Turned Out", <String>[
          'Louisa May Alcott',
        ]),
        'https://librivox.org/jos-boys-by-louisa-may-alcott/',
      );
      expect(parseLibriVox(json, "Jo's Boys", <String>['Jane Austen']), isNull);
    });

    test('a LibriVox 404 means no audiobook, not a failure', () async {
      final client = LibriVoxClient(
        client: MockClient((_) async => http.Response('{}', 404)),
        limiter: limiter(),
      );
      expect(await client.find('Unknown', <String>[]), const Ok<String?>(null));
    });

    test('titles match without articles, subtitles, case or accents', () {
      expect(
        mainTitle('The Count of Monte Cristo: Volume 1'),
        'count of monte cristo',
      );
      expect(
        mainTitle('Little Women; Or, Meg, Jo, Beth and Amy'),
        'little women',
      );
      expect(
        sameBook(
          'Les Misérables',
          <String>['Victor Hugo'],
          'Les Miserables',
          <String>['Hugo, Victor'],
        ),
        isTrue,
      );
      expect(
        sameBook(
          'Emma',
          <String>['Jane Austen'],
          'Emma',
          <String>['Dickens, Charles'],
        ),
        isFalse,
      );
    });
  });
}
