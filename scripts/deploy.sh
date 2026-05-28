#!/usr/bin/env bash
#
# Deploy the VrmSolarForecast plugin to a Cerbo GX (Venus OS Large >= 3.70~45).
#
# Steps performed on the device:
#   1. Create /data/apps/available/$PLUGIN_NAME if missing
#   2. scp all *.qml from the local plugin folder
#   3. Run gui-v2-plugin-compiler.py to generate the JSON manifest
#   4. Move the manifest into the gui-v2/ subfolder
#   5. Symlink into /data/apps/enabled/
#   6. Restart the GUI service (svc -t /service/start-gui)
#
# Flags:
#   --no-restart   Skip step 6 (useful when iterating; manual `svc -t` after).
#   --dry-run      Print commands without executing them.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# --- Load .env ----------------------------------------------------------------
ENV_FILE="$REPO_ROOT/.env"
if [[ ! -f "$ENV_FILE" ]]; then
	echo "ERROR: $ENV_FILE not found. Copy .env.example to .env and fill it in." >&2
	exit 1
fi
# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a

: "${CERBO_HOST:?CERBO_HOST must be set in .env}"
: "${CERBO_USER:?CERBO_USER must be set in .env}"
: "${PLUGIN_NAME:?PLUGIN_NAME must be set in .env}"
: "${MIN_REQUIRED_VERSION:?MIN_REQUIRED_VERSION must be set in .env}"
CERBO_SSH_OPTS="${CERBO_SSH_OPTS:-}"
# VRM credentials are injected into the QML at deploy time. Empty is allowed
# (the panel will show a clear error) — we warn but don't abort.
VRM_TOKEN="${VRM_TOKEN:-}"
VRM_INSTALLATION_ID="${VRM_INSTALLATION_ID:-}"
# Optional device-list entry. Empty → only Settings → Integrations is registered.
PV_INVERTER_PRODUCT_ID="${PV_INVERTER_PRODUCT_ID:-}"

# --- Parse flags --------------------------------------------------------------
RESTART=1
DRY_RUN=0
for arg in "$@"; do
	case "$arg" in
		--no-restart) RESTART=0 ;;
		--dry-run)    DRY_RUN=1 ;;
		-h|--help)
			sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*) echo "Unknown flag: $arg" >&2; exit 2 ;;
	esac
done

PLUGIN_DIR_LOCAL="$REPO_ROOT/$PLUGIN_NAME"
PLUGIN_ENTRY_QML="${PLUGIN_NAME}_PageSettings.qml"

if [[ ! -d "$PLUGIN_DIR_LOCAL" ]]; then
	echo "ERROR: local plugin folder $PLUGIN_DIR_LOCAL does not exist." >&2
	exit 1
fi
if [[ ! -f "$PLUGIN_DIR_LOCAL/$PLUGIN_ENTRY_QML" ]]; then
	echo "ERROR: entry QML $PLUGIN_ENTRY_QML not found in $PLUGIN_DIR_LOCAL." >&2
	exit 1
fi

REMOTE_AVAIL="/data/apps/available/$PLUGIN_NAME"
REMOTE_ENABLED="/data/apps/enabled/$PLUGIN_NAME"
COMPILER="/opt/victronenergy/gui-v2/gui-v2-plugin-compiler.py"

# shellcheck disable=SC2086
SSH="ssh $CERBO_SSH_OPTS ${CERBO_USER}@${CERBO_HOST}"
# shellcheck disable=SC2086
SCP="scp $CERBO_SSH_OPTS"

run() {
	echo "+ $*"
	if [[ "$DRY_RUN" -eq 0 ]]; then
		eval "$@"
	fi
}

echo "==> Deploying $PLUGIN_NAME to ${CERBO_USER}@${CERBO_HOST}"
echo "    Local source : $PLUGIN_DIR_LOCAL"
echo "    Remote target: $REMOTE_AVAIL"
echo

# 1. Ensure remote folder exists, clean previous sources so renames/removals
#    don't leave stale files (qml, ts, generated qm) lingering.
run "$SSH \"mkdir -p '$REMOTE_AVAIL' && rm -f '$REMOTE_AVAIL'/*.qml '$REMOTE_AVAIL'/*.ts '$REMOTE_AVAIL'/*.qm '$REMOTE_AVAIL'/gui-v2/*.json\""

# 2. Stage sources locally with placeholders substituted, then scp.
#    Staging avoids writing secrets into the tracked source files.
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp "$PLUGIN_DIR_LOCAL"/*.qml "$STAGING/"
# Translation catalogs are optional — copy them if present.
cp "$PLUGIN_DIR_LOCAL"/*.ts "$STAGING/" 2>/dev/null || true

if [[ -z "$VRM_TOKEN" || -z "$VRM_INSTALLATION_ID" ]]; then
	echo "    WARNING: VRM_TOKEN / VRM_INSTALLATION_ID empty in .env — the panel"
	echo "             will show an error until you fill them in and redeploy."
fi

# Use a delimiter ('|') that can't appear in a VRM token (alphanumeric/hex) or
# in an installation ID (integer). sed -i edits the staged copies, not the repo.
sed -i \
	-e "s|@VRM_TOKEN@|${VRM_TOKEN}|g" \
	-e "s|@VRM_INSTALLATION_ID@|${VRM_INSTALLATION_ID}|g" \
	"$STAGING"/*.qml

# scp everything in staging: QML + TS catalogs. The compiler picks up .ts
# files automatically when it generates the manifest.
run "$SCP '$STAGING'/*.qml ${CERBO_USER}@${CERBO_HOST}:'$REMOTE_AVAIL/'"
if compgen -G "$STAGING/*.ts" >/dev/null; then
	run "$SCP '$STAGING'/*.ts ${CERBO_USER}@${CERBO_HOST}:'$REMOTE_AVAIL/'"
fi

# 3+4. Compile manifest and move it into gui-v2/.
# An optional --devicelist <productId> entry surfaces the same page under
# Settings → Devices → <matching device>.
DEVICELIST_FLAGS=""
if [[ -n "$PV_INVERTER_PRODUCT_ID" ]]; then
	echo "    Device-list entry: PV inverter productId=$PV_INVERTER_PRODUCT_ID"
	DEVICELIST_FLAGS="--devicelist '$PV_INVERTER_PRODUCT_ID' '$PLUGIN_ENTRY_QML' 'Solar Forecast'"
fi
COMPILE_CMD="cd '$REMOTE_AVAIL' && \
python3 '$COMPILER' \
  --name '$PLUGIN_NAME' \
  --min-required-version '$MIN_REQUIRED_VERSION' \
  --settings '$PLUGIN_ENTRY_QML' \
  $DEVICELIST_FLAGS && \
mkdir -p gui-v2 && mv -f '${PLUGIN_NAME}.json' gui-v2/"
run "$SSH \"$COMPILE_CMD\""

# 5. Enable via symlink (idempotent).
run "$SSH \"ln -sfn '$REMOTE_AVAIL' '$REMOTE_ENABLED'\""

# 6. Restart GUI so the new manifest is picked up.
if [[ "$RESTART" -eq 1 ]]; then
	run "$SSH 'svc -t /service/start-gui'"
	echo
	echo "==> GUI restarted. Look under Settings → Integrations → Solar Forecast."
else
	echo
	echo "==> Skipped GUI restart (--no-restart). Run manually:"
	echo "    ssh ${CERBO_USER}@${CERBO_HOST} 'svc -t /service/start-gui'"
fi
