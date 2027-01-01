#!/bin/bash -eu

$CC $CFLAGS $LIB_FUZZING_ENGINE -pthread \
  -I"$SRC/fuin_mobile/native/argon2/include" \
  -I"$SRC/fuin_mobile/native/argon2/src" \
  "$SRC/fuin_mobile/fuzz/argon2_fuzzer.c" \
  "$SRC/fuin_mobile/native/argon2/src/argon2.c" \
  "$SRC/fuin_mobile/native/argon2/src/core.c" \
  "$SRC/fuin_mobile/native/argon2/src/encoding.c" \
  "$SRC/fuin_mobile/native/argon2/src/ref.c" \
  "$SRC/fuin_mobile/native/argon2/src/thread.c" \
  "$SRC/fuin_mobile/native/argon2/src/blake2/blake2b.c" \
  -o "$OUT/argon2_fuzzer"
