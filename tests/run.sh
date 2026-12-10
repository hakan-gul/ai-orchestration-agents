#!/usr/bin/env bash
set -uo pipefail

D="$(cd "$(dirname "$0")/.." && pwd)"

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

export AI_AGENTS_STATE="$TMPDIR/state"
export AI_AGENTS_STUB_BIN="$TMPDIR/bin"
export CURSOR_MODEL=stub-composer
export GEMINI_CLI=agy
# Isolate from the machine's ~/.config/ai-agents/env (e.g. DISABLE_CURSOR=1)
export HOME="$TMPDIR/home"
mkdir -p "$HOME"

mkdir -p "$AI_AGENTS_STATE" "$AI_AGENTS_STUB_BIN"
cp "$D/tests/stubs/agy" "$AI_AGENTS_STUB_BIN/agy"
cp "$D/tests/stubs/agent" "$AI_AGENTS_STUB_BIN/agent"
cp "$D/tests/stubs/claude" "$AI_AGENTS_STUB_BIN/claude"
cp "$D/tests/stubs/codex" "$AI_AGENTS_STUB_BIN/codex"
chmod +x "$AI_AGENTS_STUB_BIN/agy" "$AI_AGENTS_STUB_BIN/agent" "$AI_AGENTS_STUB_BIN/claude" "$AI_AGENTS_STUB_BIN/codex"
chmod +x "$D/tests/stubs/agy" "$D/tests/stubs/agent" "$D/tests/stubs/claude" "$D/tests/stubs/codex" 2>/dev/null || true
# a parent Claude Code session must not leak into claude sub-agents
export CLAUDECODE=1
unset FALLBACK_BACKEND DISABLE_CURSOR AI_AGENTS_SUBAGENT CODEX_BIN CODEX_MODEL

export PATH="$AI_AGENTS_STUB_BIN:$PATH"

PASSED=0
FAILED=0

run_test() {
  local name="$1"
  local fn="$2"
  local reason=""
  if reason="$($fn 2>&1)"; then
    echo "ok $name"
    PASSED=$((PASSED + 1))
  else
    local single_line_reason
    single_line_reason="$(echo "$reason" | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
    echo "FAIL $name: ${single_line_reason:-unknown error}"
    FAILED=$((FAILED + 1))
  fi
}

# 1 gemini success -> delegate exit 0, OUTCOME: success, attempt header shows gemini
test_1() {
  local ws="$TMPDIR/ws1"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(STUB_GEMINI=success STUB_CURSOR=fail "$D/delegate.sh" simple -C "$ws" "task 1" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate exited $rc, expected 0 (output: $out)"; return 1; }
  echo "$out" | grep -q "OUTCOME: success" || { echo "OUTCOME: success missing in output: $out"; return 1; }
  echo "$out" | grep -qE "=== \[[0-9]+: simple\] gemini ===" || { echo "gemini attempt header missing in output: $out"; return 1; }
  return 0
}

# 2 gemini quota -> second attempt is cursor, exit 0, state/gemini-cooldown exists
test_2() {
  local ws="$TMPDIR/ws2"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(STUB_GEMINI=quota STUB_CURSOR=success "$D/delegate.sh" simple -C "$ws" "task 2" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate exited $rc, expected 0 (output: $out)"; return 1; }
  echo "$out" | grep -qE "=== \[[0-9]+: simple via cursor\] cursor ===" || { echo "second attempt cursor header missing: $out"; return 1; }
  [ -f "$AI_AGENTS_STATE/gemini-cooldown" ] || { echo "state/gemini-cooldown missing"; return 1; }
  return 0
}

# 3 active cooldown -> first attempt is cursor (no gemini header)
test_3() {
  local ws="$TMPDIR/ws3"
  mkdir -p "$ws"
  mkdir -p "$AI_AGENTS_STATE"
  echo "$(( $(date +%s) + 3600 )) daily quota exhausted" > "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(STUB_GEMINI=fail STUB_CURSOR=success "$D/delegate.sh" simple -C "$ws" "task 3" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate exited $rc, expected 0 (output: $out)"; return 1; }
  echo "$out" | grep -qE "=== \[1: simple via cursor\] cursor ===" || { echo "first attempt cursor header missing: $out"; return 1; }
  if echo "$out" | grep -qE "=== \[[0-9]+: .*\] gemini ==="; then
    echo "unexpected gemini attempt header found in output: $out"
    return 1
  fi
  return 0
}

# 4 test_failure: STUB_GEMINI=badjs, STUB_CURSOR=fail, --test "node -e 'require(\"./code.js\")'" -> OUTCOME: test_failure appears, exit 3, and the cursor run's prompt.txt (newest dir under state/runs/*cursor*) contains "SyntaxError"
test_4() {
  local ws="$TMPDIR/ws4"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  rm -rf "$AI_AGENTS_STATE/runs"
  mkdir -p "$AI_AGENTS_STATE/runs"
  local test_cmd='node -e '\''require("./code.js")'\'
  local out rc
  out="$(STUB_GEMINI=badjs STUB_CURSOR=fail "$D/delegate.sh" simple -C "$ws" --test "$test_cmd" "task 4" 2>&1)"
  rc=$?
  [ $rc -eq 3 ] || { echo "expected exit 3, got $rc (output: $out)"; return 1; }
  echo "$out" | grep -q "OUTCOME: test_failure" || { echo "OUTCOME: test_failure missing in output: $out"; return 1; }
  local cursor_dir
  cursor_dir="$(ls -td "$AI_AGENTS_STATE"/runs/*cursor* 2>/dev/null | head -1)"
  [ -n "$cursor_dir" ] || { echo "no cursor run directory found under state/runs"; return 1; }
  [ -f "$cursor_dir/prompt.txt" ] || { echo "prompt.txt missing in $cursor_dir"; return 1; }
  grep -q "SyntaxError" "$cursor_dir/prompt.txt" || { echo "SyntaxError not found in $cursor_dir/prompt.txt"; return 1; }
  return 0
}

# 5 scope: STUB_GEMINI=outscope STUB_CURSOR=fail --scope "src/" -> OUTCOME: scope_violation and "outside.txt" listed under OUT-OF-SCOPE
test_5() {
  local ws="$TMPDIR/ws5"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(STUB_GEMINI=outscope STUB_CURSOR=fail "$D/delegate.sh" simple -C "$ws" --scope "src/" "task 5" 2>&1)"
  rc=$?
  echo "$out" | grep -q "OUTCOME: scope_violation" || { echo "OUTCOME: scope_violation missing: $out"; return 1; }
  echo "$out" | grep -A 2 "OUT-OF-SCOPE" | grep -q "outside.txt" || { echo "outside.txt not listed under OUT-OF-SCOPE: $out"; return 1; }
  return 0
}

# 6 image level with cooldown active -> exit 3, no run dirs created
test_6() {
  local ws="$TMPDIR/ws6"
  mkdir -p "$ws"
  mkdir -p "$AI_AGENTS_STATE"
  echo "$(( $(date +%s) + 3600 )) daily quota exhausted" > "$AI_AGENTS_STATE/gemini-cooldown"
  rm -rf "$AI_AGENTS_STATE/runs"
  mkdir -p "$AI_AGENTS_STATE/runs"
  local out rc
  out="$(STUB_GEMINI=fail STUB_CURSOR=fail "$D/delegate.sh" image -C "$ws" "task 6" 2>&1)"
  rc=$?
  [ $rc -eq 3 ] || { echo "expected exit 3, got $rc (output: $out)"; return 1; }
  local runs_count
  runs_count="$(find "$AI_AGENTS_STATE/runs" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)"
  [ "$runs_count" -eq 0 ] || { echo "$runs_count run dirs created under state/runs"; return 1; }
  return 0
}

# 7 image level success -> exit 0, IMAGES: line lists icon.png
test_7() {
  local ws="$TMPDIR/ws7"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(STUB_GEMINI=image STUB_CURSOR=fail "$D/delegate.sh" image -C "$ws" "task 7" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate exited $rc, expected 0 (output: $out)"; return 1; }
  echo "$out" | grep -q "^IMAGES:" || { echo "IMAGES: line missing in output: $out"; return 1; }
  echo "$out" | grep -A 2 "^IMAGES:" | grep -q "icon.png" || { echo "icon.png missing under IMAGES: in output: $out"; return 1; }
  return 0
}

# 8 --isolate in a git repo: main tree unchanged after delegate; wt.sh apply -> "OUTCOME: applied" and file present in main; second apply -> apply_conflict; wt.sh discard removes it
test_8() {
  local ws="$TMPDIR/ws8"
  mkdir -p "$ws"
  git -C "$ws" init -q
  git -C "$ws" config user.name "tester"
  git -C "$ws" config user.email "tester@local"
  echo "init" > "$ws/base.txt"
  git -C "$ws" add base.txt
  git -C "$ws" commit -q -m "init"

  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(STUB_GEMINI=success STUB_CURSOR=fail "$D/delegate.sh" simple -C "$ws" --isolate testiso "test isolate" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate failed ($rc): $out"; return 1; }

  # main tree unchanged after delegate
  if [ -e "$ws/code.js" ] || [ -e "$ws/src/in.txt" ]; then
    echo "main tree was modified during isolate run"; return 1
  fi
  if [ -n "$(git -C "$ws" status --porcelain)" ]; then
    echo "main git status not clean"; return 1
  fi

  # wt.sh apply -> "OUTCOME: applied" and file present in main
  local apply_out apply_rc
  apply_out="$("$D/wt.sh" apply testiso 2>&1)"
  apply_rc=$?
  [ $apply_rc -eq 0 ] || { echo "wt.sh apply failed ($apply_rc): $apply_out"; return 1; }
  echo "$apply_out" | grep -q "OUTCOME: applied" || { echo "apply output missing 'OUTCOME: applied': $apply_out"; return 1; }
  [ -f "$ws/code.js" ] && [ -f "$ws/src/in.txt" ] || { echo "files not present in main after apply"; return 1; }

  # second apply -> apply_conflict
  local apply2_out apply2_rc
  apply2_out="$("$D/wt.sh" apply testiso 2>&1)"
  apply2_rc=$?
  [ $apply2_rc -ne 0 ] || { echo "second apply unexpectedly succeeded: $apply2_out"; return 1; }
  echo "$apply2_out" | grep -q "OUTCOME: apply_conflict" || { echo "second apply missing 'OUTCOME: apply_conflict': $apply2_out"; return 1; }

  # wt.sh discard removes it
  local discard_out discard_rc
  discard_out="$("$D/wt.sh" discard testiso 2>&1)"
  discard_rc=$?
  [ $discard_rc -eq 0 ] || { echo "wt.sh discard failed ($discard_rc): $discard_out"; return 1; }
  if "$D/wt.sh" list 2>/dev/null | grep -q "^testiso\b"; then
    echo "testiso still listed after discard"; return 1
  fi
  if [ -d "$AI_AGENTS_STATE/worktrees/testiso" ]; then
    echo "worktree dir still exists after discard"; return 1
  fi
  return 0
}

# 9 wt.sh apply conflict: main file edited after ensure on the same line -> apply_conflict
test_9() {
  local ws="$TMPDIR/ws9"
  mkdir -p "$ws"
  git -C "$ws" init -q
  git -C "$ws" config user.name "tester"
  git -C "$ws" config user.email "tester@local"
  printf "line 1\nline 2\nline 3\n" > "$ws/file.txt"
  git -C "$ws" add file.txt
  git -C "$ws" commit -q -m "init"

  local wt_path
  wt_path="$("$D/wt.sh" ensure "$ws" wtconf 2>&1)"
  [ -d "$wt_path" ] || { echo "wt.sh ensure failed: $wt_path"; return 1; }

  printf "line 1\nline 2 in worktree\nline 3\n" > "$wt_path/file.txt"
  printf "line 1\nline 2 in main\nline 3\n" > "$ws/file.txt"

  local apply_out apply_rc
  apply_out="$("$D/wt.sh" apply wtconf 2>&1)"
  apply_rc=$?
  [ $apply_rc -ne 0 ] || { echo "apply unexpectedly succeeded: $apply_out"; return 1; }
  echo "$apply_out" | grep -q "OUTCOME: apply_conflict" || { echo "apply missing 'OUTCOME: apply_conflict': $apply_out"; return 1; }

  "$D/wt.sh" discard wtconf >/dev/null 2>&1 || true
  return 0
}

# 10 testdigest.py: fail mode on a 300-line synthetic tsc log prints "more error blocks omitted"; pass mode on "Tests:  2 skipped, 40 passed" prints "40 passed"; pass mode on empty log prints "clean"
test_10() {
  local log_fail="$TMPDIR/tsc_300.log"
  local i
  for i in $(seq 1 300); do
    echo "src/file$i.ts(1,1): error TS2304: Cannot find name 'foo$i'."
  done > "$log_fail"

  local out_fail
  out_fail="$(python3 "$D/testdigest.py" fail "$log_fail" 2>&1)"
  echo "$out_fail" | grep -q "more error blocks omitted" || { echo "fail mode missing 'more error blocks omitted': $out_fail"; return 1; }

  local log_pass="$TMPDIR/pass.log"
  echo "Tests:  2 skipped, 40 passed" > "$log_pass"
  local out_pass
  out_pass="$(python3 "$D/testdigest.py" pass "$log_pass" 2>&1)"
  echo "$out_pass" | grep -q "40 passed" || { echo "pass mode missing '40 passed': $out_pass"; return 1; }

  local log_empty="$TMPDIR/empty.log"
  : > "$log_empty"
  local out_empty
  out_empty="$(python3 "$D/testdigest.py" pass "$log_empty" 2>&1)"
  echo "$out_empty" | grep -q "clean" || { echo "empty log missing 'clean': $out_empty"; return 1; }

  return 0
}

# 11 lib.sh scope_violations: "src/, tests/*.test.ts" flags README.md and package-lock.json but not src/a/b.ts or tests/x.test.ts
test_11() {
  local input out
  input=$(printf "README.md\npackage-lock.json\nsrc/a/b.ts\ntests/x.test.ts\n")
  out=$(printf '%s\n' "$input" | ( source "$D/lib.sh" && scope_violations "src/, tests/*.test.ts" ))
  echo "$out" | grep -q "^README\.md$" || { echo "README.md not flagged: $out"; return 1; }
  echo "$out" | grep -q "^package-lock\.json$" || { echo "package-lock.json not flagged: $out"; return 1; }
  if echo "$out" | grep -q "src/a/b\.ts"; then
    echo "src/a/b.ts was unexpectedly flagged: $out"; return 1
  fi
  if echo "$out" | grep -q "tests/x\.test\.ts"; then
    echo "tests/x.test.ts was unexpectedly flagged: $out"; return 1
  fi
  return 0
}

# 12 DISABLE_CURSOR=1: quota -> escalate, never calls cursor
test_12() {
  local ws="$TMPDIR/ws12"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out rc
  out="$(DISABLE_CURSOR=1 STUB_GEMINI=quota STUB_CURSOR=success "$D/delegate.sh" simple -C "$ws" "task 12" 2>&1)"
  rc=$?
  [ $rc -eq 3 ] || { echo "delegate exited $rc, expected 3 (output: $out)"; return 1; }
  echo "$out" | grep -q "] cursor ===" && { echo "cursor was called although disabled: $out"; return 1; }
  echo "$out" | grep -q "no fallback backend" || { echo "escalation reason missing: $out"; return 1; }
  return 0
}

# 13 DISABLE_CURSOR=1: gemini failure -> gemini retry
test_13() {
  local ws="$TMPDIR/ws13"
  mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown"
  local out
  out="$(DISABLE_CURSOR=1 STUB_GEMINI=fail STUB_CURSOR=success "$D/delegate.sh" simple -C "$ws" "task 13" 2>&1)"
  echo "$out" | grep -q "simple retry\] gemini ===" || { echo "gemini retry header missing: $out"; return 1; }
  echo "$out" | grep -q "] cursor ===" && { echo "cursor was called although disabled: $out"; return 1; }
  return 0
}

# 14 FALLBACK_BACKEND=claude: gemini quota -> claude, cursor never called
test_14() {
  local ws="$TMPDIR/ws14"; mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown" "$AI_AGENTS_STATE/claude-cooldown"
  local out rc
  out="$(FALLBACK_BACKEND=claude STUB_GEMINI=quota STUB_CLAUDE=success STUB_CURSOR=quota "$D/delegate.sh" simple -C "$ws" "task 14" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate exited $rc, expected 0 (output: $out)"; return 1; }
  echo "$out" | grep -qE "=== \[[0-9]+: simple via claude\] claude ===" || { echo "claude attempt header missing: $out"; return 1; }
  echo "$out" | grep -q "stub claude success" || { echo "claude summary missing: $out"; return 1; }
  echo "$out" | grep -q "cursor ===" && { echo "cursor was called: $out"; return 1; }
  return 0
}

# 15 claude fallback out of quota -> escalate at once (no retry), claude cooldown written
test_15() {
  local ws="$TMPDIR/ws15"; mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown" "$AI_AGENTS_STATE/claude-cooldown"
  local out rc
  out="$(FALLBACK_BACKEND=claude STUB_GEMINI=quota STUB_CLAUDE=quota "$D/delegate.sh" simple -C "$ws" "task 15" 2>&1)"
  rc=$?
  [ $rc -eq 3 ] || { echo "delegate exited $rc, expected 3 (output: $out)"; return 1; }
  echo "$out" | grep -q "claude retry" && { echo "claude retried despite quota: $out"; return 1; }
  [ -f "$AI_AGENTS_STATE/claude-cooldown" ] || { echo "state/claude-cooldown missing"; return 1; }
  return 0
}

# 16 DISABLE_CURSOR=1 + FALLBACK_BACKEND=claude: gemini failure -> claude with context; --backend cursor -> claude
test_16() {
  local ws="$TMPDIR/ws16"; mkdir -p "$ws"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown" "$AI_AGENTS_STATE/claude-cooldown"
  local out rc
  out="$(DISABLE_CURSOR=1 FALLBACK_BACKEND=claude STUB_GEMINI=fail STUB_CLAUDE=success "$D/delegate.sh" normal -C "$ws" "task 16" 2>&1)"
  rc=$?
  [ $rc -eq 0 ] || { echo "delegate exited $rc, expected 0 (output: $out)"; return 1; }
  echo "$out" | grep -qE "escalated to claude\] claude ===" || { echo "claude escalation header missing: $out"; return 1; }
  out="$(DISABLE_CURSOR=1 FALLBACK_BACKEND=claude STUB_CLAUDE=success "$D/delegate.sh" simple --backend cursor -C "$ws" "task 16b" 2>&1)"
  echo "$out" | grep -qE "via claude\] claude ===" || { echo "--backend cursor did not map to claude: $out"; return 1; }
  return 0
}

# 17 sub-agents cannot orchestrate
test_17() {
  local out rc
  out="$(AI_AGENTS_SUBAGENT=1 "$D/delegate.sh" simple -C "$TMPDIR" "task 17" 2>&1)"; rc=$?
  [ $rc -eq 2 ] || { echo "nested delegate exited $rc, expected 2: $out"; return 1; }
  return 0
}

# 18 caller env beats ~/.config/ai-agents/env (FALLBACK_BACKEND=none must not fall back to claude)
test_18() {
  local ws="$TMPDIR/ws18"; mkdir -p "$ws" "$HOME/.config/ai-agents"
  rm -f "$AI_AGENTS_STATE/gemini-cooldown" "$AI_AGENTS_STATE/claude-cooldown"
  echo "FALLBACK_BACKEND=claude" > "$HOME/.config/ai-agents/env"
  local out rc
  out="$(FALLBACK_BACKEND=none STUB_GEMINI=quota STUB_CLAUDE=success "$D/delegate.sh" simple -C "$ws" "task 18" 2>&1)"; rc=$?
  out2="$(STUB_GEMINI=quota STUB_CLAUDE=success "$D/delegate.sh" simple -C "$ws" "task 18b" 2>&1)"
  rm -f "$HOME/.config/ai-agents/env" "$AI_AGENTS_STATE/gemini-cooldown"
  [ $rc -eq 3 ] || { echo "caller FALLBACK_BACKEND=none ignored (rc=$rc): $out"; return 1; }
  echo "$out" | grep -q "claude ===" && { echo "claude called despite FALLBACK_BACKEND=none: $out"; return 1; }
  echo "$out2" | grep -q "via claude\] claude ===" || { echo "env file value not used when caller unset: $out2"; return 1; }
  return 0
}

clear_cooldowns() {
  local b
  for b in gemini codex claude; do echo "0 cleared" > "${AI_AGENTS_STATE:?}/$b-cooldown"; done   # expired = no cooldown
}
has_cooldown() { [ "$(cut -d' ' -f1 "$AI_AGENTS_STATE/$1-cooldown")" -gt "$(date +%s)" ]; }
# headers of all attempts, e.g. "gemini codex claude"
attempts() { echo "$1" | sed -nE 's/^=== \[[0-9]+: .*\] ([a-z]+) ===$/\1/p' | tr '\n' ' ' | sed 's/ $//'; }
# $1=name $2=expected exit $3=expected attempts, rest: env assignments ; sets OUT
chain_run() {
  local ws="$TMPDIR/$1" want_rc="$2" want="$3" rc; shift 3
  mkdir -p "$ws"
  OUT="$(env "$@" "$D/delegate.sh" simple -C "$ws" "task" 2>&1)"; rc=$?
  [ $rc -eq "$want_rc" ] || { echo "exit $rc, expected $want_rc: $OUT"; return 1; }
  [ "$(attempts "$OUT")" = "$want" ] || { echo "attempts '$(attempts "$OUT")', expected '$want': $OUT"; return 1; }
}
cooldown_minutes() { echo $(( ($(cut -d' ' -f1 "$AI_AGENTS_STATE/$1-cooldown") - $(date +%s) + 30) / 60 )); }

# 19 codex backend success (direct wrapper)
test_19() {
  local ws="$TMPDIR/ws19" out rc; mkdir -p "$ws"; clear_cooldowns
  out="$("$D/codex.sh" -C "$ws" "task 19" 2>&1)"; rc=$?
  [ $rc -eq 0 ] || { echo "codex.sh exited $rc: $out"; return 1; }
  echo "$out" | grep -q "OUTCOME: success" && echo "$out" | grep -q "stub codex success" || { echo "bad summary: $out"; return 1; }
  [ -f "$ws/code.js" ] || { echo "code.js missing"; return 1; }
}

# 20 chain: codex quota -> claude, codex cooldown 360 min; next run skips codex
test_20() {
  clear_cooldowns
  chain_run ws20 0 "gemini codex claude" FALLBACK_BACKEND="codex claude" STUB_GEMINI=quota STUB_CODEX=quota || return 1
  has_cooldown codex || { echo "codex cooldown missing"; return 1; }
  [ "$(cooldown_minutes codex)" = 360 ] || { echo "cooldown $(cooldown_minutes codex)m, expected 360"; return 1; }
  chain_run ws20b 0 "claude" FALLBACK_BACKEND="codex,claude" STUB_CODEX=success || return 1
  clear_cooldowns
  chain_run ws20c 0 "gemini codex claude" FALLBACK_BACKEND="codex claude" STUB_GEMINI=quota STUB_CODEX=ratelimit || return 1
  [ "$(cooldown_minutes codex)" = 10 ] || { echo "cooldown $(cooldown_minutes codex)m, expected 10"; return 1; }
}

# 21 chain: gemini fails -> codex fails -> claude
test_21() {
  clear_cooldowns
  chain_run ws21 0 "gemini codex claude" FALLBACK_BACKEND="codex claude" STUB_GEMINI=fail STUB_CODEX=fail || return 1
  # max 3 counted attempts
  chain_run ws21b 3 "gemini codex claude" FALLBACK_BACKEND="codex claude" STUB_GEMINI=fail STUB_CODEX=fail STUB_CLAUDE=fail || return 1
  has_cooldown codex && { echo "normal failure mentioning rate limit set a cooldown"; return 1; }
  return 0
}

# 22 chain: auth / CLI failures are not counted; the last usable backend gets one retry
test_22() {
  clear_cooldowns
  chain_run ws22 0 "gemini codex claude" FALLBACK_BACKEND="codex claude" STUB_GEMINI=quota STUB_CODEX=auth || return 1
  echo "$OUT" | grep -q "OUTCOME: auth_failure" || { echo "auth_failure missing: $OUT"; return 1; }
  clear_cooldowns
  chain_run ws22b 3 "gemini codex claude claude" FALLBACK_BACKEND="codex claude" STUB_GEMINI=quota STUB_CODEX=crash STUB_CLAUDE=fail || return 1
  echo "$OUT" | grep -q "OUTCOME: cli_failure" || { echo "cli_failure missing: $OUT"; return 1; }
  has_cooldown codex && { echo "command output was classified as quota"; return 1; }
  clear_cooldowns
  chain_run ws22c 3 "gemini codex claude codex" FALLBACK_BACKEND="codex claude" STUB_GEMINI=quota STUB_CODEX=fail STUB_CLAUDE=quota || return 1
  clear_cooldowns
  # a missing CLI dies before running: it is skipped without an INFRA exit
  chain_run ws22d 0 "gemini codex claude" FALLBACK_BACKEND="codex claude" CODEX_BIN=/nonexistent/codex STUB_GEMINI=fail || return 1
}

# 23 single-value FALLBACK_BACKEND=claude: fallback + retry, as before
test_23() {
  clear_cooldowns
  chain_run ws23 3 "gemini claude claude" FALLBACK_BACKEND=claude STUB_GEMINI=quota STUB_CLAUDE=fail || return 1
  echo "$OUT" | grep -q "claude retry\] claude ===" || { echo "retry header missing: $OUT"; return 1; }
  clear_cooldowns
  chain_run ws23b 3 "gemini claude" FALLBACK_BACKEND=claude STUB_GEMINI=fail STUB_CLAUDE=fail || return 1
}

# 24 ask.sh walks the chain; DISABLE_CURSOR removes cursor from it
test_24() {
  local out rc; mkdir -p "$TMPDIR/ws24"; clear_cooldowns
  out="$(DISABLE_CURSOR=1 FALLBACK_BACKEND="cursor codex claude" STUB_GEMINI=quota STUB_CODEX=quota "$D/ask.sh" -C "$TMPDIR/ws24" "q" 2>&1)"; rc=$?
  [ $rc -eq 0 ] || { echo "ask.sh exited $rc: $out"; return 1; }
  echo "$out" | grep -q "retrying with codex" && echo "$out" | grep -q "retrying with claude" || { echo "chain not walked: $out"; return 1; }
  echo "$out" | grep -q "cursor" && { echo "cursor used although disabled: $out"; return 1; }
  return 0
}

run_test "1 gemini success" test_1
run_test "2 gemini quota" test_2
run_test "3 active cooldown" test_3
run_test "4 test_failure" test_4
run_test "5 scope" test_5
run_test "6 image level with cooldown active" test_6
run_test "7 image level success" test_7
run_test "8 --isolate in a git repo" test_8
run_test "9 wt.sh apply conflict" test_9
run_test "10 testdigest.py" test_10
run_test "11 lib.sh scope_violations" test_11
run_test "12 DISABLE_CURSOR quota escalates" test_12
run_test "13 DISABLE_CURSOR gemini retry" test_13
run_test "14 claude fallback on gemini quota" test_14
run_test "15 claude quota escalates" test_15
run_test "16 claude fallback on failure / --backend cursor" test_16
run_test "17 no nested orchestration" test_17
run_test "18 caller env beats env file" test_18
run_test "19 codex backend success" test_19
run_test "20 chain codex quota -> claude, cooldown" test_20
run_test "21 chain gemini fail -> codex -> claude" test_21
run_test "22 chain infra failures / retry" test_22
run_test "23 single fallback unchanged" test_23
run_test "24 ask.sh chain" test_24

echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ] || exit 1
exit 0
