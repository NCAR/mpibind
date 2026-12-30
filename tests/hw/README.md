# Hardware checks

PBS jobs that run mpibind on real Derecho and Casper nodes and compare its
binding report with what each rank actually gets. They complement the
login-node suite in `tests/` (which uses fakes) and are run before deploying.
Each job uses compute time, so run them deliberately, not on every commit.

| Job | Nodes | Checks |
|---|---|---|
| `derecho-cpu.pbs` | 2 Derecho CPU nodes, `develop` | cray-mpich and Open MPI layouts, oversubscription, MPMD, exit statuses, 254-rank limit |
| `derecho-gpu.pbs` | 2 Derecho GPU nodes, `develop` | GPU-local cores, threads, ranks sharing GPUs with and without MPS, GPU-aware MPI |
| `casper-htc.pbs` | 2 Casper HTC nodes | Open MPI across nodes: remote ranks get mpibind's variables |
| `casper-gpu-shared.pbs` | 2 of 4 GPUs on a Casper V100 node | GPU identity when the device cgroup renumbers GPUs, `UCX_TLS` |
| `casper-mi300a.pbs` | a Casper MI300A node | AMD GPUs, `ROCR_VISIBLE_DEVICES`, GPU-aware MPI over UCX with `rocm` |

Submit from the repository root (the jobs find mpibind and this directory
through `PBS_O_WORKDIR`):
```
qsub -A <project> tests/hw/derecho-cpu.pbs
qsub -A <project> tests/hw/derecho-gpu.pbs
qsub -A <project> -q casper@casper-pbs tests/hw/casper-htc.pbs        # from Derecho
```

Each job:
- builds `xthi.c`, which prints, for every rank, its CPU affinity, each OpenMP
  thread's affinity, the GPU it sees (UUID and PCI address) and the variables
  mpibind sets. GPU builds also run an `MPI_Allreduce` on a device buffer;
- runs several layouts by setting `PBS_SELECT` for each mpibind call, on the
  nodes the job has, and checks each with `check.py`: the report matches the
  real affinity, threads get one core each, ranks do not share cores, each
  rank sees exactly the GPU the report names, cores are on the GPU's NUMA
  node, ranks are spread evenly over GPUs, and the expected warnings and
  variables are present;
- on NVIDIA nodes, checks that only the first rank of each node runs nvidia-smi;
- checks exit statuses (the application's 3, usage errors 2) and that no
  temporary directories are left behind;
- prints launch times for plain mpiexec, this mpibind and the deployed one
  (`TIME` lines; for information);
- ends with an mpibind run whose program exits 3, so PBS must record
  `Exit_status = 3` and a job submitted with `-W depend=afterok:<job>` must
  never run.

Results are in the job's output file (`PASS`/`FAIL` lines and a total) and in
`/glade/derecho/scratch/$USER/mpibind-hw/<job name>.<job number>/`.
Set `MPIBIND=/path/to/mpibind` (`qsub -v MPIBIND=...`) to check another copy,
such as the deployed one after an update.
