#!/usr/bin/env bash
#
# Disable the VrmSolarForecast plugin on the Cerbo GX.
# Removes the /data/apps/enabled/<name> symlink so the plugin stops loading.
# Files under /data/apps/available/<name> are preserved.
#
# Flags:
#   --purge        Also remove /data/apps/available/<name> on the device.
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
: "${PLUGIN_NAME:?PLUGIN_NAME must be set in .env}"
CERBO_SSH_OPTS="${CERBO_SSH_OPTS:-}"

PURGE=0
RESTART=1
for arg in "$@"; do
	case "$arg" in
		--purge)      PURGE=1 ;;
		--no-restart) RESTART=0 ;;
		-h|--help)
			sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*) echo "Unknown flag: $arg" >&2; exit 2 ;;
	esac
done

REMOTE_AVAIL="/data/apps/available/$PLUGIN_NAME"
REMOTE_ENABLED="/data/apps/enabled/$PLUGIN_NAME"

# shellcheck disable=SC2086
SSH="ssh $CERBO_SSH_OPTS ${CERBO_USER}@${CERBO_HOST}"

echo "==> Disabling $PLUGIN_NAME on ${CERBO_USER}@${CERBO_HOST}"
eval "$SSH \"rm -f '$REMOTE_ENABLED'\""

if [[ "$PURGE" -eq 1 ]]; then
	echo "==> Purging $REMOTE_AVAIL"
	eval "$SSH \"rm -rf '$REMOTE_AVAIL'\""
fi

if [[ "$RESTART" -eq 1 ]]; then
	eval "$SSH 'svc -t /service/start-gui'"
	echo "==> GUI restarted."
fi
