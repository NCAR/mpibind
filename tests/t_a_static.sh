# A. Static checks
SCRIPTS=(mpibind cpu_bind gpu_bind)

test_a1_bash_syntax () {
  local s; for s in "${SCRIPTS[@]}"; do bash -n "$ROOT/$s" || fail "$s: bash -n"; done
}

test_a2_shellcheck_baseline () {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  # warnings beyond tests/shellcheck-baseline.txt are failures
  local s new
  new=$(for s in "${SCRIPTS[@]}"; do (cd "$ROOT" && shellcheck -S warning -f gcc "$s"); done |
        sed -E 's/:[0-9]+:[0-9]+:/:/' | sort | comm -23 - <(sort "$TESTS/shellcheck-baseline.txt" 2>/dev/null))
  [ -z "$new" ] || fail "new shellcheck warnings:"$'\n'"$new"
}

test_a3_executable_and_final_newline () {
  local s; for s in "${SCRIPTS[@]}"; do
    [ -x "$ROOT/$s" ] || fail "$s is not executable"
    [ -z "$(tail -c1 "$ROOT/$s")" ] || fail "$s has no final newline"
  done
  local f; for f in "$TESTS"/run.sh "$TESTS"/fakes/*; do [ -x "$f" ] || fail "$f is not executable"; done
}

test_a4_common_code_matches () {
  # cpu_bind and gpu_bind carry the same block of helpers so that each stays one file
  local block='/^# ---- common to cpu_bind and gpu_bind/,/^# ---- end of common code ----$/p' a b
  a=$(sed -n "$block" "$ROOT/cpu_bind"); b=$(sed -n "$block" "$ROOT/gpu_bind")
  [ -n "$a" ] || fail "no common block in cpu_bind"
  assert_eq "$a" "$b" "common blocks differ"
}
