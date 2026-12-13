#!/bin/bash
# PromptBack hook for Claude Code.
# Forwards hook events (stdin JSON) to the PromptBack app on 127.0.0.1.
# It never blocks or changes Claude: if PromptBack isn't running, it exits quietly.

DIR="$HOME/Library/Application Support/PromptBack"
HEADER_FILE="$DIR/token.header"
[ -r "$HEADER_FILE" ] || exit 0
PORT="$(cat "$DIR/port" 2>/dev/null | tr -d '[:space:]')"
PORT="${PORT:-47823}"

# The terminal tab this session runs in, so PromptBack can bring it forward.
TTY="$(ps -o tty= -p "$PPID" 2>/dev/null | tr -d ' ')"

curl -s -m 2 -o /dev/null -X POST "http://127.0.0.1:${PORT}/hook" \
  -H "Content-Type: application/json" \
  -H @"$HEADER_FILE" \
  -H "X-PB-Entrypoint: ${CLAUDE_CODE_ENTRYPOINT:-}" \
  -H "X-PB-Host-Session: ${CLAUDE_CODE_HOST_SESSION_ID:-}" \
  -H "X-PB-Term: ${TERM_PROGRAM:-}" \
  -H "X-PB-TTY: ${TTY}" \
  --data-binary @- >/dev/null 2>&1 || true

exit 0
