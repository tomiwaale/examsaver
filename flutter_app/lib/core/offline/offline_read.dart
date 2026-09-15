/// One place to express "serve this from the cache when the server is out of
/// reach".
///
/// Reads are wrapped rather than rewritten so the online path stays the
/// definition of what each provider returns, and the offline path stays
/// visibly a fallback. Two entry conditions lead here: we already know we are
/// offline, or we found out by trying. Both end in the same place.
library;

import 'connectivity.dart';
import 'offline_access.dart';
import '../utils/error_messages.dart';

/// Fetch with [online], falling back to [cached] when the network is the thing
/// that failed.
///
/// [cached] returning null means "nothing useful stored" and lets the original
/// error through, so the user still sees a real message instead of an empty
/// screen pretending to be finished.
Future<T> offlineFallback<T>({
  required Future<T> Function() online,
  required T? Function() cached,
}) async {
  if (OfflineAccess.enabled && !ConnectivityService.isOnline.value) {
    final local = _safely(cached);
    if (local != null) return local;
  }

  try {
    final result = await online();
    ConnectivityService.reportReachable();
    return result;
  } catch (e) {
    if (!OfflineAccess.enabled || !isNetworkError(e)) rethrow;
    ConnectivityService.reportUnreachable();
    final local = _safely(cached);
    if (local != null) return local;
    rethrow;
  }
}

/// A cached row can be malformed — written by an older build, or truncated by a
/// crash mid-write. Treat that as a miss rather than letting it throw: the
/// caller's real error (or its real loading state) is more useful to the user
/// than a parse failure from the fallback path.
T? _safely<T>(T? Function() cached) {
  try {
    return cached();
  } catch (_) {
    return null;
  }
}

/// Paint from the cache now, refresh behind it.
///
/// [offlineFallback] above answers "what if the server is unreachable". This
/// answers a different question: "why is the user watching a shimmer when we
/// already know what to draw". Every read used to await the network even when
/// an identical answer was sitting in Hive, so every screen on every app open
/// cost a full round trip before it showed anything.
///
/// Returns `(cached, fresh)`. [cached] is whatever is on disk right now —
/// null on a first run. [fresh] is the network read, already in flight. A
/// caller with a cached value paints it immediately and updates when [fresh]
/// lands; a caller without one awaits [fresh] as before.
///
/// [fresh] carries its own errors. A caller that painted cached data should
/// swallow them — the user is looking at real content, and replacing it with
/// an error box because a background refresh failed is worse than being a few
/// minutes stale.
({T? cached, Future<T> fresh}) cacheFirst<T>({
  required Future<T> Function() online,
  required T? Function() cached,
}) {
  return (cached: _safely(cached), fresh: offlineFallback(online: online, cached: cached));
}
