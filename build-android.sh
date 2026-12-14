#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
AVENROUTE_DIR="${AVENROUTE_DIR:-$ROOT_DIR/../AvenRoute}"
ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}"
NDK_VERSION="${NDK_VERSION:-27.0.12077973}"
NDK_BIN="$ANDROID_HOME/ndk/$NDK_VERSION/toolchains/llvm/prebuilt/linux-x86_64/bin"
FLUTTER="${FLUTTER:-flutter}"

export PATH="$HOME/.cargo/bin:$HOME/flutter/bin:$PATH"
export ANDROID_HOME
export CC_aarch64_linux_android="$NDK_BIN/aarch64-linux-android24-clang"
export AR_aarch64_linux_android="$NDK_BIN/llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$NDK_BIN/aarch64-linux-android24-clang"

echo "==> Building AvenRoute v0.3.4 (aarch64-linux-android)"
(cd "$AVENROUTE_DIR" && cargo build --release --locked --target aarch64-linux-android -j 2)

echo "==> Building kazenlo_native v0.3.2 (aarch64-linux-android)"
(cd "$ROOT_DIR/native" && cargo build --release --target aarch64-linux-android -j 2)

JNI_DIR="$ROOT_DIR/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$JNI_DIR"
cp "$AVENROUTE_DIR/target/aarch64-linux-android/release/AvenRoute" "$JNI_DIR/libavenroute.so"
cp "$ROOT_DIR/native/target/aarch64-linux-android/release/libkazenlo_native.so" "$JNI_DIR/libkazenlo_native.so"
"$NDK_BIN/llvm-strip" "$JNI_DIR/libavenroute.so" "$JNI_DIR/libkazenlo_native.so"

echo "==> Building Flutter Android Release APK (arm64-v8a)"
(cd "$ROOT_DIR" && "$FLUTTER" build apk --release --target-platform android-arm64)
cp "$ROOT_DIR/build/app/outputs/flutter-apk/app-release.apk" "$ROOT_DIR/dist/Kazenlo-0.3.2-android-arm64.apk"
echo "==> Done: $ROOT_DIR/dist/Kazenlo-0.3.2-android-arm64.apk"
