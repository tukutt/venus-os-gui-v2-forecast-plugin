#!/usr/bin/env bash
#
# Deploy GUI-v2 plugins of this repo to a Cerbo GX (Venus OS with gui-v2 >= v1.4.1,
# gui-v2 >= v1.4.6 for the navigation-bar entries).
#
# Usage: scripts/deploy.sh [flags] [PluginName ...]
#   With no plugin name, deploys every plugin listed in PLUGINS (.env), by
#   default: VrmSolarForecast EnergyDashboard.
#
# For each plugin:
#   1. Stage the plugin sources (*.qml, *.ts, *.svg)
#   2. Compile the JSON manifest with gui-v2-plugin-compiler.py — on the device
#      (default) or locally when LOCAL_PLUGIN_COMPILER is set in .env
#   3. Put the manifest in /data/apps/available/<plugin>/gui-v2/
#   4. Symlink into /data/apps/enabled/
# VrmSolarForecast also gets its data service (service/dbus-vrm-forecast),
# installed in /data/etc/ with the VRM credentials from .env.
# Then restart the GUI service once (svc -t /service/start-gui).
#
# Flags:
#   --no-restart   Skip the GUI restart (manual `svc -t` after).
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
: "${MIN_REQUIRED_VERSION:?MIN_REQUIRED_VERSION must be set in .env}"
CERBO_SSH_OPTS="${CERBO_SSH_OPTS:-}"
PLUGINS="${PLUGINS:-VrmSolarForecast EnergyDashboard}"
# VRM credentials for the data service on the GX; they are not in the plugin.
# Empty is allowed (the forecast panel shows a clear error): we warn, not abort.
VRM_TOKEN="${VRM_TOKEN:-}"
VRM_INSTALLATION_ID="${VRM_INSTALLATION_ID:-}"
# Device instance of the SolarSense 750 (irradiance overlay).
METEO_INSTANCE="${METEO_INSTANCE:-40}"
# VrmSolarForecast: optional device-list entry. Empty → no Settings → Devices entry.
PV_INVERTER_PRODUCT_ID="${PV_INVERTER_PRODUCT_ID:-}"
# Navigation-bar locations. "none" → no navigation-bar entry.
NAVIGATION_LOCATION="${NAVIGATION_LOCATION:-BeforeNotifications}"
DASHBOARD_NAVIGATION_LOCATION="${DASHBOARD_NAVIGATION_LOCATION:-BeforeLevels}"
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
SELECTED=()
for arg in "$@"; do
	case "$arg" in
		--no-restart) RESTART=0 ;;
		--dry-run)    DRY_RUN=1 ;;
		-h|--help)
			sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		-*) echo "Unknown flag: $arg" >&2; exit 2 ;;
		*)  SELECTED+=("$arg") ;;
	esac
done
if [[ ${#SELECTED[@]} -eq 0 ]]; then
	read -r -a SELECTED <<< "$PLUGINS"
fi

# Victron.GuiPlugins (PluginPage, PluginLabel, …) first shipped in gui-v2 v1.4.1.
MIN_FLOOR="v1.4.1"
if [[ "$(printf '%s\n%s\n' "$MIN_FLOOR" "$MIN_REQUIRED_VERSION" | sort -V | head -n1)" != "$MIN_FLOOR" ]]; then
	echo "ERROR: MIN_REQUIRED_VERSION=$MIN_REQUIRED_VERSION is too old: the plugins use" >&2
	echo "       Victron.GuiPlugins, which needs gui-v2 >= $MIN_FLOOR. Update .env." >&2
	exit 1
fi

check_location() {
	case "$1" in
		none|BeforeBoat|BeforeBrief|BeforeOverview|BeforeLevels|BeforeNotifications|BeforeSettings|AfterSettings) ;;
		*) echo "ERROR: invalid navigation location '$1'" >&2; exit 1 ;;
	esac
}
check_credential() {
	if [[ ! "$2" =~ $3 ]]; then
		echo "ERROR: $1 in .env has an unexpected format." >&2
		exit 1
	fi
}
check_credential VRM_TOKEN "$VRM_TOKEN" '^[A-Za-z0-9._-]*$'
check_credential VRM_INSTALLATION_ID "$VRM_INSTALLATION_ID" '^[0-9]*$'
check_credential METEO_INSTANCE "$METEO_INSTANCE" '^[0-9]+$'

check_location "$NAVIGATION_LOCATION"
check_location "$DASHBOARD_NAVIGATION_LOCATION"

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

# --- Data service of VrmSolarForecast -----------------------------------------
deploy_service() {
	local src="$REPO_ROOT/service/dbus-vrm-forecast" dst="/data/etc/dbus-vrm-forecast"
	echo
	echo "==> dbus-vrm-forecast → $dst"
	run "$SSH \"mkdir -p '$dst/service/log'\""
	run "$SCP '$src'/*.py '$src'/*.sh ${CERBO_USER}@${CERBO_HOST}:'$dst/'"
	run "$SCP '$src/service/run' ${CERBO_USER}@${CERBO_HOST}:'$dst/service/run'"
	run "$SCP '$src/service/log/run' ${CERBO_USER}@${CERBO_HOST}:'$dst/service/log/run'"
	# Not through run(): the token must not be printed, nor show up in `ps`.
	echo "+ write $dst/config.json (VRM credentials, mode 600)"
	if [[ "$DRY_RUN" -eq 0 ]]; then
		printf '{"token": "%s", "installation_id": "%s", "meteo_instance": %d}\n' \
			"$VRM_TOKEN" "$VRM_INSTALLATION_ID" "$((10#$METEO_INSTANCE))" \
			| eval "$SSH \"umask 077 && rm -f '$dst/config.json' && cat > '$dst/config.json'\""
	fi
	run "$SSH \"sh '$dst/install.sh' && { svc -t /service/dbus-vrm-forecast 2>/dev/null || true; }\""
}

# --- Per-plugin compiler arguments -------------------------------------------
# Prints the compiler integration flags of one plugin (quoted for eval).
compile_args() {
	local name="$1" args=""
	case "$name" in
		VrmSolarForecast)
			local page="VrmSolarForecast_Page.qml" title="vrmsolarforecast_page_title"
			args="--settings '$page'"
			if [[ "$NAVIGATION_LOCATION" != "none" ]]; then
				args="$args --navigation '$page' 'icon_solar_forecast.svg' '$title' '$NAVIGATION_LOCATION'"
			fi
			if [[ -n "$PV_INVERTER_PRODUCT_ID" ]]; then
				args="$args --devicelist '$PV_INVERTER_PRODUCT_ID' 'VrmSolarForecast_DevicePage.qml' '$title'"
			fi
			;;
		EnergyDashboard)
			local page="EnergyDashboard_Page.qml"
			args="--settings '$page'"
			if [[ "$DASHBOARD_NAVIGATION_LOCATION" != "none" ]]; then
				args="$args --navigation '$page' 'icon_dashboard.svg' 'energydashboard_title' '$DASHBOARD_NAVIGATION_LOCATION'"
			fi
			;;
		*)
			echo "ERROR: unknown plugin '$name' (known: VrmSolarForecast EnergyDashboard)" >&2
			exit 1
			;;
	esac
	echo "$args"
}

echo "==> Deploying ${SELECTED[*]} to ${CERBO_USER}@${CERBO_HOST}"
if [[ -n "$LOCAL_PLUGIN_COMPILER" ]]; then
	echo "    Compiler: local ($LOCAL_PLUGIN_COMPILER)"
	if [[ ! -f "$LOCAL_PLUGIN_COMPILER" ]]; then
		echo "ERROR: LOCAL_PLUGIN_COMPILER=$LOCAL_PLUGIN_COMPILER not found." >&2
		exit 1
	fi
else
	echo "    Compiler: on the device ($REMOTE_COMPILER)"
	# Since Venus OS v3.90-beta15 the compiler is no longer in the image.
	if [[ "$DRY_RUN" -eq 0 ]] && ! eval "$SSH \"test -f '$REMOTE_COMPILER'\""; then
		echo "ERROR: $REMOTE_COMPILER not found on the device." >&2
		echo "       Install it on the GX:  opkg update && opkg install gui-v2-plugin-compiler" >&2
		echo "       (on a beta, run /opt/victronenergy/swupdate-scripts/set-feed.sh candidate first)," >&2
		echo "       or set LOCAL_PLUGIN_COMPILER in .env to compile on this machine." >&2
		exit 1
	fi
fi
if [[ -z "$VRM_TOKEN" || -z "$VRM_INSTALLATION_ID" ]] && [[ " ${SELECTED[*]} " == *" VrmSolarForecast "* ]]; then
	echo "    WARNING: VRM_TOKEN / VRM_INSTALLATION_ID empty in .env — the forecast"
	echo "             panel will show an error until you fill them in and redeploy."
fi

STAGING_ROOT="$(mktemp -d)"
trap 'rm -rf "$STAGING_ROOT"' EXIT

for PLUGIN in "${SELECTED[@]}"; do
	COMPILE_FLAGS="$(compile_args "$PLUGIN")"
	PLUGIN_DIR_LOCAL="$REPO_ROOT/$PLUGIN"
	REMOTE_AVAIL="/data/apps/available/$PLUGIN"
	REMOTE_ENABLED="/data/apps/enabled/$PLUGIN"
	if [[ ! -d "$PLUGIN_DIR_LOCAL" ]]; then
		echo "ERROR: local plugin folder $PLUGIN_DIR_LOCAL does not exist." >&2
		exit 1
	fi

	echo
	echo "==> $PLUGIN → $REMOTE_AVAIL"

	# 1. Stage the sources. The compiler requires the directory name to match the
	#    plugin name.
	STAGING="$STAGING_ROOT/$PLUGIN"
	mkdir -p "$STAGING"
	cp "$PLUGIN_DIR_LOCAL"/*.qml "$STAGING/"
	cp "$PLUGIN_DIR_LOCAL"/*.svg "$STAGING/" 2>/dev/null || true
	cp "$PLUGIN_DIR_LOCAL"/*.ts "$STAGING/" 2>/dev/null || true

	COMPILE_ARGS="--name '$PLUGIN' --min-required-version '$MIN_REQUIRED_VERSION' $COMPILE_FLAGS"

	# Clean previous files on the device so renames/removals don't leave stale
	# files (qml, ts, svg, generated qm/qrc/rcc, manifest) lingering.
	run "$SSH \"mkdir -p '$REMOTE_AVAIL/gui-v2' && rm -f '$REMOTE_AVAIL'/*.qml '$REMOTE_AVAIL'/*.ts '$REMOTE_AVAIL'/*.qm '$REMOTE_AVAIL'/*.svg '$REMOTE_AVAIL'/*.qrc '$REMOTE_AVAIL'/*.rcc '$REMOTE_AVAIL'/gui-v2/*.json\""

	if [[ -n "$LOCAL_PLUGIN_COMPILER" ]]; then
		# 2a. Compile locally, then copy only the manifest.
		run "(cd '$STAGING' && PATH='$QT6_TOOLS_PATH':\"\$PATH\" python3 '$LOCAL_PLUGIN_COMPILER' $COMPILE_ARGS)"
		run "$SCP '$STAGING/${PLUGIN}.json' ${CERBO_USER}@${CERBO_HOST}:'$REMOTE_AVAIL/gui-v2/'"
	else
		# 2b. Copy sources and compile on the device.
		run "$SCP '$STAGING'/* ${CERBO_USER}@${CERBO_HOST}:'$REMOTE_AVAIL/'"
		run "$SSH \"cd '$REMOTE_AVAIL' && python3 '$REMOTE_COMPILER' $COMPILE_ARGS && mv -f '${PLUGIN}.json' gui-v2/\""
	fi

	if [[ "$PLUGIN" == "VrmSolarForecast" ]]; then
		deploy_service
	fi

	# 3. Enable via symlink (idempotent).
	run "$SSH \"ln -sfn '$REMOTE_AVAIL' '$REMOTE_ENABLED'\""
done

# 4. Restart GUI so the new manifests are picked up.
echo
if [[ "$RESTART" -eq 1 ]]; then
	run "$SSH 'svc -t /service/start-gui'"
	echo
	echo "==> GUI restarted. The plugins are under Settings → Integrations →"
	echo "    UI plugins, and in the navigation bar on gui-v2 >= v1.4.6."
else
	echo "==> Skipped GUI restart (--no-restart). Run manually:"
	echo "    ssh ${CERBO_USER}@${CERBO_HOST} 'svc -t /service/start-gui'"
fi
