// Only macOS sends open events. Elsewhere nothing ever waits.
#include <stddef.h>
#include <stdint.h>

void leech_macos_open_install(void) {}

uint64_t leech_macos_open_home(uint8_t *out, size_t cap) {
    (void)out;
    (void)cap;
    return 0;
}

uint64_t leech_macos_open_poll(uint8_t *out, size_t cap) {
    (void)out;
    (void)cap;
    return 0;
}

int32_t leech_macos_open_test_send(uint32_t kind, const uint8_t *items, size_t len) {
    (void)kind;
    (void)items;
    (void)len;
    return -1;
}
