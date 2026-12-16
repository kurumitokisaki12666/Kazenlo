#!/usr/bin/env bash
set -euo pipefail
# Distribution only. Local unsigned checks use :app:assembleRelease.
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
AVENROUTE_DIR="${AVENROUTE_DIR:-$ROOT_DIR/../AvenRoute}"
ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}"
NDK_VERSION=27.0.12077973
NDK_BIN="$ANDROID_HOME/ndk/$NDK_VERSION/toolchains/llvm/prebuilt/linux-x86_64/bin"
FLUTTER="${FLUTTER:-flutter}"
APKSIGNER="$ANDROID_HOME/build-tools/35.0.0/apksigner"
export PATH="$HOME/.cargo/bin:$HOME/flutter/bin:$PATH"
export ANDROID_HOME
export CC_aarch64_linux_android="$NDK_BIN/aarch64-linux-android24-clang"
export AR_aarch64_linux_android="$NDK_BIN/llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"

: "${KAZENLO_KEYSTORE:?missing release keystore}" "${KAZENLO_KEY_ALIAS:?missing release alias}"
: "${KAZENLO_STORE_PASSWORD:?missing store password}" "${KAZENLO_KEY_PASSWORD:?missing key password}"
: "${KAZENLO_CERT_SHA256:?missing trusted release certificate SHA-256}"
[[ "$KAZENLO_KEYSTORE" = /* && -f "$KAZENLO_KEYSTORE" && "$KAZENLO_CERT_SHA256" =~ ^[[:xdigit:]]{64}$ ]] || exit 1
core="$(git -C "$AVENROUTE_DIR" rev-parse HEAD)"
app="$(git -C "$ROOT_DIR" rev-parse HEAD)"
[[ "$core" == "$(cat "$ROOT_DIR/avenroute.rev")" ]] || { echo "Unexpected core revision" >&2; exit 1; }
for repo in "$AVENROUTE_DIR" "$ROOT_DIR"; do
  [[ -z "$(git -C "$repo" status --porcelain)" ]] || { echo "Dirty source tree" >&2; exit 1; }
done
cd "$ROOT_DIR"
version="$(awk '/^version:/ {split($2,v,"+"); print v[1]}' pubspec.yaml)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
(cd "$AVENROUTE_DIR" && cargo build --release --locked --target aarch64-linux-android -j 1)
(cd native && cargo build --release --locked --target aarch64-linux-android -j 1)
JNI_DIR="$ROOT_DIR/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$JNI_DIR" dist
src="$AVENROUTE_DIR/target/aarch64-linux-android/release/AvenRoute"
cp "$src" "$JNI_DIR/libavenroute.so"
cp native/target/aarch64-linux-android/release/libkazenlo_native.so "$JNI_DIR/libkazenlo_native.so"
"$NDK_BIN/llvm-strip" "$JNI_DIR/libavenroute.so" "$JNI_DIR/libkazenlo_native.so"
"$FLUTTER" pub get --enforce-lockfile
"$FLUTTER" build apk --no-pub --release --target-platform android-arm64
apk=build/app/outputs/flutter-apk/app-release.apk
cert="$("$APKSIGNER" verify --print-certs "$apk")"
digest="$(awk '/^Signer #1 certificate SHA-256 digest:/ {print $NF}' <<<"$cert")"
if [[ "${digest,,}" != "${KAZENLO_CERT_SHA256,,}" ]] || grep -Eiq 'Android Debug|Signer #2 certificate' <<<"$cert"; then
  echo "Refusing unexpected signing identity" >&2
  exit 1
fi
artifact="dist/Kazenlo-$version-android-arm64.apk"
embedded="$(unzip -p "$apk" lib/arm64-v8a/libavenroute.so | sha256sum | cut -d' ' -f1)"
[[ "$embedded" = "$(sha256sum "$JNI_DIR/libavenroute.so" | cut -d' ' -f1)" ]]
cp "$apk" "$artifact"
{
  printf 'Kazenlo %s\nAvenRoute %s\nNDK %s\ncertificate %s\n' "$app" "$core" "$NDK_VERSION" "$digest"
  printf 'core-before-strip %s\ncore-in-apk %s\n' "$(sha256sum "$src" | cut -d' ' -f1)" "$embedded"
  sha256sum "$artifact"
} > "$artifact.manifest"
