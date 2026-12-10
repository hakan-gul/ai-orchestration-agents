# Defaults (override in ~/.config/ai-agents/env or per call with -m)
: "${GEMINI_CLI:=agy}"     # agy = Antigravity CLI (Google account). "gemini" = legacy Gemini CLI + API key
: "${GEMINI_MODEL:=gemini-4-hydrogen-medium}"          # default (ask.sh, direct gemini.sh calls)
# delegate.sh levels — Gemini is the first choice for every level (list: agy models)
: "${GEMINI_MODEL_SIMPLE:=gemini-4-hydrogen-medium}"
: "${GEMINI_MODEL_NORMAL:=gemini-4-hydrogen-high}"
: "${GEMINI_MODEL_COMPLEX:=gemini-4-hydrogen-high}"
: "${GEMINI_MODEL_IMAGE:=gemini-4-hydrogen-medium}"    # image tool is the same; the chat model only drives it
: "${CURSOR_MODEL:=}"      # empty = auto-detect newest "composer*" model
# Fallback when Gemini is out of quota / fails: cursor (Composer) | codex (OpenAI Codex CLI) | claude (Claude Code CLI) | none
# May be an ordered chain, space or comma separated: "codex claude" = Gemini -> Codex -> Claude.
# DISABLE_CURSOR=1 (legacy) removes "cursor" from the chain.
: "${FALLBACK_BACKEND:=cursor}"
: "${CLAUDE_MODEL:=sonnet}"   # claude backend model: sonnet | opus | haiku | full model id
: "${CODEX_BIN:=codex}"       # codex backend binary (name on PATH or absolute path)
: "${CODEX_MODEL:=}"          # empty = codex picks its default model
