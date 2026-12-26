// Only macOS sends open events and native desktop actions. Elsewhere these are no-ops.
#include <stddef.h>
#include <stdint.h>

void transfuse_macos_open_install(void) {}

uint64_t transfuse_macos_open_home(uint8_t *out, size_t cap) {
    (void)out;
    (void)cap;
    return 0;
}

uint64_t transfuse_macos_open_poll(uint8_t *out, size_t cap) {
    (void)out;
    (void)cap;
    return 0;
}

uint64_t transfuse_macos_open_pick_torrent(uint8_t *out, size_t cap) {
    (void)out;
    (void)cap;
    return 0;
}

uint64_t transfuse_macos_open_pick_dir(const uint8_t *initial, size_t init_len, uint8_t *out, size_t cap) {
    (void)initial;
    (void)init_len;
    (void)out;
    (void)cap;
    return 0;
}

int32_t transfuse_macos_open_reveal(const uint8_t *path, size_t len) {
    (void)path;
    (void)len;
    return -1;
}

int32_t transfuse_macos_open_copy(const uint8_t *text, size_t len) {
    (void)text;
    (void)len;
    return -1;
}

uint64_t transfuse_macos_open_paste(uint8_t *out, size_t cap) {
    (void)out;
    (void)cap;
    return 0;
}

void transfuse_macos_open_notify(const uint8_t *title, size_t tlen, const uint8_t *body, size_t blen) {
    (void)title;
    (void)tlen;
    (void)body;
    (void)blen;
}

void transfuse_macos_open_ensure_access(const uint8_t *path, size_t len) {
    (void)path;
    (void)len;
}

int32_t transfuse_macos_open_test_send(uint32_t kind, const uint8_t *items, size_t len) {
    (void)kind;
    (void)items;
    (void)len;
    return -1;
}

int32_t transfuse_macos_open_stream(const uint8_t *url, size_t length,
                                   const uint8_t *player, size_t player_length) {
    (void)url;
    (void)length;
    (void)player;
    (void)player_length;
    return -1;
}
