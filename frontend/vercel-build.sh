#!/bin/bash
set -e

echo "=== Preparing Flutter SDK for Vercel Build ==="

# Check if Flutter exists in /tmp/flutter
if [ -d "/tmp/flutter/bin" ]; then
    export PATH="$PATH:/tmp/flutter/bin"
fi

# If Flutter is not executable, clean and fresh clone
if ! command -v flutter &> /dev/null; then
    echo "=== Installing Flutter SDK from stable channel ==="
    rm -rf /tmp/flutter
    git clone https://github.com/flutter/flutter.git --depth 1 -b stable /tmp/flutter
    export PATH="$PATH:/tmp/flutter/bin"
fi

# Ensure git trusts /tmp/flutter
git config --global --add safe.directory /tmp/flutter || true

echo "=== Flutter Version ==="
flutter --version

flutter config --no-analytics
flutter config --enable-web

# Ensure TARGET_API_URL always points to the active cloud service even if Vercel dashboard has stale/invalid env var
if [ -z "$API_BASE_URL" ] || [[ "$API_BASE_URL" == *"universal-billing-api"* ]]; then
    TARGET_API_URL="https://billing-software-complete-crud-operation.onrender.com/api/v1"
else
    TARGET_API_URL="$API_BASE_URL"
fi

echo "=== Building Flutter Web Application ==="
echo "Target API Base URL: $TARGET_API_URL"

echo "=== Resolving Dependencies ==="
# If pub get fails with existing lockfile, remove lockfile and retry
if ! flutter pub get; then
    echo "=== Stale lockfile detected, regenerating pubspec.lock ==="
    rm -f pubspec.lock
    flutter pub get
fi
flutter build web --release --no-wasm-dry-run --dart-define=API_BASE_URL="$TARGET_API_URL"

# Verify build output
if [ ! -f "build/web/index.html" ]; then
    echo "ERROR: build/web/index.html was not generated!"
    exit 1
fi

# Ensure build artifacts are available in parent directory if Vercel looks from repo root
mkdir -p ../build 2>/dev/null || true
cp -r build/web ../build/ 2>/dev/null || true

echo "=== Build Complete: $(ls -la build/web | wc -l) files generated ==="
