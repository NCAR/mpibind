# F. cpu_bind mapping. Each line of bind_all output is "<rank> <cpus> <gpu>".
export enable_logs=0

# overlap LINES: prints the CPUs used by more than one rank (empty if disjoint)
overlap () { awk '{print $2}' <<<"$1" | while read -r c; do expand_cpus "$c" | tr ' ' '\n'; done | sort -n | uniq -d | paste -sd' '; }
cpus_of () { awk -v r="$2" '$1==r {print $2}' <<<"$1"; }

test_f1_exclusive_two_sockets () {
  use_fixture derecho-cpu
  local got
  got=$(bind_all cpu_bind cray-mpich 4 | awk '{print $2}' | paste -sd' ')
  assert_eq "0 1 64 65" "$got" "4 ranks x 1 thread"
  export OMP_NUM_THREADS=16
  got=$(bind_all cpu_bind cray-mpich 8 | awk '{print $2}' | paste -sd' ')
  assert_eq "0-15 16-31 32-47 48-63 64-79 80-95 96-111 112-127" "$got" "8 ranks x 16 threads"
  export OMP_NUM_THREADS=1
  got=$(bind_all cpu_bind cray-mpich 3 | awk '{print $2}' | paste -sd' ')
  assert_eq "0 1 64" "$got" "3 ranks x 1 thread (odd count)"
}
test_f1_oversubscribed_exclusive () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=64
  assert_unbound cpu_bind 4
  local out; out=$(bind_one cpu_bind cray-mpich 0 4 2>&1)
  assert_contains "$out" "4 ranks x 64 threads need 256 cores, but 128 are available"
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
test_f3_shared_noncontiguous () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=4 FAKE_PHYSCPUBIND="0 1 64 65"
  local c; c=$(bind_all cpu_bind cray-mpich 1 | awk '{print $2}')
  assert_eq "0 1 64 65" "$(expand_cpus "$c")"
}
test_f4_cores_not_divisible_by_threads () {
  # 6 cores, 4 threads: one rank fits (cores 4 and 5 stay idle), two do not
  use_fixture derecho-cpu; export OMP_NUM_THREADS=4 FAKE_PHYSCPUBIND="0 1 2 3 4 5"
  assert_contains "$(bind_one cpu_bind cray-mpich 0 1 2>/dev/null)" "cpus=0-3 "
  assert_unbound cpu_bind 2
}
test_f5_oversubscribed_shared () {
  use_fixture derecho-cpu; export FAKE_PHYSCPUBIND="0 1 2 3"
  assert_unbound cpu_bind 6
}
test_f6_omp_defaults () {
  use_fixture derecho-cpu
  local out; out=$(bind_one cpu_bind cray-mpich 0 1)
  assert_contains "$out" "omp=1 places=threads bind=close"
  out=$(OMP_PLACES=cores OMP_PROC_BIND=spread bind_one cpu_bind cray-mpich 0 1)
  assert_contains "$out" "places=cores bind=spread" "user OMP settings kept"
}
test_f6_omp_num_threads_zero () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=0
  bind_all cpu_bind cray-mpich 2 >/dev/null || fail "a rank failed"
  local out; out=$(bind_one cpu_bind cray-mpich 0 2 2>&1)
  assert_contains "$out" "OMP_NUM_THREADS=0 is not a positive whole number; binding 1 core per rank"
  assert_contains "$out" "cpus=0 "
}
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
test_f6_omp_num_threads_zero_shared_hangs () {
  use_fixture derecho-cpu; export OMP_NUM_THREADS=0 FAKE_PHYSCPUBIND="0 1 2 3"
  ( set_rank cray-mpich 0 0 1; timeout 5 "$ROOT/cpu_bind" "$TESTS/fakes/report" ) >/dev/null 2>&1
  local st=$?
  [ $st -ne 124 ] || fail "cpu_bind did not finish in 5 s"
}
test_f11_socket_share_too_big_packs_contiguously () {
  # C8: 3 ranks x 40 threads fit on 128 cores, but 2 ranks x 40 do not fit on a 64-core
  # socket. The ranks are packed across the node instead of overlapping.
  use_fixture derecho-cpu; export OMP_NUM_THREADS=40
  local out; out=$(bind_all cpu_bind cray-mpich 3)
  assert_eq "0-39 40-79 80-119" "$(awk '{print $2}' <<<"$out" | paste -sd' ')"
}
test_f12_topology_from_sysfs_not_numbering () {
  # C7: hyperthread siblings numbered next to each other (core c = CPUs 2c, 2c+1);
  # the old code assumed physical cores were 0..N-1 and bound CPU 1, a sibling of 0
  mkdir -p "$TW/hw"; cp "$TESTS/fixtures/interleaved/"{lscpu.out,numactl_H.out} "$TW/hw/"
  { echo "# CPU,Core,Socket,Node"
    for c in 0 1 2 3; do echo "$((2*c)),$c,0,0"; echo "$((2*c+1)),$c,0,0"; done; } > "$TW/hw/lscpu_p.out"
  export FAKE_HW=$TW/hw FAKE_PHYSCPUBIND="0 1 2 3 4 5 6 7"; use_sysfs "$TW/sys"
  assert_eq "0 2 4 6" "$(bind_all cpu_bind cray-mpich 4 | awk '{print $2}' | paste -sd' ')"
}
test_f13_report_says_unbound () {
  use_fixture derecho-cpu; export enable_logs=1 tmp_logdir=$TW/logs FAKE_PHYSCPUBIND="0 1"; mkdir -p "$tmp_logdir"
  bind_one cpu_bind cray-mpich 2 3 >/dev/null 2>&1
  assert_eq "rank: 2, cores: unbound (oversubscribed)" "$(cat "$tmp_logdir/rankinfo.2")"
}
test_f14_partial_node_note_on_stderr () {
  use_fixture casper-htc
  local out; out=$(bind_one cpu_bind cray-mpich 0 2 2>/dev/null)
  assert_not_contains "$out" "partial node"
  assert_contains "$out" "cpus=28 "
  assert_contains "$(bind_one cpu_bind cray-mpich 0 2 2>&1 >/dev/null)" "using 8 of the 64 cores"
}
test_f15_sysfs_reader_matches_real_lscpu () {
  # The scripts read the topology from sysfs instead of running lscpu (startup
  # cost). On the machine running the tests, the bindings from the real sysfs must
  # equal those from a fake sysfs built from the real lscpu's output.
  [ -r /sys/devices/system/cpu/online ] && [ -x /usr/bin/lscpu ] || skip "no sysfs or lscpu here"
  mkdir -p "$TW/hw"; LC_ALL=C /usr/bin/lscpu -p=CPU,CORE,SOCKET,NODE > "$TW/hw/lscpu_p.out"
  export FAKE_HW=$TW/hw
  local all half real fake note_real note_fake
  all=$(grep -v '^#' "$TW/hw/lscpu_p.out" | cut -d, -f1 | paste -sd' ')
  half=$(tr ' ' '\n' <<<"$all" | awk 'NR % 4 < 2' | paste -sd' ')    # partial node, siblings split
  for set in "$all" "$half"; do
    export FAKE_PHYSCPUBIND=$set
    unset MPIBIND_TEST_SYS_DIR
    real=$(bind_all cpu_bind cray-mpich 6); note_real=$(bind_one cpu_bind cray-mpich 0 6 2>&1 >/dev/null)
    use_sysfs "$TW/sys"
    fake=$(bind_all cpu_bind cray-mpich 6); note_fake=$(bind_one cpu_bind cray-mpich 0 6 2>&1 >/dev/null)
    assert_eq "$fake" "$real" "bindings, cpuset of $(wc -w <<<"$set") CPUs"
    assert_eq "$note_fake" "$note_real" "partial-node note"
    assert_ne "" "$(awk '{print $2}' <<<"$real" | paste -sd '')" "no binding at all"
  done
}
