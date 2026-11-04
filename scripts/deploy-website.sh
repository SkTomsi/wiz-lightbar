#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import json,hashlib,pathlib
folder=pathlib.Path('website/public/downloads')
manifest=json.loads((folder/'release.json').read_text())
assert hashlib.sha256((folder/manifest['file']).read_bytes()).hexdigest()==manifest['sha256'], 'App download checksum mismatch'
PY
npm run build --prefix website
npx --yes wrangler@4.157.0 deploy --config website/wrangler.jsonc
