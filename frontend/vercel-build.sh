#!/bin/bash
set -e

if ! command -v flutter &> /dev/null
then
    echo "=== Installing Flutter SDK for Vercel Build ==="
    git clone https://github.com/flutter/flutter.git --depth 1 -b stable /tmp/flutter
    export PATH="$PATH:/tmp/flutter/bin"
fi

# Use API_BASE_URL from Vercel environment variable if set, otherwise fallback to default
TARGET_API_URL="${API_BASE_URL:-https://billing-software-complete-crud-operation.onrender.com/api/v1}"

echo "=== Building Flutter Web Application ==="
echo "Target API Base URL: $TARGET_API_URL"
flutter build web --release --dart-define=API_BASE_URL="$TARGET_API_URL"
