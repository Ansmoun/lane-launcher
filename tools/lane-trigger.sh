#!/bin/sh
APP="$1"
TRIGGER="$2"
if [ -z "$APP" ] || [ -z "$TRIGGER" ]; then
    echo "uso: $0 <app-name> <trigger-file>" >&2
    exit 1
fi
if [ -d "/opt/lane-launcher" ] && [ -x "/opt/lane-launcher/run" ]; then
    DIR="/opt/lane-launcher"
else
    DIR="$HOME/proyectos/lane-launcher"
fi
if [ ! -x "$DIR/run" ]; then
    echo "lane-trigger: no se encontro $DIR/run" >&2
    exit 1
fi
if ! pgrep -f "apps/$APP.lua|$DIR/lane-launcher.lua" > /dev/null 2>&1; then
    nohup "$DIR/run" "$DIR/lane-launcher.lua" > "/tmp/lane-$APP.log" 2>&1 &
    sleep 0.6
fi
echo toggle > "$TRIGGER"
