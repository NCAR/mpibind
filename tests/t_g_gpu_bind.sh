# G. gpu_bind mapping. Each line of bind_all output is "<rank> <cpus> <gpu>".
# Fixture layout (real captures except interleaved):
#   derecho-gpu:   1 socket x 64 cores, NUMA n = cores 16n..16n+15, GPU g on NUMA 3-g
#   casper-v100-4: 2 x 18 cores, GPUs 0,1 on NUMA 0 (cores 0-17), GPUs 2,3 on NUMA 1 (18-35)
#   casper-v100-8: as above, GPUs 0-3 on NUMA 0, GPUs 4-7 on NUMA 1
#   interleaved:   2 x 8 cores, GPUs 0,2 on NUMA 0 and GPUs 1,3 on NUMA 1
#   casper-mi300a: 4 x 24 cores (AMD MI300A APUs), NUMA n = cores 24n..24n+23, GPU g on NUMA g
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
  use_fixture derecho-gpu; export FAKE_PHYSCPUBIND="16 17 18 19"; share_gpus "1 2"
  assert_eq "0 16 0;1 17 1" "$(flat "$(bind_all gpu_bind cray-mpich 2)")" "derecho subset"
}
test_g4_mps_ranks_packed_floor_ceil () {
  use_fixture derecho-gpu
  local out; out=$(bind_all gpu_bind cray-mpich 6)
  assert_eq "0 0 1 1 2 3" "$(awk '{print $3}' <<<"$out" | paste -sd' ')" "GPU per rank"
  assert_eq "" "$(overlap "$out")" "ranks share cores"
}
test_g5_threads_get_one_core_each () {
  use_fixture derecho-gpu; export OMP_NUM_THREADS=4
  local out c; out=$(bind_all gpu_bind cray-mpich 4)
  for c in $(awk '{print $2}' <<<"$out"); do
    assert_eq 4 "$(expand_cpus "$c" | wc -w)" "cores for 4 threads ($c)"
  done
}
# copy the fixture's sysfs PCI tree into $TW and set every GPU's numa_node to $1
pci_numa () {
  cp -r "$FAKE_HW/pci_devices" "$TW/pci"; export MPIBIND_TEST_PCI_DIR=$TW/pci
  local f; for f in "$TW"/pci/*/numa_node; do echo "$1" > "$f"; done
}
test_g6_missing_affinity () {
  # G4: no NUMA node for the GPUs (-1 in sysfs): contiguous cores, and the first rank says so
  use_fixture derecho-gpu; pci_numa -1
  assert_eq "0 0 0;1 1 1;2 2 2;3 3 3" "$(flat "$(bind_all gpu_bind cray-mpich 4)")"
  assert_contains "$(bind_one gpu_bind cray-mpich 0 4 2>&1 >/dev/null)" \
    "sysfs reports no NUMA node for GPU 0; ranks are bound to contiguous cores in the order of the cpuset instead"
  assert_eq "" "$(bind_one gpu_bind cray-mpich 1 4 2>&1 >/dev/null)" "only the first rank warns"
}
test_g6_no_numa_on_a_one_numa_cpuset_is_fine () {
  # -1 is harmless when every core the job has is on one NUMA node
  use_fixture derecho-gpu; pci_numa -1; export FAKE_PHYSCPUBIND="16 17 18 19"; share_gpus "1 2"
  assert_eq "0 16 0;1 17 1" "$(flat "$(bind_all gpu_bind cray-mpich 2)")"
  assert_eq "" "$(bind_one gpu_bind cray-mpich 0 2 2>&1 >/dev/null | grep -v 'shared node usage')"
}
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
  # plan decision 3: the nvidia-smi index, with CUDA numbering GPUs in PCI order too
  use_fixture derecho-gpu
  assert_contains "$(bind_one gpu_bind cray-mpich 3 4)" "cvd=3 "
  assert_contains "$(bind_one gpu_bind cray-mpich 3 4)" "order=PCI_BUS_ID "
  assert_contains "$(CUDA_DEVICE_ORDER=FASTEST_FIRST bind_one gpu_bind cray-mpich 3 4)" "order=FASTEST_FIRST " "user value"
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
test_g10_nvidia_smi_calls_bounded () {
  # simultaneous calls queue in the driver, so only the first rank on a node makes one
  use_fixture derecho-gpu; export FAKE_SMI_LOG=$TW/smi; : > "$TW/smi"
  bind_one gpu_bind cray-mpich 0 64 >/dev/null 2>&1
  assert_eq 1 "$(wc -l < "$TW/smi")" "nvidia-smi calls for the first rank of 64"
  bind_one gpu_bind cray-mpich 1 64 >/dev/null 2>&1
  bind_one gpu_bind cray-mpich 63 64 >/dev/null 2>&1
  assert_eq 1 "$(wc -l < "$TW/smi")" "nvidia-smi calls after two more ranks"
}
test_g11_casper_openmpi_ucx_tls () {
  use_fixture casper-v100-4
  assert_contains "$(FAKE_HOST=casper25 bind_one gpu_bind openmpi 0 1)" "ucx_tls=dc_x,self,sm,cuda"
  assert_contains "$(FAKE_HOST=casper25 UCX_TLS=rc,sm bind_one gpu_bind openmpi 0 1)" "ucx_tls=rc,sm" "user value"
  assert_contains "$(bind_one gpu_bind openmpi 0 1)" "ucx_tls=unset" "Derecho host"
  assert_contains "$(FAKE_HOST=casper25 bind_one gpu_bind cray-mpich 0 1)" "ucx_tls=unset" "cray-mpich"
}
test_g12_oversubscribed_shared () {
  # decision 1: more ranks x threads than cores: unbound, GPUs still assigned
  use_fixture derecho-gpu; export FAKE_PHYSCPUBIND="16 17"; share_gpus "0 1"
  assert_unbound gpu_bind 3
  assert_eq "0 0 1" "$(bind_all gpu_bind cray-mpich 3 | awk '{print $NF}' | paste -sd' ')" "GPUs"
}
test_g13_intel_mpi_rejected () {
  use_fixture derecho-gpu
  local out; out=$(bind_one gpu_bind intel-mpi 0 1 2>&1); local st=$?
  assert_status 2 "$st"
  assert_contains "$out" "requires cray-mpich or openmpi"
}
test_g14_ranks_sharing_gpus_warn () {
  use_fixture derecho-gpu
  local err; err=$(bind_one gpu_bind cray-mpich 0 6 2>&1 >/dev/null)
  assert_contains "$err" "6 ranks share 4 GPUs (1-2 ranks per GPU, consecutive ranks on the same GPU)"
  assert_eq "" "$(bind_one gpu_bind cray-mpich 0 4 2>&1 >/dev/null)" "one rank per GPU is quiet"
}
test_g15_threads_and_omp_settings () {
  # G2: as many GPU-local cores as threads, and the OMP binding cpu_bind sets
  use_fixture casper-v100-8; export OMP_NUM_THREADS=4
  assert_eq "0 0-3 0;1 4-7 1;2 8-11 2;3 12-15 3;4 18-21 4;5 22-25 5;6 26-29 6;7 30-33 7" \
    "$(flat "$(bind_all gpu_bind openmpi 8)")"
  assert_contains "$(bind_one gpu_bind openmpi 0 8)" "omp=4 places=threads bind=close"
}
test_g16_numa_short_of_cores_falls_back () {
  # 4 cores on NUMA 1 only; GPU 0 (whole-node GPU 1) is on NUMA 2
  use_fixture derecho-gpu; export FAKE_PHYSCPUBIND="16 17 18 19"; share_gpus "1 2"
  assert_contains "$(bind_one gpu_bind cray-mpich 0 2 2>&1 >/dev/null)" "NUMA node 2 has 0 of the 1 cores its ranks need"
}
test_g17_report_for_threads_and_unbound () {
  use_fixture derecho-gpu; export enable_logs=1 tmp_logdir=$TW/logs OMP_NUM_THREADS=4; mkdir -p "$tmp_logdir"
  bind_one gpu_bind cray-mpich 1 4 >/dev/null
  assert_eq "rank: 1, cores: 32-35, CUDA DEVICE: 1, UUID: $(sed -n 's/^GPU 1: .*UUID: \(.*\))/\1/p' "$FAKE_HW/nvidia-smi_L.out")" \
    "$(cat "$tmp_logdir/rankinfo.1")"
  export OMP_NUM_THREADS=32
  bind_one gpu_bind cray-mpich 1 4 >/dev/null 2>&1
  assert_contains "$(cat "$tmp_logdir/rankinfo.1")" "rank: 1, cores: unbound (oversubscribed), CUDA DEVICE: 1"
}
test_g18_no_visible_gpus_is_an_error () {
  use_fixture derecho-gpu; share_gpus "9"
  local out; out=$(bind_one gpu_bind cray-mpich 0 1 2>&1); local st=$?
  assert_status 1 "$st"
  assert_contains "$out" "nvidia-smi lists no GPUs for this job"
}
# start_mps DIR: a stand-in MPS control daemon listening on DIR/control until the test
# ends (or stop_mps). DIR must be short: a socket path has at most 107 characters.
start_mps () {
  mkdir -p "$1"
  /usr/bin/python3 -c 'import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1)
open(sys.argv[2], "w").close(); time.sleep(60)' "$1/control" "$TW/mps-ready" &
  MPS_PID=$!; trap 'kill $MPS_PID 2>/dev/null' EXIT
  local i; for ((i = 0; i < 100; i++)); do [ -e "$TW/mps-ready" ] && return 0; sleep 0.1; done
  fail "the stand-in MPS daemon did not start"
}
stop_mps () { kill "$MPS_PID"; wait "$MPS_PID" 2>/dev/null; }
test_g19_sharing_message_follows_compute_mode_and_mps () {
  use_fixture derecho-gpu
  local err
  err=$(bind_one gpu_bind cray-mpich 0 8 2>&1 >/dev/null)
  assert_contains "$err" "8 ranks share 4 GPUs (2 ranks per GPU"
  assert_contains "$err" "time-slice each GPU (compute mode Default)" "Default mode"
  err=$(FAKE_COMPUTE_MODE=Exclusive_Process bind_one gpu_bind cray-mpich 0 8 2>&1 >/dev/null)
  assert_contains "$err" "GPUs 0, 1, 2, 3 are in Exclusive_Process mode and the MPS daemon is not running" "exclusive"
  # the MPS control daemon listens on a Unix socket "control" (seen on Derecho,
  # CUDA 12); old releases used a FIFO
  start_mps "$(dirname "$TW")/mps19"
  mkdir -p "$TW/mps-fifo"; mkfifo "$TW/mps-fifo/control"
  for d in "$(dirname "$TW")/mps19" "$TW/mps-fifo"; do
    err=$(CUDA_MPS_PIPE_DIRECTORY=$d FAKE_COMPUTE_MODE=Exclusive_Process bind_one gpu_bind cray-mpich 0 8 2>&1 >/dev/null)
    assert_contains "$err" "the MPS daemon is running, so they share each GPU through MPS" "MPS ($d)"
  done
  assert_eq "" "$(FAKE_COMPUTE_MODE=Exclusive_Process bind_one gpu_bind cray-mpich 0 4 2>&1 >/dev/null)" "one rank per GPU"
  assert_contains "$(FAKE_COMPUTE_MODE=Prohibited bind_one gpu_bind cray-mpich 0 4 2>&1 >/dev/null)" \
    "GPU 0 is in Prohibited compute mode, so no rank can use it"
}
test_g20_nvidia_smi_failure_is_an_error () {
  use_fixture derecho-gpu; export FAKE_SMI_FAIL=1
  local out; out=$(bind_one gpu_bind cray-mpich 0 1 2>&1); local st=$?
  assert_status 1 "$st"
  assert_contains "$out" "nvidia-smi lists no GPUs for this job"
}
test_g21_amd_mi300a_exclusive () {
  use_fixture casper-mi300a; export FAKE_HOST=casper60
  assert_eq "0 0 0;1 24 1;2 48 2;3 72 3" "$(flat "$(bind_all gpu_bind openmpi 4)")"
  export OMP_NUM_THREADS=4
  assert_eq "0 0-3 0;1 4-7 0;2 24-27 1;3 28-31 1;4 48-51 2;5 52-55 2;6 72-75 3;7 76-79 3" \
    "$(flat "$(bind_all gpu_bind openmpi 8)")" "8 ranks x 4 threads"
  local out; out=$(bind_one gpu_bind openmpi 1 4 2>/dev/null)
  assert_contains "$out" "cvd=unset " "no CUDA_VISIBLE_DEVICES on AMD"
  assert_contains "$out" "order=unset " "no CUDA_DEVICE_ORDER on AMD"
  assert_contains "$out" "rocr=1 "
  assert_contains "$out" "ucx_tls=dc_x,self,sm,rocm " "Casper Open MPI: ROCm transport"
}
test_g22_amd_report_and_sharing () {
  use_fixture casper-mi300a; export enable_logs=1 tmp_logdir=$TW/logs; mkdir -p "$tmp_logdir"
  bind_one gpu_bind openmpi 1 4 >/dev/null
  assert_eq "rank: 1, cores: 24, ROCR DEVICE: 1, PCI: 0000:41:00.0" "$(cat "$tmp_logdir/rankinfo.1")"
  assert_contains "$(bind_one gpu_bind openmpi 0 8 2>&1 >/dev/null)" \
    "8 ranks share 4 GPUs (2 ranks per GPU, consecutive ranks on the same GPU); AMD GPUs time-slice between processes"
}
test_g23_no_gpus_of_either_vendor () {
  use_fixture derecho-cpu
  local out; out=$(bind_one gpu_bind cray-mpich 0 1 2>&1); local st=$?
  assert_status 1 "$st"
  assert_contains "$out" "no NVIDIA or AMD GPUs found on this node"
}
# set field $2 of whole-node GPU $1's /proc information file to $3 (after own_nvidia)
set_proc_field () {
  local all=("$MPIBIND_TEST_GPU_DIR"/*)
  sed -i "s/^$2:.*/$2: \t $3/" "${all[$1]}/information"
}
test_g25_proc_without_uuid_falls_back_to_nvidia_smi () {
  # the driver prints question marks for a GPU it has not initialised
  use_fixture derecho-gpu; own_nvidia; export FAKE_SMI_LOG=$TW/smi
  local want; want=$(bind_all gpu_bind cray-mpich 4)
  set_proc_field 2 "GPU UUID" "GPU-????????-????-????-????-????????????"; : > "$TW/smi"
  assert_eq "$want" "$(bind_all gpu_bind cray-mpich 4)" "bindings"
  assert_eq 4 "$(wc -l < "$TW/smi")" "every rank asks nvidia-smi"
  assert_eq "" "$(bind_one gpu_bind cray-mpich 0 4 2>&1 >/dev/null)" "no warning"
}
test_g25_hidden_gpu_without_uuid_is_ignored () {
  use_fixture derecho-gpu; export FAKE_PHYSCPUBIND="16 17 18 19"; share_gpus "1 2"
  set_proc_field 0 "GPU UUID" "GPU-????????-????-????-????-????????????"
  export FAKE_SMI_LOG=$TW/smi; : > "$TW/smi"
  assert_contains "$(bind_one gpu_bind cray-mpich 1 2 2>/dev/null)" "cvd=1 "
  assert_eq 0 "$(wc -l < "$TW/smi")" "nvidia-smi calls"
}
test_g26_excluded_gpu_is_not_numbered () {
  # nvidia-smi does not list a GPU the administrator excluded
  use_fixture derecho-gpu; own_nvidia; set_proc_field 0 "GPU Excluded" Yes; export FAKE_GPUS="1 2 3"
  assert_eq "0 32 0;1 16 1;2 0 2" "$(flat "$(bind_all gpu_bind cray-mpich 3)")"
  assert_not_contains "$(bind_one gpu_bind cray-mpich 0 3 2>&1 >/dev/null)" "but nvidia-smi lists"
}
test_g27_proc_and_nvidia_smi_disagree () {
  # e.g. isolation that the device-file check cannot see: warn, once per node
  use_fixture derecho-gpu; export FAKE_GPUS="1 2"
  assert_contains "$(bind_one gpu_bind cray-mpich 0 2 2>&1 >/dev/null)" "but nvidia-smi lists"
  assert_eq "" "$(bind_one gpu_bind cray-mpich 1 2 2>&1 >/dev/null)" "only the first rank warns"
}
test_g28_leftover_mps_socket_is_not_a_daemon () {
  # the socket file stays behind when the daemon quits (seen on Derecho)
  use_fixture derecho-gpu; export CUDA_MPS_PIPE_DIRECTORY; CUDA_MPS_PIPE_DIRECTORY=$(dirname "$TW")/mps28
  start_mps "$CUDA_MPS_PIPE_DIRECTORY"
  assert_contains "$(bind_one gpu_bind cray-mpich 0 8 2>&1 >/dev/null)" "the MPS daemon is running" "daemon up"
  stop_mps
  [ -S "$CUDA_MPS_PIPE_DIRECTORY/control" ] || fail "the socket file should still be there"
  assert_contains "$(bind_one gpu_bind cray-mpich 0 8 2>&1 >/dev/null)" "without the MPS daemon they time-slice each GPU" "Default mode"
  assert_contains "$(FAKE_COMPUTE_MODE=Exclusive_Process bind_one gpu_bind cray-mpich 0 8 2>&1 >/dev/null)" \
    "in Exclusive_Process mode and the MPS daemon is not running" "Exclusive_Process mode"
}
