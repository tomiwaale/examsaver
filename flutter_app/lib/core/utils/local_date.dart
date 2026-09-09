/// Date helpers for anything the server reasons about in whole days.
///
/// Streak logic runs off the *device's* local date, not UTC: a user in WAT who
/// studies at 00:30 has started a new day even though Postgres' CURRENT_DATE is
/// still on yesterday. Every streak RPC takes the local date explicitly.
library;

/// `YYYY-MM-DD` for [date] in local time.
String localDateString(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// `YYYY-MM-01` — the first of [date]'s month, used to key `usage_tracking`.
String localMonthStartString(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-01';

/// Strips the time component so two [DateTime]s can be compared by calendar day.
DateTime dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);
