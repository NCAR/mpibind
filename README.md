# mpibind
## MPI binding utilities for the NCAR Derecho and Casper systems
mpibind launches MPI applications on Derecho and Casper and binds each rank, and
its OpenMP threads, to cores, plus a GPU for GPU jobs. It takes the layout from
the PBS select statement: you do not repeat rank, thread or GPU counts on the
launch line. The same launch line works with Cray MPICH, Open MPI and Intel MPI
(Intel MPI for CPU jobs only). Binding is done with standard Linux tools (sysfs,
numactl, nvidia-smi), not with the MPI library's own binding options.

## Usage
```
mpibind <program> [program arguments]
mpibind [mpibind options] -- <program> [program arguments]
```
For example `mpibind ./a.out`, or `mpibind --label -- ./a.out input.nml`.

When the first argument starts with `-`, everything up to the first `--` is
taken as mpibind options and everything after it is the program. Program
arguments are passed through unchanged, including arguments that contain spaces
or are empty. To run a program whose name starts with `-`, write `mpibind -- <program>`.

| Option | Effect |
|---|---|
| `-h`, `--help` | print help and exit |
| `--label` | prefix each line of output with its MPI rank |
| `--line-buffer` | line-buffer MPI output (Intel MPI has no equivalent, so the option is dropped) |
| `--pass-flags="flags"` | pass flags to mpiexec without translation; separate several with commas or spaces. Flags must suit the loaded MPI library |
| `--ddt` | run under the Linaro DDT debugger |
| `--ddt-connect` | `--ddt` with `--connect` |
| `--ddt-offline` | `--ddt` with `--offline` |
| `--ddt-flags="flags"` | pass flags to DDT, as for `--pass-flags` |
| `--map` | run under the Linaro MAP profiler |
| `--map-connect` | `--map` with `--connect` |
| `--map-profile` | `--map` with `--profile` |
| `--map-flags="flags"` | pass flags to MAP, as for `--pass-flags` |

With `--ddt` or `--map`, mpibind loads the default `linaro-forge` module if the
tool is not on `PATH`. For GPU jobs it also sets `CUDA_DEBUGGER_SOFTWARE_PREEMPTION=1`.

## The layout comes from PBS
mpibind reads `PBS_SELECT`. Each chunk (`N:ncpus=...:mpiprocs=...`; chunks are
joined by `+`) becomes one segment of the mpiexec command, so jobs with several
chunk types are supported.

- `mpiprocs`: ranks per node. Defaults to 1 when the select statement does not
  give it, so that one rank is still bound rather than free to move between cores.
- `ompthreads`: OpenMP threads per rank. Defaults to 1, and is passed to each
  rank as `OMP_NUM_THREADS`.
- `ngpus`: if greater than 0, the chunk's ranks are bound to GPUs as well.
- On Derecho, `mpiprocs` above 254 is an error: the Slingshot-11 network has
  resources for at most 254 ranks per node.

mpibind must run inside a PBS job with Cray MPICH, Open MPI or Intel MPI loaded
as an Lmod module (`LMOD_FAMILY_MPI`).

## How ranks are bound
Each rank gets one core per OpenMP thread, and uses one hardware thread of each
core. mpibind sets `OMP_PLACES=threads` and `OMP_PROC_BIND=close` unless you
have set them.

**CPU jobs.**
- On a whole node, ranks are split evenly between the sockets and packed from
  the start of each socket. If a socket's share of ranks does not fit on it,
  ranks are packed contiguously across the node instead.
- On a shared node, ranks are packed contiguously over the cores PBS allocated,
  and a note says that only part of the node is in use.

**GPU jobs.**
- The GPU vendor is detected on each node: NVIDIA through the driver's files in
  `/proc` (the first rank on each node also runs nvidia-smi, for the compute
  mode), AMD (Casper MI300A) through the kernel's KFD topology in sysfs.
- Ranks are spread evenly over the node's GPUs, with consecutive ranks on the
  same GPU (6 ranks on 4 GPUs: 0 0 1 1 2 3).
- Each rank is bound to cores on its GPU's NUMA node. If that is not possible
  (no NUMA information for a GPU, or too few cores on a NUMA node), ranks are
  packed contiguously instead, with a warning.
- More ranks than GPUs: the warning says how the ranks will share each GPU.
  - NVIDIA with the MPS daemon running: through MPS.
  - NVIDIA in Default compute mode without MPS: by time slicing; starting MPS
    (`nvidia-cuda-mps-control -d`) usually performs better.
  - NVIDIA in Exclusive_Process mode without MPS: only one rank per GPU can use
    it, so start MPS first.
  - AMD: by time slicing.
- If the first chunk names a `gpu_type` that does not match the vendor of the
  GPUs on the node mpibind runs on, mpibind warns and binds for the GPUs it finds.

**Oversubscribed nodes.** If ranks × threads is more than the cores available,
no rank on that node is bound, `OMP_PLACES` and `OMP_PROC_BIND` are not set, and
a warning says so. Stacking several ranks on the same cores performs worse than
letting the OS schedule them.

Warnings about a node's binding are printed once per node, by its first rank,
and start with `mpibind: warning: <hostname>:`.

## Binding report
When the job has at most 32000 ranks, mpibind writes a binding report to
`mpibind.<job number>.log` in the directory it was run from. A second mpibind
call in the same job writes `mpibind.<job number>.2.log`, and so on. If that
directory is not writable, the report goes to `TMPDIR` and a warning gives its
path. If `TMPDIR` cannot be used either, the job runs without a report. A report
that cannot be written never changes the exit status.

## Exit status
| Status | Meaning |
|---|---|
| mpiexec's status | the application ran: mpibind returns mpiexec's exit status |
| 1 | an error before launch, e.g. not in a PBS job, no supported MPI library, a malformed select statement, more than 254 ranks per node on Derecho, Intel MPI with GPUs |
| 2 | a usage error: no program given, or an unrecognized option |
| 128+N | mpibind was stopped by signal N (INT, TERM or HUP), e.g. 143 for TERM |

## Environment variables
Set by mpibind (a value you have already set is kept, except where noted):

| Variable | Set to |
|---|---|
| `OMP_NUM_THREADS` | `ompthreads` from the select statement (always set) |
| `OMP_PLACES`, `OMP_PROC_BIND` | `threads`, `close`; not set when the node is oversubscribed |
| `TMPDIR` | `/glade/derecho/scratch/$USER/tmp` if unset; it holds the temporary report files |
| `MPICH_GPU_SUPPORT_ENABLED` | `1` (GPU jobs, Cray MPICH) |
| `MPICH_OFI_NIC_POLICY` | `GPU` (GPU jobs) |
| `CUDA_VISIBLE_DEVICES` | the rank's GPU, as the nvidia-smi index (NVIDIA; always set) |
| `CUDA_DEVICE_ORDER` | `PCI_BUS_ID`, so that CUDA numbers GPUs as nvidia-smi does (NVIDIA) |
| `ROCR_VISIBLE_DEVICES` | the rank's GPU, as the ROCm index (AMD; always set) |
| `MPIBIND_GPU_UUID` | the rank's GPU UUID (NVIDIA; always set) |
| `MPIBIND_GPU_BUS` | the rank's GPU PCI address, e.g. `0000:41:00.0` (always set) |
| `UCX_TLS` | `dc_x,self,sm,cuda` or `dc_x,self,sm,rocm` (GPU jobs with Open MPI on Casper) |
| `CUDA_DEBUGGER_SOFTWARE_PREEMPTION` | `1` (GPU jobs under `--ddt` or `--map`; always set) |

Read by mpibind: `PBS_SELECT`, `PBS_NODEFILE`, `PBS_JOBID`, `LMOD_FAMILY_MPI`,
`TMPDIR`, and `CUDA_MPS_PIPE_DIRECTORY` (to find a running MPS daemon; default
`/tmp/nvidia-mps`).

With Open MPI on Casper, mpibind also adds `--mca pml ucx --mca pml_ucx_async_progress 0 --mca coll ^ucc`
to mpiexec, which avoids hangs on Casper's RoCE network.

## CPU binding example (Derecho)
### PBS script
```shell
#!/bin/bash -l
#PBS -A <project code>
#PBS -N hybrid_cpu
#PBS -j oe
#PBS -q main
#PBS -l walltime=00:30:00
#PBS -l select=2:ncpus=128:mpiprocs=2:ompthreads=4

module --force purge
module load ncarenv craype cce ncarcompilers cray-mpich

export TMPDIR=/glade/derecho/scratch/$USER/tmp
mpibind ./hybrid_cpu.exe
```

### Binding report (mpibind.<job number>.log)
```
Chunk info
  2:ncpus=128:mpiprocs=2:ompthreads=4:mem=235GB:Qlist=cpu:ngpus=0:os=opensuse15
-- -- -- --
MPI exec line:
  mpiexec -n 4 -ppn 2 --cpu-bind none -env OMP_NUM_THREADS=4 /glade/u/apps/opt/mpitools/mpibind/cpu_bind ./hybrid_cpu.exe
-- -- -- --
Binding Report:
rank: 0, cores: 0-3
rank: 1, cores: 64-67
rank: 2, cores: 0-3
rank: 3, cores: 64-67
```
The two ranks on each node are on different sockets (cores 0-63 and 64-127).

### Application output
```
MPI Task   0, OpenMP thread 0 of 4 (cpu 0 of dec0146)
              OpenMP thread 1 of 4 (cpu 1 of dec0146)
              OpenMP thread 2 of 4 (cpu 2 of dec0146)
              OpenMP thread 3 of 4 (cpu 3 of dec0146)
MPI Task   1, OpenMP thread 0 of 4 (cpu 64 of dec0146)
              OpenMP thread 1 of 4 (cpu 65 of dec0146)
              OpenMP thread 2 of 4 (cpu 66 of dec0146)
              OpenMP thread 3 of 4 (cpu 67 of dec0146)
MPI Task   2, OpenMP thread 0 of 4 (cpu 0 of dec0150)
...
```

## GPU binding example (Derecho)
### PBS script
```shell
#!/bin/bash -l
#PBS -A <project code>
#PBS -N mpi_gpu
#PBS -j oe
#PBS -q main
#PBS -l walltime=00:30:00
#PBS -l select=2:ncpus=64:mpiprocs=4:ngpus=4

module --force purge
module load ncarenv craype nvhpc ncarcompilers cray-mpich cuda

export TMPDIR=/glade/derecho/scratch/$USER/tmp
mpibind ./mpi_gpu.exe
```

### Binding report
```
Chunk info
  2:ncpus=64:mpiprocs=4:ngpus=4:ompthreads=1:mem=480GB:Qlist=gpu:os=opensuse15
-- -- -- --
MPI exec line:
  mpiexec -n 8 -ppn 4 --cpu-bind none -env OMP_NUM_THREADS=1 /glade/u/apps/opt/mpitools/mpibind/gpu_bind ./mpi_gpu.exe
-- -- -- --
Binding Report:
rank: 0, cores: 48, CUDA DEVICE: 0, UUID: GPU-e5342b55-89b4-7646-5486-901abec748fb
rank: 1, cores: 32, CUDA DEVICE: 1, UUID: GPU-087c285d-81f4-8298-4941-79302e46f3e2
rank: 2, cores: 16, CUDA DEVICE: 2, UUID: GPU-22261884-a780-b1e9-1c7c-fd505aa7f1c9
rank: 3, cores: 0, CUDA DEVICE: 3, UUID: GPU-43d0d294-1e99-2bf0-5ce6-f806fe0f3fed
rank: 4, cores: 48, CUDA DEVICE: 0, UUID: GPU-...
rank: 5, cores: 32, CUDA DEVICE: 1, UUID: GPU-...
rank: 6, cores: 16, CUDA DEVICE: 2, UUID: GPU-...
rank: 7, cores: 0, CUDA DEVICE: 3, UUID: GPU-...
```
On a Derecho GPU node, GPU 0 is attached to NUMA node 3 (cores 48-63) and GPU 3
to NUMA node 0 (cores 0-15), so each rank's core is on its GPU's NUMA node.
Because `CUDA_VISIBLE_DEVICES` holds a single GPU, each rank sees its GPU as CUDA
device 0. `MPIBIND_GPU_UUID` identifies the physical GPU.

### More ranks than GPUs
With `select=1:ncpus=64:mpiprocs=8:ngpus=4`, pairs of consecutive ranks share a
GPU, and the first rank warns:
```
mpibind: warning: deg0067: 8 ranks share 4 GPUs (2 ranks per GPU, consecutive ranks on the same GPU); without the MPS daemon they time-slice each GPU (compute mode Default), and starting MPS (nvidia-cuda-mps-control -d) usually performs better
```
```
rank: 0, cores: 48, CUDA DEVICE: 0, UUID: GPU-e5342b55-89b4-7646-5486-901abec748fb
rank: 1, cores: 49, CUDA DEVICE: 0, UUID: GPU-e5342b55-89b4-7646-5486-901abec748fb
rank: 2, cores: 32, CUDA DEVICE: 1, UUID: GPU-087c285d-81f4-8298-4941-79302e46f3e2
...
rank: 7, cores: 1, CUDA DEVICE: 3, UUID: GPU-43d0d294-1e99-2bf0-5ce6-f806fe0f3fed
```

## AMD GPU example (Casper MI300A)
With `#PBS -l select=1:ncpus=192:mpiprocs=4:ngpus=4:gpu_type=mi300a` and Open MPI:
```
MPI exec line:
  mpiexec --mca pml ucx --mca pml_ucx_async_progress 0 --mca coll ^ucc -np 4 --map-by ppr:4:node --bind-to none --oversubscribe -x OMP_NUM_THREADS=1 -x TMPDIR /glade/u/apps/opt/mpitools/mpibind/gpu_bind ./mpi_gpu.exe
-- -- -- --
Binding Report:
rank: 0, cores: 0, ROCR DEVICE: 0, PCI: 0000:02:00.0
rank: 1, cores: 24, ROCR DEVICE: 1, PCI: 0000:41:00.0
rank: 2, cores: 48, ROCR DEVICE: 2, PCI: 0000:82:00.0
rank: 3, cores: 72, ROCR DEVICE: 3, PCI: 0000:c1:00.0
```
Each MI300A is on its own NUMA node of 24 cores, so rank g gets the first core of
NUMA node g. Each rank also gets `UCX_TLS=dc_x,self,sm,rocm`.

## Tests
`tests/run.sh` runs the test suite on a login node, without PBS, GPUs or MPI. It
uses node topologies captured on Derecho and Casper, which are also the source
of the examples above. See [tests/README.md](tests/README.md).
