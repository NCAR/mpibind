#!/usr/bin/env python3
"""Compare an mpibind binding report with what the ranks saw (xthi output).

    check.py NAME REPORT XTHI_OUT STDERR [--unbound] [--fallback] [--warn TEXT]... [--env VAR=VAL]...

Prints "PASS NAME" or "FAIL NAME" with one line per problem; exits 1 on failure.
  --unbound   every rank is expected to be unbound (oversubscribed)
  --fallback  GPU ranks may be bound away from their GPU's NUMA node
  --warn T    stderr must contain T (repeatable)
  --env V=X   every rank must see V=X ("unset" for unset; repeatable; V is one
              of the variables xthi prints)
"""
import re
import sys
from collections import Counter, defaultdict


def expand(spec):
    out = []
    for part in filter(None, spec.split(",")):
        a, _, b = part.partition("-")
        out += range(int(a), int(b or a) + 1)
    return out


def main(argv):
    name, report, xthi_out, stderr = argv[1:5]
    rest = argv[5:]
    unbound = "--unbound" in rest
    fallback = "--fallback" in rest
    warns = [rest[i + 1] for i, a in enumerate(rest) if a == "--warn"]
    envs = [rest[i + 1].split("=", 1) for i, a in enumerate(rest) if a == "--env"]
    errs = []

    rep = {}
    try:
        for line in open(report):
            m = re.match(r"rank: (\d+), cores: (.*?)(?:, (CUDA|ROCR) DEVICE: (\S+), (?:UUID|PCI): (\S+))?$", line.strip())
            if m:
                r = int(m.group(1))
                if r in rep:
                    errs.append(f"rank {r} appears twice in the report")
                rep[r] = {"cores": m.group(2), "kind": m.group(3), "dev": m.group(4), "id": m.group(5)}
    except OSError as e:
        errs.append(f"no report: {e}")

    ranks = {}
    for line in open(xthi_out):
        if line.startswith("XTHI "):
            kv = dict(f.split("=", 1) for f in line.split()[1:] if "=" in f)
            ranks[int(kv["rank"])] = kv
    err_text = open(stderr).read()

    if not ranks:
        errs.append("no XTHI lines")
    if sorted(ranks) != list(range(len(ranks))):
        errs.append(f"xthi ranks are not 0..{len(ranks) - 1}")
    if rep and sorted(rep) != sorted(ranks):
        errs.append(f"report ranks {sorted(rep)[:8]}... differ from xthi ranks {sorted(ranks)[:8]}...")
    for w in warns:
        if w not in err_text:
            errs.append(f"stderr lacks: {w}")

    if "but nvidia-smi lists" in err_text:
        errs.append("gpu_bind's GPU list from /proc differs from nvidia-smi's (see stderr)")

    per_host = defaultdict(list)
    gpu_load = defaultdict(Counter)
    for r, kv in sorted(ranks.items()):
        rr = rep.get(r)
        # The rank's affinity is the union of its threads' masks: OpenMP runtimes
        # such as libgomp bind the initial thread to its place at startup, so the
        # process mask xthi reads in main() can be just that thread's CPU.
        threads = [expand(t) for t in kv["threads"].split(";")]
        nthreads = len(threads)
        mask = sorted(set(sum(threads, [])))
        if not set(expand(kv["mask"])) <= set(mask):
            errs.append(f"rank {r}: initial thread mask {kv['mask']} is outside its threads' CPUs")
        per_host[kv["host"]].append((r, mask))
        for var, val in envs:
            if kv.get("env:" + var) != val:
                errs.append(f"rank {r}: {var}={kv.get('env:' + var)}, expected {val}")
        if rr is None:
            continue
        if unbound:
            if rr["cores"] != "unbound (oversubscribed)":
                errs.append(f"rank {r}: expected unbound, report says {rr['cores']}")
            if kv["env:OMP_PLACES"] != "unset" or kv["env:OMP_PROC_BIND"] != "unset":
                errs.append(f"rank {r}: unbound but OMP_PLACES/OMP_PROC_BIND are set")
        else:
            if expand(rr["cores"]) != mask:
                errs.append(f"rank {r} on {kv['host']}: report {rr['cores']} but threads run on {mask}")
            if len(mask) != nthreads:
                errs.append(f"rank {r}: {len(mask)} CPUs for {nthreads} threads")
            if any(len(t) != 1 for t in threads) or len(sum(threads, [])) != len(mask):
                errs.append(f"rank {r}: thread masks {kv['threads']} are not one distinct CPU each")
        if rr["kind"]:
            if kv["ngpus"] != "1":
                errs.append(f"rank {r}: sees {kv['ngpus']} GPUs")
            if kv["gpu_mpi"] not in ("ok", "skip"):
                errs.append(f"rank {r}: GPU-aware MPI_Allreduce {kv['gpu_mpi']}")
            if kv["gpu_pci"] != kv["env:MPIBIND_GPU_BUS"]:
                errs.append(f"rank {r}: device PCI {kv['gpu_pci']} != MPIBIND_GPU_BUS {kv['env:MPIBIND_GPU_BUS']}")
            if rr["kind"] == "CUDA":
                if rr["dev"] != kv["env:CUDA_VISIBLE_DEVICES"]:
                    errs.append(f"rank {r}: report device {rr['dev']} != CUDA_VISIBLE_DEVICES {kv['env:CUDA_VISIBLE_DEVICES']}")
                if not (rr["id"] == kv["gpu_uuid"] == kv["env:MPIBIND_GPU_UUID"]):
                    errs.append(f"rank {r}: report UUID {rr['id']}, device {kv['gpu_uuid']}, MPIBIND_GPU_UUID {kv['env:MPIBIND_GPU_UUID']}")
            else:
                if rr["dev"] != kv["env:ROCR_VISIBLE_DEVICES"]:
                    errs.append(f"rank {r}: report device {rr['dev']} != ROCR_VISIBLE_DEVICES {kv['env:ROCR_VISIBLE_DEVICES']}")
                if rr["id"] != kv["gpu_pci"]:
                    errs.append(f"rank {r}: report PCI {rr['id']} != device PCI {kv['gpu_pci']}")
            if not unbound and not fallback and kv["gpu_numa"] not in ("none", "-1") and kv["cpu_numa"] != kv["gpu_numa"]:
                errs.append(f"rank {r}: cores on NUMA {kv['cpu_numa']}, GPU on NUMA {kv['gpu_numa']}")
            gpu_load[kv["host"]][kv["gpu_pci"]] += 1

    if not unbound:
        for host, lst in per_host.items():
            seen = Counter(c for _, m in lst for c in m)
            dup = sorted(c for c, n in seen.items() if n > 1)
            if dup:
                errs.append(f"{host}: CPUs {dup[:8]} are bound to more than one rank")
    for host, load in gpu_load.items():
        if max(load.values()) - min(load.values()) > 1:
            errs.append(f"{host}: uneven ranks per GPU {dict(load)}")

    print(("FAIL " if errs else "PASS ") + name + f" ({len(ranks)} ranks)")
    for e in errs[:20]:
        print("    " + e)
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
