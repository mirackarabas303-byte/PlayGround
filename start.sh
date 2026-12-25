#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
PORT="${PORT:-3000}"
[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "PORT must be numeric: $PORT" >&2; exit 1; }
DIST_DIR="$PROJECT_DIR/dist"

/usr/bin/time -p mkdir -p "$PROJECT_DIR"
if [[ -f package.json ]]; then
  if [[ -f package-lock.json ]]; then
    /usr/bin/time -p npm ci
  else
    /usr/bin/time -p npm install
  fi
  if node -e 'process.exit(require("./package.json").scripts?.build ? 0 : 1)'; then
    /usr/bin/time -p npm run build
  fi
fi

# This project is static HTML/JS; dist is a clean, self-contained deployable build.
/usr/bin/time -p rm -rf "$DIST_DIR"
/usr/bin/time -p mkdir -p "$DIST_DIR"
/usr/bin/time -p cp -a "$PROJECT_DIR/public/." "$DIST_DIR/"
test -s "$DIST_DIR/index.html"

# Deployment metadata belongs to the worker, while the actual build stays in PROJECT_DIR.
/usr/bin/time -p node - "$PROJECT_DIR" "$DIST_DIR" <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const project = path.resolve(process.argv[2]);
const directory = path.resolve(process.argv[3]);
const metadata = '/home/runner/work/_temp/omgithub-web/deployment-output.json';
fs.mkdirSync(path.dirname(metadata), { recursive: true });
fs.writeFileSync(metadata, JSON.stringify({ project, directory }, null, 2) + '\n');
NODE

export PORT
cd "$DIST_DIR"
echo "Serving VIOD from $DIST_DIR on port $PORT"
exec /usr/bin/time -p python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$DIST_DIR"
