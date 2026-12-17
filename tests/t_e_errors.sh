# E. Error paths
SEL="1:ncpus=4:mpiprocs=2"

xfail test_e1_unset_mpi_family "M2: exit inside backticks; mpiexec still runs, status 0"
test_e1_unset_mpi_family () {
  mpibind_run "$SEL" "" 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
  assert_not_contains "$OUT" "unary operator"
}
xfail test_e1_unsupported_mpi_family "M2: exit inside backticks; mpiexec still runs, status 0"
test_e1_unsupported_mpi_family () {
  mpibind_run "$SEL" mvapich 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
  assert_contains "$OUT" "openmpi" "the error should name every supported family"
}
xfail test_e2_intel_mpi_with_gpus_rejected_up_front "G8: only rejected rank by rank in gpu_bind"
test_e2_intel_mpi_with_gpus_rejected_up_front () {
  mpibind_run "1:ncpus=64:mpiprocs=4:ngpus=4" intel-mpi 4 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
}
test_e3_pbs_nodefile_unset () {
  OUT=$(PBS_SELECT=$SEL LMOD_FAMILY_MPI=cray-mpich FAKE_ARGV_LOG=$TW/argv "$ROOT/mpibind" ./app 2>&1); STATUS=$?
  assert_status 1 "$STATUS"
  assert_contains "$OUT" "PBS_NODEFILE is not set"
  [ ! -f "$TW/argv" ] || fail "mpiexec ran"
}
xfail test_e3_pbs_select_unset "M4: no check; runs a bare 'mpiexec'"
test_e3_pbs_select_unset () {
  mpibind_run "" cray-mpich 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
}
xfail test_e3_chunk_without_mpiprocs "M4: arithmetic error, launches without -n"
test_e3_chunk_without_mpiprocs () {
  mpibind_run "1:ncpus=4" cray-mpich 2 ./app
  # either a clear error, or a defined default; never a launch without -n
  if [ "$ARGV" != "<mpiexec not run>" ]; then assert_contains "$ARGV" "[-n]"; fi
  assert_not_contains "$OUT" "syntax error"
}
xfail test_e4_unwritable_tmpdir_still_runs "M7: tmp_logdir empty, every rank exits 1"
test_e4_unwritable_tmpdir_still_runs () {
  use_fixture derecho-cpu
  chmod 555 "$TMPDIR"
  FAKE_MPI_MODE=spawn mpibind_run "$SEL" cray-mpich 2 "$TESTS/fakes/report"
  chmod 755 "$TMPDIR"
  assert_status 0 "$STATUS"
  assert_eq 2 "$(grep -c '^REPORT' <<<"$OUT")" "both ranks should run"
}
test_e5_unwritable_cwd_keeps_status () {
  chmod 555 "$TW/cwd"
  FAKE_RANKINFO=1 FAKE_MPI_STATUS=5 mpibind_run "$SEL" cray-mpich 2 ./app
  chmod 755 "$TW/cwd"
  assert_status 5 "$STATUS"
}
xfail test_e5_unwritable_cwd_report_survives "M7: report deleted after the mv fails"
test_e5_unwritable_cwd_report_survives () {
  chmod 555 "$TW/cwd"
  FAKE_RANKINFO=1 mpibind_run "$SEL" cray-mpich 2 ./app
  chmod 755 "$TW/cwd"
  [ -n "$(find "$TW" "$HOME" -maxdepth 3 -name 'mpibind.4242*' 2>/dev/null)" ] || fail "report lost"
}
test_e6_logging_threshold () {
  mpibind_run "$SEL" cray-mpich 32000 ./app
  [ -f "$TW/cwd/mpibind.4242.log" ] || fail "no report at 32000 ranks"
  rm -f "$TW/cwd/mpibind.4242.log"
  mpibind_run "$SEL" cray-mpich 32001 ./app
  [ ! -f "$TW/cwd/mpibind.4242.log" ] || fail "report written at 32001 ranks"
}
test_e7_end_to_end_report () {
  # spawn mode: mpibind -> fake mpiexec -> cpu_bind -> fake numactl -> app
  use_fixture derecho-cpu
  FAKE_MPI_MODE=spawn mpibind_run "1:ncpus=128:mpiprocs=4:ompthreads=2" cray-mpich 4 "$TESTS/fakes/report" x
  assert_status 0 "$STATUS"
  assert_eq 4 "$(grep -c '^REPORT.*omp=2 .*args=\[x\]' <<<"$OUT")" "four ranks with OMP_NUM_THREADS=2"
  local log; log=$(cat "$TW/cwd/mpibind.4242.log")
  assert_contains "$log" "rank: 0, cores: 0-1"
  assert_contains "$log" "rank: 3, cores: 66-67"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
