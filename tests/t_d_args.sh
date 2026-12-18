# D. Argument fidelity: what the application receives
SEL="1:ncpus=4:mpiprocs=2"

test_d0_simple_args_reach_app () {
  mpibind_run "$SEL" cray-mpich 2 ./app x -y 3
  assert_contains "$ARGV" "[D/cpu_bind][./app][x][-y][3]"
}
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
test_d5_cpu_bind_quotes_args () {
  use_fixture derecho-cpu; export enable_logs=0
  local out; out=$(bind_one cpu_bind cray-mpich 0 1 "a b" "")
  assert_contains "$out" "args=[a b][]"
}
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
test_d8_args_reach_the_app_end_to_end () {
  # mpibind -> fake mpiexec (spawn) -> cpu_bind / gpu_bind -> fake numactl -> app
  touch "$TW/cwd/zz1"
  use_fixture derecho-cpu
  FAKE_MPI_MODE=spawn mpibind_run "$SEL" cray-mpich 2 "$TESTS/fakes/report" "two words" "" 'zz*' --
  assert_status 0 "$STATUS"
  assert_eq 2 "$(grep -c '^REPORT.*args=\[two words\]\[\]\[zz\*\]\[--\]$' <<<"$OUT")" "cpu: both ranks"
  use_fixture derecho-gpu
  FAKE_MPI_MODE=spawn mpibind_run "1:ncpus=64:mpiprocs=2:ngpus=4" cray-mpich 2 --label -- "$TESTS/fakes/report" "a  b"
  assert_eq 2 "$(grep -c '^REPORT.*args=\[a  b\]$' <<<"$OUT")" "gpu: both ranks"
}
test_d9_pass_flags_split_as_before_without_globbing () {
  touch "$TW/cwd/zz1"
  mpibind_run "$SEL" cray-mpich 2 "--pass-flags=-x FOO,--bar,zz*" -- ./app
  assert_contains "$ARGV" "[-x][FOO][--bar][zz*][-n]"
}
test_d10_leading_double_dash_makes_everything_the_program () {
  mpibind_run "$SEL" cray-mpich 2 -- -weird "x y"
  assert_contains "$ARGV" "[D/cpu_bind][-weird][x y]"
}
test_d11_untranslated_option_adds_no_empty_argument () {
  mpibind_run "$SEL" intel-mpi 2 --line-buffer -- ./app
  assert_not_contains "$ARGV" "[]"
}
test_d12_mpmd_segments_get_the_same_args () {
  mpibind_run "1:ncpus=4:mpiprocs=2+1:ncpus=4:mpiprocs=2" cray-mpich 4 ./app "a b"
  assert_eq 2 "$(grep -o '\[./app\]\[a b\]' <<<"$ARGV" | wc -l)" "both segments"
  assert_contains "$ARGV" "[a b][:][-n]"
}
test_d13_log_quotes_args_that_need_it () {
  mpibind_run "$SEL" cray-mpich 2 ./app "two words"
  assert_contains "$(sed "s#$ROOT#D#g" "$TW/cwd/mpibind.4242.log")" 'D/cpu_bind ./app two\ words'
}
