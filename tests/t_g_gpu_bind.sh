# G. gpu_bind mapping. Each line of bind_all output is "<rank> <cpus> <gpu>".
# Fixture layout (tests/fixtures/make-synthetic.py):
#   derecho-gpu:   1 socket x 64 cores, NUMA n = cores 16n..16n+15, GPU g on NUMA 3-g
#   casper-v100-4: 2 x 18 cores, GPUs 0,1 on NUMA 0 (cores 0-17), GPUs 2,3 on NUMA 1 (18-35)
#   casper-v100-8: as above, GPUs 0-3 on NUMA 0, GPUs 4-7 on NUMA 1
#   interleaved:   2 x 8 cores, GPUs 0,2 on NUMA 0 and GPUs 1,3 on NUMA 1
export enable_logs=0

overlap () { awk '{print $2}' <<<"$1" | while read -r c; do expand_cpus "$c" | tr ' ' '\n'; done | sort -n | uniq -d | paste -sd' '; }
flat () { paste -sd';' <<<"$1"; }

test_g1_derecho_exclusive_4_ranks () {
  use_fixture derecho-gpu
  assert_eq "0 48 0;1 32 1;2 16 2;3 0 3" "$(flat "$(bind_all gpu_bind cray-mpich 4)")"
}
test_g1_derecho_exclusive_8_ranks () {
  use_fixture derecho-gpu
  assert_eq "0 48 0;1 49 0;2 32 1;3 33 1;4 16 2;5 17 2;6 0 3;7 1 3" "$(flat "$(bind_all gpu_bind cray-mpich 8)")"
}
test_g2_casper_v100_4 () {
  use_fixture casper-v100-4
  assert_eq "0 0 0;1 1 1;2 18 2;3 19 3" "$(flat "$(bind_all gpu_bind openmpi 4)")"
}
test_g2_casper_v100_8 () {
  use_fixture casper-v100-8
  assert_eq "0 0 0;1 1 1;2 2 2;3 3 3;4 18 4;5 19 5;6 20 6;7 21 7" "$(flat "$(bind_all gpu_bind openmpi 8)")"
}
xfail test_g2_numa_shared_by_non_adjacent_gpus "G9: core index lrank % nnode_nranks collides"
test_g2_numa_shared_by_non_adjacent_gpus () {
  use_fixture interleaved
  local out; out=$(bind_all gpu_bind cray-mpich 4)
  assert_eq "" "$(overlap "$out")" "ranks share cores"
}
test_g3_shared_gpu_and_core_subset () {
  # real capture: 4 cores and 2 of 4 GPUs, both on NUMA 1; nvidia-smi calls them 0 and 1
  use_fixture casper-v100-4-shared
  assert_eq "0 18 0;1 19 1" "$(flat "$(bind_all gpu_bind openmpi 2)")"
  # whole-node GPUs 1 and 2 (NUMA 2 and 1) with cores on NUMA 1
  use_fixture derecho-gpu; export FAKE_PHYSCPUBIND="16 17 18 19" FAKE_GPUS="1 2"
  assert_eq "0 16 0;1 17 1" "$(flat "$(bind_all gpu_bind cray-mpich 2)")" "derecho subset"
}
test_g4_mps_ranks_packed_floor_ceil () {
  use_fixture derecho-gpu
  local out; out=$(bind_all gpu_bind cray-mpich 6)
  assert_eq "0 0 1 1 2 3" "$(awk '{print $3}' <<<"$out" | paste -sd' ')" "GPU per rank"
  assert_eq "" "$(overlap "$out")" "ranks share cores"
}
xfail test_g5_threads_get_one_core_each "G2: each rank gets exactly one core"
test_g5_threads_get_one_core_each () {
  use_fixture derecho-gpu; export OMP_NUM_THREADS=4
  local out c; out=$(bind_all gpu_bind cray-mpich 4)
  for c in $(awk '{print $2}' <<<"$out"); do
    assert_eq 4 "$(expand_cpus "$c" | wc -w)" "cores for 4 threads ($c)"
  done
}
xfail test_g6_missing_affinity "G4: division by zero, then numactl -C \"\""
test_g6_missing_affinity () {
  use_fixture derecho-gpu; export FAKE_NO_TOPO=1 FAKE_BIND_LOG=$TW/binds
  bind_all gpu_bind cray-mpich 4 >/dev/null
  if grep -q 'cpus=$' "$TW/binds" 2>/dev/null; then fail "a rank was bound to an empty CPU list"; fi
}
xfail test_g7_user_gpu_support_setting_kept "G1: MPICH_GPU_SUPPORT_ENABLED forced to 1"
test_g7_user_gpu_support_setting_kept () {
  use_fixture derecho-gpu
  local out; out=$(MPICH_GPU_SUPPORT_ENABLED=0 bind_one gpu_bind cray-mpich 0 1)
  assert_contains "$out" "gpu_support=0"
}
test_g7_gpu_support_default_on () {
  use_fixture derecho-gpu
  assert_contains "$(bind_one gpu_bind cray-mpich 0 1)" "gpu_support=1"
}
test_g8_cuda_visible_devices_is_index () {
  # current scheme: the nvidia-smi index (plan decision 3 may change this to the UUID)
  use_fixture derecho-gpu
  assert_contains "$(bind_one gpu_bind cray-mpich 3 4)" "cvd=3"
}
test_g9_report_matches_binding () {
  use_fixture derecho-gpu; export enable_logs=1 tmp_logdir=$TW/logs; mkdir -p "$tmp_logdir"
  local out r cpu gpu
  out=$(bind_all gpu_bind cray-mpich 8)
  for r in $(seq 0 7); do
    read -r _ cpu gpu <<<"$(awk -v r=$r '$1==r' <<<"$out")"
    assert_eq "rank: $r, cores: $cpu, CUDA DEVICE: $gpu, UUID: $(sed -n "s/^GPU $gpu: .*UUID: \(.*\))/\1/p" "$FAKE_HW/nvidia-smi_L.out")" \
      "$(cat "$tmp_logdir/rankinfo.$r")" "rank $r"
  done
}
xfail test_g10_nvidia_smi_calls_bounded "G5: lsize+3 nvidia-smi calls per rank"
test_g10_nvidia_smi_calls_bounded () {
  use_fixture derecho-gpu; export FAKE_SMI_LOG=$TW/smi
  bind_one gpu_bind cray-mpich 0 64 >/dev/null
  local n; n=$(wc -l < "$TW/smi")
  [ "$n" -le 4 ] || fail "$n nvidia-smi calls for one rank of 64"
}
test_g11_casper_openmpi_ucx_tls () {
  use_fixture casper-v100-4
  assert_contains "$(FAKE_HOST=casper25 bind_one gpu_bind openmpi 0 1)" "ucx_tls=dc_x,self,sm,cuda"
  assert_contains "$(FAKE_HOST=casper25 UCX_TLS=rc,sm bind_one gpu_bind openmpi 0 1)" "ucx_tls=rc,sm" "user value"
  assert_contains "$(bind_one gpu_bind openmpi 0 1)" "ucx_tls=unset" "Derecho host"
  assert_contains "$(FAKE_HOST=casper25 bind_one gpu_bind cray-mpich 0 1)" "ucx_tls=unset" "cray-mpich"
}
xfail test_g12_oversubscribed_shared "G6: ranks wrap onto the same core silently"
test_g12_oversubscribed_shared () {
  use_fixture derecho-gpu; export FAKE_PHYSCPUBIND="16 17" FAKE_GPUS="0 1"
  local out st; out=$(bind_all gpu_bind cray-mpich 3); st=$?
  # policy undecided (plan decision 1): either fail, or never share a core
  [ $st -ne 0 ] || assert_eq "" "$(overlap "$out")" "ranks share cores"
}
test_g13_intel_mpi_rejected () {
  use_fixture derecho-gpu
  local out; out=$(bind_one gpu_bind intel-mpi 0 1 2>&1); local st=$?
  assert_status 2 "$st"
  assert_contains "$out" "requires cray-mpich or openmpi"
}
