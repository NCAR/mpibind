# Helpers sourced by every test file. See tests/README.md.
# Provided by run.sh: ROOT (repo root), TESTS (tests dir), TW (per-test scratch dir),
# a clean environment with tests/fakes first on PATH, TMPDIR=$TW/tmp, cwd=$TW/cwd.

# ---- registration (top level of a test file) ----------------------------------
# xfail TEST_NAME "ID: why"  marks a test as a known failure (a bug the plan fixes later).
declare -gA XFAIL=()
xfail () { XFAIL[$1]=$2; }

# ---- assertions -----------------------------------------------------------------
fail () { echo "FAIL: $*" >&2; exit 1; }
skip () { echo "SKIP: $*" >&2; exit 77; }
assert_eq () {        # expected actual [message]
  [ "$1" == "$2" ] || fail "${3:-values differ}"$'\n'"  expected: $1"$'\n'"  actual:   $2"
}
assert_ne () { [ "$1" != "$2" ] || fail "${3:-values should differ}: both are '$1'"; }
assert_contains () {  # haystack needle [message]
  [[ "$1" == *"$2"* ]] || fail "${3:-missing text}: '$2' not in:"$'\n'"$1"
}
assert_not_contains () {
  [[ "$1" != *"$2"* ]] || fail "${3:-unexpected text}: '$2' found in:"$'\n'"$1"
}
assert_status () {    # expected actual [message]
  [ "$1" == "$2" ] || fail "${3:-exit status}: expected $1, got $2"
}

# ---- fixtures ---------------------------------------------------------------------
use_fixture () {      # name: a directory under tests/fixtures
  export FAKE_HW=$TESTS/fixtures/$1
  [ -d "$FAKE_HW" ] || fail "no fixture $1"
  mkdir -p "$TW/nogpus" "$TW/nokfd"
  export MPIBIND_TEST_GPU_DIR=$TW/nogpus MPIBIND_TEST_KFD_DIR=$TW/nokfd MPIBIND_TEST_PCI_DIR=$FAKE_HW/pci_devices
  # the fake sysfs is built once per fixture and shared by the tests of one run
  use_sysfs "$(dirname "$TW")/sysfs/$1"
  [ -d "$FAKE_HW/proc_nvidia_gpus" ] && use_nvidia "$(dirname "$TW")/nvidia/$1"
  [ -d "$FAKE_HW/kfd/nodes" ] && export MPIBIND_TEST_KFD_DIR=$FAKE_HW/kfd/nodes
  return 0
}

# use_sysfs DIR: point the scripts at a fake /sys/devices/system in DIR, building it
# from $FAKE_HW/lscpu_p.out first if DIR does not exist yet
use_sysfs () {
  if [ ! -d "$1" ]; then
    mkdir -p "$(dirname "$1")"
    /usr/bin/python3 "$TESTS/fixtures/make-sysfs.py" "$FAKE_HW/lscpu_p.out" "$1.$$" && mv "$1.$$" "$1" \
      || fail "cannot build a fake sysfs from $FAKE_HW/lscpu_p.out"
  fi
  export MPIBIND_TEST_SYS_DIR=$1
}

# use_nvidia DIR: point gpu_bind at fake NVIDIA driver files in DIR, building them first
# if DIR does not exist yet: gpus/<PCI address>/information for every GPU of the node
# (/proc/driver/nvidia) and dev/nvidia<minor>. GPUs that nvidia-smi did not list in the
# capture belong to other jobs: their device file is not accessible, as under the
# device cgroup. Minors run against the PCI order, because drivers do not promise one.
use_nvidia () {
  if [ ! -d "$1" ]; then
    local d=$1.$$ bus uuid minor
    mkdir -p "$d/dev"
    minor=$(ls "$FAKE_HW/proc_nvidia_gpus" | wc -l)
    for bus in $(ls "$FAKE_HW/proc_nvidia_gpus"); do
      minor=$((minor - 1)); mkdir -p "$d/gpus/$bus"; : > "$d/dev/nvidia$minor"
      uuid=$(tr 'A-F' 'a-f' < "$FAKE_HW/query_gpu.csv" | sed -n "s/^[0-9]*, \(GPU-.*\), 0000$bus\$/\1/p")
      [ -n "$uuid" ] || { uuid=GPU-ffffffff-0000-0000-0000-00000000000$minor; chmod 000 "$d/dev/nvidia$minor"; }
      printf 'Model: \t\t Fake GPU\nIRQ:   \t\t 897\nGPU UUID: \t %s\nBus Type: \t PCIe\nBus Location: \t %s\nDevice Minor: \t %s\nGPU Excluded:\t No\n' \
        "$uuid" "$bus" "$minor" > "$d/gpus/$bus/information"
    done
    # every GPU in the capture must have come out accessible
    [ "$(find "$d/dev" -type f -perm -u=r | wc -l)" -eq "$(wc -l < "$FAKE_HW/query_gpu.csv")" ] && mv "$d" "$1" \
      || fail "cannot build fake NVIDIA driver files from $FAKE_HW"
  fi
  export MPIBIND_TEST_GPU_DIR=$1/gpus MPIBIND_TEST_DEV_DIR=$1/dev
}
# own_nvidia: give this test its own copy of the fake driver files, to change them
own_nvidia () {
  cp -r "$(dirname "$MPIBIND_TEST_GPU_DIR")" "$TW/nvidia"
  export MPIBIND_TEST_GPU_DIR=$TW/nvidia/gpus MPIBIND_TEST_DEV_DIR=$TW/nvidia/dev
}
# share_gpus "1 2": a shared allocation with only these GPUs (whole-node indices) of a
# whole-node fixture: nvidia-smi lists them alone and the other device files are denied
share_gpus () {
  export FAKE_GPUS=$1
  own_nvidia; chmod 000 "$MPIBIND_TEST_DEV_DIR"/nvidia*
  local g bus all=("$MPIBIND_TEST_GPU_DIR"/*)
  for g in $1; do
    bus=${all[g]}; [ -n "$bus" ] || continue
    chmod 600 "$MPIBIND_TEST_DEV_DIR/nvidia$(sed -n 's/^Device Minor:[[:space:]]*//p' "$bus/information")"
  done
}

# ---- running cpu_bind / gpu_bind directly, one rank at a time ----------------------
# set_rank MPI GRANK LRANK LSIZE: export the rank variables mpiexec would set
set_rank () {
  export LMOD_FAMILY_MPI=$1
  case $1 in
    cray-mpich) export PMI_RANK=$2 PMI_LOCAL_RANK=$3 PMI_LOCAL_SIZE=$4 ;;
    openmpi)    export OMPI_COMM_WORLD_RANK=$2 OMPI_COMM_WORLD_LOCAL_RANK=$3 OMPI_COMM_WORLD_LOCAL_SIZE=$4 ;;
    intel-mpi)  export PMI_RANK=$2 MPI_LOCALRANKID=$3 MPI_LOCALNRANKS=$4 ;;
    *)          ;;
  esac
}
# bind_one SCRIPT MPI LRANK LSIZE [app args...]: run one rank; prints the app's REPORT
# line (or the script's own output if it failed). Status is the script's.
bind_one () {
  local script=$1 mpi=$2 lrank=$3 lsize=$4; shift 4
  ( set_rank "$mpi" "$lrank" "$lrank" "$lsize"; "$ROOT/$script" "$TESTS/fakes/report" "$@" )
}
# bind_all SCRIPT MPI LSIZE: run every local rank (8 at a time); prints one line per rank:
#   "<rank> <cpus> <gpu>", where gpu is CUDA_VISIBLE_DEVICES, or ROCR_VISIBLE_DEVICES
#   on AMD; returns non-zero if any rank failed.
bind_all () {
  local script=$1 mpi=$2 lsize=$3 r st=0 d
  d=$(mktemp -d "$TW/bind_all.XXXX")
  for ((r=0; r<lsize; r++)); do
    ( bind_one "$script" "$mpi" "$r" "$lsize" > "$d/$r.out" 2>/dev/null; echo $? > "$d/$r.st" ) &
    (( r % 8 == 7 )) && wait
  done
  wait
  for ((r=0; r<lsize; r++)); do
    [ "$(cat "$d/$r.st")" = 0 ] || st=1
    local out; out=$(grep '^REPORT' "$d/$r.out")
    local gpu; gpu=$(field cvd "$out"); [ "$gpu" = unset ] && gpu=$(field rocr "$out")
    printf '%s %s %s\n' "$r" "$(field cpus "$out")" "$gpu"
  done
  return $st
}
field () {            # field NAME "REPORT line": value of NAME=...
  local re="(^| )$1=([^ ]*)"
  [[ "$2" =~ $re ]] && printf '%s' "${BASH_REMATCH[2]}"
}

# expand_cpus "0-3,8": prints "0 1 2 3 8"; fails on malformed input
expand_cpus () {
  local part a b out=() parts
  [[ "$1" =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]] || return 1
  IFS=, read -ra parts <<<"$1"
  for part in "${parts[@]}"; do
    a=${part%-*}; b=${part#*-}
    for ((; a<=b; a++)); do out+=("$a"); done
  done
  echo "${out[@]}"
}

# ---- running mpibind --------------------------------------------------------------
# mpibind_run SELECT MPI NRANKS_IN_NODEFILE [mpibind args...]
#   Runs mpibind in $TW/cwd with the fake mpiexec. Sets:
#     STATUS  mpibind's exit status
#     OUT     stdout+stderr
#     ARGV    mpiexec argv as "[a][b]..." with the repo path replaced by "D"
#     ARGS    the same, space separated without brackets (readable form)
#   Extra environment (FAKE_MPI_MODE, FAKE_MPI_STATUS, ...) can be exported beforehand.
mpibind_run () {
  local select=$1 mpi=$2 n=$3; shift 3
  seq "$n" > "$TW/nodefile"
  export FAKE_ARGV_LOG=$TW/argv FAKE_ENV_LOG=$TW/env
  rm -f "$TW/argv"
  OUT=$(cd "$TW/cwd" && PBS_NODEFILE=$TW/nodefile PBS_SELECT=$select PBS_JOBID=4242.desched1 \
        LMOD_FAMILY_MPI=$mpi "$ROOT/mpibind" "$@" 2>&1)
  STATUS=$?
  if [ -f "$TW/argv" ]; then
    ARGV=$(sed "s#$ROOT#D#g" "$TW/argv" | tr -d '\n')
    ARGS=$(sed "s#$ROOT#D#g; s/^\[//; s/\]$//" "$TW/argv" | paste -sd' ')
  else
    ARGV="<mpiexec not run>"; ARGS="<mpiexec not run>"
  fi
}
# Oversubscribed (plan decision 1): every rank runs unbound, OMP_PLACES/OMP_PROC_BIND
# are not set, and the first rank on the node warns and says so.
assert_unbound () {   # assert_unbound SCRIPT LSIZE: all ranks unbound, one warning that explains
  local script=$1 lsize=$2 r out warn=0
  export FAKE_BIND_LOG=$TW/binds; rm -f "$TW/binds"
  for ((r=0; r<lsize; r++)); do
    out=$(bind_one "$script" cray-mpich $r "$lsize" 2>&1) || fail "rank $r failed: $out"
    assert_contains "$out" "cpus= " "rank $r bound"
    assert_contains "$out" "places=unset bind=unset" "rank $r OMP binding"
    grep -q 'mpibind: warning:.*ranks are not bound' <<<"$out" && warn=$((warn+1))
    [ $r -eq 0 ] && assert_contains "$out" "ranks are not bound to CPUs" "rank 0 warning"
  done
  assert_eq 1 "$warn" "warnings per node"
  [ ! -s "$TW/binds" ] || fail "numactl -C was called: $(cat "$TW/binds")"
}

tmpdirs_left () { find "$TMPDIR" -maxdepth 1 -name 'mpibind.tmpdir.*' | wc -l; }
