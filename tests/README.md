# Tests

Characterisation tests for `mpibind`, `cpu_bind` and `gpu_bind`. They run on a
login node or a laptop: no GPU, PBS job or network is needed.

```
tests/run.sh            # everything (40-90 s on a busy Derecho login node)
tests/run.sh --quick    # skip the invariant matrix (t_h_*)
tests/run.sh -v t_g     # only tests matching "t_g", showing failure output
```

## Results

| Result | Meaning |
|---|---|
| PASS  | behaves as expected |
| xfail | a known bug (review finding ID in brackets), still failing as expected |
| XPASS | a known bug now passes: delete its `xfail` line; the run fails until you do |
| FAIL  | a regression |
| skip  | a tool is missing (e.g. shellcheck) |

Known bugs in the invariant matrix are listed in `invariants-baseline.txt`. A line
that stops occurring fails the run too; regenerate with
`MPIBIND_UPDATE_BASELINE=1 tests/run.sh t_h` and review the diff.

## How it works

- `run.sh` runs each `test_*` function from `t_*.sh` in a clean environment
  (`env -i`) with `tests/fakes` first on `PATH`, in its own scratch directory.
- `fakes/` stand in for `mpiexec`, `numactl`, `nvidia-smi`, `hostname`,
  `ddt`/`map`, plus `report`, an application that prints its binding and arguments.
  The fake `lscpu` always fails: the scripts read the CPU topology from sysfs.
  The fake `mpiexec` either records its argv (default) or, with
  `FAKE_MPI_MODE=spawn`, runs every rank with the MPI rank variables set.
- `fixtures/<node>/` hold the command output the fakes replay. Most are captured on
  real nodes: submit `fixtures/capture.pbs` (read-only; usage in its header), then
  `fixtures/import-capture.sh CAPTURE_DIR NAME`. `capture-meta.txt` records the
  host, job and `PBS_SELECT`; `gpu_sysfs.txt` the PCI NUMA locality of each GPU.

  | Fixture | Node | Allocation |
  |---|---|---|
  | `derecho-cpu` | dec0289, 2x64 cores, 8 NUMA | whole node |
  | `derecho-gpu` | deg0075, 1x64 cores, 4 NUMA, 4 A100 | whole node |
  | `casper-a100` | casper44, 2x64 cores, 2 NUMA, 4 A100 | whole node |
  | `casper-v100-8` | casper08, 2x18 cores, 2 NUMA, 8 V100 | whole node |
  | `casper-v100-4-shared` | casper29, 4 cores and 2 of 4 V100 | shared |
  | `casper-htc` | crhtc65, 1x64 cores, 1 NUMA | shared, 8 cores |
  | `casper-mi300a` | casper60, 4x24 cores, 4 NUMA, 4 AMD MI300A | whole node |
  | `casper-v100-4` | casper25, 2x18 cores, 2 NUMA, 4 V100 | whole node |
  | `interleaved` | synthetic: GPUs sharing a NUMA node are not adjacent | whole node |

  Synthetic ones come from `fixtures/make-synthetic.py`. In a shared allocation the
  device cgroup hides the other GPUs: `nvidia-smi` numbers the allocated ones from 0,
  while `/proc/driver/nvidia/gpus` still lists them all and `/dev/nvidia<minor>` of the
  others is not accessible. `share_gpus` in `lib.sh` models that on a whole-node fixture.
  The driver's `/proc` and `/dev` files are built from `query_gpu.csv` and
  `proc_nvidia_gpus/` once per fixture per run (`use_nvidia`).
  AMD fixtures carry the KFD topology (`kfd/nodes/<n>/{gpu_id,properties}`) and
  every GPU fixture a sysfs PCI tree (`pci_devices/<bus>/numa_node`). The CPU
  topology the scripts read from `/sys/devices/system` is built from each fixture's
  captured `lscpu_p.out` by `fixtures/make-sysfs.py`, once per fixture per run
  (`use_sysfs` in `lib.sh`); test F15 checks the sysfs reader against the real
  `lscpu` on the machine running the tests. Casper's
  `amdgpu` queue requires `ngpus=4`, so AMD nodes are never shared by GPU.
- Test seams in the scripts, used when they are set: `gpu_bind` reads
  `MPIBIND_TEST_GPU_DIR` in place of `/proc/driver/nvidia/gpus` and
  `MPIBIND_TEST_DEV_DIR` in place of `/dev`, and both binders read
  `MPIBIND_TEST_SYS_DIR` in place of `/sys/devices/system`.

## Files

| File | Covers |
|---|---|
| `t_a_static.sh` | syntax, shellcheck (if installed), executable bits, final newline |
| `t_b_status.sh` | exit status and temporary-directory cleanup |
| `t_c_command.sh` | the exact `mpiexec` command line |
| `t_d_args.sh` | arguments reaching the application intact |
| `t_e_errors.sh` | error paths, logging, an end-to-end run |
| `t_f_cpu_bind.sh` | `cpu_bind` mappings |
| `t_g_gpu_bind.sh` | `gpu_bind` mappings |
| `t_h_invariants.sh` | invariants over fixtures x ranks x threads |

To run the quick suite before every commit: `ln -s ../../tests/pre-commit .git/hooks/pre-commit`
