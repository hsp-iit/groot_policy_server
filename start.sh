#!/usr/bin/env bash
# Start the patched policy server in the background.
# Settings come from server.env; any of them can be overridden on the command line,
# e.g.  PORT=8081 CUDA_VISIBLE_DEVICES=1 ./start.sh
REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

# Command-line env vars win over server.env
_cli_env="$(env | grep -E '^(PYTHON|HOST|PORT|FPS|CUDA_VISIBLE_DEVICES|PYTORCH_CUDA_ALLOC_CONF)=' || true)"
[ -f "$REPO/server.env" ] && set -a && . "$REPO/server.env" && set +a
[ -n "$_cli_env" ] && while IFS= read -r kv; do export "$kv"; done <<< "$_cli_env"

PYTHON="${PYTHON:-$REPO/.venv/bin/python}"
HOST="${HOST:-0.0.0.0}"; PORT="${PORT:-8080}"; FPS="${FPS:-10}"
export CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES:-0}"
[ -n "${PYTORCH_CUDA_ALLOC_CONF:-}" ] && export PYTORCH_CUDA_ALLOC_CONF
PIDFILE="$REPO/run/server.pid"
LOGDIR="$REPO/logs"
mkdir -p "$REPO/run" "$LOGDIR"

if [ ! -x "$PYTHON" ]; then
  echo "Python not found at $PYTHON -- run ./install.sh first (or set PYTHON in server.env)"; exit 1
fi
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "Policy server already running (PID $(cat "$PIDFILE")). Use stop.sh first to restart."; exit 0
fi
if command -v ss >/dev/null && ss -ltnH "sport = :$PORT" | grep -q .; then
  echo "Port $PORT is already in use:"; ss -ltnp "sport = :$PORT" 2>/dev/null | tail -n +2
  echo "Stop that process, or pick another port: PORT=8081 $0"; exit 1
fi

LOG="$LOGDIR/server_$(date +%Y%m%d_%H%M%S).log"
cd "$REPO"   # lerobot writes its own logs/policy_server_*.log relative to the working directory
nohup "$PYTHON" "$REPO/run_policy_server_patched.py" --host="$HOST" --port="$PORT" --fps="$FPS" \
  > "$LOG" 2>&1 < /dev/null &
echo $! > "$PIDFILE"
ln -sf "$LOG" "$LOGDIR/latest.log"

sleep 3
if kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "Policy server started (PID $(cat "$PIDFILE")) on $HOST:$PORT, GPU $CUDA_VISIBLE_DEVICES"
  echo "Log: tail -f $LOGDIR/latest.log"
else
  echo "Policy server failed to start. Last log lines:"; tail -20 "$LOG"; rm -f "$PIDFILE"; exit 1
fi
