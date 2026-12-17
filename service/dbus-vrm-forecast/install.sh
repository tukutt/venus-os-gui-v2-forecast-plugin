#!/bin/sh
# Runs on the GX: at deploy time, and at every boot from /data/rc.local, because
# /service does not survive a firmware update.
DIR=/data/etc/dbus-vrm-forecast
RC=/data/rc.local

chmod 755 "$DIR/install.sh" "$DIR/service/run" "$DIR/service/log/run"
ln -sfn "$DIR/service" /service/dbus-vrm-forecast

[ -f "$RC" ] || printf '#!/bin/sh\n' > "$RC"
chmod 755 "$RC"
grep -qxF "sh $DIR/install.sh" "$RC" || echo "sh $DIR/install.sh" >> "$RC"
