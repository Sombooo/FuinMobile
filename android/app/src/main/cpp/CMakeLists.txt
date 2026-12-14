cmake_minimum_required(VERSION 3.18.1)
project(fuin_argon2 LANGUAGES C)

set(CMAKE_C_STANDARD 99)
set(CMAKE_C_STANDARD_REQUIRED ON)

set(ARGON2_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../../native/argon2")

add_library(fuin_argon2 SHARED
  "${ARGON2_ROOT}/src/argon2.c"
  "${ARGON2_ROOT}/src/core.c"
  "${ARGON2_ROOT}/src/encoding.c"
  "${ARGON2_ROOT}/src/ref.c"
  "${ARGON2_ROOT}/src/thread.c"
  "${ARGON2_ROOT}/src/blake2/blake2b.c"
)

target_include_directories(fuin_argon2 PRIVATE
  "${ARGON2_ROOT}/include"
  "${ARGON2_ROOT}/src"
)

target_compile_options(fuin_argon2 PRIVATE -O3 -Wall -Wno-unused-function)
target_link_libraries(fuin_argon2 PRIVATE log)
