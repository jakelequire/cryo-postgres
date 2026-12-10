#!/bin/sh
# Build libpq, with OpenSSL for TLS, into the static archives this library
# links.
#
#   native/build-libpq.sh <postgresql source> <openssl source> <windows|linux>
#
# The sources are the unpacked `postgresql-X.Y.tar.bz2` from
# https://www.postgresql.org/ftp/source/ and `openssl-X.Y.Z.tar.gz` from
# https://openssl-library.org/source/. Run it on Linux (WSL works): `linux`
# builds with the host gcc, and `windows` cross-builds with the mingw-w64
# gcc (`x86_64-w64-mingw32-gcc`, Debian and Ubuntu package
# `gcc-mingw-w64-x86-64`). It writes native/<windows|linux>/libpq.a,
# libssl.a and libcrypto.a, and copies libpq's headers to native/include/.
# The sources are copied before building, so they are left as they were.
set -eu

if [ "$#" -ne 3 ]; then
    echo "usage: $0 <postgresql source> <openssl source> <windows|linux>" >&2
    exit 2
fi
postgres_source=$(cd "$1" && pwd)
openssl_source=$(cd "$2" && pwd)
platform=$3
case "$platform" in
    linux)
        openssl_target=linux-x86_64
        host_flag=
        cross_prefix=
        ;;
    windows)
        openssl_target=mingw64
        host_flag=--host=x86_64-w64-mingw32
        cross_prefix=x86_64-w64-mingw32-
        ;;
    *) echo "platform must be windows or linux, not $platform" >&2; exit 2 ;;
esac

native_dir=$(cd "$(dirname "$0")" && pwd)
output_dir="$native_dir/$platform"
work=$(mktemp -d)
trap 'status=$?; rm -rf "$work"; exit $status' EXIT
jobs=$(nproc 2>/dev/null || echo 4)
stage="$work/stage"

# ---- OpenSSL -------------------------------------------------------------
# Static only, without the command-line tool, the tests or the manuals. The
# legacy provider is built in rather than loaded as a module, so nothing is
# looked for on disk at run time. On Linux the certificate directory is
# /etc/ssl, where Debian, Ubuntu, Alpine and Arch keep the system's trusted
# certificates and Fedora links them, for `sslrootcert=system`.
cp -R "$openssl_source" "$work/openssl"
(
    cd "$work/openssl"
    set -- "$openssl_target" no-shared no-module no-apps no-tests no-docs \
        --prefix="$stage" --libdir=lib
    if [ "$platform" = linux ]; then
        set -- "$@" --openssldir=/etc/ssl -fPIC
    else
        set -- "$@" --cross-compile-prefix="$cross_prefix"
    fi
    ./Configure "$@" -O2
    make -j"$jobs" build_libs
    make install_dev
)

# ---- libpq ---------------------------------------------------------------
# Only the client library is built. ICU, readline and zlib serve the server
# and the command-line tools, not libpq, and are left out; GSSAPI, LDAP and
# OAuth are left out so the library needs no further system packages.
# configure insists on bison and flex, which only the server's parsers
# need; a stand-in that reports a version answers for both, since nothing
# here runs them.
mkdir -p "$work/bin"
printf '#!/bin/sh\necho "parser tool stand-in 3.8"\n' > "$work/bin/parser-tool"
chmod +x "$work/bin/parser-tool"
cp -R "$postgres_source" "$work/postgres"
(
    cd "$work/postgres"
    if [ "$platform" = windows ]; then
        windows_libs="-lws2_32 -lsecur32 -lcrypt32 -ladvapi32 -luser32 -lbcrypt -lshell32"
    else
        windows_libs=
    fi
    # shellcheck disable=SC2086
    ./configure $host_flag --with-ssl=openssl --without-icu --without-readline --without-zlib \
        CFLAGS="-O2 -fPIC" CPPFLAGS="-I$stage/include" LDFLAGS="-L$stage/lib" \
        LIBS="$windows_libs" BISON="$work/bin/parser-tool" FLEX="$work/bin/parser-tool"
    # The objects libpq is made of. On Windows the `libpq.a` the build
    # makes is the import library of its DLL, not an archive of them, so
    # they are gathered from the build directory on both platforms; the
    # static-only OAuth object is built by name, since the DLL uses
    # another.
    make -C src/interfaces/libpq -j"$jobs" all-static-lib fe-auth-oauth.o
    make -C src/common -j"$jobs" libpgcommon_shlib.a
    make -C src/port -j"$jobs" libpgport_shlib.a
)

# libpq's objects leave out the shared code they are built with
# (src/common and src/port). They are linked into one relocatable object
# with it, as libpq's shared library is linked, so only the parts libpq
# uses come along: the rest of src/port defines symbols of the C runtime's
# own (`_dowildcard` on Windows) that a program must not get from here.
mkdir -p "$output_dir" "$native_dir/include"
rm -f "$output_dir/libpq.a" "$output_dir/libssl.a" "$output_dir/libcrypto.a"
libpq_objects=$(cd "$work/postgres/src/interfaces/libpq" \
    && ls -- *.o | grep -v -E '_shlib\.o$|^win32ver\.o$' | sed "s|^|$work/postgres/src/interfaces/libpq/|")
# shellcheck disable=SC2086
"${cross_prefix}ld" -r -o "$work/libpq.o" $libpq_objects \
    "$work/postgres/src/common/libpgcommon_shlib.a" "$work/postgres/src/port/libpgport_shlib.a"
"${cross_prefix}ar" rcs "$output_dir/libpq.a" "$work/libpq.o"

# On Windows the archive also carries the members of mingw-w64's import
# library for secur32.dll (Windows sign-in, SSPI), which libpq calls. The
# compiler passes a library's system libraries to the linker before its
# archives, where they resolve nothing; the other DLLs libpq and OpenSSL
# call are named again by the compiler's own runtime libraries after the
# archives, but secur32 is not. The members stay separate, as in the import
# library, so the linker lays out the import table as it does for it.
if [ "$platform" = windows ]; then
    mkdir "$work/imports"
    (cd "$work/imports" && "${cross_prefix}ar" x "$("${cross_prefix}gcc" -print-file-name=libsecur32.a)")
    "${cross_prefix}ar" rs "$output_dir/libpq.a" "$work/imports"/*.o
fi
cp "$stage/lib/libssl.a" "$stage/lib/libcrypto.a" "$output_dir/"
for archive in libpq.a libssl.a libcrypto.a; do
    "${cross_prefix}strip" --strip-debug "$output_dir/$archive"
    "${cross_prefix}ranlib" "$output_dir/$archive"
done

cp "$work/postgres/src/interfaces/libpq/libpq-fe.h" "$native_dir/include/"
cp "$work/postgres/src/include/postgres_ext.h" "$native_dir/include/"
echo "wrote $output_dir/libpq.a, libssl.a and libcrypto.a"
