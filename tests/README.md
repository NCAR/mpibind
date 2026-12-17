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
- `fakes/` stand in for `mpiexec`, `numactl`, `nvidia-smi`, `lscpu`, `hostname`,
  `ddt`/`map`, plus `report`, an application that prints its binding and arguments.
  The fake `mpiexec` either records its argv (default) or, with
  `FAKE_MPI_MODE=spawn`, runs every rank with the MPI rank variables set.
- `fixtures/<node>/` hold the command output the fakes replay. They are
  **synthetic** for now (`fixtures/make-synthetic.py`); plan Step 2 replaces them
  with captures from real nodes.
- One test seam in the scripts: `gpu_bind` reads `MPIBIND_TEST_GPU_DIR` in place of
  `/proc/driver/nvidia/gpus` when it is set.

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
