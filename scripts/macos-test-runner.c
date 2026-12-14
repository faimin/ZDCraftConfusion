#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <sysexits.h>

// SwiftPM's macOS test products are bundles. Load their generated entry point
// in our own signed process so security-scoped bookmarks have an app-scope key.
int main(int argc, char **argv) {
    if (argc < 3 || strcmp(argv[1], "--test-bundle-path") != 0) {
        fprintf(stderr, "Usage: %s --test-bundle-path <executable> [test arguments]\n", argv[0]);
        return EX_USAGE;
    }

    void *bundle = dlopen(argv[2], RTLD_LAZY | RTLD_FIRST);
    if (bundle == NULL) {
        fprintf(stderr, "Unable to load test bundle: %s\n", dlerror());
        return EX_SOFTWARE;
    }

    int (*testMain)(int, char **) = (int (*)(int, char **))dlsym(bundle, "main");
    if (testMain == NULL) {
        fprintf(stderr, "Unable to find test entry point: %s\n", dlerror());
        dlclose(bundle);
        return EX_SOFTWARE;
    }
    // Preserve the test library's exit status, including assertion failures.
    // Swift's async main may exit directly instead of returning here.
    return testMain(argc, argv);
}
