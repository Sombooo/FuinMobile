#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARGON2_DIR="$ROOT_DIR/native/argon2"
OUT_DIR="$ROOT_DIR/build/native"
mkdir -p "$OUT_DIR"

OS="$(uname -s)"
if [[ "$OS" == "Darwin" ]]; then
  OUT_LIB="$OUT_DIR/libfuin_argon2.dylib"
else
  OUT_LIB="$OUT_DIR/libfuin_argon2.so"
fi

clang -O3 -std=c99 -shared -fPIC -pthread \
  -I"$ARGON2_DIR/include" \
  -I"$ARGON2_DIR/src" \
  "$ARGON2_DIR/src/argon2.c" \
  "$ARGON2_DIR/src/core.c" \
  "$ARGON2_DIR/src/encoding.c" \
  "$ARGON2_DIR/src/ref.c" \
  "$ARGON2_DIR/src/thread.c" \
  "$ARGON2_DIR/src/blake2/blake2b.c" \
  -o "$OUT_LIB"

echo "Built host Argon2 library: $OUT_LIB"
