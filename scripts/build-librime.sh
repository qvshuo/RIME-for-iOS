#!/usr/bin/env bash
set -euo pipefail
[[ $# == 0 ]] || { echo "usage: $0" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export RIME_ROOT="${RIME_ROOT:-$ROOT/../librime}"
export DEPENDENCY_MANIFEST="${DEPENDENCY_MANIFEST:-$ROOT/Frameworks/versions.json}"
DEPS_DIR="$RIME_ROOT/deps"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rime-ios-build.XXXXXX")"
INSTALL_DIR="$BUILD_DIR/install"
export FRAMEWORKS_DIR="${FRAMEWORKS_DIR:-$ROOT/Frameworks}"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-26.0}"

"$ROOT/scripts/verify-dependencies.sh" --prepare
read -r BOOST_VERSION LUA_VERSION IOS_CMAKE_VERSION < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
print(m["boost"].replace(".", "_"), m["lua"], m["ios_cmake"])
' "$DEPENDENCY_MANIFEST")
tar -xf "$DEPS_DIR/boost_$BOOST_VERSION.tar.bz2" -C "$BUILD_DIR"
tar -xf "$DEPS_DIR/lua-$LUA_VERSION.tar.gz" -C "$BUILD_DIR"
export BOOST_ROOT="$BUILD_DIR/boost_$BOOST_VERSION"
export RIME_PLUGINS="librime-lua librime-octagram"
export RIME_LUA_SOURCE="$BUILD_DIR/lua-$LUA_VERSION/src"
(cd "$BOOST_ROOT" && ./bootstrap.sh --with-toolset=clang --with-libraries=filesystem,regex,atomic)
IOS_CMAKE_DIR="${IOS_CMAKE_DIR:-$ROOT/.build/ios-cmake-$IOS_CMAKE_VERSION}"
IOS_CMAKE="$IOS_CMAKE_DIR/ios.toolchain.cmake"

# 保留自定义工具链目录；默认缓存在项目内，重启后不必重新下载。
ensure_toolchain() {
  [[ -f "$IOS_CMAKE" ]] && return
  mkdir -p "$BUILD_DIR" "$IOS_CMAKE_DIR"
  local archive
  archive="$(mktemp "$BUILD_DIR/toolchain.XXXXXX")"
  trap 'rm -f "$archive"' EXIT
  curl --fail --location --retry 3 \
    "https://github.com/leetal/ios-cmake/archive/refs/tags/$IOS_CMAKE_VERSION.tar.gz" -o "$archive"
  tar -xzf "$archive" --strip-components=1 -C "$IOS_CMAKE_DIR"
  rm -f "$archive"
  trap - EXIT
  [[ -f "$IOS_CMAKE" ]] || { echo "error: missing $IOS_CMAKE" >&2; exit 1; }
}

# Configure the per-platform variables used by every build_* function.
# Must be called once per platform at the top of a build iteration.
set_platform() {
  local p="$1"
  PLATFORM="$p"
  case "$p" in
    SIMULATORARM64)
      ARCH="arm64"
      SDK="iphonesimulator"
      MIN_FLAG="-mios-simulator-version-min"
      ;;
    OS64)
      ARCH="arm64"
      SDK="iphoneos"
      MIN_FLAG="-miphoneos-version-min"
      ;;
    *)
      echo "Unknown PLATFORM=$p"
      exit 1
      ;;
  esac

  SDK_PATH=$(xcrun --sdk "$SDK" --show-sdk-path)
  CMAKE_ARGS=(
    -DCMAKE_TOOLCHAIN_FILE="$IOS_CMAKE"
    -DPLATFORM="$p"
    -DDEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
    -DCMAKE_INSTALL_PREFIX="$INSTALL_DIR/$p"
    -DCMAKE_BUILD_TYPE=Release
    -DBUILD_SHARED_LIBS=OFF
  )

  mkdir -p "$INSTALL_DIR/$p"
}

build_boost() {
  echo "=== Building Boost for $PLATFORM ==="
  (cd "$BOOST_ROOT" && ./b2 -q -j"$JOBS" \
    --with-filesystem --with-regex --with-atomic \
    toolset=darwin target-os=iphone architecture=arm address-model=64 \
    cxxflags="-arch $ARCH $MIN_FLAG=$DEPLOYMENT_TARGET -isysroot $SDK_PATH" \
    link=static variant=release threading=multi \
    --build-dir="$BUILD_DIR/boost-$PLATFORM" --prefix="$INSTALL_DIR/$PLATFORM" install)
}

build_dep() {
  local name="$1"
  shift
  cmake -S "$DEPS_DIR/$name" -B "$BUILD_DIR/$name-$PLATFORM" "${CMAKE_ARGS[@]}" "$@"
  cmake --build "$BUILD_DIR/$name-$PLATFORM" --target install -j"$JOBS"
}

build_librime() {
  echo "=== Building librime for $PLATFORM ==="
  SRC="$RIME_ROOT"
  BUILD="$BUILD_DIR/librime-$PLATFORM"
  cmake -S "$SRC" -B "$BUILD" "${CMAKE_ARGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_STATIC=ON \
    -DBUILD_MERGED_PLUGINS=ON \
    -DENABLE_EXTERNAL_PLUGINS=OFF \
    -DBUILD_TEST=OFF \
    -DBUILD_TOOLS=OFF \
    -DBOOST_ROOT="$BOOST_ROOT" \
    -DBoost_DIR="$INSTALL_DIR/$PLATFORM/lib/cmake/Boost-${BOOST_VERSION//_/.}" \
    -DCMAKE_PREFIX_PATH="$INSTALL_DIR/$PLATFORM" \
    -DCMAKE_FIND_ROOT_PATH="$INSTALL_DIR/$PLATFORM"
  cmake --build "$BUILD" --target install -j"$JOBS"
}

make_xcframework() {
  xcodebuild -create-xcframework \
    -library "$INSTALL_DIR/SIMULATORARM64/lib/$2" \
    -library "$INSTALL_DIR/OS64/lib/$2" \
    -output "$BUILD_DIR/Frameworks/$1.xcframework"
}

ensure_toolchain
for PLATFORM in SIMULATORARM64 OS64; do
  set_platform "$PLATFORM"
  echo "=== Building for $PLATFORM ($SDK, arch $ARCH) ==="

  build_boost
  build_dep leveldb -DLEVELDB_BUILD_TESTS=OFF -DLEVELDB_BUILD_BENCHMARKS=OFF -DHAVE_CRC32C=OFF -DHAVE_SNAPPY=OFF -DHAVE_TCMALLOC=OFF
  build_dep marisa-trie -DENABLE_TOOLS=OFF -DBUILD_TESTING=OFF
  build_dep opencc -DUSE_SYSTEM_MARISA=OFF -DSHARE_INSTALL_PREFIX=SharedSupport -DBUILD_DOCUMENTATION=OFF -DENABLE_GTEST=OFF -DENABLE_BENCHMARK=OFF
  build_dep yaml-cpp -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF
  build_librime
  xcrun libtool -static -o "$INSTALL_DIR/$PLATFORM/lib/engine.a" \
    "$INSTALL_DIR/$PLATFORM/lib/librime.a" \
    "$BUILD_DIR/librime-$PLATFORM/deps/spdlog/libspdlog.a" \
    "$BUILD_DIR/librime-$PLATFORM/deps/fmt/libfmt.a"
  mv "$INSTALL_DIR/$PLATFORM/lib/engine.a" "$INSTALL_DIR/$PLATFORM/lib/librime.a"
done

mkdir "$BUILD_DIR/Frameworks"
make_xcframework librime           librime.a
make_xcframework libleveldb        libleveldb.a
make_xcframework libmarisa         libmarisa.a
make_xcframework libopencc         libopencc.a
make_xcframework libyaml-cpp        libyaml-cpp.a
make_xcframework boost_filesystem libboost_filesystem.a
make_xcframework boost_regex      libboost_regex.a
make_xcframework boost_atomic     libboost_atomic.a

mkdir -p "$FRAMEWORKS_DIR"
for framework in "$BUILD_DIR"/Frameworks/*.xcframework; do
  destination="$FRAMEWORKS_DIR/${framework##*/}"
  rm -rf "$destination"
  mv "$framework" "$destination"
done
"$ROOT/scripts/verify-dependencies.sh" --record
rm -rf "$BUILD_DIR"
echo "=== Done. Frameworks in $FRAMEWORKS_DIR ==="
