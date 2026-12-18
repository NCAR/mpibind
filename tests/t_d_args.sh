# D. Argument fidelity: what the application receives
SEL="1:ncpus=4:mpiprocs=2"

test_d0_simple_args_reach_app () {
  mpibind_run "$SEL" cray-mpich 2 ./app x -y 3
  assert_contains "$ARGV" "[D/cpu_bind][./app][x][-y][3]"
}
xfail test_d1_spaces_globs_empty_args "M3: arguments joined with \$* and run unquoted"
test_d1_spaces_globs_empty_args () {
  touch "$TW/cwd/zz1" "$TW/cwd/zz2"
  mpibind_run "$SEL" cray-mpich 2 ./app "two words" 'zz*' ""
  assert_contains "$ARGV" "[./app][two words][zz*][]"
}
test_d2_app_args_with_double_dash () {
  mpibind_run "$SEL" cray-mpich 2 --label -- ./app -- foo bar
  assert_contains "$ARGV" "[./app][--][foo][bar]"
}
test_d3_leading_double_dash () {
  mpibind_run "$SEL" cray-mpich 2 -- ./app
  assert_status 0 "$STATUS"
  assert_contains "$ARGV" "[D/cpu_bind][./app]"
}
test_d4_no_program () {
  mpibind_run "$SEL" cray-mpich 2
  assert_ne 0 "$STATUS"
  assert_eq "<mpiexec not run>" "$ARGV"
}
xfail test_d5_cpu_bind_quotes_args "C6: exec numactl ... \$* splits arguments"
test_d5_cpu_bind_quotes_args () {
  use_fixture derecho-cpu; export enable_logs=0
  local out; out=$(bind_one cpu_bind cray-mpich 0 1 "a b" "")
  assert_contains "$out" "args=[a b][]"
}
xfail test_d6_gpu_bind_quotes_args "G8: exec numactl ... \$* splits arguments"
test_d6_gpu_bind_quotes_args () {
  use_fixture derecho-gpu; export enable_logs=0
  local out; out=$(bind_one gpu_bind cray-mpich 0 1 "a b" "")
  assert_contains "$out" "args=[a b][]"
}
test_d7_trailing_double_dash_does_not_hang () {
  # the old " -- " splitter looped forever when the arguments ended in " --"
  mpibind_run "$SEL" cray-mpich 2 --label -- ./app --
  assert_status 0 "$STATUS"
  assert_contains "$ARGV" "[D/cpu_bind][./app][--]"
}
