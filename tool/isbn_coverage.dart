// Measures how many books the app's catalogues recognise, using the app's own
// clients. Each ISBN is checked against every source separately (the app stops
// at the first answer), so the report shows which source covers which books
// and how complete each answer is.
//
//   dart run tool/isbn_coverage.dart tool/isbn_coverage_india.txt
//   dart run tool/isbn_coverage.dart my_isbns.txt --csv out.csv
//
// Input: one book per line, `isbn | group | note`, where group and note are
// optional and `#` starts a comment. Groups (e.g. `bn-small`, `en-big`) get a
// summary line each, so tag books by language and publisher size.
//
// Set GOOGLE_BOOKS_KEY to use your own key; otherwise the app's built-in one.
// Requests are paced at about one per second per source, so 50 ISBNs take
// roughly a minute.

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:kitabkhana/app/app_config.dart';
import 'package:kitabkhana/core/failure.dart';
import 'package:kitabkhana/core/rate_limiter.dart';
import 'package:kitabkhana/core/result.dart';
import 'package:kitabkhana/core/text/isbn.dart';
import 'package:kitabkhana/data/google_books/google_books_client.dart';
import 'package:kitabkhana/data/inventaire/inventaire_client.dart';
import 'package:kitabkhana/data/open_library/open_library_client.dart';
import 'package:kitabkhana/features/library/domain/book_info.dart';
import 'package:kitabkhana/features/library/domain/book_info_source.dart';

const _userAgent = 'Kitabkhana-isbn-coverage/1.0 (catalogue coverage check)';

Future<void> main(List<String> args) async {
  final csvAt = args.indexOf('--csv');
  final csvPath = csvAt >= 0 && csvAt + 1 < args.length
      ? args[csvAt + 1]
      : null;
  final inputs = <String>[
    for (var i = 0; i < args.length; i++)
      if (csvAt < 0 || (i != csvAt && i != csvAt + 1)) args[i],
  ];
  if (inputs.length != 1) {
    stderr.writeln(
      'usage: dart run tool/isbn_coverage.dart <isbns.txt> [--csv out.csv]',
    );
    exitCode = 64;
    return;
  }

  final books = _readInput(File(inputs.single));
  if (books.isEmpty) {
    stderr.writeln('No ISBNs found in ${inputs.single}.');
    exitCode = 65;
    return;
  }

  final client = http.Client();
  RateLimiter pace() => RateLimiter(rate: 1, burst: 2);
  final envKey = Platform.environment['GOOGLE_BOOKS_KEY'] ?? '';
  final sources = <String, BookInfoSource>{
    'OpenLibrary': OpenLibraryClient(
      client: client,
      limiter: pace(),
      userAgent: _userAgent,
    ),
    'Google': GoogleBooksClient(
      client: client,
      limiter: pace(),
      apiKey: envKey.isEmpty ? kGoogleBooksKey : envKey,
    ),
    'Inventaire': InventaireClient(
      client: client,
      limiter: pace(),
      userAgent: _userAgent,
    ),
  };

  final rows = <_Row>[];
  try {
    for (final (i, book) in books.indexed) {
      stdout.write('\r[${i + 1}/${books.length}] ${book.raw}            ');
      if (book.isbn == null) {
        rows.add(_Row(book, const {}));
        continue;
      }
      // The three sources are independent, so ask them at once.
      final answers = await Future.wait([
        for (final s in sources.values) s.lookupIsbn(book.isbn!),
      ]);
      rows.add(
        _Row(book, {
          for (final (j, name) in sources.keys.indexed) name: answers[j],
        }),
      );
    }
  } finally {
    client.close();
  }
  stdout.writeln('\n');

  _printTable(rows, sources.keys.toList());
  _printSummary(rows, sources.keys.toList());
  if (csvPath != null) {
    _writeCsv(File(csvPath), rows, sources.keys.toList());
    stdout.writeln('\nCSV written to $csvPath');
  }
}

final class _Input {
  _Input(this.raw, this.group, this.note) : isbn = parseIsbn(raw);
  final String raw;
  final String group;
  final String note;
  final Isbn13? isbn;
}

final class _Row {
  _Row(this.input, this.answers);
  final _Input input;
  final Map<String, Result<BookInfo>> answers;

  BookInfo? info(String source) => answers[source]?.getOrNull();
  bool get foundAnywhere => answers.values.any((r) => r.getOrNull() != null);

  /// What the app would show: the first source that answers, in app order.
  BookInfo? get appAnswer {
    for (final r in answers.values) {
      final info = r.getOrNull();
      if (info != null) return info;
    }
    return null;
  }
}

List<_Input> _readInput(File file) {
  final out = <_Input>[];
  for (final line in file.readAsLinesSync()) {
    final text = line.split('#').first.trim();
    if (text.isEmpty) continue;
    final parts = text.split('|').map((p) => p.trim()).toList();
    out.add(
      _Input(
        parts[0],
        parts.length > 1 && parts[1].isNotEmpty ? parts[1] : 'ungrouped',
        parts.length > 2 ? parts.sublist(2).join(' | ') : '',
      ),
    );
  }
  return out;
}

/// `✓` full answer, `~` found but missing author, pages or cover, `·` not
/// found, `!` the request itself failed (network, quota), so unknown.
String _mark(Result<BookInfo>? r) => switch (r) {
  null => ' ',
  Ok<BookInfo>(:final value) => _isRich(value) ? '✓' : '~',
  Err<BookInfo>(:final failure) => failure is NotFoundFailure ? '·' : '!',
};

bool _isRich(BookInfo b) =>
    b.authors.isNotEmpty && b.pages != null && b.coverUrl != null;

void _printTable(List<_Row> rows, List<String> names) {
  stdout.writeln(
    '${'ISBN'.padRight(14)} ${'group'.padRight(10)} '
    '${names.map((n) => n.padRight(12)).join()} title (as the app would show)',
  );
  for (final row in rows) {
    final isbn = row.input.isbn?.value ?? 'INVALID';
    final marks = names.map((n) => _mark(row.answers[n]).padRight(12)).join();
    final app = row.appAnswer;
    final title = row.input.isbn == null
        ? '(not a valid ISBN: ${row.input.raw})'
        : app == null
        ? '— not found —${row.input.note.isEmpty ? '' : '  [${row.input.note}]'}'
        : '${app.title}${app.authors.isEmpty ? '' : ' — ${app.authors.first}'}';
    stdout.writeln(
      '${isbn.padRight(14)} ${_clip(row.input.group, 10).padRight(10)} '
      '$marks${_clip(title, 60)}',
    );
  }
  stdout.writeln(
    '\n✓ full answer   ~ found, missing author/pages/cover   '
    '· not found   ! request failed',
  );
}

void _printSummary(List<_Row> rows, List<String> names) {
  final valid = rows.where((r) => r.input.isbn != null).toList();
  final groups = <String, List<_Row>>{};
  for (final r in valid) {
    (groups[r.input.group] ??= <_Row>[]).add(r);
  }

  String pct(int n, int of) =>
      of == 0 ? '  -' : '${(100 * n / of).round()}%'.padLeft(4);

  stdout.writeln('\nFound by (share of valid ISBNs in each group):');
  stdout.writeln(
    '${'group'.padRight(12)}${'n'.padLeft(4)}  '
    '${names.map((n) => n.padLeft(12)).join()}${'app finds'.padLeft(12)}'
    '${'full info'.padLeft(12)}',
  );
  void line(String label, List<_Row> rs) {
    final per = names
        .map((n) => pct(rs.where((r) => r.info(n) != null).length, rs.length))
        .map((s) => s.padLeft(12))
        .join();
    final any = rs.where((r) => r.foundAnywhere).length;
    final rich = rs.where((r) {
      final a = r.appAnswer;
      return a != null && _isRich(a);
    }).length;
    stdout.writeln(
      '${_clip(label, 12).padRight(12)}${'${rs.length}'.padLeft(4)}  $per'
      '${pct(any, rs.length).padLeft(12)}${pct(rich, rs.length).padLeft(12)}',
    );
  }

  for (final e in groups.entries) {
    line(e.key, e.value);
  }
  if (groups.length > 1) line('ALL', valid);

  final invalid = rows.length - valid.length;
  if (invalid > 0) {
    stdout.writeln('\n$invalid line(s) were not valid ISBNs and were skipped.');
  }
  final failed = valid
      .where((r) => r.answers.values.any((a) => _mark(a) == '!'))
      .length;
  if (failed > 0) {
    stdout.writeln(
      '$failed ISBN(s) had a failed request (!): the numbers above undercount '
      'those sources. Rerun later or check the network/API key.',
    );
  }
}

void _writeCsv(File file, List<_Row> rows, List<String> names) {
  String q(Object? v) => '"${'${v ?? ''}'.replaceAll('"', '""')}"';
  final b = StringBuffer()
    ..writeln(
      [
        'isbn',
        'group',
        'note',
        for (final n in names) n,
        'found',
        'title',
        'authors',
        'pages',
        'year',
        'has_cover',
      ].join(','),
    );
  for (final r in rows) {
    final a = r.appAnswer;
    b.writeln(
      [
        q(r.input.isbn?.value ?? r.input.raw),
        q(r.input.group),
        q(r.input.note),
        for (final n in names)
          q(switch (_mark(r.answers[n])) {
            '✓' => 'full',
            '~' => 'partial',
            '·' => 'not_found',
            '!' => 'error',
            _ => 'invalid',
          }),
        q(r.foundAnywhere),
        q(a?.title),
        q(a?.authors.join('; ')),
        q(a?.pages),
        q(a?.year),
        q(a?.coverUrl != null),
      ].join(','),
    );
  }
  file.writeAsStringSync(b.toString());
}

String _clip(String s, int n) =>
    s.length <= n ? s : '${s.substring(0, n - 1)}…';
