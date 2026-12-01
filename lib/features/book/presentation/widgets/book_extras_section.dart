import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/l10n/failure_message.dart';
import '../../../../app/lookup_providers.dart';
import '../../../../app/repositories.dart';
import '../../../../app/theme/k_tokens.dart';
import '../../../../app/theme/tokens.dart';
import '../../../../core/copy_with.dart';
import '../../../../core/failure.dart';
import '../../../../core/result.dart';
import '../../../../core/text/series.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../ui/ui.dart';
import '../../../library/domain/book.dart';
import '../../domain/book_extras.dart';
import '../../application/book_extras_service.dart';

/// "About this book": a Wikipedia summary, facts from Wikidata, and places to
/// read or listen for free. Nothing is fetched until the reader taps "Look it
/// up"; the answer is kept on the device and shown straight away next time.
class BookExtrasSection extends ConsumerStatefulWidget {
  const BookExtrasSection({required this.book, super.key});

  final Book book;

  @override
  ConsumerState<BookExtrasSection> createState() => _BookExtrasSectionState();
}

class _BookExtrasSectionState extends ConsumerState<BookExtrasSection> {
  BookExtras? _extras;
  Failure? _failure;
  bool _loading = false;
  bool _expanded = false;
  String? _language;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).languageCode;
    if (language != _language) {
      _language = language;
      _loadCached();
    }
  }

  @override
  void didUpdateWidget(BookExtrasSection old) {
    super.didUpdateWidget(old);
    if (old.book.id != widget.book.id) {
      setState(() {
        _extras = null;
        _failure = null;
        _expanded = false;
      });
      _loadCached();
    }
  }

  Future<void> _loadCached() async {
    final cached = await BookExtrasService.readCached(
      ref.read(lookupCacheStoreProvider),
      widget.book,
      _language!,
    );
    if (mounted && cached != null) setState(() => _extras = cached);
  }

  Future<void> _lookUp() async {
    setState(() {
      _loading = true;
      _failure = null;
    });
    final r = await ref
        .read(bookExtrasServiceProvider)
        .fetch(widget.book, _language!);
    if (!mounted) return;
    setState(() {
      _loading = false;
      switch (r) {
        case Ok<BookExtras>(:final value):
          _extras = value;
        case Err<BookExtras>(:final failure):
          _failure = failure;
      }
    });
  }

  Future<void> _open(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  /// Series and genre the book is missing that the catalogues know.
  bool _canFill(BookExtras e) =>
      (widget.book.series == null && e.series != null) ||
      (widget.book.genre.isEmpty && e.genres.isNotEmpty);

  Future<void> _fill(BookExtras e) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final r = await ref
        .read(bookRepositoryProvider)
        .update(
          widget.book.id,
          (b) => b.copyWith(
            series: b.series == null && e.series != null ? e.series : keep,
            seriesNumber: b.series == null && e.series != null
                ? e.seriesNumber
                : keep,
            genre: b.genre.isEmpty && e.genres.isNotEmpty
                ? e.genres.first
                : null,
          ),
        );
    final message = switch (r) {
      Ok<Book>() => l10n.extrasSaved,
      Err<Book>(:final failure) => failureMessage(l10n, failure),
    };
    KToast.showWith(messenger, message);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = context.kTokens.mutedText;
    final e = _extras;

    final header = Row(
      children: <Widget>[
        Expanded(
          child: Text(l10n.extrasTitle, style: theme.textTheme.titleMedium),
        ),
        if (e != null)
          KIconButton(
            icon: Icons.refresh_rounded,
            tooltip: l10n.extrasRefresh,
            onPressed: _loading ? null : _lookUp,
          ),
      ],
    );

    if (e == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          header,
          const SizedBox(height: KSpacing.xs),
          Text(
            l10n.extrasLookUpBody,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: KSpacing.sm),
          if (_failure != null) ...<Widget>[
            Text(
              failureMessage(l10n, _failure!),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: KSpacing.sm),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KButton(
              label: _loading ? l10n.extrasLoading : l10n.extrasLookUp,
              icon: Icons.travel_explore_rounded,
              variant: KButtonVariant.tonal,
              loading: _loading,
              onPressed: _loading ? null : _lookUp,
            ),
          ),
        ],
      );
    }

    final facts = <String>[
      if (e.firstPublished != null)
        l10n.extrasFirstPublished('${e.firstPublished}'),
      if (e.series != null)
        e.seriesNumber == null
            ? l10n.seriesOnly(e.series!)
            : l10n.seriesPlace(seriesNumberText(e.seriesNumber!), e.series!),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        header,
        if (e.isEmpty) ...<Widget>[
          const SizedBox(height: KSpacing.xs),
          Text(
            l10n.extrasNothing,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ],
        if (e.summary != null) ...<Widget>[
          const SizedBox(height: KSpacing.sm),
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(KRadii.chip),
            child: Text(
              e.summary!,
              maxLines: _expanded ? null : 5,
              overflow: _expanded ? null : TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (e.wikipediaUrl != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => _open(e.wikipediaUrl!),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: Text(l10n.extrasFromWikipedia),
            ),
        ],
        if (facts.isNotEmpty || e.genres.isNotEmpty) ...<Widget>[
          const SizedBox(height: KSpacing.sm),
          for (final f in facts)
            Padding(
              padding: const EdgeInsets.only(bottom: KSpacing.xs),
              child: Text(f, style: theme.textTheme.bodyMedium),
            ),
          if (e.genres.isNotEmpty)
            Wrap(
              spacing: KSpacing.xs,
              runSpacing: KSpacing.xs,
              children: <Widget>[for (final g in e.genres) KChip(label: g)],
            ),
          if (_canFill(e)) ...<Widget>[
            const SizedBox(height: KSpacing.sm),
            KButton(
              label: l10n.extrasSaveDetails,
              icon: Icons.download_done_rounded,
              variant: KButtonVariant.text,
              onPressed: () => _fill(e),
            ),
          ],
        ],
        if (e.links.isNotEmpty) ...<Widget>[
          const SizedBox(height: KSpacing.lg),
          Text(l10n.extrasFreeTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: KSpacing.xs),
          KCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                for (final link in e.links)
                  ListTile(
                    leading: Icon(_icon(link)),
                    title: Text(_label(l10n, link)),
                    subtitle: link.isSearch
                        ? Text(l10n.extrasSearchHint)
                        : null,
                    trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                    onTap: () => _open(link.url),
                  ),
              ],
            ),
          ),
          const SizedBox(height: KSpacing.xs),
          Text(
            l10n.extrasFreeNote,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
      ],
    );
  }

  static IconData _icon(FreeLink link) => switch (link.source) {
    FreeSource.librivox => Icons.headphones_rounded,
    FreeSource.openLibrary when link.isBorrow => Icons.local_library_outlined,
    _ => Icons.menu_book_rounded,
  };

  static String _label(AppLocalizations l10n, FreeLink link) =>
      switch (link.source) {
        FreeSource.gutenberg => l10n.extrasGutenberg,
        FreeSource.standardEbooks => l10n.extrasStandardEbooks,
        FreeSource.openLibrary when link.isBorrow => l10n.extrasBorrow,
        FreeSource.openLibrary => l10n.extrasOpenLibrary,
        FreeSource.librivox => l10n.extrasLibrivox,
      };
}
