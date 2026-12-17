# F. cpu_bind mapping. Each line of bind_all output is "<rank> <cpus> <gpu>".
export enable_logs=0

# overlap LINES: prints the CPUs used by more than one rank (empty if disjoint)
overlap () { awk '{print $2}' <<<"$1" | while read -r c; do expand_cpus "$c" | tr ' ' '\n'; done | sort -n | uniq -d | paste -sd' '; }
cpus_of () { awk -v r="$2" '$1==r {print $2}' <<<"$1"; }

test_f1_exclusive_two_sockets () {
  use_fixture derecho-cpu
  local got
  got=$(bind_all cpu_bind cray-mpich 4 | awk '{print $2}' | paste -sd' ')
  assert_eq "0-0 1-1 64-64 65-65" "$got" "4 ranks x 1 thread"
  export OMP_NUM_THREADS=16
  got=$(bind_all cpu_bind cray-mpich 8 | awk '{print $2}' | paste -sd' ')
  assert_eq "0-15 16-31 32-47 48-63 64-79 80-95 96-111 112-127" "$got" "8 ranks x 16 threads"
  export OMP_NUM_THREADS=1
  got=$(bind_all cpu_bind cray-mpich 3 | awk '{print $2}' | paste -sd' ')
  assert_eq "0-0 1-1 64-64" "$got" "3 ranks x 1 thread (odd count)"
}
xfail test_f1_oversubscribed_exclusive "C1: overlapping ranges and hyperthreads, no check"
test_f1_oversubscribed_exclusive () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=64
  local out st; out=$(bind_all cpu_bind cray-mpich 4); st=$?
  # policy undecided (plan decision 1): either fail, or bind without overlap
  if [ $st -eq 0 ]; then
    assert_eq "" "$(overlap "$out")" "ranks share CPUs"
    awk '{print $2}' <<<"$out" | while read -r c; do
      for x in $(expand_cpus "$c"); do [ "$x" -lt 128 ] || fail "hyperthread $x bound"; done; done
  fi
}
test_f2_single_socket () {
  use_fixture derecho-gpu; export OMP_NUM_THREADS=2
  assert_eq "0-1 2-3 4-5 6-7" "$(bind_all cpu_bind cray-mpich 4 | awk '{print $2}' | paste -sd' ')"
}
test_f3_shared_contiguous_with_hyperthreads () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=2
  export FAKE_PHYSCPUBIND="8 9 10 11 12 13 14 15 136 137 138 139 140 141 142 143"
  assert_eq "8-9 10-11 12-13 14-15" "$(bind_all cpu_bind cray-mpich 4 | awk '{print $2}' | paste -sd' ')"
}
xfail test_f3_shared_noncontiguous "C3: written as first-last, '0-65' covers CPUs outside the cpuset"
test_f3_shared_noncontiguous () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=4 FAKE_PHYSCPUBIND="0 1 64 65"
  local c; c=$(bind_all cpu_bind cray-mpich 1 | awk '{print $2}')
  assert_eq "0 1 64 65" "$(expand_cpus "$c")"
}
xfail test_f4_cores_not_divisible_by_threads "C2: range '4-' is rejected by numactl"
test_f4_cores_not_divisible_by_threads () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=4 FAKE_PHYSCPUBIND="0 1 2 3 4 5"
  local out; out=$(bind_one cpu_bind cray-mpich 1 2 2>&1)
  assert_not_contains "$out" "invalid CPU specification"
}
xfail test_f5_oversubscribed_shared "C1: more ranks than core groups gives an empty range"
test_f5_oversubscribed_shared () {
  use_fixture derecho-cpu; export FAKE_PHYSCPUBIND="0 1 2 3" FAKE_BIND_LOG=$TW/binds
  bind_all cpu_bind cray-mpich 6 >/dev/null
  if grep -q 'cpus=$' "$TW/binds"; then fail "a rank was bound to an empty CPU list"; fi
}
test_f6_omp_defaults () {
  use_fixture derecho-cpu
  local out; out=$(bind_one cpu_bind cray-mpich 0 1)
  assert_contains "$out" "omp=1 places=threads bind=close"
  out=$(OMP_PLACES=cores OMP_PROC_BIND=spread bind_one cpu_bind cray-mpich 0 1)
  assert_contains "$out" "places=cores bind=spread" "user OMP settings kept"
}
xfail test_f6_omp_num_threads_zero "C5: seq with step 0 gives an empty binding"
test_f6_omp_num_threads_zero () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=0
  bind_all cpu_bind cray-mpich 2 >/dev/null || fail "a rank failed"
}
xfail test_f6_omp_num_threads_list "C5: a nested list such as 4,2 breaks seq"
test_f6_omp_num_threads_list () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=4,2
  local out; out=$(bind_all cpu_bind cray-mpich 2) || fail "a rank failed"
  assert_eq "0 1 2 3" "$(expand_cpus "$(cpus_of "$out" 0)")" "first level (4) should set the width"
}
test_f8_rank_variables_per_family () {
  use_fixture derecho-cpu
  local want; want=$(bind_all cpu_bind cray-mpich 4)
  assert_eq "$want" "$(bind_all cpu_bind openmpi 4)" "openmpi"
  assert_eq "$want" "$(bind_all cpu_bind intel-mpi 4)" "intel-mpi"
}
xfail test_f9_unset_enable_logs_is_quiet "C7: unquoted test prints 'unary operator expected'"
test_f9_unset_enable_logs_is_quiet () {
  use_fixture derecho-cpu; unset enable_logs
  local err; err=$(bind_one cpu_bind cray-mpich 0 1 2>&1 >/dev/null)
  assert_eq "" "$err"
}
test_f10_report_matches_binding () {
  use_fixture derecho-cpu; export enable_logs=1 tmp_logdir=$TW/logs OMP_NUM_THREADS=8; mkdir -p "$tmp_logdir"
  local out r; out=$(bind_all cpu_bind cray-mpich 6)
  for r in 0 1 2 3 4 5; do
    assert_eq "rank: $r, cores: $(cpus_of "$out" $r)" "$(cat "$tmp_logdir/rankinfo.$r")" "rank $r"
  done
}
xfail test_f6_omp_num_threads_zero_shared_hangs "C5: shared-node loop steps by 0 and never ends"
test_f6_omp_num_threads_zero_shared_hangs () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=0 FAKE_PHYSCPUBIND="0 1 2 3"
  ( set_rank cray-mpich 0 0 1; timeout 5 "$ROOT/cpu_bind" "$TESTS/fakes/report" ) >/dev/null 2>&1
  local st=$?
  [ $st -ne 124 ] || fail "cpu_bind did not finish in 5 s"
}
