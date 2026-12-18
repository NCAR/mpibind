# C. mpibind command construction: the exact mpiexec argv (record mode)

test_c1_cray_mpich_with_ompthreads () {
  mpibind_run "2:ncpus=128:mpiprocs=4:ompthreads=8" cray-mpich 8 ./app
  assert_eq "-n 8 -ppn 4 --cpu-bind none -env OMP_NUM_THREADS=8 D/cpu_bind ./app" "$ARGS"
}
test_c1_cray_mpich_without_ompthreads () {
  mpibind_run "1:ncpus=128:mpiprocs=128" cray-mpich 128 ./app
  assert_eq "-n 128 -ppn 128 --cpu-bind none -env OMP_NUM_THREADS=1 D/cpu_bind ./app" "$ARGS"
}
test_c1_openmpi () {
  mpibind_run "2:ncpus=128:mpiprocs=4:ompthreads=8" openmpi 8 ./app
  assert_eq "-np 8 --map-by ppr:4:node --bind-to none --oversubscribe -x OMP_NUM_THREADS=8 -x TMPDIR D/cpu_bind ./app" "$ARGS"
}
test_c1_intel_mpi () {
  mpibind_run "2:ncpus=128:mpiprocs=4:ompthreads=8" intel-mpi 8 ./app
  assert_eq "-n 8 -ppn 4 -genvall -genv I_MPI_PIN=no -genv OMP_NUM_THREADS=8 D/cpu_bind ./app" "$ARGS"
}

test_c2_ngpus_selects_bind_script () {
  mpibind_run "1:ncpus=64:mpiprocs=4:ngpus=0" cray-mpich 4 ./app
  assert_contains "$ARGS" "D/cpu_bind ./app" "ngpus=0"
  mpibind_run "1:ncpus=64:mpiprocs=4:ngpus=4" cray-mpich 4 ./app
  assert_contains "$ARGS" "D/gpu_bind ./app" "ngpus=4"
}

test_c3_mpmd_keeps_pbs_order () {
  local i sel="" want=""
  for i in $(seq 1 12); do sel+="${sel:++}1:ncpus=16:mpiprocs=$i"; want+="$i "; done
  mpibind_run "$sel" cray-mpich 78 ./app
  local got; got=$(sed "s/\[-n\]\[\([0-9]*\)\]/\1 /g; s/\[[^]]*\]//g" <<<"$ARGV")
  assert_eq "$want" "$got"
  assert_eq 11 "$(grep -o '\[:\]' <<<"$ARGV" | wc -l)" "segment separators"
}

test_c4_label_and_line_buffer () {
  mpibind_run "1:ncpus=4:mpiprocs=2" cray-mpich 2 --label --line-buffer -- ./app
  assert_eq "--label --line-buffer -n 2 -ppn 2 --cpu-bind none -env OMP_NUM_THREADS=1 D/cpu_bind ./app" "$ARGS"
  mpibind_run "1:ncpus=4:mpiprocs=2" openmpi 2 --label --line-buffer -- ./app
  assert_contains "$ARGS" "--output=tag --stream-buffering=1 -np 2 "
  mpibind_run "1:ncpus=4:mpiprocs=2" intel-mpi 2 --label --line-buffer -- ./app
  assert_contains "$ARGS" "--prepend-rank -n 2 "
}

test_c5_pass_flags_split_on_commas () {
  mpibind_run "1:ncpus=4:mpiprocs=2" cray-mpich 2 --pass-flags=--verbose,--envall -- ./app
  assert_eq "--verbose --envall -n 2 -ppn 2 --cpu-bind none -env OMP_NUM_THREADS=1 D/cpu_bind ./app" "$ARGS"
}

test_c6_ddt_and_map_prefix () {
  export FAKE_HELPER_LOG=$TW/helper
  mpibind_run "1:ncpus=64:mpiprocs=4:ngpus=4" cray-mpich 4 --ddt-connect -- ./app
  assert_status 0 "$STATUS"
  assert_contains "$(cat "$TW/helper")" "ddt --connect mpiexec -n 4"
  assert_eq "CUDA_DEBUGGER_SOFTWARE_PREEMPTION=1" "$(cat "$TW/env")" "GPU job under ddt"
  mpibind_run "1:ncpus=64:mpiprocs=4" cray-mpich 4 --map-profile -- ./app
  assert_contains "$(tail -1 "$TW/helper")" "map --profile mpiexec -n 4"
  assert_eq "CUDA_DEBUGGER_SOFTWARE_PREEMPTION=unset" "$(cat "$TW/env")" "CPU job under map"
}

test_c7_casper_openmpi_mca_flags () {
  FAKE_HOST=casper25 mpibind_run "1:ncpus=4:mpiprocs=2" openmpi 2 ./app
  assert_contains "$ARGS" "--mca pml ucx --mca pml_ucx_async_progress 0 --mca coll ^ucc -np 2 "
  FAKE_HOST=crhtc56 mpibind_run "1:ncpus=4:mpiprocs=2" openmpi 2 ./app
  assert_contains "$ARGS" "--mca pml ucx"
  FAKE_HOST=casper25 mpibind_run "1:ncpus=4:mpiprocs=2" cray-mpich 2 ./app
  assert_not_contains "$ARGS" "--mca" "cray-mpich on Casper"
  mpibind_run "1:ncpus=4:mpiprocs=2" openmpi 2 ./app
  assert_not_contains "$ARGS" "--mca" "Open MPI on Derecho"
}

test_c8_select_as_pbs_rewrites_it () {
  # PBS_SELECT as seen inside real jobs (fixtures/*/capture-meta.txt), with mpiprocs
  # added: PBS appends ompthreads, Qlist, os and on Derecho CPU nodes ngpus=0
  mpibind_run "1:ncpus=128:mem=235gb:mpiprocs=128:ompthreads=1:Qlist=cpu:ngpus=0" cray-mpich 128 ./app
  assert_eq "-n 128 -ppn 128 --cpu-bind none -env OMP_NUM_THREADS=1 D/cpu_bind ./app" "$ARGS" "derecho cpu"
  mpibind_run "1:ncpus=64:mem=487gb:ngpus=4:mpiprocs=4:ompthreads=1:Qlist=a100" cray-mpich 4 ./app
  assert_eq "-n 4 -ppn 4 --cpu-bind none -env OMP_NUM_THREADS=1 D/gpu_bind ./app" "$ARGS" "derecho gpu"
  mpibind_run "1:ncpus=36:mem=300gb:ngpus=8:gpu_type=v100_8way:mpiprocs=8:ompthreads=1:Qlist=nvgpu:os=opensuse15" openmpi 8 ./app
  assert_eq "-np 8 --map-by ppr:8:node --bind-to none --oversubscribe -x OMP_NUM_THREADS=1 -x TMPDIR D/gpu_bind ./app" "$ARGS" "casper v100"
}

# C9: chunk parsing (plan Step 5): exact keys, defaults, numbers, malformed chunks
test_c9_keys_match_exactly () {
  # a key that only contains "ngpus" or "mpiprocs" must not be read as them
  mpibind_run "1:ncpus=4:mpiprocs=2:xngpus=4:ompthreads=2:my_mpiprocs=7" cray-mpich 2 ./app
  assert_eq "-n 2 -ppn 2 --cpu-bind none -env OMP_NUM_THREADS=2 D/cpu_bind ./app" "$ARGS"
}
test_c9_leading_zeros_are_decimal () {
  mpibind_run "01:ncpus=128:mpiprocs=08:ompthreads=09" cray-mpich 8 ./app
  assert_status 0 "$STATUS"
  assert_eq "-n 8 -ppn 8 --cpu-bind none -env OMP_NUM_THREADS=9 D/cpu_bind ./app" "$ARGS"
}
test_c9_bad_numbers_and_empty_chunks_are_errors () {
  local sel
  for sel in "1:ncpus=4:mpiprocs=two" "1:ncpus=4:mpiprocs=2:ompthreads=x" "1:mpiprocs=2:ngpus=all" \
             "1:ncpus=4:mpiprocs=2+" "1:ncpus=4:mpiprocs=2++1:ncpus=4:mpiprocs=2" "+1:ncpus=4:mpiprocs=2"; do
    mpibind_run "$sel" cray-mpich 2 ./app
    assert_status 1 "$STATUS" "$sel"
    assert_eq "<mpiexec not run>" "$ARGV" "$sel"
    assert_contains "$OUT" "mpibind: error:" "$sel"
  done
}
test_c9_chunks_split_without_awk () {
  # M10: the order came from awk's unspecified for-in order; splitting is now in bash
  mkdir -p "$TW/noawk"; printf '#!/bin/sh\necho "awk called" >&2; exit 1\n' > "$TW/noawk/awk"; chmod +x "$TW/noawk/awk"
  PATH=$TW/noawk:$PATH mpibind_run "1:ncpus=4:mpiprocs=1+1:ncpus=4:mpiprocs=2+1:ncpus=4:mpiprocs=3" cray-mpich 6 ./app
  assert_not_contains "$OUT" "awk called"
  assert_eq "1 2 3 " "$(sed "s/\[-n\]\[\([0-9]*\)\]/\1 /g; s/\[[^]]*\]//g" <<<"$ARGV")"
}
test_c10_slingshot_rank_limit () {
  # decided 2026-12-17: Slingshot-11 has NIC resources for at most 254 ranks per node
  mpibind_run "1:ncpus=128:mpiprocs=254" cray-mpich 254 ./app
  assert_status 0 "$STATUS" "254 ranks"
  mpibind_run "1:ncpus=128:mpiprocs=255" cray-mpich 255 ./app
  assert_status 1 "$STATUS" "255 ranks"
  assert_eq "<mpiexec not run>" "$ARGV"
  assert_contains "$OUT" "254 ranks per node that Derecho's Slingshot-11 network supports"
  mpibind_run "1:ncpus=4:mpiprocs=2+1:ncpus=128:mpiprocs=256" cray-mpich 258 ./app
  assert_status 1 "$STATUS" "MPMD chunk"
  # Casper is not on Slingshot
  FAKE_HOST=casper44 mpibind_run "1:ncpus=128:mpiprocs=256" openmpi 256 ./app
  assert_status 0 "$STATUS" "Casper"
}
test_c11_gpu_type_cross_check () {
  # the vendor comes from the node; a gpu_type for the other vendor only warns
  use_fixture casper-mi300a
  mpibind_run "1:ncpus=192:mpiprocs=4:ngpus=4:gpu_type=mi300a" openmpi 4 ./app
  assert_not_contains "$OUT" "warning" "matching vendor"
  mpibind_run "1:ncpus=36:mpiprocs=4:ngpus=4:gpu_type=v100_4way" openmpi 4 ./app
  assert_status 0 "$STATUS"
  assert_contains "$OUT" "asks for gpu_type=v100_4way (nvidia GPUs), but this node has amd GPUs; binding for amd"
  mpibind_run "1:ncpus=36:mpiprocs=4:ngpus=4:gpu_type=gp100" openmpi 4 ./app
  assert_contains "$OUT" "gpu_type=gp100 (nvidia GPUs)" "gp100 is NVIDIA"
  use_fixture derecho-gpu
  mpibind_run "1:ncpus=64:mpiprocs=4:ngpus=4:gpu_type=a100" cray-mpich 4 ./app
  assert_not_contains "$OUT" "warning" "Derecho a100"
  mpibind_run "1:ncpus=192:mpiprocs=4:ngpus=4:gpu_type=mi300a,mi300a_4way" cray-mpich 4 ./app
  assert_contains "$OUT" "(amd GPUs), but this node has nvidia GPUs"
  mpibind_run "1:ncpus=4:mpiprocs=2+1:ncpus=64:mpiprocs=4:ngpus=4:gpu_type=mi300a" cray-mpich 6 ./app
  assert_not_contains "$OUT" "warning" "GPU chunk is not on this node"
}
