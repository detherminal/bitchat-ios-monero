#!/usr/bin/env bash
set -euo pipefail

package_dir=$(cd "$(dirname "$0")" && pwd -P)
monero_tag=v0.18.5.4
monero_commit=85f036ba7019cd36f08e8a38a27c37ea7b522618
jobs=${BITMONERO_BUILD_JOBS:-5}
platform=${1:-ios}

case "$platform" in
    ios)
        xcrun --sdk iphoneos --show-sdk-path >/dev/null
        xcrun --sdk iphonesimulator --show-sdk-path >/dev/null
        xcodebuild -version
        ;;
    macos) xcrun --sdk macosx --show-sdk-path >/dev/null ;;
    *) printf 'Usage: %s [ios|macos]\n' "$0" >&2; exit 2 ;;
esac

patch="$package_dir/Native/apple-build.patch"
patch_hash=$(shasum -a 256 "$patch" | cut -c 1-16)
build_dir="${BITMONERO_BUILD_DIR:-"$package_dir/build"}/$monero_tag-$patch_hash"
mkdir -p "$build_dir"
build_dir=$(cd "$build_dir" && pwd -P)
source_dir="$build_dir/monero"

if [[ ! -d "$source_dir/.git" ]]; then
    git clone --depth 1 --branch "$monero_tag" https://github.com/monero-project/monero.git "$source_dir"
fi
if [[ "$(git -C "$source_dir" rev-parse HEAD)" != "$monero_commit" ]]; then
    printf 'Expected Monero source revision %s in the build directory.\n' "$monero_commit" >&2
    exit 1
fi
git -C "$source_dir" submodule update --init --depth 1
if git -C "$source_dir" diff --quiet; then
    git -C "$source_dir" apply --unidiff-zero "$patch"
fi
if ! git -C "$source_dir" diff --no-ext-diff --no-color --unified=0 | cmp -s - "$patch"; then
    printf 'The Monero checkout does not match the pinned source and Apple patch.\n' >&2
    exit 1
fi

export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH=$(git -C "$source_dir" log -1 --format=%ct)
export ZERO_AR_DATE=1

configure() {
    cmake -S "$package_dir/Native" -B "$1" -G Ninja \
        -DMONERO_SOURCE="$source_dir" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "${@:2}"
}

if [[ "$platform" == macos ]]; then
    # Host-only smoke build. Use installed Homebrew libraries to exercise the bridge.
    host_build="$build_dir/macos-build"
    prefixes="$(brew --prefix boost);$(brew --prefix unbound);$(brew --prefix libsodium);$(brew --prefix zeromq)"
    configure "$host_build" -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
        -DOPENSSL_ROOT_DIR="$(brew --prefix openssl@3)" -DCMAKE_PREFIX_PATH="$prefixes" \
        -DUNBOUND_LIBRARIES="$(brew --prefix unbound)/lib/libunbound.dylib"
    cmake --build "$host_build" --parallel "$jobs"
    ctest --test-dir "$host_build" --output-on-failure
    exit
fi

build_slice() {
    local sdk=$1 arch=$2 triple=$3 host=$4 openssl_target=$5 expected_platform=$6
    local sdk_path cc cxx prefix slice binary
    sdk_path=$(xcrun --sdk "$sdk" --show-sdk-path)
    cc="$(xcrun --sdk "$sdk" --find clang) -target $triple -isysroot $sdk_path"
    cxx="$(xcrun --sdk "$sdk" --find clang++) -target $triple -isysroot $sdk_path"
    prefix="$source_dir/contrib/depends/$host"
    slice="$build_dir/$sdk-$arch"

    # Reuse the release's verified source hashes and static dependency recipes.
    # Separate cache identities prevent the two arm64 SDKs from sharing archives.
    make -C "$source_dir/contrib/depends" -j"$jobs" HOST="$host" \
        "HOST_ID_SALT=$triple-$(xcrun --sdk "$sdk" --show-sdk-build-version)" \
        "darwin_CC=$cc" "darwin_CXX=$cxx" \
        native_packages= darwin_native_packages= \
        'packages=boost openssl zeromq libiconv expat unbound sodium' \
        "openssl_config_opts_${host%%-*}_darwin=$openssl_target no-asm"

    configure "$slice" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR="$arch" \
        -DCMAKE_OSX_SYSROOT="$sdk_path" -DCMAKE_OSX_ARCHITECTURES="$arch" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_FIND_ROOT_PATH="$prefix" -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
        -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY \
        -DCMAKE_PREFIX_PATH="$prefix" -DBOOST_ROOT="$prefix" -DOPENSSL_ROOT_DIR="$prefix" \
        -DOPENSSL_USE_STATIC_LIBS=ON
    cmake --build "$slice" --parallel "$jobs" --target BitMoneroNative

    binary="$slice/BitMoneroNative.framework/BitMoneroNative"
    xcrun lipo -verify_arch "$arch" "$binary"
    xcrun vtool -show-build "$binary" | grep -Eq "platform +$expected_platform$"
    if xcrun otool -L "$binary" | tail -n +2 | awk '
        $1 !~ /^\/(usr\/lib|System\/Library\/Frameworks)\// &&
        $1 != "@rpath/BitMoneroNative.framework/BitMoneroNative" { print; bad=1 }
        END { exit !bad }
    '; then
        printf 'Unexpected dylib dependency in the Monero %s %s slice.\n' "$sdk" "$arch" >&2
        exit 1
    fi
}

build_slice iphoneos arm64 arm64-apple-ios17.0 aarch64-apple-darwin ios64-xcrun IOS
build_slice iphonesimulator arm64 arm64-apple-ios17.0-simulator aarch64-apple-darwin iossimulator-xcrun IOSSIMULATOR

output_dir="$package_dir/Frameworks/BitMoneroNative.xcframework"
mkdir -p "$package_dir/Frameworks"
staging_dir=$(mktemp -d "$package_dir/Frameworks/.monero.XXXXXX")
cleanup() {
    if [[ ! -e "$output_dir" && -e "$staging_dir/previous.xcframework" ]]; then
        mv "$staging_dir/previous.xcframework" "$output_dir" || return
    fi
    rm -rf "$staging_dir"
}
trap cleanup EXIT

simulator="$staging_dir/BitMoneroNative.framework"
ditto "$build_dir/iphonesimulator-arm64/BitMoneroNative.framework" "$simulator"
if printf 'int main(void) { return 0; }\n' | xcrun --sdk iphonesimulator clang \
    -target x86_64-apple-ios17.0-simulator -x c - -o "$staging_dir/simulator-probe" 2>/dev/null; then
    build_slice iphonesimulator x86_64 x86_64-apple-ios17.0-simulator x86_64-apple-darwin iossimulator-xcrun IOSSIMULATOR
    xcrun lipo -create \
        "$build_dir/iphonesimulator-arm64/BitMoneroNative.framework/BitMoneroNative" \
        "$build_dir/iphonesimulator-x86_64/BitMoneroNative.framework/BitMoneroNative" \
        -output "$simulator/BitMoneroNative"
else
    printf 'The selected iOS Simulator SDK links arm64 only.\n'
fi

xcodebuild -create-xcframework \
    -framework "$build_dir/iphoneos-arm64/BitMoneroNative.framework" \
    -framework "$simulator" -output "$staging_dir/BitMoneroNative.xcframework"
if [[ -e "$output_dir" ]]; then
    mv "$output_dir" "$staging_dir/previous.xcframework"
fi
mv "$staging_dir/BitMoneroNative.xcframework" "$output_dir"
find "$output_dir" -name BitMoneroNative -type f -exec shasum -a 256 {} \;
