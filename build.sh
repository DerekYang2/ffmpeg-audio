#!/usr/bin/env bash
# Builds an audio-only, LGPL ffmpeg for Windows, Linux or macOS on x64 or ARM64, with LAME, Opus, Vorbis and FDK AAC
# linked in statically. Run Windows and Linux targets in the Docker image from the Dockerfile (through build.ps1 on
# Windows), and macOS targets natively on macOS:
#   ./build.sh win-x64|win-arm64|linux-x64|linux-arm64|macos-x64|macos-arm64
set -euo pipefail

TARGET=${1:?"usage: build.sh win-x64|win-arm64|linux-x64|linux-arm64|macos-x64|macos-arm64"}
OS=${TARGET%%-*}
ARCH=${TARGET#*-}
case "$ARCH" in
    x64) FFARCH=x86_64 DARWIN_ARCH=x86_64 ;;
    arm64) FFARCH=aarch64 DARWIN_ARCH=arm64 ;;
    *) echo "unknown target: $TARGET" >&2; exit 2 ;;
esac
CMAKE_ARCH=$FFARCH
DARWIN_FLAGS=""
case "$OS" in
    # llvm-mingw cross-compiles for Windows from one toolchain.
    win)
        TRIPLE=$FFARCH-w64-mingw32 OS_NAME=Windows DISPLAY_OS=Windows EXE=ffmpeg.exe
        export CC=$TRIPLE-clang CXX=$TRIPLE-clang++ AR=llvm-ar RANLIB=llvm-ranlib NM=llvm-nm STRIP=llvm-strip
        ;;
    # Ubuntu's GCC and its aarch64 cross-compiler. The binary links glibc statically, so it runs on any Linux
    # distribution, whatever its C library.
    linux)
        TRIPLE=$FFARCH-linux-gnu OS_NAME=Linux DISPLAY_OS=Linux EXE=ffmpeg
        export CC=$TRIPLE-gcc CXX=$TRIPLE-g++ AR=$TRIPLE-ar RANLIB=$TRIPLE-ranlib NM=$TRIPLE-nm STRIP=$TRIPLE-strip
        ;;
    # Apple Clang on macOS. All third-party audio libraries link statically; only Apple's system libSystem is linked
    # dynamically (macOS has no static libSystem).
    macos)
        MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-12.0}
        export MACOSX_DEPLOYMENT_TARGET
        TRIPLE=$FFARCH-apple-darwin OS_NAME=Darwin DISPLAY_OS=macOS EXE=ffmpeg
        CMAKE_ARCH=$DARWIN_ARCH
        DARWIN_FLAGS="-arch $DARWIN_ARCH -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
        export CC=clang CXX=clang++ AR=ar RANLIB=ranlib NM=nm STRIP=strip
        ;;
    *) echo "unknown target: $TARGET" >&2; exit 2 ;;
esac

ROOT=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=versions.sh
source "$ROOT/versions.sh"
# Downloads and results go next to the scripts. The build itself can go elsewhere, such as the container's own disk,
# which is much faster than a folder shared with Windows.
SOURCES=${SOURCES_DIR:-$ROOT/.cache/sources}
BUILD=${BUILD_DIR:-$ROOT/.cache/build}/$TARGET
PREFIX=$BUILD/prefix
NAME=ffmpeg-$FFMPEG_VERSION-audio-$TARGET
DIST=${DIST_DIR:-$ROOT/dist}/$NAME
JOBS=$(nproc 2>/dev/null || sysctl -n hw.ncpu)

export PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig
export PKG_CONFIG_PATH=$PREFIX/lib/pkgconfig

CMAKE_ARGS=(
    -G Ninja
    -DCMAKE_SYSTEM_NAME="$OS_NAME"
    -DCMAKE_SYSTEM_PROCESSOR="$CMAKE_ARCH"
    -DCMAKE_C_COMPILER="$CC"
    -DCMAKE_CXX_COMPILER="$CXX"
    -DCMAKE_FIND_ROOT_PATH="$PREFIX"
    -DCMAKE_PREFIX_PATH="$PREFIX"
    -DCMAKE_INSTALL_PREFIX="$PREFIX"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    -DBUILD_SHARED_LIBS=OFF
)
[ "$OS" = win ] && CMAKE_ARGS+=(-DCMAKE_RC_COMPILER="$TRIPLE-windres")
[ "$OS" = macos ] && CMAKE_ARGS+=(
    -DCMAKE_OSX_ARCHITECTURES="$DARWIN_ARCH"
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET"
    "-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local"
)

verify_sha256() {
    local sha=$1 file=$2
    if command -v sha256sum >/dev/null 2>&1; then
        echo "$sha  $file" | sha256sum -c --quiet - >&2
    else
        echo "$sha  $file" | shasum -a 256 -c --quiet - >&2
    fi
}

fetch() {
    local url=$1 sha=$2 file
    file=$SOURCES/$(basename "$url")
    mkdir -p "$SOURCES"
    if [ ! -f "$file" ]; then
        echo "Downloading $url" >&2
        curl -fsSL --retry 3 -o "$file.part" "$url"
        mv "$file.part" "$file"
    fi
    verify_sha256 "$sha" "$file"
    echo "$file"
}

# Extracts a fresh copy of a source tarball into the build folder and prints its path.
unpack() {
    local file=$1 dir
    dir=$BUILD/src/$(basename "$file" | sed -E 's/\.tar\.(gz|xz)$//')
    rm -rf "$dir"
    mkdir -p "$BUILD/src"
    tar -xf "$file" -C "$BUILD/src"
    echo "$dir"
}

build_zlib() {
    local dir
    dir=$(unpack "$(fetch "$ZLIB_URL" "$ZLIB_SHA256")")
    if [ "$OS" = win ]; then
        make -C "$dir" -f win32/Makefile.gcc -j"$JOBS" CC="$CC" AR="$AR" RC="$TRIPLE-windres" STRIP="$STRIP" libz.a
        install -D -m644 "$dir/libz.a" "$PREFIX/lib/libz.a"
        install -D -m644 "$dir/zlib.h" "$PREFIX/include/zlib.h"
        install -D -m644 "$dir/zconf.h" "$PREFIX/include/zconf.h"
    elif [ "$OS" = macos ]; then
        (cd "$dir" && CFLAGS="-O3 $DARWIN_FLAGS" ./configure --static --prefix="$PREFIX")
        make -C "$dir" -j"$JOBS" install
    else
        (cd "$dir" && ./configure --static --prefix="$PREFIX")
        make -C "$dir" -j"$JOBS" install
    fi
}

build_ogg() {
    local dir
    dir=$(unpack "$(fetch "$OGG_URL" "$OGG_SHA256")")
    cmake -S "$dir" -B "$dir/build" "${CMAKE_ARGS[@]}" -DINSTALL_DOCS=OFF -DBUILD_TESTING=OFF
    cmake --build "$dir/build" --target install
}

build_vorbis() {
    local dir
    dir=$(unpack "$(fetch "$VORBIS_URL" "$VORBIS_SHA256")")
    cmake -S "$dir" -B "$dir/build" "${CMAKE_ARGS[@]}" -DOGG_ROOT="$PREFIX"
    cmake --build "$dir/build" --target install
}

build_opus() {
    local dir arch_args=() os_args=()
    dir=$(unpack "$(fetch "$OPUS_URL" "$OPUS_SHA256")")
    # Opus can't detect CPU features at run time on Windows on Arm. Every ARM64 CPU has NEON, so it doesn't need to.
    # Opus's CMake build presumes NEON without the MAY_HAVE definitions its headers declare the NEON functions under,
    # which its autotools build sets.
    [ "$ARCH" = arm64 ] && arch_args=(-DOPUS_MAY_HAVE_NEON=OFF -DOPUS_PRESUME_NEON=ON
        "-DCMAKE_C_FLAGS=-DOPUS_ARM_MAY_HAVE_NEON -DOPUS_ARM_MAY_HAVE_NEON_INTR")
    # FORTIFY_SOURCE and the stack protector would need libssp, which a static mingw build doesn't link.
    [ "$OS" = win ] && os_args=(-DOPUS_FORTIFY_SOURCE=OFF -DOPUS_STACK_PROTECTOR=OFF)
    cmake -S "$dir" -B "$dir/build" "${CMAKE_ARGS[@]}" \
        ${arch_args[@]+"${arch_args[@]}"} ${os_args[@]+"${os_args[@]}"} \
        -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_TESTING=OFF
    cmake --build "$dir/build" --target install
}

build_fdk_aac() {
    local dir
    dir=$(unpack "$(fetch "$FDK_AAC_URL" "$FDK_AAC_SHA256")")
    cmake -S "$dir" -B "$dir/build" "${CMAKE_ARGS[@]}" -DBUILD_PROGRAMS=OFF
    cmake --build "$dir/build" --target install
}

build_lame() {
    local dir cfg_dir="" candidate brew_automake=""
    dir=$(unpack "$(fetch "$LAME_URL" "$LAME_SHA256")")
    # LAME 3.100's config.sub predates aarch64-w64-mingw32 and aarch64-apple-darwin.
    if command -v brew >/dev/null 2>&1; then
        brew_automake=$(brew --prefix automake 2>/dev/null || true)
    fi
    for candidate in \
        /usr/share/misc \
        /usr/share/automake-* \
        ${brew_automake:+"$brew_automake"/share/automake-*} \
        /opt/homebrew/share/automake-* \
        /usr/local/share/automake-*; do
        if [ -f "$candidate/config.sub" ] && [ -f "$candidate/config.guess" ]; then
            cfg_dir=$candidate
            break
        fi
    done
    if [ -z "$cfg_dir" ]; then
        echo "Could not find modern config.sub and config.guess (install automake)." >&2
        exit 1
    fi
    cp "$cfg_dir/config.sub" "$cfg_dir/config.guess" "$dir/"
    # The export list names lame_init_old, which 3.100 no longer has. It only matters for DLLs.
    grep -v 'lame_init_old' "$dir/include/libmp3lame.sym" > "$dir/include/libmp3lame.sym.tmp"
    mv "$dir/include/libmp3lame.sym.tmp" "$dir/include/libmp3lame.sym"
    if [ "$OS" = macos ]; then
        (cd "$dir" && CFLAGS="$DARWIN_FLAGS" LDFLAGS="$DARWIN_FLAGS" ./configure --host="$TRIPLE" --prefix="$PREFIX" \
            --disable-shared --enable-static --disable-frontend --disable-decoder --disable-gtktest --enable-nasm=no)
    else
        (cd "$dir" && ./configure --host="$TRIPLE" --prefix="$PREFIX" --disable-shared --enable-static \
            --disable-frontend --disable-decoder --disable-gtktest --enable-nasm=no)
    fi
    make -C "$dir" -j"$JOBS" install
}

# Components for audio decoding, conversion, remuxing and spectrogram generation.
FFMPEG_COMPONENTS=(
    # ffmpeg's command line and filter graphs always need these. configure always builds the buffer sources and sinks.
    --enable-protocol=file,pipe
    --enable-filter=aformat,format,aresample,anull,null,acopy,copy,atrim,trim,asetpts,setpts,scale

    # Common and specialist audio formats, plus embedded cover art.
    --enable-demuxer=aa,aac,ac3,aiff,ape,asf,caf,dsf,dts,dtshd,eac3,flac,iff,loas,matroska,mlp,mov,mp3,mpc,mpc8,ogg,tak,truehd,tta,vqf,w64,wav,wv,xwma
    --enable-decoder=aac,aac_latm,ac3,alac,ape,dca,dsd_lsbf,dsd_lsbf_planar,dsd_msbf,dsd_msbf_planar,eac3,flac,mlp,truehd
    --enable-decoder=mp1,mp1float,mp2,mp2float,mp3,mp3float,mpc7,mpc8,opus,vorbis,tak,tta,twinvq,wavpack
    --enable-decoder=wmalossless,wmapro,wmav1,wmav2,wmavoice,sipr,adpcm_ima_wav,adpcm_ms,'pcm_*'
    --enable-decoder=mjpeg,png,bmp
    --enable-parser=aac,aac_latm,ac3,dca,flac,mlp,mpegaudio,opus,vorbis,tak,mjpeg,png
    --enable-bsf=aac_adtstoasc,null

    # Audio conversion, container remuxing, cover art and 32-bit float WAV output.
    # AAC encoding supports both Fraunhofer's libfdk_aac and FFmpeg's native aac encoder.
    --enable-encoder=flac,alac,aac,libfdk_aac,libmp3lame,libvorbis,libopus,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,png
    --enable-muxer=flac,mp3,ipod,mp4,mov,ogg,opus,wav,w64,matroska,matroska_audio,webm,adts,null

    # Channel selection, raw float output and spectrogram images.
    --enable-filter=pan,showspectrumpic
    --enable-muxer=pcm_f32le,image2,image2pipe

    # Audio sources and mixing filters for generated test signals.
    --enable-indev=lavfi
    --enable-filter=aevalsrc,sine,anoisesrc,anullsrc,amerge,amix,volume
)

# configure only warns when no name in a comma-separated list matches, so a misspelt name next to a valid one would be
# dropped quietly. This checks each name against configure's own lists. Names may use * as a wildcard.
check_components() {
    local option thing names name list re unknown=()
    for option in "${FFMPEG_COMPONENTS[@]}"; do
        thing=${option#--enable-}
        names=${thing#*=}
        thing=${thing%%=*}
        list=" $(cd "$FFMPEG_DIR" && ./configure --list-"${thing}"s | tr -s ' \t\n' ' ') "
        IFS=, read -ra names <<< "$names"
        for name in "${names[@]}"; do
            name=${name//\'/}
            if [[ "$name" == *"*"* ]]; then
                re=" ${name//\*/[^ ]*} "
                [[ $list =~ $re ]] || unknown+=("$thing $name")
            else
                [[ $list == *" $name "* ]] || unknown+=("$thing $name")
            fi
        done
    done
    if [ -n "${unknown[0]+1}" ]; then
        echo "Not components of FFmpeg $FFMPEG_VERSION:" >&2
        printf '  %s\n' "${unknown[@]}" >&2
        exit 1
    fi
}

build_ffmpeg() {
    local log os_args extra_cflags extra_ldflags
    FFMPEG_DIR=$(unpack "$(fetch "$FFMPEG_URL" "$FFMPEG_SHA256")")
    check_components
    log=$BUILD/ffmpeg-configure.log
    # --disable-autodetect also turns off threads, so each OS names its own. libvorbis's pkg-config file leaves out
    # libm, which mingw's C runtime includes and glibc doesn't.
    if [ "$OS" = win ]; then
        os_args=(--target-os=mingw32 --windres="$TRIPLE-windres" --enable-w32threads)
        extra_cflags="-I$PREFIX/include"
        extra_ldflags="-L$PREFIX/lib -static"
    elif [ "$OS" = linux ]; then
        os_args=(--target-os=linux --enable-pthreads --extra-libs=-lm)
        extra_cflags="-I$PREFIX/include"
        extra_ldflags="-L$PREFIX/lib -static"
    else
        os_args=(--target-os=darwin --enable-pthreads)
        extra_cflags="-I$PREFIX/include $DARWIN_FLAGS"
        extra_ldflags="-L$PREFIX/lib $DARWIN_FLAGS -Wl,-search_paths_first"
    fi
    (cd "$FFMPEG_DIR" && ./configure \
        --prefix="$PREFIX" \
        --arch="$FFARCH" --enable-cross-compile "${os_args[@]}" \
        --cc="$CC" --cxx="$CXX" --ar="$AR" --ranlib="$RANLIB" --nm="$NM" --strip="$STRIP" \
        --pkg-config=pkg-config --pkg-config-flags=--static \
        --extra-cflags="$extra_cflags" --extra-ldflags="$extra_ldflags" \
        --extra-version=audio \
        --disable-everything --disable-autodetect --disable-network --disable-doc --disable-debug \
        --disable-ffplay --disable-ffprobe --disable-shared --enable-static \
        --enable-zlib --enable-libmp3lame --enable-libopus --enable-libvorbis --enable-libfdk-aac \
        "${FFMPEG_COMPONENTS[@]}") | tee "$log"
    if grep -q "did not match anything" "$log"; then
        echo "configure didn't recognise some components:" >&2
        grep "did not match anything" "$log" >&2
        exit 1
    fi
    make -C "$FFMPEG_DIR" -j"$JOBS"
    make -C "$FFMPEG_DIR" install
}

package() {
    local archive
    rm -rf "$DIST" "$DIST.zip" "$DIST.tar.xz"
    mkdir -p "$DIST/licenses"
    cp "$PREFIX/bin/$EXE" "$DIST/"
    "$STRIP" "$DIST/$EXE"
    if [ "$OS" = macos ]; then
        # Stripping invalidates the linker's ad-hoc signature; Apple Silicon refuses to run unsigned binaries.
        codesign --force --sign - "$DIST/$EXE"
    fi
    cp "$FFMPEG_DIR/COPYING.LGPLv2.1" "$DIST/licenses/FFmpeg-LGPL-2.1.txt"
    cp "$BUILD/src/lame-$LAME_VERSION/COPYING" "$DIST/licenses/LAME-LGPL.txt"
    cp "$BUILD/src/opus-$OPUS_VERSION/COPYING" "$DIST/licenses/Opus.txt"
    cp "$BUILD/src/libogg-$OGG_VERSION/COPYING" "$DIST/licenses/Ogg.txt"
    cp "$BUILD/src/libvorbis-$VORBIS_VERSION/COPYING" "$DIST/licenses/Vorbis.txt"
    cp "$BUILD/src/zlib-$ZLIB_VERSION/LICENSE" "$DIST/licenses/zlib.txt"
    cp "$BUILD/src/fdk-aac-$FDK_AAC_VERSION/NOTICE" "$DIST/licenses/FDK-AAC.txt"
    {
        echo "FFmpeg $FFMPEG_VERSION, audio-only LGPL build for $DISPLAY_OS $ARCH"
        echo
        echo "Libraries: Fraunhofer FDK AAC $FDK_AAC_VERSION, LAME $LAME_VERSION, Opus $OPUS_VERSION, libogg $OGG_VERSION, libvorbis $VORBIS_VERSION, zlib $ZLIB_VERSION"
        echo "FFmpeg source: $FFMPEG_URL"
        echo "FDK AAC source: $FDK_AAC_URL"
        echo "Build scripts: https://github.com/DerekYang2/ffmpeg-audio"
        echo
        echo "Configuration:"
        sed -n 's/^#define FFMPEG_CONFIGURATION "\(.*\)"$/\1/p' "$FFMPEG_DIR/config.h" | tr ' ' '\n' | grep -v '^$'
    } > "$DIST/BUILD.txt"
    # A tarball keeps the executable bit, which Linux and macOS need and a zip loses with many unzip tools.
    if [ "$OS" = win ]; then
        archive=$NAME.zip
        (cd "$(dirname "$DIST")" && zip -qr "$archive" "$NAME")
    else
        archive=$NAME.tar.xz
        local tar_version
        tar_version=$(tar --version 2>/dev/null || true)
        if [[ "$tar_version" == *"GNU tar"* ]]; then
            (cd "$(dirname "$DIST")" && tar -cJf "$archive" --owner=0 --group=0 "$NAME")
        else
            (cd "$(dirname "$DIST")" && COPYFILE_DISABLE=1 tar -cJf "$archive" --uid 0 --gid 0 "$NAME")
        fi
    fi
    file "$DIST/$EXE"
    ls -l "$DIST/$EXE" "$(dirname "$DIST")/$archive"
}

if [ "${CHECK_ONLY:-}" = 1 ]; then
    FFMPEG_DIR=$(unpack "$(fetch "$FFMPEG_URL" "$FFMPEG_SHA256")")
    check_components
    echo "All components exist in FFmpeg $FFMPEG_VERSION."
    exit 0
fi

build_zlib
build_ogg
build_vorbis
build_opus
build_fdk_aac
build_lame
build_ffmpeg
package
