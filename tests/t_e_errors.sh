# E. Error paths
SEL="1:ncpus=4:mpiprocs=2"

test_e1_unset_mpi_family () {
  mpibind_run "$SEL" "" 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
  assert_not_contains "$OUT" "unary operator"
}
test_e1_unsupported_mpi_family () {
  mpibind_run "$SEL" mvapich 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
  assert_contains "$OUT" "openmpi" "the error should name every supported family"
}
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
test_e3_pbs_select_unset () {
  mpibind_run "" cray-mpich 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
}
test_e3_chunk_without_mpiprocs () {
  # defaults to one rank per node (decided 2026-12-17), so that rank is still bound
  mpibind_run "2:ncpus=4" cray-mpich 2 ./app
  assert_status 0 "$STATUS"
  assert_eq "-n 2 -ppn 1 --cpu-bind none -env OMP_NUM_THREADS=1 D/cpu_bind ./app" "$ARGS"
  assert_not_contains "$OUT" "syntax error"
  mpibind_run "1:ncpus=4:mpiprocs=2+1:ncpus=64:ngpus=4" cray-mpich 3 ./app
  assert_contains "$ARGS" ": -n 1 -ppn 1 --cpu-bind none -env OMP_NUM_THREADS=1 D/gpu_bind ./app" "MPMD"
}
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

# E8: Step 3 behaviour. Errors go to stderr with a non-zero status, and nothing launches.
mpibind_split () {   # like mpibind_run, but keeps stdout ($SOUT) and stderr ($SERR) apart
  local select=$1 mpi=$2; shift 2
  seq 2 > "$TW/nodefile"; rm -f "$TW/argv"
  (cd "$TW/cwd" && FAKE_ARGV_LOG=$TW/argv PBS_NODEFILE=$TW/nodefile PBS_SELECT=$select \
     PBS_JOBID=4242.desched1 LMOD_FAMILY_MPI=$mpi "$ROOT/mpibind" "$@" >"$TW/so" 2>"$TW/se")
  STATUS=$?; SOUT=$(cat "$TW/so"); SERR=$(cat "$TW/se")
}
test_e8_errors_on_stderr () {
  mpibind_split "$SEL" cray-mpich --bogus -- ./app
  assert_status 2 "$STATUS" "unrecognized option"
  assert_eq "" "$SOUT" "stdout"
  assert_contains "$SERR" "unrecognized option: --bogus"
  mpibind_split "$SEL" mvapich ./app
  assert_status 1 "$STATUS" "unsupported MPI"
  assert_eq "" "$SOUT" "stdout"
  assert_contains "$SERR" "cray-mpich, openmpi and intel-mpi"
  mpibind_split "ncpus=4:mpiprocs=2" cray-mpich ./app
  assert_status 1 "$STATUS" "chunk without a node count"
  assert_contains "$SERR" "'ncpus=4:mpiprocs=2' does not start with a node count"
  [ ! -f "$TW/argv" ] || fail "mpiexec ran"
}
test_e8_no_program_is_a_usage_error () {
  mpibind_split "$SEL" cray-mpich
  assert_status 2 "$STATUS" "no arguments"
  assert_contains "$SERR" "no program to run"
  assert_contains "$SERR" "Supported options"
  mpibind_split "$SEL" cray-mpich --label --
  assert_status 2 "$STATUS" "options and -- but no program"
  [ ! -f "$TW/argv" ] || fail "mpiexec ran"
}
test_e8_help_outside_a_job () {
  OUT=$(env -u PBS_NODEFILE -u PBS_SELECT -u LMOD_FAMILY_MPI "$ROOT/mpibind" --help 2>/dev/null); STATUS=$?
  assert_status 0 "$STATUS"
  assert_contains "$OUT" "Supported options"
}
test_e8_bad_chunk_in_mpmd_stops_launch () {
  mpibind_run "1:ncpus=4:mpiprocs=2+1:ncpus=4:mpiprocs=x" cray-mpich 2 ./app
  assert_status 1 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
test_e9_second_report_in_a_job_is_kept () {
  FAKE_RANKINFO=1 mpibind_run "$SEL" cray-mpich 2 ./app
  FAKE_RANKINFO=1 mpibind_run "$SEL" cray-mpich 2 ./app
  [ -f "$TW/cwd/mpibind.4242.log" ] || fail "first report missing"
  [ -f "$TW/cwd/mpibind.4242.2.log" ] || fail "second report missing"
}
test_e9_report_fallback_is_announced () {
  chmod 555 "$TW/cwd"
  FAKE_RANKINFO=1 mpibind_run "$SEL" cray-mpich 2 ./app
  chmod 755 "$TW/cwd"
  assert_status 0 "$STATUS"
  assert_contains "$OUT" "it is in $TMPDIR/mpibind.4242.log"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
test_e9_unwritable_tmpdir_warns () {
  chmod 555 "$TMPDIR"
  mpibind_run "$SEL" cray-mpich 2 ./app
  chmod 755 "$TMPDIR"
  assert_status 0 "$STATUS"
  assert_contains "$OUT" "running without the binding report"
  [ ! -f "$TW/cwd/mpibind.4242.log" ] || fail "report written with logging off"
}
