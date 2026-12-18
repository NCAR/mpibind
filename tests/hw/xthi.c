/* xthi: report where each MPI rank and OpenMP thread may run, and which GPU it
 * sees, for tests/hw/check.py to compare with the mpibind binding report.
 *
 *   xthi [STATUS]    exit with STATUS (default 0) after MPI_Finalize
 *
 * One line per rank:
 *   XTHI rank=R host=H mask=CPUS threads=T0;T1;.. cpu_numa=N,.. ngpus=G
 *        gpu_pci=P gpu_uuid=U gpu_numa=N gpu_mpi=ok|fail|skip env:VAR=VAL ...
 * mask is the initial thread's affinity in main() (an OpenMP runtime may already have
 * narrowed it to the first place), threads the affinity of each OpenMP thread.
 * Build with -DUSE_CUDA or -DUSE_HIP for GPU jobs; gpu_mpi is then an
 * MPI_Allreduce on a device buffer (GPU-aware MPI). */
#define _GNU_SOURCE
#include <mpi.h>
#include <omp.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#if defined(USE_CUDA)
#include <cuda_runtime.h>
#define gpuGetDeviceCount cudaGetDeviceCount
#define gpuDeviceProp struct cudaDeviceProp
#define gpuGetDeviceProperties cudaGetDeviceProperties
#define gpuMalloc cudaMalloc
#define gpuMemcpy cudaMemcpy
#define gpuH2D cudaMemcpyHostToDevice
#define gpuD2H cudaMemcpyDeviceToHost
#define gpuFree cudaFree
#define gpuSuccess cudaSuccess
#define HAVE_GPU 1
#elif defined(USE_HIP)
#include <hip/hip_runtime_api.h>   /* C API; build with -D__HIP_PLATFORM_AMD__ */
#define gpuGetDeviceCount hipGetDeviceCount
#define gpuDeviceProp hipDeviceProp_t
#define gpuGetDeviceProperties hipGetDeviceProperties
#define gpuMalloc hipMalloc
#define gpuMemcpy hipMemcpy
#define gpuH2D hipMemcpyHostToDevice
#define gpuD2H hipMemcpyDeviceToHost
#define gpuFree hipFree
#define gpuSuccess hipSuccess
#define HAVE_GPU 1
#endif

/* a CPU list such as 0-3,64 */
static void mask_str(cpu_set_t *set, char *out, size_t len) {
  int c, start = -1, n = 0;
  out[0] = '\0';
  for (c = 0; c <= CPU_SETSIZE; c++) {
    int in = c < CPU_SETSIZE && CPU_ISSET(c, set);
    if (in && start < 0) start = c;
    if (!in && start >= 0) {
      if (c - 1 == start) n += snprintf(out + n, len - n, "%s%d", n ? "," : "", start);
      else n += snprintf(out + n, len - n, "%s%d-%d", n ? "," : "", start, c - 1);
      start = -1;
    }
  }
}

/* NUMA node of a CPU, from sysfs; -1 if unknown */
static int cpu_numa(int cpu) {
  char path[128];
  for (int n = 0; n < 64; n++) {
    snprintf(path, sizeof path, "/sys/devices/system/cpu/cpu%d/node%d", cpu, n);
    if (access(path, F_OK) == 0) return n;
  }
  return -1;
}

int main(int argc, char **argv) {
  int rank, status = argc > 1 ? atoi(argv[1]) : 0;
  static char line[65536], mask[8192], threads[32768], numas[512], host[256];
  cpu_set_t set;
  MPI_Init(&argc, &argv);
  MPI_Comm_rank(MPI_COMM_WORLD, &rank);
  gethostname(host, sizeof host);

  sched_getaffinity(0, sizeof set, &set);
  mask_str(&set, mask, sizeof mask);
  int seen[64] = {0}, nn = 0;
  for (int c = 0; c < CPU_SETSIZE; c++)
    if (CPU_ISSET(c, &set)) { int n = cpu_numa(c); if (n >= 0 && n < 64) seen[n] = 1; }
  numas[0] = '\0';
  for (int n = 0; n < 64; n++)
    if (seen[n]) nn += snprintf(numas + nn, sizeof numas - nn, "%s%d", nn ? "," : "", n);

  int nthreads = omp_get_max_threads();
  char (*tm)[256] = calloc(nthreads, 256);
#pragma omp parallel
  {
    cpu_set_t ts;
    sched_getaffinity(0, sizeof ts, &ts);   /* 0: the calling thread */
    mask_str(&ts, tm[omp_get_thread_num()], 256);
  }
  int tn = 0;
  threads[0] = '\0';
  for (int t = 0; t < nthreads; t++)
    tn += snprintf(threads + tn, sizeof threads - tn, "%s%s", t ? ";" : "", tm[t]);

  int ngpus = 0;
  char pci[64] = "none", uuid[64] = "none", gnuma[16] = "none", gmpi[8] = "skip";
#ifdef HAVE_GPU
  if (gpuGetDeviceCount(&ngpus) != gpuSuccess) ngpus = 0;
  if (ngpus > 0) {
    gpuDeviceProp p;
    gpuGetDeviceProperties(&p, 0);
    snprintf(pci, sizeof pci, "%04x:%02x:%02x.0", p.pciDomainID, p.pciBusID, p.pciDeviceID);
    unsigned char *u = (unsigned char *)&p.uuid;
    snprintf(uuid, sizeof uuid, "GPU-%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
             u[0], u[1], u[2], u[3], u[4], u[5], u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15]);
    char path[128];
    snprintf(path, sizeof path, "/sys/bus/pci/devices/%s/numa_node", pci);
    FILE *f = fopen(path, "r");
    if (f) { if (fscanf(f, "%15s", gnuma) != 1) strcpy(gnuma, "none"); fclose(f); }
    /* GPU-aware MPI: sum rank+1 over all ranks in a device buffer */
    double h = rank + 1, *d = NULL, want;
    int size;
    MPI_Comm_size(MPI_COMM_WORLD, &size);
    want = size * (size + 1) / 2.0;
    if (gpuMalloc((void **)&d, sizeof h) == gpuSuccess) {
      gpuMemcpy(d, &h, sizeof h, gpuH2D);
      MPI_Allreduce(MPI_IN_PLACE, d, 1, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
      gpuMemcpy(&h, d, sizeof h, gpuD2H);
      strcpy(gmpi, h == want ? "ok" : "fail");
      gpuFree(d);
    }
  }
#endif

  int n = snprintf(line, sizeof line,
                   "XTHI rank=%d host=%s mask=%s threads=%s cpu_numa=%s ngpus=%d gpu_pci=%s gpu_uuid=%s gpu_numa=%s gpu_mpi=%s",
                   rank, host, mask, threads, numas, ngpus, pci, uuid, gnuma, gmpi);
  const char *vars[] = {"OMP_NUM_THREADS", "OMP_PLACES", "OMP_PROC_BIND", "CUDA_VISIBLE_DEVICES",
                        "CUDA_DEVICE_ORDER", "ROCR_VISIBLE_DEVICES", "MPIBIND_GPU_UUID", "MPIBIND_GPU_BUS",
                        "MPICH_GPU_SUPPORT_ENABLED", "MPICH_OFI_NIC_POLICY", "UCX_TLS", NULL};
  for (int i = 0; vars[i]; i++) {
    const char *v = getenv(vars[i]);
    n += snprintf(line + n, sizeof line - n, " env:%s=%s", vars[i], v ? v : "unset");
  }
  printf("%s\n", line);
  fflush(stdout);
  MPI_Finalize();
  return status;
}
