#!/usr/bin/env bash

set -euo pipefail

FLUTTER_VERSION="${FLUTTER_VERSION:-3.41.4}"
FLUTTER_ROOT="${FLUTTER_ROOT:-$HOME/flutter-sdk-$FLUTTER_VERSION}"

if [ ! -d "$FLUTTER_ROOT/.git" ]; then
  git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$FLUTTER_ROOT"
fi

export PATH="$FLUTTER_ROOT/bin:$PATH"

flutter --disable-analytics
flutter config --enable-web
flutter pub get

# The web inline Flutterwave popup needs the LIVE public key at build time, or
# it renders "Invalid public key passed". It's a public key (shipped in the
# client bundle by design), so a sensible live default is baked in; override it
# by setting FLUTTERWAVE_PUBLIC_KEY in Netlify's build environment.
FLUTTERWAVE_PUBLIC_KEY="${FLUTTERWAVE_PUBLIC_KEY:-FLWPUBK-6cb55ce736afd80838f9c8c7ead4dc94-X}"

flutter build web \
  --dart-define=FLUTTERWAVE_PUBLIC_KEY="$FLUTTERWAVE_PUBLIC_KEY"
