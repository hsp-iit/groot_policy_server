#!/usr/bin/env bash
# Show whether the server is up, what it loaded, and how inference is going.
REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PIDFILE="$REPO/run/server.pid"
LOG="$REPO/logs/latest.log"

if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  PID="$(cat "$PIDFILE")"
  echo "RUNNING  PID $PID"
  command -v nvidia-smi >/dev/null && nvidia-smi --query-compute-apps=pid,used_memory --format=csv,noheader \
    | awk -v p="$PID" -F', ' '$1==p {print "GPU mem  " $2}'
else
  echo "STOPPED"
fi
[ -e "$LOG" ] || { echo "(no log yet)"; exit 0; }

echo "Log      $(readlink -f "$LOG")"
echo
echo "== Clients / model loads"
grep -E "connected and ready|Pretrained name or path|Previous policy released|Time taken to put policy" "$LOG" \
  | sed -E 's/^INFO ([0-9-]+ [0-9:]+) [^ ]+ /\1  /' | cut -c1-200 | tail -12
echo
echo "== Inference"
N_OK=$(grep -c "Action chunk #" "$LOG")
N_ERR=$(grep -c "Error in StreamActions" "$LOG")
N_OOM=$(grep -c "out of memory" "$LOG")
echo "action chunks generated: $N_OK   errors: $N_ERR (CUDA OOM: $N_OOM)"
if [ "$N_OK" -gt 0 ]; then
  grep "Action chunk #" "$LOG" | grep -o "Total time: [0-9.]*ms" | tr -d 'ms' \
    | awk '{s+=$3; n++; if($3>m)m=$3} END{printf "latency: avg %.1f ms, max %.1f ms\n", s/n, m}'
  echo "last:    $(grep "Action chunk #" "$LOG" | tail -1 | cut -c1-120)"
fi
[ "$N_ERR" -gt 0 ] && echo "last error: $(grep "Error in StreamActions" "$LOG" | tail -1 | cut -c1-200)"
exit 0
