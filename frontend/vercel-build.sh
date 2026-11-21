#!/bin/bash
set -e

if ! command -v flutter &> /dev/null
then
    echo "=== Installing Flutter SDK for Vercel Build ==="
    git clone https://github.com/flutter/flutter.git --depth 1 -b stable /tmp/flutter
    export PATH="$PATH:/tmp/flutter/bin"
fi

echo "=== Building Flutter Web Application ==="
flutter build web --release
