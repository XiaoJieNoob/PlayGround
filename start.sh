#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
PROJECT_DIR="$PWD"
PORT="${PORT:-3000}"
export PORT

run_timed() {
  echo "[timing] $*" >&2
  /usr/bin/time -f 'elapsed=%E exit=%x' -- "$@"
}

mkdir -p "$PROJECT_DIR/dist"
run_timed cp -f "$PROJECT_DIR/index.html" "$PROJECT_DIR/dist/index.html"

if [[ -n "${OPENCODE_WEB_DIR:-}" ]]; then
  run_timed mkdir -p "$OPENCODE_WEB_DIR"
  printf '{"project":"%s","directory":"%s"}' "$PROJECT_DIR" "$PROJECT_DIR/dist" > "$OPENCODE_WEB_DIR/deployment-output.json"
fi
printf '{"project":"%s","directory":"%s"}\n' "$PROJECT_DIR" "$PROJECT_DIR/dist" > /home/runner/work/_temp/omgithub-web/deployment-output.json

cd "$PROJECT_DIR/dist"
exec python3 -m http.server "$PORT" --bind 0.0.0.0
