#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/dist/随行公交.app"
if [[ ! -x "$app/Contents/MacOS/FindABus" || "${1:-}" == --rebuild ]]; then
  bash tool/mac/build.sh
fi
open "$app"
