# Helpers sourced by the tests/hw/*.pbs jobs. Submit the jobs from the
# repository root; see tests/hw/README.md.
#
#   MPIBIND      the mpibind under test (default: the repository's)
#   OLD_MPIBIND  the copy to compare startup time with (default: the deployed one)
#   HW_RUN_DIR   where each job writes its files, in a directory named after the job

HW=$PBS_O_WORKDIR/tests/hw
MPIBIND=${MPIBIND:-$PBS_O_WORKDIR/mpibind}
OLD_MPIBIND=${OLD_MPIBIND:-/glade/u/apps/opt/mpitools/mpibind/mpibind}
JOBNUM=${PBS_JOBID%%.*}
RUN=${HW_RUN_DIR:-/glade/derecho/scratch/$USER/mpibind-hw}/$PBS_JOBNAME.$JOBNUM
export TMPDIR=$RUN/tmp   # this job's own, so that leftovers can be counted
mkdir -p "$TMPDIR" || exit 1
cd "$RUN" || exit 1
nfail=0
npass=0

# header: what is being tested, and where
header () {
  echo "== $PBS_JOBNAME $PBS_JOBID on $(hostname), $(date -Is)"
  echo "   PBS_SELECT=$PBS_SELECT"
  echo "   MPIBIND=$MPIBIND ($(git -C "$(dirname "$MPIBIND")" log --oneline -1 2>/dev/null || echo 'not a git checkout'))"
  echo "   modules: $(module -t list 2>&1 | tr '\n' ' ')"
  echo "   run dir: $RUN"
}

result () {   # NAME OK [why]
  if [ "$2" = 1 ]; then npass=$((npass + 1)); echo "PASS $1"
  else nfail=$((nfail + 1)); echo "FAIL $1${3:+: $3}"; fi
}

# take the report of the last mpibind call: mpibind.<job>.log in the run dir
take_report () {
  if [ -f "mpibind.$JOBNUM.log" ]; then mv "mpibind.$JOBNUM.log" "$1"; else : > "$1"; fi
}

# run_case NAME SELECT PROGRAM [check.py options...]
# Run mpibind with SELECT as PBS_SELECT (on the nodes this job has) and compare
# its report with what the ranks saw.
run_case () {
  local name=$1 sel=$2 prog=$3 st
  shift 3
  rm -f mpibind.*.log
  PBS_SELECT=$sel "$MPIBIND" "$prog" > "$name.out" 2> "$name.err"
  st=$?
  take_report "$name.log"
  if [ $st -ne 0 ]; then
    result "$name" 0 "mpibind exited $st; stderr: $(head -c 600 "$name.err")"
    return
  fi
  if python3 "$HW/check.py" "$name" "$name.log" "$name.out" "$name.err" "$@" > "$name.check"; then
    npass=$((npass + 1))
  else
    nfail=$((nfail + 1))
  fi
  cat "$name.check"
}

# status_case NAME EXPECTED SELECT ARGS...: mpibind ARGS must exit EXPECTED
status_case () {
  local name=$1 want=$2 sel=$3 st
  shift 3
  rm -f mpibind.*.log
  PBS_SELECT=$sel "$MPIBIND" "$@" > "$name.out" 2> "$name.err"
  st=$?
  take_report "$name.log"
  if [ "$st" = "$want" ]; then result "$name (exit $st)" 1
  else result "$name" 0 "exit $st, expected $want; stderr: $(head -c 400 "$name.err")"; fi
}

# smi_case NAME SELECT NODES: gpu_bind must call nvidia-smi once per node. More calls
# mean it could not list the GPUs from /proc, which still works but starts slowly.
smi_case () {
  local name=$1 sel=$2 nodes=$3 st calls
  mkdir -p shim; : > smi.log
  printf '#!/bin/bash\necho "$(hostname) $*" >> %q\nexec %q "$@"\n' "$RUN/smi.log" "$(command -v nvidia-smi)" > shim/nvidia-smi
  chmod +x shim/nvidia-smi
  PATH=$RUN/shim:$PATH PBS_SELECT=$sel "$MPIBIND" /bin/true > "$name.out" 2> "$name.err"
  st=$?
  rm -f mpibind.*.log
  calls=$(wc -l < smi.log)
  if [ $st -eq 0 ] && [ "$calls" -eq "$nodes" ]; then result "$name ($calls nvidia-smi calls)" 1
  else result "$name" 0 "exit $st, $calls nvidia-smi calls, expected $nodes; stderr: $(head -c 400 "$name.err")"; fi
}

# time_case NAME SELECT RAW_MPIEXEC...: seconds to launch /bin/true with plain
# mpiexec, this mpibind and the deployed mpibind (best of 3; informational)
time_case () {
  local name=$1 sel=$2 how t0 t1 best i st
  shift 2
  for how in mpiexec new old; do
    best=""
    for i in 1 2 3; do
      t0=$(date +%s.%N)
      case $how in
        mpiexec) "$@" /bin/true > /dev/null 2>&1 ;;
        new) PBS_SELECT=$sel "$MPIBIND" /bin/true > /dev/null 2>&1 ;;
        old) mkdir -p "$RUN/tmp-old"; PBS_SELECT=$sel TMPDIR=$RUN/tmp-old "$OLD_MPIBIND" /bin/true > /dev/null 2>&1 ;;
      esac
      st=$?
      t1=$(date +%s.%N)
      best=$(echo "$t1 $t0 ${best:-999}" | awk '{d = $1 - $2; print (d < $3) ? d : $3}')
    done
    printf 'TIME %-24s %-8s %6.2f s (exit %s)\n' "$name" "$how" "$best" "$st"
  done
  rm -f mpibind.*.log mpibind.log
}

# summary: totals, and temporary directories mpibind left behind in TMPDIR
summary () {
  local left
  left=$(find "$TMPDIR" -maxdepth 1 -name 'mpibind.tmpdir.*' 2>/dev/null | wc -l)
  result "no temporary directories left in TMPDIR" "$([ "$left" -eq 0 ] && echo 1 || echo 0)" "$left left"
  echo "== $npass passed, $nfail failed"
}
