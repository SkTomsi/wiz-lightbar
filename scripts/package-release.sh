#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(tr -d '\n' < VERSION)"
export ARCH=universal
./scripts/build-app.sh
OUTPUT="$(pwd)/dist/Lightbar-$VERSION-universal.zip"
ditto -c -k --sequesterRsrc --keepParent "dist/Lightbar.app" "$OUTPUT"
(cd dist && shasum -a 256 "Lightbar-$VERSION-universal.zip" > SHA256SUMS.txt)
mkdir -p website/public/downloads
cp "$OUTPUT" dist/SHA256SUMS.txt website/public/downloads/
python3 - "$VERSION" "$OUTPUT" <<'PY'
import json, os, sys, hashlib
version, path = sys.argv[1:]
with open(path, 'rb') as f: sha=hashlib.sha256(f.read()).hexdigest()
with open('website/public/downloads/release.json', 'w') as f:
    json.dump({'version':version,'file':os.path.basename(path),'bytes':os.path.getsize(path),'sha256':sha,'signed':False,'notarized':False,'minimumMacOS':'26.0','architectures':['arm64','x86_64']}, f, indent=2)
PY
echo "Packaged unsigned beta: $OUTPUT"
