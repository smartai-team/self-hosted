#!/bin/sh
set -eu
umask 077
export DISPLAY=:99
export XDG_RUNTIME_DIR=/tmp/sat-runtime
mkdir -p "$XDG_RUNTIME_DIR"
test -n "${SAT_VIEW_PASSWORD:-}" || { echo 'Set SAT_VIEW_PASSWORD (eight random characters) for the local viewer.' >&2; exit 1; }
test "${#SAT_VIEW_PASSWORD}" -eq 8 || { echo 'Use eight characters for the VNC viewer password.' >&2; exit 1; }
x11vnc -storepasswd "$SAT_VIEW_PASSWORD" /tmp/sat-viewer-auth >/dev/null
unset SAT_VIEW_PASSWORD
Xvfb :99 -screen 0 1280x800x24 -nolisten tcp &
for i in $(seq 1 50); do [ -S /tmp/.X11-unix/X99 ] && break; sleep .1; done
openbox >/dev/null 2>&1 &
x11vnc -display :99 -localhost -rfbport 5900 -rfbauth /tmp/sat-viewer-auth -forever -shared >/dev/null 2>&1 &
websockify --web=/usr/share/novnc/ 6080 127.0.0.1:5900 >/dev/null 2>&1 &
socat TCP-LISTEN:3781,bind=127.0.0.1,reuseaddr,fork TCP:computer-gateway:3781 &
exec chromium --no-first-run --disable-sync --disable-background-networking --disable-dev-shm-usage --proxy-server=http://computer-egress:3128 --load-extension=/opt/sat-extension --disable-extensions-except=/opt/sat-extension --window-size=1220,710 about:blank
