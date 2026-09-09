/// Mirrors classify_url() in backend/app/services/document_processor/url_extractor.py.
///
/// Only the YouTube branch matters on the client: it's the one link kind the
/// backend gates to paid plans, and matching the host set here lets the app
/// show the paywall before the request instead of after a 402.
const _youtubeHosts = {
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'youtu.be',
};

bool isYoutubeUrl(String url) {
  final trimmed = url.trim();
  // Users paste bare hosts ("youtube.com/watch?v=…"); Uri.parse reads those as
  // a path with no host, so give it a scheme before asking for the host.
  final withScheme =
      trimmed.contains('://') ? trimmed : 'https://$trimmed';
  final host = Uri.tryParse(withScheme)?.host.toLowerCase();
  return host != null && _youtubeHosts.contains(host);
}
