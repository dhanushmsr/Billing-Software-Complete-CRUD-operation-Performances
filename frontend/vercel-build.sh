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

TARGET_API_URL="${API_BASE_URL:-https://billing-software-complete-crud-operation.onrender.com/api/v1}"

echo "=== Building Flutter Web Application ==="
echo "Target API Base URL: $TARGET_API_URL"

flutter pub get
flutter build web --release --dart-define=API_BASE_URL="$TARGET_API_URL"

# Ensure output exists in both possible Vercel output directories
mkdir -p build/web
mkdir -p ../frontend/build/web
if [ -d "build/web" ] && [ ! -d "../frontend/build/web/index.html" ]; then
    cp -r build/web/* ../frontend/build/web/ 2>/dev/null || true
fi

echo "=== Build Complete ==="
