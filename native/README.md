# The native libpq library

Cryo builds link native code as prebuilt archives or system libraries; they
do not compile C. So this library ships libpq, PostgreSQL's C client library,
already built, together with the OpenSSL it uses for TLS, the same versions
with the same options on every platform, and `cryoconfig` links them
(`[link.windows]` and `[link.unix]`). A program that uses the library needs
no PostgreSQL or OpenSSL installed.

| File | What it is |
| --- | --- |
| `include/libpq-fe.h`, `include/postgres_ext.h` | The headers of the shipped libpq, which `src/ffi.cryo` is generated from. |
| `windows/libpq.a` | libpq for `x86_64-pc-windows-gnu`, with the parts of PostgreSQL's `src/common` and `src/port` it uses, as one object, and the import members for `secur32.dll` from mingw-w64. |
| `windows/libssl.a`, `windows/libcrypto.a` | OpenSSL for `x86_64-pc-windows-gnu`. |
| `linux/libpq.a` | libpq for `x86_64-pc-linux-gnu` (position-independent), as above. |
| `linux/libssl.a`, `linux/libcrypto.a` | OpenSSL for `x86_64-pc-linux-gnu` (position-independent). |
| `build-libpq.sh` | The script that builds all of them from the two source releases. |

The shipped versions are **libpq from PostgreSQL 18.7**, from
`postgresql-18.7.tar.bz2` (SHA-256
`441dfae4280cae3e0425e5f876f80559fb0731c140f1aae22b3e5a54d0411bfd`, as
published beside it on https://ftp.postgresql.org/pub/source/v18.7/), and
**OpenSSL 3.5.9**, the long-term-support series, from `openssl-3.5.9.tar.gz`
(SHA-256 `603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a`,
as published on https://openssl-library.org/source/).

libpq is built with TLS (OpenSSL) and without GSSAPI, LDAP or OAuth, so it
needs nothing from the system but its C library and, on Windows, the system
DLLs `cryoconfig` names. On Linux, OpenSSL looks for the system's trusted
certificates in `/etc/ssl` (for `sslrootcert=system`), where Debian, Ubuntu,
Alpine and Arch keep them and Fedora links them.

## Moving to new releases

1. Download the new `postgresql-X.Y.tar.bz2` from
   https://www.postgresql.org/ftp/source/ and `openssl-X.Y.Z.tar.gz` from
   https://openssl-library.org/source/, check each one's SHA-256 against the
   one published beside it, and unpack them.
2. On Linux (WSL works), with gcc, make, perl and the mingw-w64 cross
   compiler (`gcc-mingw-w64-x86-64` on Debian and Ubuntu), build both
   platforms' archives; this also copies the new headers into `include/`:

   ```
   native/build-libpq.sh <postgresql source> <openssl source> linux
   native/build-libpq.sh <postgresql source> <openssl source> windows
   ```

3. Regenerate the bindings. In an empty directory write a `cryo-vendor.json`:

   ```json
   {
     "name": "Libpq",
     "binding_source": "headers",
     "headers": ["<absolute path to>/native/include/libpq-fe.h"],
     "link": { "system": ["pq"] }
   }
   ```

   and run `cryo vendor <that directory>`; it prints where it wrote
   `Libpq.cryo`. Replace everything in `src/ffi.cryo` from its `namespace`
   line down with the generated file from its `namespace` line down, and
   change that line to `namespace Postgres::ffi;`. No hand edits are needed.
4. Update the versions and hashes in this file, the version in
   `src/ffi.cryo`'s header, the README and the changelog, and run `cryo test`
   on both platforms.

## Licenses

libpq is under the PostgreSQL License and OpenSSL under the Apache License
2.0; `LICENSE-PostgreSQL` and `LICENSE-OpenSSL` here are their texts, which
a program that ships with this library carries along with its own notices.
