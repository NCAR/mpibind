#!/bin/bash
# Test runner for mpibind, cpu_bind and gpu_bind. No GPU, PBS or network needed.
#
#   tests/run.sh             run every test
#   tests/run.sh -v          also show the output of FAIL, XFAIL and XPASS tests
#   tests/run.sh --quick     skip the slow invariant matrix (t_h_*), e.g. for a pre-commit hook
#   tests/run.sh PATTERN...  run tests whose file or function name contains PATTERN
#
# Results: PASS, FAIL, SKIP, XFAIL (a known bug, still failing: fine) and
# XPASS (a known bug that now passes: remove its xfail line). The run fails on
# any FAIL or XPASS.
TESTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(dirname "$TESTS")
verbose=0; quick=0; patterns=()
for a in "$@"; do
  case $a in -v) verbose=1 ;; --quick) quick=1 ;; -h|--help) sed -n '2,11p' "$0"; exit 0 ;; *) patterns+=("$a") ;; esac
done

scratch=$(mktemp -d "${TMPDIR:-/tmp}/mpibind-tests.XXXXXX") || exit 1
trap 'chmod -R u+w "$scratch" 2>/dev/null; rm -rf "$scratch"' EXIT

declare -A count=()
failed=()
for file in "$TESTS"/t_*.sh; do
  [ $quick -eq 1 ] && [[ "$(basename "$file")" == t_h_* ]] && continue
  # list the file's tests and xfail markers
  mapfile -t lines < <(bash -c 'source "$1"; source "$2"
                                for f in $(declare -F | awk "{print \$3}" | grep "^test_"); do
                                  printf "%s\t%s\n" "$f" "${XFAIL[$f]}"; done' _ "$TESTS/lib.sh" "$file")
  for line in "${lines[@]}"; do
    fn=${line%%$'\t'*}; xf=${line#*$'\t'}
    name="$(basename "$file" .sh):$fn"
    if [ ${#patterns[@]} -gt 0 ]; then
      hit=0; for p in "${patterns[@]}"; do [[ "$name" == *"$p"* ]] && hit=1; done
      [ $hit -eq 1 ] || continue
    fi
    tw=$scratch/${name//[:\/]/_}; mkdir -p "$tw/tmp" "$tw/cwd"
    t0=$(date +%s%N)
    timeout "${TEST_TIMEOUT:-120}" env -i HOME="$HOME" USER="${USER:-tester}" LANG=C LC_ALL=C \
        PATH="$TESTS/fakes:/usr/bin:/bin" TMPDIR="$tw/tmp" \
        ROOT="$ROOT" TESTS="$TESTS" TW="$tw" MPIBIND_UPDATE_BASELINE="$MPIBIND_UPDATE_BASELINE" \
        bash -c 'cd "$TW/cwd"; source "$TESTS/lib.sh"; source "$1"; "$2"' _ "$file" "$fn" \
        > "$tw/log" 2>&1
    st=$?
    secs=$(( ($(date +%s%N) - t0) / 1000000 )); secs=$(printf '%d.%01ds' $((secs/1000)) $((secs%1000/100)))
    [ $st -eq 124 ] && echo "TIMEOUT after ${TEST_TIMEOUT:-120}s" >> "$tw/log"
    if [ $st -eq 77 ]; then res=SKIP
    elif [ -n "$xf" ]; then [ $st -eq 0 ] && res=XPASS || res=XFAIL
    else [ $st -eq 0 ] && res=PASS || res=FAIL
    fi
    count[$res]=$(( ${count[$res]:-0} + 1 ))
    case $res in
      PASS)  printf '  PASS  %-60s %s\n' "$name" "$secs" ;;
      XFAIL) printf '  xfail %-60s %s  (%s)\n' "$name" "$secs" "$xf"
             if [ $verbose -eq 1 ]; then sed 's/^/        | /' "$tw/log" | head -15; fi ;;
      SKIP)  printf '  skip  %s  (%s)\n' "$name" "$(sed -n 's/^SKIP: //p' "$tw/log" | head -1)" ;;
      XPASS) printf '  XPASS %s  (%s): passes now, remove its xfail line\n' "$name" "$xf"; failed+=("$name") ;;
      FAIL)  printf '  FAIL  %-60s %s\n' "$name" "$secs"; failed+=("$name")
             if [ $verbose -eq 1 ]; then sed 's/^/        | /' "$tw/log" | head -40; fi ;;
    esac
  done
done
echo
printf 'pass %d, fail %d, xfail %d, xpass %d, skip %d\n' \
  "${count[PASS]:-0}" "${count[FAIL]:-0}" "${count[XFAIL]:-0}" "${count[XPASS]:-0}" "${count[SKIP]:-0}"
[ ${#failed[@]} -eq 0 ]
