#!/usr/bin/env bash
set -euo pipefail

FLUTTER_VERSION="${FLUTTER_VERSION:-3.41.4}"
FLUTTER_ROOT="$HOME/flutter-sdk-$FLUTTER_VERSION"

echo "==> Installing Flutter $FLUTTER_VERSION"
if [ ! -d "$FLUTTER_ROOT/.git" ]; then
  git clone --depth 1 --branch "$FLUTTER_VERSION" \
    https://github.com/flutter/flutter.git "$FLUTTER_ROOT"
fi

export PATH="$FLUTTER_ROOT/bin:$PATH"

flutter --disable-analytics
flutter config --enable-web
flutter pub get
flutter build web --release --web-renderer canvaskit
