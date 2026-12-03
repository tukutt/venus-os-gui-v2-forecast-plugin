#!/usr/bin/env bash
#
# Deploy the VrmSolarForecast plugin to a Cerbo GX (Venus OS with gui-v2 >= v1.4.1,
# gui-v2 >= v1.4.6 for the navigation-bar entry).
#
# Steps:
#   1. Stage the plugin sources (*.qml, *.ts, *.svg) with the VRM placeholders
#      substituted from .env
#   2. Compile the JSON manifest with gui-v2-plugin-compiler.py — on the device
#      (default) or locally when LOCAL_PLUGIN_COMPILER is set in .env
#   3. Put the manifest in /data/apps/available/$PLUGIN_NAME/gui-v2/
#   4. Symlink into /data/apps/enabled/
#   5. Restart the GUI service (svc -t /service/start-gui)
#
# Flags:
#   --no-restart   Skip step 5 (useful when iterating; manual `svc -t` after).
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
# Optional device-list entry. Empty → no Settings → Devices entry.
PV_INVERTER_PRODUCT_ID="${PV_INVERTER_PRODUCT_ID:-}"
# Navigation-bar location. "none" → no navigation-bar entry.
NAVIGATION_LOCATION="${NAVIGATION_LOCATION:-BeforeNotifications}"
# Optional path to a local gui-v2-plugin-compiler.py (needs Qt 6 rcc, lupdate,
# lrelease). See scripts/fetch-compiler.sh.
LOCAL_PLUGIN_COMPILER="${LOCAL_PLUGIN_COMPILER:-}"
# Directories holding the Qt 6 tools, prepended to PATH for the local compiler.
# Default: Arch Linux layout (lupdate/lrelease in /usr/lib/qt6/bin, rcc in
# /usr/lib/qt6 — /usr/bin/rcc is the Qt 5 one there).
QT6_TOOLS_PATH="${QT6_TOOLS_PATH:-/usr/lib/qt6/bin:/usr/lib/qt6}"

# --- Parse flags --------------------------------------------------------------
RESTART=1
DRY_RUN=0
for arg in "$@"; do
	case "$arg" in
		--no-restart) RESTART=0 ;;
		--dry-run)    DRY_RUN=1 ;;
		-h|--help)
			sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*) echo "Unknown flag: $arg" >&2; exit 2 ;;
	esac
done

PLUGIN_DIR_LOCAL="$REPO_ROOT/$PLUGIN_NAME"
PAGE_QML="${PLUGIN_NAME}_Page.qml"
DEVICE_PAGE_QML="${PLUGIN_NAME}_DevicePage.qml"
NAV_ICON="icon_solar_forecast.svg"
# Translation id of the page title: the GUI translates the bar / list title.
TITLE_ID="vrmsolarforecast_page_title"

for f in "$PAGE_QML" "$DEVICE_PAGE_QML" "$NAV_ICON"; do
	if [[ ! -f "$PLUGIN_DIR_LOCAL/$f" ]]; then
		echo "ERROR: $f not found in $PLUGIN_DIR_LOCAL." >&2
		exit 1
	fi
done

# Victron.GuiPlugins (PluginPage, PluginLabel, …) first shipped in gui-v2 v1.4.1.
MIN_FLOOR="v1.4.1"
if [[ "$(printf '%s\n%s\n' "$MIN_FLOOR" "$MIN_REQUIRED_VERSION" | sort -V | head -n1)" != "$MIN_FLOOR" ]]; then
	echo "ERROR: MIN_REQUIRED_VERSION=$MIN_REQUIRED_VERSION is too old: the plugin uses" >&2
	echo "       Victron.GuiPlugins, which needs gui-v2 >= $MIN_FLOOR. Update .env." >&2
	exit 1
fi

case "$NAVIGATION_LOCATION" in
	none|BeforeBoat|BeforeBrief|BeforeOverview|BeforeLevels|BeforeNotifications|BeforeSettings|AfterSettings) ;;
	*) echo "ERROR: invalid NAVIGATION_LOCATION=$NAVIGATION_LOCATION" >&2; exit 1 ;;
esac

REMOTE_AVAIL="/data/apps/available/$PLUGIN_NAME"
REMOTE_ENABLED="/data/apps/enabled/$PLUGIN_NAME"
REMOTE_COMPILER="/opt/victronenergy/gui-v2/gui-v2-plugin-compiler.py"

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
if [[ -n "$LOCAL_PLUGIN_COMPILER" ]]; then
	echo "    Compiler     : local ($LOCAL_PLUGIN_COMPILER)"
else
	echo "    Compiler     : on the device ($REMOTE_COMPILER)"
fi
echo

# 1. Stage sources with placeholders substituted. Staging avoids writing secrets
#    into the tracked source files. The compiler requires the directory name to
#    match the plugin name, hence the $PLUGIN_NAME sub-directory.
STAGING_ROOT="$(mktemp -d)"
trap 'rm -rf "$STAGING_ROOT"' EXIT
STAGING="$STAGING_ROOT/$PLUGIN_NAME"
mkdir -p "$STAGING"
cp "$PLUGIN_DIR_LOCAL"/*.qml "$PLUGIN_DIR_LOCAL"/*.svg "$STAGING/"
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

# 2. Compiler arguments.
#    --settings   : Settings → Integrations → UI Plugins (always)
#    --navigation : main navigation bar (unless NAVIGATION_LOCATION=none)
#    --devicelist : Settings → Devices → <PV inverter> (if PV_INVERTER_PRODUCT_ID)
COMPILE_ARGS="--name '$PLUGIN_NAME' --min-required-version '$MIN_REQUIRED_VERSION' --settings '$PAGE_QML'"
if [[ "$NAVIGATION_LOCATION" != "none" ]]; then
	echo "    Navigation-bar entry: $NAVIGATION_LOCATION (needs gui-v2 >= v1.4.6)"
	COMPILE_ARGS="$COMPILE_ARGS --navigation '$PAGE_QML' '$NAV_ICON' '$TITLE_ID' '$NAVIGATION_LOCATION'"
fi
if [[ -n "$PV_INVERTER_PRODUCT_ID" ]]; then
	echo "    Device-list entry: PV inverter productId=$PV_INVERTER_PRODUCT_ID"
	COMPILE_ARGS="$COMPILE_ARGS --devicelist '$PV_INVERTER_PRODUCT_ID' '$DEVICE_PAGE_QML' '$TITLE_ID'"
fi

# Clean previous files on the device so renames/removals don't leave stale
# files (qml, ts, svg, generated qm, manifest) lingering.
run "$SSH \"mkdir -p '$REMOTE_AVAIL/gui-v2' && rm -f '$REMOTE_AVAIL'/*.qml '$REMOTE_AVAIL'/*.ts '$REMOTE_AVAIL'/*.qm '$REMOTE_AVAIL'/*.svg '$REMOTE_AVAIL'/*.rcc '$REMOTE_AVAIL'/gui-v2/*.json\""

if [[ -n "$LOCAL_PLUGIN_COMPILER" ]]; then
	# 2a. Compile locally, then copy only the manifest.
	if [[ ! -f "$LOCAL_PLUGIN_COMPILER" ]]; then
		echo "ERROR: LOCAL_PLUGIN_COMPILER=$LOCAL_PLUGIN_COMPILER not found." >&2
		exit 1
	fi
	run "(cd '$STAGING' && PATH='$QT6_TOOLS_PATH':\"\$PATH\" python3 '$LOCAL_PLUGIN_COMPILER' $COMPILE_ARGS)"
	run "$SCP '$STAGING/${PLUGIN_NAME}.json' ${CERBO_USER}@${CERBO_HOST}:'$REMOTE_AVAIL/gui-v2/'"
else
	# 2b. Copy sources and compile on the device. Since Venus OS v3.90-beta15
	#     the compiler is no longer in the image: install it with
	#     `opkg update && opkg install gui-v2-plugin-compiler`, or use
	#     LOCAL_PLUGIN_COMPILER.
	if [[ "$DRY_RUN" -eq 0 ]] && ! eval "$SSH \"test -f '$REMOTE_COMPILER'\""; then
		echo "ERROR: $REMOTE_COMPILER not found on the device." >&2
		echo "       Install it on the GX:  opkg update && opkg install gui-v2-plugin-compiler" >&2
		echo "       (on a beta, run /opt/victronenergy/swupdate-scripts/set-feed.sh candidate first)," >&2
		echo "       or set LOCAL_PLUGIN_COMPILER in .env to compile on this machine." >&2
		exit 1
	fi
	run "$SCP '$STAGING'/* ${CERBO_USER}@${CERBO_HOST}:'$REMOTE_AVAIL/'"
	run "$SSH \"cd '$REMOTE_AVAIL' && python3 '$REMOTE_COMPILER' $COMPILE_ARGS && mv -f '${PLUGIN_NAME}.json' gui-v2/\""
fi

# 3. Enable via symlink (idempotent).
run "$SSH \"ln -sfn '$REMOTE_AVAIL' '$REMOTE_ENABLED'\""

# 4. Restart GUI so the new manifest is picked up.
if [[ "$RESTART" -eq 1 ]]; then
	run "$SSH 'svc -t /service/start-gui'"
	echo
	echo "==> GUI restarted. Look for the sun icon in the navigation bar,"
	echo "    or under Settings → Integrations → UI Plugins."
else
	echo
	echo "==> Skipped GUI restart (--no-restart). Run manually:"
	echo "    ssh ${CERBO_USER}@${CERBO_HOST} 'svc -t /service/start-gui'"
fi
