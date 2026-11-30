#!/usr/bin/env bash
# Stop the policy server started by start.sh
REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PIDFILE="$REPO/run/server.pid"
if [ ! -f "$PIDFILE" ] || ! kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "Policy server is not running"; rm -f "$PIDFILE"; exit 0
fi
PID="$(cat "$PIDFILE")"
kill "$PID"
for _ in $(seq 1 20); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
if kill -0 "$PID" 2>/dev/null; then echo "Not exiting, sending SIGKILL"; kill -9 "$PID"; fi
rm -f "$PIDFILE"
echo "Policy server stopped (PID $PID)"
