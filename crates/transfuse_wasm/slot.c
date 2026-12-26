// Each single-threaded WebAssembly instance owns one opaque Blood box handle.
static unsigned long long deck;
unsigned long long transfuse_wasm_slot(void) { return deck; }
void transfuse_wasm_store(unsigned long long id) { deck = id; }
