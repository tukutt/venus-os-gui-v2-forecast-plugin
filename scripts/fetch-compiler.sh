#!/usr/bin/env bash
#
# Download gui-v2's tools/ directory (plugin compiler + API records) into
# tools/gui-v2/, for local compilation (LOCAL_PLUGIN_COMPILER in .env).
#
# Usage: scripts/fetch-compiler.sh [git-ref]     (default: v1.4.6)
#
# Pick the ref matching the gui-v2 version on your GX: the compiler checks the
# plugin against that version's Victron.GuiPlugins API record.

set -euo pipefail

REF="${1:-v1.4.6}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$(cd "$SCRIPT_DIR/.." && pwd)/tools/gui-v2"
BASE="https://raw.githubusercontent.com/victronenergy/gui-v2/$REF/tools"

# Top-level files of gui-v2/tools. The compiler itself only needs the first
# three; the others are kept so the folder mirrors upstream.
FILES=(
	gui-v2-plugin-compiler.py
	guiplugins-api.json
	branding-properties.json
	brandingproperties.py
	guipluginsapi.py
	moduledependencies.py
	themeparser.py
	themepruner.py
)

mkdir -p "$DEST"
for f in "${FILES[@]}"; do
	echo "==> $REF/tools/$f"
	curl -fsSL "$BASE/$f" -o "$DEST/$f"
done
chmod +x "$DEST/gui-v2-plugin-compiler.py"
echo "$REF" > "$DEST/VERSION"
echo
echo "Done. In .env:  LOCAL_PLUGIN_COMPILER=$DEST/gui-v2-plugin-compiler.py"
