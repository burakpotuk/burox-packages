# What is inside bin/frankenphp (FrankenPHP 1.14.0)

`bin/frankenphp` is FrankenPHP's official static macOS arm64 build (`frankenphp-mac-arm64` from
https://github.com/php/frankenphp/releases/tag/v1.14.0, built by FrankenPHP's own GitHub workflow
`.github/workflows/static.yaml` with StaticPHP). Burox repackages it; the only change is the removal of
an unused `LC_RPATH /usr/local/lib` load command (then an ad-hoc signature again).

| Part | License | Source |
|---|---|---|
| FrankenPHP | MIT (`LICENSE`) | https://github.com/php/frankenphp/tree/v1.14.0 |
| PHP 8.6.0, embedded (ZTS) | BSD-3-Clause (`PHP-LICENSE`) | https://github.com/php/php-src/tree/php-8.6.0 |
| Caddy 2.11.9 | Apache-2.0 (`CADDY-LICENSE`) | https://github.com/caddyserver/caddy/tree/v2.11.9 |
| Go modules (Caddy's and FrankenPHP's dependencies) | their own licenses; names and exact versions in `BUILD-INFO.txt` | the module paths in `BUILD-INFO.txt` |

C libraries linked statically by FrankenPHP's build (the `-l` list of its `CGO_LDFLAGS`, shown in
`BUILD-INFO.txt`), with their usual licenses:

- MIT, BSD, ISC, zlib or similar permissive licenses: libyaml, libzip, tidy-html5, SQLite (public domain),
  libxslt/libexslt, libxml2, argon2, fastlz, libmemcached, Oniguruma, lz4, ICU (Unicode license), lcms2,
  libheif's codecs where permissive (libde265 is LGPL, below), libtiff, jbigkit (GPL, below), Lerc,
  libjxl, highway, FreeType (FTL), libavif, libjpeg-turbo, libwebp, aom, libpng, curl, MIT Kerberos,
  libedit, ncurses, OpenLDAP, libsodium, c-ares, zstd, nghttp2, ngtcp2, nghttp3, libssh2, bzip2, brotli,
  rabbitmq-c, OpenSSL (Apache-2.0), xz/liblzma, the e-dant watcher, PostgreSQL's libpq.
- ImageMagick: ImageMagick License (Apache-2.0 style).
- LGPL: GMP (LGPLv3 or GPLv2), libiconv and gettext's libintl (LGPL-2.1+), libunistring and libidn2
  (LGPLv3+ or GPLv2+), QDBM (LGPL-2.1+), libde265 (LGPL-3.0+).
- jbigkit: GPL-2.0+ as distributed by its author.

FrankenPHP's static build is published by its maintainers under these terms; Burox redistributes it
unchanged apart from the load command above. The corresponding sources are those of FrankenPHP's tag and
of StaticPHP's library recipes used by that workflow run.
