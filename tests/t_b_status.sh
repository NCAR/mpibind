# B. mpibind exit status and cleanup
CPU1="1:ncpus=4:mpiprocs=2"

# B1: the PR #11 cases
test_b1_logs_on_success () {
  mpibind_run "$CPU1" cray-mpich 2 ./app
  assert_status 0 "$STATUS"
  [ -f "$TW/cwd/mpibind.4242.log" ] || fail "no report written"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
test_b1_logs_on_app_fails () {
  FAKE_MPI_STATUS=3 mpibind_run "$CPU1" cray-mpich 2 ./app
  assert_status 3 "$STATUS"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
test_b1_logs_off_success () {
  mpibind_run "$CPU1" cray-mpich 32001 ./app
  assert_status 0 "$STATUS"
  [ ! -f "$TW/cwd/mpibind.4242.log" ] || fail "report written with logging off"
}
test_b1_logs_off_app_fails () {
  FAKE_MPI_STATUS=3 mpibind_run "$CPU1" cray-mpich 32001 ./app
  assert_status 3 "$STATUS"
}
test_b1_fails_before_any_rank_report () {
  FAKE_MPI_STATUS=7 mpibind_run "$CPU1" cray-mpich 2 ./app
  assert_status 7 "$STATUS"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
test_b1_report_dir_read_only () {
  chmod 555 "$TW/cwd"
  FAKE_RANKINFO=1 mpibind_run "$CPU1" cray-mpich 2 ./app
  chmod 755 "$TW/cwd"
  assert_status 0 "$STATUS" "a report-write failure changed a successful status"
}

# B2: a signal during the launch
xfail test_b2_sigterm_cleans_up "M6: no trap, the temporary directory leaks"
test_b2_sigterm_cleans_up () {
  seq 2 > "$TW/nodefile"
  cat > "$TW/slow-mpiexec" <<'EOS'
#!/bin/bash
echo $$ > "$TW/mpiexec.pid"
exec sleep 30
EOS
  mkdir -p "$TW/bin"; mv "$TW/slow-mpiexec" "$TW/bin/mpiexec"; chmod +x "$TW/bin/mpiexec"
  PATH=$TW/bin:$PATH PBS_NODEFILE=$TW/nodefile PBS_SELECT=$CPU1 PBS_JOBID=1.x \
    LMOD_FAMILY_MPI=cray-mpich "$ROOT/mpibind" ./app >/dev/null 2>&1 &
  local pid=$! i
  for i in $(seq 50); do [ "$(tmpdirs_left)" -gt 0 ] && break; sleep 0.1; done
  sleep 0.3; kill -TERM $pid; wait $pid; local st=$?
  kill "$(cat "$TW/mpiexec.pid")" 2>/dev/null
  assert_status 143 "$st"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}

# B3: early exits leave no temporary directory
xfail test_b3_help_no_tmpdir "M6: tmpdir created before option parsing, never removed"
test_b3_help_no_tmpdir () {
  mpibind_run "$CPU1" cray-mpich 2 --help
  assert_status 0 "$STATUS"
  assert_contains "$OUT" "Supported options"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
xfail test_b3_bad_option_no_tmpdir "M6: tmpdir created before option parsing, never removed"
test_b3_bad_option_no_tmpdir () {
  mpibind_run "$CPU1" cray-mpich 2 --bogus -- ./app
  assert_ne 0 "$STATUS"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
xfail test_b3_bad_mpi_no_tmpdir "M2/M6: unsupported MPI still launches and leaks the tmpdir"
test_b3_bad_mpi_no_tmpdir () {
  mpibind_run "$CPU1" mvapich 2 ./app
  assert_ne 0 "$STATUS"
  assert_eq 0 "$(tmpdirs_left)" "temporary directory left behind"
}
