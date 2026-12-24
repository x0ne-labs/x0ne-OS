/* Sets the NVIDIA confidential computing "GPUs ready" state, then reads it back.
 * nvmlSystemSetConfComputeGpusReadyState(1), the call behind `nvidia-smi conf-compute -srs 1`.
 * Exit 0: ready state 1 read back. Exit 1: NVML missing, a call failed, or not ready. */
#include <dlfcn.h>
#include <stdio.h>

typedef int (*init_fn)(void);
typedef int (*set_fn)(unsigned int);
typedef int (*get_fn)(unsigned int *);
typedef const char *(*err_fn)(int);

int main(void) {
    void *lib = dlopen("libnvidia-ml.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "gpu-ready: %s\n", dlerror()); return 1; }
    init_fn init = (init_fn)dlsym(lib, "nvmlInit_v2");
    set_fn set = (set_fn)dlsym(lib, "nvmlSystemSetConfComputeGpusReadyState");
    get_fn get = (get_fn)dlsym(lib, "nvmlSystemGetConfComputeGpusReadyState");
    err_fn str = (err_fn)dlsym(lib, "nvmlErrorString");
    if (!init || !set || !get) { fprintf(stderr, "gpu-ready: NVML symbol missing\n"); return 1; }
    int rc = init();
    if (rc != 0) { fprintf(stderr, "gpu-ready: nvmlInit_v2: %d %s\n", rc, str ? str(rc) : ""); return 1; }
    rc = set(1);
    if (rc != 0) { fprintf(stderr, "gpu-ready: set ready state: %d %s\n", rc, str ? str(rc) : ""); return 1; }
    unsigned int state = 0;
    rc = get(&state);
    if (rc != 0) { fprintf(stderr, "gpu-ready: get ready state: %d %s\n", rc, str ? str(rc) : ""); return 1; }
    printf("gpu-ready: ready state %u\n", state);
    return state == 1 ? 0 : 1;
}
