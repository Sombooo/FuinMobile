FROM gcr.io/oss-fuzz-base/base-builder@sha256:a8afac76d8d4c0a9df880108400a35421ba02a94fe6fe8bd6a11ce17bad5600f
COPY . $SRC/fuin_mobile
WORKDIR $SRC/fuin_mobile
COPY .clusterfuzzlite/build.sh $SRC/
