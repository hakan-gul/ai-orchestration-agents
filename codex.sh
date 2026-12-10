#!/usr/bin/env bash
# OpenAI Codex CLI sub-agent ($CODEX_MODEL, default: codex's own). See run-agent.sh for options.
exec "$(dirname "$0")/run-agent.sh" codex "$@"
