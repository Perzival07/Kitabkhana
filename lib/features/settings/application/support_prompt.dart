import '../../../data/db/app_database.dart';

/// Decides when to ask whether the reader would like to support the app on
/// Ko-fi: after every [every]th book finished in the app, until the reader
/// says not to ask again.
///
/// The count and the opt-out live in the device-local `app_meta` table, like
/// settings, so they are never backed up and "Erase everything" resets them.
class SupportPrompt {
  SupportPrompt(this._db, {this.every = 2}) : assert(every > 0);

  final AppDatabase _db;
  final int every;

  static const countKey = 'support.finished_count';
  static const offKey = 'support.prompt_off';

  Future<String?> _get(String key) async => (await (_db.select(
    _db.appMeta,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> _put(String key, String value) => _db
      .into(_db.appMeta)
      .insertOnConflictUpdate(AppMetaCompanion.insert(key: key, value: value));

  /// Counts one finished book. True when it is time to ask.
  ///
  /// Never throws: a storage problem only means not asking this time, and
  /// must not get in the way of marking a book finished.
  Future<bool> recordFinish() async {
    try {
      if (await _get(offKey) == '1') return false;
      final n = (int.tryParse(await _get(countKey) ?? '') ?? 0) + 1;
      await _put(countKey, '$n');
      return n % every == 0;
    } on Object {
      return false;
    }
  }

  /// "Don't ask again".
  Future<void> turnOff() async {
    try {
      await _put(offKey, '1');
    } on Object {
      // Worst case the reader is asked again later.
    }
  }
}
