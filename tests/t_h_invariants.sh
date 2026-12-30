# H. Invariants across the fixture matrix.
# Violations that exist today are listed in tests/invariants-baseline.txt (known bugs).
# A violation not in the baseline fails; so does a baseline line that no longer occurs
# (the bug is fixed: delete the line). Regenerate with: MPIBIND_UPDATE_BASELINE=1 tests/run.sh t_h
export enable_logs=0
BASELINE=$TESTS/invariants-baseline.txt

ncores_of () { awk '/^Socket/{s=$2} /per socket/{c=$4} END{print s*c}' "$FAKE_HW/lscpu.out"; }
# the cpus a rank may use: physical cores (no hyperthread siblings) in the job's cpuset
allowed_of () { local nc; nc=$(ncores_of); tr ' ' '\n' < "$FAKE_HW/physcpubind" | awk -v m="$nc" 'NF && $1<m'; }
numa_of_cpu () { awk -v c="$1" '/^node [0-9]+ cpus:/{for(i=4;i<=NF;i++) if($i==c) print $2}' "$FAKE_HW/numactl_H.out"; }
# NUMA node of GPU index $1: NVIDIA from nvidia-smi topo -i; AMD from the PCI
# device of the $1-th KFD GPU node
numa_of_gpu () {
  if [ -f "$FAKE_HW/topo_i_$1.out" ]; then awk '{print $NF}' "$FAKE_HW/topo_i_$1.out"; return; fi
  local d bus; d=$(for n in $(ls "$FAKE_HW/kfd/nodes" | sort -n); do
    [ "$(cat "$FAKE_HW/kfd/nodes/$n/gpu_id")" != 0 ] && echo "$n"; done | sed -n "$(( $1 + 1 ))p")
  bus=$(awk '$1=="location_id"{l=$2} $1=="domain"{m=$2} END{printf "%04x:%02x:%02x.%x", m, int(l/256)%256, int(l/8)%32, l%8}' "$FAKE_HW/kfd/nodes/$d/properties")
  cat "$FAKE_HW/pci_devices/$bus/numa_node"
}
ngpus_of () {
  if [ -f "$FAKE_HW/nvidia-smi_L.out" ]; then wc -l < "$FAKE_HW/nvidia-smi_L.out"
  else grep -lv '^0$' "$FAKE_HW"/kfd/nodes/*/gpu_id | wc -l; fi
}

# check_cpu FIXTURE RANKS THREADS: print one line per violated invariant
check_cpu () {
  local fx=$1 n=$2 t=$3 tag="cpu_bind $1 ${2}x$3" out st
  use_fixture "$fx"; local ok; ok=$(allowed_of | paste -sd' ')
  out=$(OMP_NUM_THREADS=$t bind_all cpu_bind cray-mpich "$n"); st=$?
  [ $st -eq 0 ] || { echo "$tag: a rank failed"; return; }
  # H6: oversubscribed (plan decision 1): no rank is bound
  if [ $((n*t)) -gt "$(wc -w <<<"$ok")" ]; then
    [ -z "$(awk -F'[ ]' '$2 != ""' <<<"$out")" ] || echo "$tag: H6 oversubscribed but a rank is bound"
    return
  fi
  local all; all=$(awk '{print $2}' <<<"$out" | while read -r c; do expand_cpus "$c" || echo BAD; done | tr ' ' '\n')
  grep -q BAD <<<"$all" && echo "$tag: malformed cpu list"
  [ -z "$(awk -v ok="$ok" 'BEGIN{n=split(ok,a," "); for(i=1;i<=n;i++) in_set[a[i]]=1} !($1 in in_set)' <<<"$all")" ] ||
    echo "$tag: H1 cpu outside the allowed physical cores"
  [ -z "$(sort -n <<<"$all" | uniq -d)" ] || echo "$tag: H2 ranks share cpus"
}
# check_gpu FIXTURE RANKS
check_gpu () {
  local fx=$1 n=$2 tag="gpu_bind $1 ${2}x1" out st
  use_fixture "$fx"; local ok ng; ok=$(allowed_of | paste -sd' '); ng=$(ngpus_of)
  out=$(bind_all gpu_bind cray-mpich "$n"); st=$?
  [ $st -eq 0 ] || { echo "$tag: a rank failed"; return; }
  local all; all=$(awk '{print $2}' <<<"$out" | while read -r c; do expand_cpus "$c" || echo BAD; done | tr ' ' '\n')
  grep -q BAD <<<"$all" && echo "$tag: malformed cpu list"
  [ -z "$(awk -v ok="$ok" 'BEGIN{n=split(ok,a," "); for(i=1;i<=n;i++) in_set[a[i]]=1} !($1 in in_set)' <<<"$all")" ] ||
    echo "$tag: H1 cpu outside the allowed physical cores"
  [ -z "$(sort -n <<<"$all" | uniq -d)" ] || echo "$tag: H2 ranks share cpus"
  [ -z "$(awk -v m="$ng" '$3=="" || $3>=m' <<<"$out")" ] || echo "$tag: H3 gpu outside the allowed set"
  local lo=$((n/ng)) hi=$(( (n+ng-1)/ng )) g k
  for ((g=0; g<ng; g++)); do
    k=$(awk -v g=$g '$3==g' <<<"$out" | wc -l)
    [ "$k" -ge "$lo" ] && [ "$k" -le "$hi" ] || { echo "$tag: H4 gpu $g has $k ranks"; break; }
  done
  local r c gpu
  while read -r r c gpu; do
    for c in $(expand_cpus "$c"); do
      [ "$(numa_of_cpu "$c")" = "$(numa_of_gpu "$gpu")" ] || { echo "$tag: H5 rank $r cpu $c not on gpu $gpu's NUMA node"; break 2; }
    done
  done <<<"$out"
}

# CPU and GPU halves, so that they can be run at the same time
test_h_cpu_invariants () {
  local v=() fx n t nc
  for fx in derecho-cpu derecho-gpu casper-v100-4 casper-a100 casper-htc casper-mi300a; do
    use_fixture $fx; nc=$(allowed_of | wc -l)
    for t in 1 4 40; do for n in 1 3 5 16 128; do
      # every layout that fits, and the small oversubscribed ones (H6)
      if [ $((n*t)) -le "$nc" ] || [ "$n" -le 16 ]; then
        mapfile -t -O ${#v[@]} v < <(check_cpu $fx $n $t)
      fi
    done; done
  done
  compare_baseline cpu_bind "${v[@]}"
}
test_h_gpu_invariants () {
  local v=() fx n nc
  for fx in derecho-gpu casper-v100-4 casper-v100-8 casper-a100 casper-v100-4-shared interleaved casper-mi300a; do
    use_fixture $fx; nc=$(allowed_of | wc -l)
    for n in 1 3 4 5 8 16; do
      [ "$n" -le "$nc" ] && mapfile -t -O ${#v[@]} v < <(check_gpu $fx $n)
    done
  done
  compare_baseline gpu_bind "${v[@]}"
}
# compare_baseline SCRIPT VIOLATION...: compare with SCRIPT's lines of the baseline (or replace them)
compare_baseline () {
  local script=$1 found others; shift
  found=$(printf '%s\n' "$@" | sed '/^$/d' | sort)
  if [ -n "$MPIBIND_UPDATE_BASELINE" ]; then
    others=$(grep -v "^$script " "$BASELINE"); printf '%s\n' "$others" "$found" | sed '/^$/d' > "$BASELINE"; return
  fi
  local new gone
  new=$(comm -23 <(echo "$found") <(grep "^$script " "$BASELINE" | sort))
  gone=$(comm -13 <(echo "$found") <(grep "^$script " "$BASELINE" | sort))
  [ -z "$new" ] || fail "new invariant violations:"$'\n'"$new"
  [ -z "$gone" ] || fail "fixed, delete from $(basename "$BASELINE"):"$'\n'"$gone"
}
