#!/usr/bin/env bash
# Add start-/stop-/status-policy-server aliases for this clone to ~/.bash_aliases.
# Re-running replaces the previous block (so moving the clone is fine).
REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
FILE="$HOME/.bash_aliases"
BEGIN="# >>> groot-policy-server >>>"
END="# <<< groot-policy-server <<<"
touch "$FILE"
sed -i "/^$BEGIN\$/,/^$END\$/d" "$FILE"
cat >> "$FILE" <<EOF
$BEGIN
alias start-policy-server="$REPO/start.sh"
alias stop-policy-server="$REPO/stop.sh"
alias status-policy-server="$REPO/status.sh"
alias log-policy-server="tail -f $REPO/logs/latest.log"
$END
EOF
if ! grep -q "bash_aliases" "$HOME/.bashrc" 2>/dev/null; then
  echo '[ -f ~/.bash_aliases ] && . ~/.bash_aliases' >> "$HOME/.bashrc"
fi
echo "Aliases written to $FILE (open a new terminal or: source ~/.bash_aliases)"
