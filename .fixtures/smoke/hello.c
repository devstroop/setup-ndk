#include <stdint.h>

int hello_add(int a, int b) { return a + b; }

__attribute__((visibility("default"))) const char* hello_version(void) {
    return "setup-ndk smoke";
}