#!/usr/bin/env python3
"""Build a fake /sys/devices/system tree from a captured `lscpu -p=CPU,CORE,SOCKET,NODE`.

cpu_bind and gpu_bind read the node's topology from sysfs (MPIBIND_TEST_SYS_DIR in
the tests). The fixtures hold lscpu_p.out, captured on the real node; this writes
the files the scripts read, with the same topology:
  cpu/online, cpu/cpuN/topology/{thread_siblings_list,physical_package_id},
  node/online, node/nodeN/cpulist
Lists use the kernel's range form ("0-3,64-67").
Usage: make-sysfs.py LSCPU_P_FILE OUTDIR   (OUTDIR must not exist)
"""
import os, sys

def ranges(cpus):
    cpus = sorted(cpus); out = []; i = 0
    while i < len(cpus):
        j = i
        while j + 1 < len(cpus) and cpus[j + 1] == cpus[j] + 1:
            j += 1
        out.append(str(cpus[i]) if i == j else f"{cpus[i]}-{cpus[j]}")
        i = j + 1
    return ",".join(out)

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text + "\n")

src, out = sys.argv[1], sys.argv[2]
rows = []
for line in open(src):
    if line.startswith("#") or not line.strip():
        continue
    cpu, core, sock, node = (line.strip().split(",") + ["", "", "", ""])[:4]
    rows.append((int(cpu), core, int(sock or 0), node))

siblings, nodes = {}, {}
for cpu, core, sock, node in rows:
    siblings.setdefault((sock, core), []).append(cpu)
    if node != "":
        nodes.setdefault(int(node), []).append(cpu)

os.makedirs(out)
write(f"{out}/cpu/online", ranges([r[0] for r in rows]))
for cpu, core, sock, node in rows:
    write(f"{out}/cpu/cpu{cpu}/topology/thread_siblings_list", ranges(siblings[(sock, core)]))
    write(f"{out}/cpu/cpu{cpu}/topology/physical_package_id", str(sock))
if nodes:
    write(f"{out}/node/online", ranges(nodes))
    for n, cpus in nodes.items():
        write(f"{out}/node/node{n}/cpulist", ranges(cpus))
