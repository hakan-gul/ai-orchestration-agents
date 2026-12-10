#!/usr/bin/env bash
# Read-only codebase question to a cheap model; returns a short answer (<=3000 chars).
# Usage: ask.sh [-C DIR] [--cursor|--codex|--claude] "question"
#   default: gemini, then the $FALLBACK_BACKEND chain (backends in cooldown are skipped)
D="$(dirname "$0")"
source "$D/lib.sh"
no_nested
B=""; ARGS=()
for a in "$@"; do case "$a" in --cursor) B=cursor;; --codex) B=codex;; --claude) B=claude;; *) ARGS+=("$a");; esac; done
[ -n "$B" ] && { "$D/run-agent.sh" "$B" --ask "${ARGS[@]}" && exit 0; exit 1; }
LIST=()
for b in gemini $FB; do
  [ "$b" = none ] && continue
  f="$STATE_DIR/$b-cooldown"
  [ -f "$f" ] && [ "$(cut -d' ' -f1 "$f")" -gt "$(date +%s)" ] && continue
  LIST+=("$b")
done
if [ ${#LIST[@]} = 0 ]; then
  [ "$FB" = none ] && echo "gemini in cooldown and no fallback backend" || echo "all backends in cooldown (gemini $FB)"
  exit 1
fi
RC=1; PREV=""
for b in "${LIST[@]}"; do
  [ -n "$PREV" ] && echo "--- $PREV failed, retrying with $b ---"
  "$D/run-agent.sh" "$b" --ask "${ARGS[@]}"; RC=$?
  [ $RC = 0 ] && exit 0
  PREV="$b"
done
exit $RC
