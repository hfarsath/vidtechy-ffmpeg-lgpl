#!/usr/bin/env bash
# Builds the static dependencies of the LGPL FFmpeg build into $PREFIX.
# Sourced by build.sh, which sets: TARGET, PREFIX, WORK, SOURCES, JOBS, and calls setup_target.
#
# Order: zlib -> freetype -> fribidi -> harfbuzz -> (linux: expat -> fontconfig -> noopenh264)
#        -> libass. Every library is static, except the Linux noopenh264 stub, which must stay
#        a separate .so so the user's Cisco download can replace it.

# --- target toolchain -------------------------------------------------------------------

# Sets HOST (autotools --host, empty for native), CC/CXX/AR/RANLIB/STRIP, CFLAGS/LDFLAGS and
# MESON_CROSS (a generated meson cross file, empty for native builds).
setup_target() {
  MESON_CROSS=""
  HOST=""
  export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
  unset PKG_CONFIG_PATH
  case "$TARGET" in
    linux-x64)
      export CC=gcc CXX=g++ AR=ar RANLIB=ranlib STRIP=strip
      export CFLAGS="-O2 -fPIC" CXXFLAGS="-O2 -fPIC" LDFLAGS=""
      ;;
    win32-x64)
      HOST=x86_64-w64-mingw32
      export CC=$HOST-gcc CXX=$HOST-g++ AR=$HOST-ar RANLIB=$HOST-ranlib STRIP=$HOST-strip
      export CFLAGS="-O2" CXXFLAGS="-O2" LDFLAGS="-static -static-libgcc -static-libstdc++"
      write_meson_cross windows x86_64 x86_64 "$HOST-"
      ;;
    darwin-arm64 | darwin-x64)
      local arch=arm64 family=aarch64
      if [ "$TARGET" = darwin-x64 ]; then arch=x86_64 family=x86_64; fi
      export MACOSX_DEPLOYMENT_TARGET=12.0
      export CC="clang -arch $arch" CXX="clang++ -arch $arch" AR=ar RANLIB=ranlib STRIP=strip
      export CFLAGS="-O2 -mmacosx-version-min=12.0" CXXFLAGS="-O2 -mmacosx-version-min=12.0"
      export LDFLAGS="-mmacosx-version-min=12.0"
      # x64 on an Apple Silicon runner is a cross build (the binary is still run there under
      # Rosetta and on a macos-15-intel runner in CI).
      if [ "$arch" != "$(uname -m)" ]; then
        HOST=$arch-apple-darwin
        write_meson_cross darwin "$family" "$arch" ""
      fi
      ;;
    *)
      echo "unknown target $TARGET" >&2
      return 1
      ;;
  esac
}

# write_meson_cross <system> <cpu_family> <cpu> <tool-prefix>
write_meson_cross() {
  local system="$1" family="$2" cpu="$3" pre="$4"
  MESON_CROSS="$WORK/cross.meson"
  local cc="'${pre}gcc'" cxx="'${pre}g++'"
  if [ "$system" = darwin ]; then cc="['clang', '-arch', '$cpu']" cxx="['clang++', '-arch', '$cpu']"; fi
  local strip="${pre}strip"
  cat >"$MESON_CROSS" <<EOF
[binaries]
c = $cc
cpp = $cxx
ar = '${pre}ar'
strip = '$strip'
pkg-config = 'pkg-config'
$([ "$system" = windows ] && echo "windres = '${pre}windres'")

[properties]
pkg_config_libdir = '$PREFIX/lib/pkgconfig'

[host_machine]
system = '$system'
cpu_family = '$family'
cpu = '$cpu'
endian = 'little'
EOF
}

# --- helpers ----------------------------------------------------------------------------

# unpack <NAME>: extracts $SOURCES/<NAME_FILE> into $WORK/src and prints the source dir.
unpack() {
  local file_var="${1}_FILE"
  local file="${!file_var}"
  local dest="$WORK/src"
  mkdir -p "$dest"
  local top
  top="$(tar -tf "$SOURCES/$file" 2>/dev/null | head -1 | cut -d/ -f1 || true)" # tar gets SIGPIPE from head
  [ -n "$top" ] || { echo "cannot list $SOURCES/$file" >&2; return 1; }
  rm -rf "${dest:?}/$top"
  tar -xf "$SOURCES/$file" -C "$dest"
  echo "$dest/$top"
}

# meson_build <srcdir> [meson options...]
meson_build() {
  local src="$1"
  shift
  local bdir="$src/_build"
  local cross=()
  [ -n "$MESON_CROSS" ] && cross=(--cross-file "$MESON_CROSS")
  meson setup "$bdir" "$src" ${cross[@]+"${cross[@]}"} \
    --prefix="$PREFIX" --libdir=lib --buildtype=release \
    --default-library=static -Db_staticpic=true \
    --wrap-mode=nofallback \
    -Dpkg_config_path="$PREFIX/lib/pkgconfig" \
    "$@"
  ninja -C "$bdir" -j "$JOBS"
  ninja -C "$bdir" install
}

# autotools_build <srcdir> [configure options...]
autotools_build() {
  local src="$1"
  shift
  local host=()
  [ -n "$HOST" ] && host=(--host="$HOST")
  (
    cd "$src"
    ./configure --prefix="$PREFIX" --enable-static --disable-shared ${host[@]+"${host[@]}"} "$@"
    make -j "$JOBS"
    make install
  )
}

# --- libraries --------------------------------------------------------------------------

build_zlib() {
  local src
  src="$(unpack ZLIB)"
  if [ "$TARGET" = win32-x64 ]; then
    make -C "$src" -f win32/Makefile.gcc PREFIX="$HOST-" -j "$JOBS" libz.a
    install -d "$PREFIX/lib" "$PREFIX/include" "$PREFIX/lib/pkgconfig"
    install -m 644 "$src/libz.a" "$PREFIX/lib/"
    install -m 644 "$src/zlib.h" "$src/zconf.h" "$PREFIX/include/"
  else
    (cd "$src" && CHOST="$HOST" ./configure --static --prefix="$PREFIX" && make -j "$JOBS" libz.a && make install)
  fi
  # zlib's win32 makefile writes no .pc file; write one everywhere so all targets match.
  cat >"$PREFIX/lib/pkgconfig/zlib.pc" <<EOF
prefix=$PREFIX
libdir=\${prefix}/lib
includedir=\${prefix}/include
Name: zlib
Description: zlib compression library
Version: $ZLIB_VERSION
Libs: -L\${libdir} -lz
Cflags: -I\${includedir}
EOF
}

build_freetype() {
  meson_build "$(unpack FREETYPE)" \
    -Dzlib=system -Dpng=disabled -Dbzip2=disabled -Dbrotli=disabled \
    -Dharfbuzz=disabled -Dtests=disabled
}

build_fribidi() {
  meson_build "$(unpack FRIBIDI)" -Ddocs=false -Dbin=false -Dtests=false
}

build_harfbuzz() {
  meson_build "$(unpack HARFBUZZ)" \
    -Dfreetype=enabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dchafa=disabled \
    -Dpng=disabled -Dzlib=disabled -Dicu=disabled -Dgraphite=disabled -Dfontations=disabled \
    -Dgdi=disabled -Ddirectwrite=disabled -Dcoretext=disabled -Dharfrust=disabled \
    -Dkbts=disabled -Dwasm=disabled -Draster=disabled -Dvector=disabled -Dgpu=disabled \
    -Dgpu_demo=disabled -Dsubset=disabled -Dtests=disabled -Dintrospection=disabled \
    -Ddocs=disabled -Dutilities=disabled -Dbenchmark=disabled
}

build_expat() {
  autotools_build "$(unpack EXPAT)" --without-docbook --without-examples --without-tests \
    --without-xmlwf
}

build_fontconfig() {
  # Reads the user's system config (/etc/fonts) and cache at run time; Studio also passes its
  # own fonts folder to libass, so captions never depend on the system fonts.
  meson_build "$(unpack FONTCONFIG)" \
    --sysconfdir=/etc --localstatedir=/var \
    -Ddoc=disabled -Dnls=disabled -Dtests=disabled -Dtools=disabled -Dcache-build=disabled \
    -Dxml-backend=expat -Dfontations=disabled -Diconv=disabled
}

build_noopenh264() {
  # Shared on purpose (soname libopenh264.so.8). libstdc++/libgcc are linked in statically, so
  # the stub needs nothing beyond glibc.
  local src
  src="$(unpack NOOPENH264)"
  local bdir="$src/_build"
  LDFLAGS="$LDFLAGS -static-libstdc++ -static-libgcc" \
    meson setup "$bdir" "$src" --prefix="$PREFIX" --libdir=lib --buildtype=release \
    --default-library=shared
  ninja -C "$bdir" -j "$JOBS"
  ninja -C "$bdir" install
}

build_libass() {
  local provider=()
  case "$TARGET" in
    linux-x64) provider=(-Dfontconfig=enabled -Ddirectwrite=disabled -Dcoretext=disabled) ;;
    win32-x64) provider=(-Dfontconfig=disabled -Ddirectwrite=enabled -Dcoretext=disabled) ;;
    darwin-*) provider=(-Dfontconfig=disabled -Ddirectwrite=disabled -Dcoretext=enabled) ;;
  esac
  meson_build "$(unpack LIBASS)" ${provider[@]+"${provider[@]}"} \
    -Dlibunibreak=disabled -Drequire-system-font-provider=true \
    -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dfuzz=disabled -Dcheckasm=disabled
}

build_all_deps() {
  build_zlib
  build_freetype
  build_fribidi
  build_harfbuzz
  if [ "$TARGET" = linux-x64 ]; then
    build_expat
    build_fontconfig
    build_noopenh264
  fi
  build_libass
}
