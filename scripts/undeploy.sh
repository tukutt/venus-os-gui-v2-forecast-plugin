#!/usr/bin/env bash
#
# Disable GUI-v2 plugins of this repo on the Cerbo GX.
# Removes the /data/apps/enabled/<name> symlink so the plugin stops loading.
# Files under /data/apps/available/<name> are preserved.
# For VrmSolarForecast, also stops its data service (dbus-vrm-forecast).
#
# Usage: scripts/undeploy.sh [flags] [PluginName ...]
#   With no plugin name, disables every plugin listed in PLUGINS (.env), by
#   default: VrmSolarForecast EnergyDashboard.
#
# Flags:
#   --purge        Also remove /data/apps/available/<name> on the device, and
#                  /data/etc/dbus-vrm-forecast (it holds the VRM token).
#   --no-restart   Skip the GUI restart.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

ENV_FILE="$REPO_ROOT/.env"
if [[ ! -f "$ENV_FILE" ]]; then
	echo "ERROR: $ENV_FILE not found. Copy .env.example to .env and fill it in." >&2
	exit 1
fi
# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a

: "${CERBO_HOST:?CERBO_HOST must be set in .env}"
: "${CERBO_USER:?CERBO_USER must be set in .env}"
CERBO_SSH_OPTS="${CERBO_SSH_OPTS:-}"
PLUGINS="${PLUGINS:-VrmSolarForecast EnergyDashboard}"

PURGE=0
RESTART=1
SELECTED=()
for arg in "$@"; do
	case "$arg" in
		--purge)      PURGE=1 ;;
		--no-restart) RESTART=0 ;;
		-h|--help)
			sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		-*) echo "Unknown flag: $arg" >&2; exit 2 ;;
		*)  SELECTED+=("$arg") ;;
	esac
done
if [[ ${#SELECTED[@]} -eq 0 ]]; then
	read -r -a SELECTED <<< "$PLUGINS"
fi

# shellcheck disable=SC2086
SSH="ssh $CERBO_SSH_OPTS ${CERBO_USER}@${CERBO_HOST}"

for PLUGIN in "${SELECTED[@]}"; do
	if [[ ! "$PLUGIN" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]]; then
		echo "ERROR: invalid plugin name '$PLUGIN'" >&2
		exit 1
	fi
	REMOTE_AVAIL="/data/apps/available/$PLUGIN"
	REMOTE_ENABLED="/data/apps/enabled/$PLUGIN"

	echo "==> Disabling $PLUGIN on ${CERBO_USER}@${CERBO_HOST}"
	eval "$SSH \"rm -f '$REMOTE_ENABLED'\""

	SERVICE_DIR="/data/etc/dbus-vrm-forecast"
	if [[ "$PLUGIN" == "VrmSolarForecast" ]]; then
		echo "==> Stopping dbus-vrm-forecast"
		eval "$SSH \"[ ! -f '$SERVICE_DIR/uninstall.sh' ] || sh '$SERVICE_DIR/uninstall.sh'\""
		if [[ "$PURGE" -eq 1 ]]; then
			echo "==> Purging $SERVICE_DIR"
			eval "$SSH \"rm -rf '$SERVICE_DIR'\""
		fi
	fi

	if [[ "$PURGE" -eq 1 ]]; then
		echo "==> Purging $REMOTE_AVAIL"
		eval "$SSH \"rm -rf '$REMOTE_AVAIL'\""
	fi
done

if [[ "$RESTART" -eq 1 ]]; then
	eval "$SSH 'svc -t /service/start-gui'"
	echo "==> GUI restarted."
fi
