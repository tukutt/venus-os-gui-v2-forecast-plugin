#!/bin/sh
# Runs on the GX: stop the service and remove it from the boot sequence.
DIR=/data/etc/dbus-vrm-forecast

rm -f /service/dbus-vrm-forecast
svc -dx "$DIR/service" "$DIR/service/log" 2>/dev/null
[ -f /data/rc.local ] && sed -i "\|^sh $DIR/install.sh\$|d" /data/rc.local
exit 0
