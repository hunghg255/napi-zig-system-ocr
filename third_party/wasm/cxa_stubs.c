// wasm32-wasi has no C++ exceptions (Zig builds libc++abi without them), but
// Tesseract and libc++'s headers contain `throw` for errors that should not
// happen. Throwing ends the instance with a message instead (a trap: the JS
// call fails with a RuntimeError).
#include <stdio.h>
#include <stdlib.h>

void *__cxa_allocate_exception(size_t size) { return malloc(size); }

void __cxa_free_exception(void *exception) { free(exception); }

_Noreturn void __cxa_throw(void *exception, void *type, void (*destructor)(void *)) {
  (void)exception;
  (void)type;
  (void)destructor;
  fputs("system-ocr: Tesseract threw a C++ exception, which WebAssembly builds cannot handle\n", stderr);
  abort();
}

// Leptonica refers to these (shelling out, temp files); WASI has neither.
#include <errno.h>
int system(const char *command) {
  (void)command;
  errno = ENOSYS;
  return -1;
}
int mkstemp(char *template_) {
  (void)template_;
  errno = ENOSYS;
  return -1;
}
