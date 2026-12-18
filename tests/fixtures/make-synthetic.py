#!/usr/bin/env python3
"""Generate the synthetic topology fixtures that have no real capture.

The other fixtures were captured on real nodes with capture.pbs and imported
with import-capture.sh. interleaved is a layout no NCAR node has.

Each fixture directory holds the files the fakes in tests/fakes read:
  lscpu.out, lscpu_p.out, physcpubind, numactl_H.out   (CPU side)
  nvidia-smi_L.out, query_gpu.csv, topo_i_<g>.out, proc_nvidia_gpus/<busid>,
  pci_devices/<busid>/numa_node                                   (GPU side)
Run from anywhere: python3 tests/fixtures/make-synthetic.py
"""
import os, shutil

HERE = os.path.dirname(os.path.abspath(__file__))

# name: sockets, cores/socket, threads/core, numa nodes, gpu -> numa node
FIXTURES = {
    # GPUs that share a NUMA node do not have adjacent indices (review finding G9)
    "interleaved":   (2, 8, 1, 2, [0, 1, 0, 1]),
}

def write(path, text):
    with open(path, "w") as f:
        f.write(text)

for name, (ns, cps, tpc, nnuma, gpu_numa) in FIXTURES.items():
    d = os.path.join(HERE, name)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    ncores = ns * cps
    write(os.path.join(d, "lscpu.out"),
          "Architecture:        x86_64\n"
          f"CPU(s):              {ncores * tpc}\n"
          f"Thread(s) per core:  {tpc}\n"
          f"Core(s) per socket:  {cps}\n"
          f"Socket(s):           {ns}\n"
          f"NUMA node(s):        {nnuma}\n")
    # lscpu -p=CPU,CORE,SOCKET,NODE: hyperthread t of core c is CPU c + t*ncores
    per = ncores // nnuma
    rows = [f"{c + t * ncores},{c},{c // cps},{c // per}" for t in range(tpc) for c in range(ncores)]
    write(os.path.join(d, "lscpu_p.out"), "# CPU,Core,Socket,Node\n" + "\n".join(rows) + "\n")
    write(os.path.join(d, "physcpubind"), " ".join(map(str, range(ncores * tpc))) + "\n")
    per = ncores // nnuma
    lines = [f"available: {nnuma} nodes (0-{nnuma - 1})"]
    for n in range(nnuma):
        cpus = [c + t * ncores for t in range(tpc) for c in range(n * per, (n + 1) * per)]
        lines.append(f"node {n} cpus: " + " ".join(map(str, cpus)))
        lines.append(f"node {n} size: 64000 MB")
    write(os.path.join(d, "numactl_H.out"), "\n".join(lines) + "\n")
    if gpu_numa:
        os.makedirs(os.path.join(d, "proc_nvidia_gpus"))
        smi, query = [], []
        for g, n in enumerate(gpu_numa):
            smi.append(f"GPU {g}: NVIDIA Fake-GPU (UUID: GPU-{g:08x}-aaaa-bbbb-cccc-dddddddddddd)")
            write(os.path.join(d, f"topo_i_{g}.out"), f"NUMA IDs of closest CPU: {n}\n")
            write(os.path.join(d, "proc_nvidia_gpus", f"0000:{g + 1:02x}:00.0"), "")
            pci = os.path.join(d, "pci_devices", f"0000:{g + 1:02x}:00.0")
            os.makedirs(pci)
            write(os.path.join(pci, "numa_node"), f"{n}\n")
            query.append(f"{g}, GPU-{g:08x}-aaaa-bbbb-cccc-dddddddddddd, 00000000:{g + 1:02X}:00.0")
        write(os.path.join(d, "nvidia-smi_L.out"), "\n".join(smi) + "\n")
        write(os.path.join(d, "query_gpu.csv"), "\n".join(query) + "\n")
print("wrote", ", ".join(FIXTURES))
