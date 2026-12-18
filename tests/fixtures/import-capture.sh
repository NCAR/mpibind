#!/bin/bash
# Turn the output of capture.pbs into a fixture directory the fakes can read.
#   tests/fixtures/import-capture.sh CAPTURE_DIR NAME
# CAPTURE_DIR is $CAPTURE_ROOT/$FIXTURE from capture.pbs; NAME is the directory
# created (replaced) under tests/fixtures.
set -eu
src=$1; name=$2
dst=$(cd "$(dirname "$0")" && pwd)/$name
[ -f "$src/lscpu.out" ] && [ -f "$src/numactl_s.out" ] || { echo "not a capture: $src" >&2; exit 1; }
rm -rf "$dst"; mkdir -p "$dst"

cp "$src/lscpu.out" "$src/lscpu_p.out" "$src/numactl_H.out" "$dst/"
sed -n 's/^physcpubind: *//p' "$src/numactl_s.out" | sed 's/ *$//' > "$dst/physcpubind"

# provenance, and the sysfs GPU locality that plan Step 8 may use in place of nvidia-smi
cp "$src/meta.txt" "$dst/capture-meta.txt"

# GPU side only when nvidia-smi worked: on CPU nodes it is installed but fails
if [ -f "$src/proc_nvidia_gpus.list" ] && grep -q '^GPU [0-9]' "$src/nvidia-smi_L.out" 2>/dev/null; then
  cp "$src/nvidia-smi_L.out" "$src/gpu_sysfs.txt" "$src/query_gpu.csv" "$dst/"
  # /sys/bus/pci/devices/<bus>/{numa_node,local_cpulist} for each GPU, as gpu_bind reads them
  while read -r idx bus numa cpus; do
    d="$dst/pci_devices/$(echo "${bus#0000}" | tr 'A-F' 'a-f')"; mkdir -p "$d"
    echo "${numa#numa_node=}" > "$d/numa_node"; echo "${cpus#local_cpulist=}" > "$d/local_cpulist"
  done < "$src/gpu_sysfs.txt"
  for f in "$src"/topo_i_[0-9]*.out; do cp "$f" "$dst/"; done
  mkdir "$dst/proc_nvidia_gpus"
  while read -r bus; do : > "$dst/proc_nvidia_gpus/$bus"; done < "$src/proc_nvidia_gpus.list"
fi
echo "imported $src -> $dst"; ls "$dst"
