#!/bin/sh
# Start number-station with the config from NUMBER_STATION_CONFIG
# (default: /etc/number-station/number-station.toml).
#
# As the container's main process, number-station would ignore SIGTERM and
# SIGINT, so it runs in the background and this script forwards them; that
# makes `podman stop` and Ctrl-C stop it at once.
set -eu

CONFIG="${NUMBER_STATION_CONFIG:-/etc/number-station/number-station.toml}"

number-station "$CONFIG" &
pid=$!
trap 'kill "$pid" 2>/dev/null' TERM INT
wait "$pid"
