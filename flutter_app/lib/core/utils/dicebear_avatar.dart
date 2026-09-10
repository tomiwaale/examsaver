/// DiceBear avatars (https://dicebear.com) — the illustrated face a user is
/// given at signup, and the styles they can switch between in Edit Profile.
///
/// Two rules shaped this file:
///
///  1. **CC0 styles only.** DiceBear's styles carry per-style licences. The
///     CC BY 4.0 ones (adventurer, lorelei, micah, big-smile, croodles, fun
///     emoji…) look great but oblige us to credit their authors somewhere in
///     the app. Everything listed below is CC0 1.0 — public domain, no
///     attribution owed. Adding a style means checking its licence first.
///
///  2. **The hosted API is only ever hit to MINT an avatar.** The PNG is
///     fetched once, uploaded to our own `avatars` bucket, and
///     profiles.avatar_url points at Supabase — never at api.dicebear.com.
///     Read paths (leaderboards, room lobbies, emails, the home widget) stay
///     on one origin we control, and we stay clear of DiceBear's fair-use
///     policy, which covers non-commercial traffic only.
library;

/// One selectable style in the Edit Profile picker.
class DicebearStyle {
  /// DiceBear's own slug, as it appears in the API path.
  final String id;

  /// What we call it in the UI — DiceBear's internal names ("notionists")
  /// mean nothing to a student picking a face.
  final String label;

  const DicebearStyle(this.id, this.label);
}

/// The styles offered in the picker, illustrated faces first.
const List<DicebearStyle> kDicebearStyles = [
  DicebearStyle('notionists', 'Sketch'),
  DicebearStyle('open-peeps', 'Peeps'),
  DicebearStyle('thumbs', 'Thumbs'),
  DicebearStyle('pixel-art', 'Pixel'),
  DicebearStyle('shapes', 'Shapes'),
  DicebearStyle('marbles', 'Marbles'),
];

/// Style given to a new account. Hand-drawn, reads well at 20px in a
/// leaderboard row, and has no attribution requirement.
const String kDefaultDicebearStyle = 'notionists';

/// Pinned major version. DiceBear may redraw a style across majors, so this
/// moves deliberately — a bump silently changes the face of every user who
/// mints an avatar after it, while everyone minted before keeps the old one.
const String _apiVersion = '10.x';

/// Backgrounds the API picks from, deterministically per seed. Without one the
/// PNG is transparent, which disappears into the indigo profile hero.
///
/// Sent as REPEATED query params (`backgroundColor=a&backgroundColor=b`), not
/// as one comma-joined value. DiceBear's nodes disagree about the latter —
/// some parse it as a list, others validate it against a single-hex pattern
/// and answer 400 — so a comma-joined URL fails for a random subset of
/// requests. The repeated form is accepted by both.
const List<String> _backgroundColors = [
  'b6e3f4',
  'c0aede',
  'd1d4f9',
  'ffd5dc',
  'ffdfbf',
];

/// PNG URL for [style] seeded with [seed].
///
/// PNG rather than SVG on purpose: `CircleAvatar.backgroundImage` and
/// `CachedNetworkImageProvider` decode raster only, so every existing avatar
/// call site keeps working untouched. DiceBear caps raster output at 256px.
String dicebearPngUrl({
  required String style,
  required String seed,
  int size = 256,
}) {
  // A List value here becomes one repeated param per entry — see
  // [_backgroundColors] for why that matters.
  final query = Uri(queryParameters: <String, dynamic>{
    'seed': seed,
    'size': size.toString(),
    'backgroundColor': _backgroundColors,
  }).query;
  return 'https://api.dicebear.com/$_apiVersion/$style/png?$query';
}

/// Seed for a user's first avatar. Their id is stable and unguessable, so the
/// same account always regenerates the same face.
String defaultDicebearSeed(String userId) => userId;
