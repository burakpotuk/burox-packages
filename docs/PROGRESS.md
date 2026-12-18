# İlerleme

Her prompt sonunda Claude Code buraya bir bölüm ekler.

<!-- Şablon:
## NN — Başlık (YYYY-MM-DD)
- Yapılanlar:
- Bilinen eksikler:
- Sonraki prompta notlar:
-->

## 06 — Paket reposu altyapısı, imzalı manifest, Nginx, Apache, hazır binary'ler (2026-11-27)
- Yapılanlar:
  - Ortak boru hattı: `scripts/build-package.sh` (indir + SHA-256/GPG/checksum doğrula → statik bağımlılıklar (önbellekli) → derle → lisanslar → strip + ad-hoc imza → `verify-relocatable.sh` (otool -L, LC_RPATH, minos ≤ 14.0, imza) → `PACKAGE.json` → `tar.xz` → arşivi ayrı dizine açıp smoke test).
  - Bağımlılık tarifleri: OpenSSL 3.5.9 LTS, PCRE2 10.49, zlib 1.4, expat 2.11.0, APR 1.7.6, APR-util 1.6.6 — hepsi upstream GPG imzası (ve varsa resmi checksum) ile sabitlendi. Upstream anahtarları `keys/upstream/` altında, resmi kaynakları README'de.
  - Paketler (hepsi yerelde derlendi, denetimden ve smoke testten geçti): nginx 1.30.8 (2,5 MB), apache 2.4.71 (89 modül .so, 3,5 MB), mailpit 1.34.0, cloudflared 2026.11.2 (macOS 15+, ADR-006), lego 5.8.0.
  - Smoke testler: nginx (-t, HTTP, HTTPS+HTTP/2, stub_status, sub_filter, realip, auth_request, PCRE2, unix soket fastcgi_pass, durdurma); apache (tüm modüller yüklenir, -t, rewrite + .htaccess, headers, remoteip, setenvif, expires, deflate, proxy, unix soket proxy_fcgi, htpasswd); mailpit (SMTP ile mail gönderip REST API'den okuma); cloudflared/lego (--version, imza).
  - Manifest: `make-manifest.py` (Release sidecar'larından, boyut + GitHub digest çapraz kontrolü), `sign-manifest.sh`/`verify-manifest.sh` (Ed25519, base64 imza; CryptoKit ile uyumu doğrulandı), `generate-signing-keys.sh`, `publish-manifest.yml` (imzala → doğrula → 1 bayt tamper reddi → yükle → indirip tekrar doğrula).
  - Workflow'lar: `build-package.yml` (reusable: plan → macos-15 matris → yayın → manifest), `build-{nginx,apache,mailpit,cloudflared,lego}.yml` (elle, `versions.json` değişince otomatik, PR'da yalnızca derle+test), `publish-manifest.yml`, `lint.yml` (shellcheck, actionlint, JSON, tarif tutarlılığı, öz-testler Linux+macOS). Üçüncü parti action'lar commit SHA'sıyla sabitli.
  - `scripts/selftest.sh`: 17 kontrol (imza turu, 1 bayt tamper reddi, yabancı anahtar reddi, yedek anahtar, yanlış SHA reddi, otool ihlali ve minos ihlali yakalama).
  - İmza anahtarları üretildi (birincil + yedek; public'ler `keys/`, ham değerler `keys/README.md`), birincil anahtar `MANIFEST_SIGNING_KEY` secret'ına eklendi.
  - CI doğrulaması: push ile 5 build + lint yeşil (macos-15, Xcode 16.4, SDK 15.5, `minos 14.0`); 5 Release ve imzalı `manifest` Release'i yayında. Elle `workflow_dispatch`: `publish-manifest` yeşil, `build-nginx` "already published, skipping" ile yeşil. Genel adresten indirilen manifest doğrulandı, 1 bayt değişmiş kopya reddedildi; her arşiv manifestteki SHA-256 ile eşleşti ve CI'da derlenen binary'ler yerelde tüm smoke testleri geçti.
- Bilinen eksikler:
  - macOS 14 runner'ı kalmadığı için CI gerçek macOS 14'te test edemiyor (ADR-003).
  - cloudflared için macOS 14 desteği kullanıcı kararına bağlı (ADR-006).
  - Özel anahtar dosyaları hâlâ `~/burox-manifest-keys/` içinde; kullanıcı parola yöneticisine kaydedip silmeli.
  - Atlanan (skipped) matris işinin adı Actions arayüzünde `${{ inputs.package }} ${{ matrix.published }}` diye ham görünüyor (yalnızca görsel).
- Sonraki prompta notlar:
  - 07 (PHP): `deps/openssl` hazır; 7.4/8.0 için ayrı `deps/openssl-1.1` eklenmeli (versions.json'da build başına `"deps"` desteklenir). APR'deki "paylaşımlı derle, dylib sil, .la'yı statik işaretle" yöntemi (`build-deps.sh`) libtool kullanan diğer bağımlılıklarda da işe yarar. phpize için `include/` gerekirse `package.sh`'deki izinli kök listesi güncellenmeli (şu an yalnızca bin/sbin/lib/share/etc-default). `scripts/lib/fcgi_echo.py` FastCGI testlerinde yeniden kullanılabilir.
  - Uygulama (CorePackages): manifest URL'si ve imza biçimi ADR-007'de; `generatedAt` geri gitmesin; `minMacOS` filtrelemesi; nginx'i `-p/-c/-e`, httpd'yi `-d/-f` ile başlat; nginx `temp/` yollarını config'te ayarla.

## 07 — PHP paketleri 7.4 → 8.6 (2026-11-28)
- Yapılanlar:
  - Spike (ADR-008): static-php-cli 7.4/8.0'ı desteklemediği için elendi; kendi tariflerimizle 8.6.0 ve 7.4.33'te OPcache + Xdebug paylaşımlı yüklendi, FPM çalıştı, `phpize` taşınabilir. Karar: B.
  - 15 yeni statik bağımlılık (ICU 79.1, libxslt, libzip, zstd, libsodium, libpng, libjpeg-turbo, libwebp, FreeType, curl 8.23.0, curl-legacy 8.17.0 (OpenSSL 1.1.1 için), GMP, gettext/libintl, libmemcached-awesome, SQLite, oniguruma, libxml2, OpenSSL 1.1.1w); 12'si GPG veya resmi checksum ile doğrulandı. Upstream anahtarlarına php, curl, icu, gettext, gmp, freetype, webp, zstd, libsodium eklendi.
  - `recipes/php`: 8 dal (7.4.33, 8.0.30, 8.1.34, 8.2.36, 8.3.37, 8.4.28, 8.5.13, 8.6.0), prompt'taki gömülü uzantıların tamamı, paylaşımlı opcache (≤ 8.4) / xdebug / igbinary / apcu / redis / memcached, `PACKAGE.json` → `meta.extensions`, `sharedExtensions`, `sharedExtensionRequires`, `eol`, `securityNote`, `prerelease`.
  - Smoke test (31 kontrol): `php -v`, beklenen 48 uzantı, her paylaşımlı uzantının yüklenmesi, OPcache/Xdebug etkin, phpize/php-config taşınabilir, openssl, pdo_sqlite, mbstring, dom, intl (`NumberFormatter` tr_TR), gd (PNG + freetype/jpeg/png/webp), Mozilla CA paketiyle `curl https://example.com`, zip, sodium, xsl, gmp, apcu, igbinary+redis (zstd), memcached, `php-fpm -t` ve unix soket üzerinden PHP FastCGI istemcisiyle (`recipes/php/fcgi-client.php`) istek.
  - Yeni genel denetim `scripts/verify-plugin-symbols.sh`: her `.so` modülün programdan beklediği semboller gerçekten dışa aktarılıyor mu (Xcode 27 bağlayıcısının attığı semboller NULL'a bağlanıp çöktürüyordu → `-Wl,-export_dynamic`). Apache de bu denetimden geçiyor.
  - xz 128 MiB sözlük: `php` ve `php-fpm` birbirinin kopyası olduğu için PHP arşivleri ~35 MB yerine ~19 MB.
  - `build-php.yml` (8 dallı matris), ortak iş akışı autoconf/pkgconf/cmake/xz'yi gerekirse kurar.
  - Yerelde (Xcode 27) tam smoke testten geçenler: 8.6.0, 8.4.28, 8.3.37, 8.2.36, 8.1.34. 8.5.13 (igbinary 3.2.17RC1) ve 8.0.30/7.4.33 (curl-legacy'de `pipe2` düzeltmesi) son düzeltmelerden sonra CI'da doğrulanacak.
- Bilinen eksikler:
  - PHP 8.6 için Xdebug/igbinary/apcu/memcached/redis kararlı sürüm değil (upstream henüz yayımlamadı); `meta.prerelease` ile işaretli.
  - libpng, libmemcached ve PECL kaynakları upstream imza yayımlamadığı için ilk indirmede sabitlendi.
  - Kullanıcı doğrulaması (temiz bir Mac'te `php -m`) bekliyor.
- Sonraki prompta notlar:
  - Uygulama: `extension_dir` = `<paket>/lib/php/extensions`; ≥ 8.5'te `opcache.so` yok (yerleşik); redis/memcached'den önce `extension=igbinary.so`; `curl.cainfo`/`openssl.cafile` her zaman Burox'un Mozilla tabanlı `cacert.pem`'i (macOS'un `/etc/ssl/cert.pem`'i eksik); `meta.eol`/`securityNote`/`prerelease` arayüzde gösterilmeli.
  - 08 (MariaDB/MySQL): `deps/` altındaki OpenSSL/zlib/pcre2 hazır; CMake bağımlılıkları için `libzip`/`zstd` tarifleri örnek.

## 08 (kısmi) — MariaDB ve MySQL paketleri (2026-11-28)
- Kapsam: Burox Prompt 18 bu paketlere ihtiyaç duyduğu için kullanıcının seçimiyle Burox oturumunda yapıldı. Redis, Memcached, Meilisearch, MinIO ve web araçları (Composer, WP-CLI, Adminer, phpMyAdmin) hâlâ Prompt 08'in kalan işi.
- Yapılanlar:
  - `recipes/mariadb`: 4 LTS dalı, `extras/fmt.json`. `recipes/mysql`: 3 dal, Oracle imza denetimi.
  - `keys/upstream/mariadb.asc` ve `mysql.asc` (+ README tablosu).
  - `scripts/verify-relocatable.sh --bundled-libs`, `package.sh` (`bundledLibraries`), 3 yeni öz-test (toplam 20).
  - `scripts/lib/db_smoke.sh` ortak smoke test.
  - `build-mariadb.yml` ve `build-mysql.yml` iş akışları.
- Doğrulananlar (yerel, Xcode 27): MariaDB 10.11.20 / 11.4.14 / 12.3.4 ve MySQL 8.0.46 / 8.4.13.1 / 9.7.4.1 tam smoke testten geçti. `selftest.sh` 20/20, `check-recipes.sh` ve shellcheck temiz.
- Bilinen eksikler:
  - MariaDB 11.8.10 yalnızca CI'da derlenecek.
  - Bu iş `main`'deki commit edilmemiş PHP 7.4 düzeltmesinden (`-Wl,-no_deduplicate`, `build-env.sh`) ayrı tutuldu. O değişiklik commit edilince DECISIONS.md'nin sonunda küçük bir birleştirme çakışması olabilir.
- Sonraki prompta notlar (Burox Prompt 18/19):
  - `my.cnf`'te `!include` tırnaksız olmalı.
  - MySQL'de `mysqlx = OFF` gerekli (X Protocol 33060'ta bütün arayüzleri dinler).
  - Doğrulama: MySQL `--validate-config`, MariaDB `--help --verbose`.
  - MySQL 9 dump'larında `--set-gtid-purged=OFF`.

## 08 (kısmi) — PHP web araçları: Composer, WP-CLI, Adminer, phpMyAdmin (2026-11-29)
- Kapsam: Burox Prompt 19 için kullanıcının seçimiyle yapıldı. Prompt 08'de Redis, Memcached, Meilisearch ve MinIO kaldı.
- Yapılanlar:
  - 4 tarif ve 4 iş akışı.
  - `keys/upstream/{composer,wp-cli,phpmyadmin}.asc`.
  - `noarch` paketleme (`package.sh`, `check-recipes.sh`).
  - `fetch-source.sh` için `singleFile`.
  - `smoke_php_setup` / `smoke_php_cleanup`.
  - ADR-011.
- Doğrulananlar:
  - Yerelde paketleme: GPG + resmi checksum (Composer, WP-CLI, phpMyAdmin), sabit digest (Adminer).
  - `check-recipes`, shellcheck ve actionlint temiz.
  - Smoke testleri CI'da.
- Bilinen eksikler:
  - phpMyAdmin 5.2.3 resmi olarak PHP 8.4'ü desteklemiyor (çalışıyor, uyarı verebilir).
  - Adminer imza yayımlamıyor.

## 08 (kısmi) — Ek servisler: Redis, Memcached, Meilisearch, RustFS (2026-11-29)
- Kapsam: Burox Prompt 22 için kullanıcının seçimiyle yapıldı. MinIO yerine RustFS kullanıcı onaylı (ADR-012). Böylece Prompt 08'in tamamı yapılmış oldu.
- Yapılanlar:
  - Tarifler: `recipes/{redis,memcached,meilisearch,rustfs}` (+ dört iş akışı).
  - Bağımlılık: `deps/libevent`.
  - Anahtar: `keys/upstream/libevent.asc` (+ README tablosu).
  - `fetch-source.sh`: SHA-1 sağlama dosyası (2 yeni öz-test, toplam 22).
  - Mailpit smoke testi arka plandaki sunucuyu artık kapatıyor.
- Doğrulananlar (yerel, Xcode 27):
  - Dört paket tam smoke testten geçti; geride süreç kalmadı.
  - `check-recipes`, `selftest` (22/22), shellcheck ve actionlint temiz.
- Bilinen eksikler: Memcached'in yalnızca SHA-1'i var; ilk indirmede SHA-256 da sabitlendi.
- Sonraki prompta notlar (Burox Prompt 22):
  - Redis: `bin/redis-server <conf>`.
  - Memcached: `bin/memcached -l 127.0.0.1 -p 11211 -U 0 -m <MB>`.
  - Meilisearch: `MEILI_MASTER_KEY` ortamda; `--http-addr 127.0.0.1:7700 --db-path … --dump-dir … --snapshot-dir … --env development --no-analytics`; sağlık `/health`.
  - RustFS: `RUSTFS_ACCESS_KEY` / `RUSTFS_SECRET_KEY` ortamda; `server --address 127.0.0.1:9000 --console-enable --console-address 127.0.0.1:9001 <veri>`; sağlık `/health`, konsol `/rustfs/console/`; S3 path-style.

## Burox 3.2 — PostgreSQL paketleri ve PHP'de pgsql / pdo_pgsql (2026-12-01)
- Kapsam: Burox özellik önerisi 3.2 (PostgreSQL) için kullanıcının seçimiyle Burox oturumunda yapıldı. Kararlar ADR-013'te.
- Yapılanlar:
  - `recipes/postgresql` (15.20, 16.16, 17.12, 18.7, 19.0) ve `build-postgresql.yml`.
  - `deps/libpq` ve `deps/libpq-legacy` (OpenSSL 1.1.1; PHP 7.4/8.0): tek nesneli statik libpq, istemci başlıkları, `libpq.pc`, `pg_config`.
  - `deps/libpq/combine-libpq.sh`: libpq'yu yalnızca API'si global kalacak şekilde tek nesneye bağlar. PostgreSQL programları, sunucu modülleri (dblink, postgres_fdw, libpqwalreceiver) ve PHP bunu kullanır.
  - PHP: `pgsql` ve `pdo_pgsql` yerleşik; yayınlanmış 8.1–8.6 `"revision": 1` (`8.x.y_1`). 7.4/8.0'ın hiç yayımlanmamasına yol açan C++17 ve bağlayıcı sorunlarının düzeltmeleri PHP tarifine alındı.
  - Smoke testleri: PostgreSQL için 26 kontrol (ADR-013); PHP'ye pgsql/pdo_pgsql kontrolleri ve gerçek bir PostgreSQL'e bağlanma.
  - `scripts/` değiştirilmedi (PR'da bütün paketler yeniden derlenmesin diye).
- Doğrulananlar (yerel, Xcode 27):
  - PostgreSQL 15.20, 16.16, 17.12, 18.7, 19.0: `verify-relocatable` (114 Mach-O, yalnızca `/usr/lib`), `verify-plugin-symbols` ve 26 kontrollü smoke testi geçti. Arşivler ~12,5 MB.
  - PHP 8.4.28_1 ve 7.4.33 (OpenSSL 1.1.1 + libpq-legacy; GD dahil, ilk kez): tam smoke testi; pgsql libpq 18.7'yi gösteriyor, PDO ile TCP + SCRAM ve `pg_connect` ile soket, yerel PostgreSQL 18.7 paketine karşı.
  - CI (PR #3, macos-15, Xcode 16.4): beş PostgreSQL ve sekiz PHP işi yeşil; 7.4.33 ve 8.0.30 ilk kez CI'dan geçti. PR'da manifestte henüz PostgreSQL olmadığı için PHP testleri yalnızca istemci tarafını denedi (beklenen "smoke skip").
  - `check-recipes`, `selftest` (22/22), shellcheck ve actionlint temiz.
- Bilinen eksikler:
  - ICU yok (ICU sağlayıcılı collation'lar). ECPG paketlenmedi.
  - PostgreSQL kaynak arşivlerinin GPG imzası yok; resmi `.sha256` + sabit SHA-256.
- Sonraki prompta notlar (Burox): ADR-013'ün "Burox için notlar" kısmı (başlatma, `-C` ile config testi, `\restrict`, `allow_alter_system`).

## Burox 4.1 — Valkey paketi (2026-12-01)
- Kapsam: Burox özellik önerisi 4.1 (Redis yerine Valkey) için kullanıcının seçimiyle Burox oturumunda yapıldı. Kararlar ADR-014'te.
- Yapılanlar: `recipes/valkey` (9.2.1) ve `build-valkey.yml`. `scripts/` değiştirilmedi.
- Doğrulananlar (yerel, Xcode 27):
  - Resmi `valkey-hashes` SHA-256'sı tuttu; `verify-relocatable` (3 Mach-O, yalnızca `/usr/lib`).
  - Smoke test: 8 kontrol (sürüm, başlatma, NOAUTH, PING, SET, GET, EVAL, INFO).
  - `check-recipes`, shellcheck ve actionlint temiz.
- Sonraki prompta notlar (Burox): `bin/valkey-server <conf>`; Redis'in `redis.conf`'u (ACL satırı, `bind 127.0.0.1 -::1`, `maxmemory-policy`, `appendonly`) değişmeden çalışıyor. Veri klasörü Redis'ten ayrı olmalı (RDB biçimleri farklı).


## Burox 4.2 — Typesense paketi (2026-12-01)
- Kapsam: Burox özellik önerisi 4.2 (Meilisearch'ün yanına Typesense) için kullanıcının seçimiyle Burox oturumunda yapıldı. Kararlar ADR-015'te.
- Yapılanlar: `recipes/typesense` (30.2, resmi binary) ve `build-typesense.yml`. `scripts/` değiştirilmedi.
- Doğrulananlar (yerel, Xcode 27):
  - Arşivin SHA-256'sı Typesense'in resmi Homebrew formülündekiyle aynı; içindeki MD5 tuttu. Yanlış SHA-256 ve yanlış MD5 ile `build.sh` kırıldı.
  - `verify-relocatable` (1 Mach-O, yalnızca `/usr/lib` ve `/System`, minos 13.1).
  - Smoke test: 11 kontrol (sürüm, sağlık, yalnızca `127.0.0.1` dinleyicileri, argümanda anahtar yok, 401, koleksiyon, belge, arama, SIGTERM, logda anahtar yok, yeniden başlatmada veri).
  - `check-recipes`, shellcheck ve actionlint temiz.
- Sonraki prompta notlar (Burox): `TYPESENSE_API_KEY` ortamda; `bin/typesense-server --data-dir <dir> --api-address 127.0.0.1 --api-port 8108 --peering-address 127.0.0.1 --peering-port 8107`. Sağlık `/health` → `{"ok":true}` (~4 sn sonra; önce 503). Durdurma SIGTERM (1–2 sn). Log stdout/stderr'e.

## Burox 9.2 — Node.js paketi (2026-12-01)
- Kapsam: Burox özellik önerisi 9.2 (Node.js sürümleri, projeye göre sürüm seçen `node`/`npm`/`npx`/`corepack` kısayolları) için Burox oturumunda yapıldı. Kararlar ADR-016'da.
- Yapılanlar: `recipes/node` (22.23.5, 24.23.0, 26.14.0; resmi binary), `keys/upstream/node.asc` (8 etkin yayıncı anahtarı), `build-node.yml`, ileride paket imzası için `entitlements.txt`/`entitlements.plist`. `scripts/` değiştirilmedi.
- Doğrulananlar (yerel, Xcode 27):
  - Üç sürümde sabit SHA-256, resmi `SHASUMS256.txt` ve onun GPG imzası (`5BE8A3F6…B168D356`, Antoine du Hamel) tuttu; `bin/node` Node.js Foundation'ın Developer ID'siyle (HX7739G8FX) imzalı.
  - `verify-relocatable` (1 Mach-O; yalnızca `/usr/lib` ve `/System`; minos 11.0 / 13.5).
  - Smoke test: 10 kontrol (sürüm, ES modülü + crypto + fs, tam ICU, alt süreç + WebAssembly + arm64, npm iki yoldan, npx, ağsız `npm init`/`npm pkg set`/`npm run`, Corepack ya da yokluğu, paket klasörü değişmedi).
  - Yanlış anahtarlıkla derleme kırıldı. `check-recipes`, shellcheck ve actionlint temiz.
- Sonraki prompta notlar (Burox): `node` doğrudan; `npm` = `bin/node lib/node_modules/npm/bin/npm-cli.js`, `npx` = `…/npx-cli.js`, `corepack` = `lib/node_modules/corepack/dist/corepack.js` (yalnızca 22 ve 24). `meta.lts` kod adı, `meta.corepack` var/yok. npm global kurulumları için önek paketin dışında olmalı.

## Burox 8.3 — Güvenlik açığı uyarıları için imzalı güvenlik bilgisi (2026-12-02)
- Kapsam: Burox özellik önerisi 8.3 (kurulu PHP, web sunucusu ve veritabanı sürümlerindeki yayımlanmış açıklar, Burox ADR-092) için manifestin `security` alanı. Kararlar ADR-017'de.
- Yapılanlar: `scripts/advisories.py` (`build` / `embed` / `check`), `advisories/sources.json`, `advisories/overrides.json`, `publish-manifest.yml` (güvenlik adımı, günlük çalışma, özet), `lint.yml`, `selftest.sh` bölüm 4, PLAN §3.1.
- Doğrulananlar (yerel): `selftest.sh` (48 denetim), shellcheck, actionlint, JSON, `py_compile`, `check-recipes`. Yayımlanmış manifest (2026-12-01, 44 sürüm) üzerinden gerçek NVD ve endoflife.date ile `build` çalıştı.
- Sonraki adım (lead): PR → `lint` → birleştirme → `publish-manifest`'i elle çalıştır; isteğe bağlı `NVD_API_KEY` secret'ı.

## Burox 6.4 — `.burox.json` şeması GitHub Pages'te (2026-12-02)
- Kapsam: Burox özellik önerisi 6.4 (şemayı yayımlamak; Burox ADR-096) için kullanıcının seçimiyle Burox oturumunda yapıldı. Kararlar ADR-018'de.
- Yapılanlar: `site/` (`index.html`, `schema/burox.schema.json`, `schema/examples/` üç örnek; Burox'un `scripts/sync-schema.sh`'iyle kopyalandı), `scripts/check-schema.py` + `scripts/schema-requirements.txt`, `.github/workflows/pages.yml` (doğrula → yalnızca `site/`'ı yayımla → yayımlananı denetle), `lint.yml` (JSON denetimine `site`), README, PLAN §3.1.
- Doğrulananlar (yerel): `check-schema.py site` (şema draft 2020-12 ve `$id`, 3 örnek, 8 kabul, 56 ret); bozulmuş kopyalarla kırıldı; actionlint, `jq empty`, `py_compile` temiz.
- Sonraki adım (lead): Pages'i aç (`gh api -X POST repos/burakpotuk/burox-packages/pages -f build_type=workflow`), PR → `pages` doğrulaması → birleştirme (push yayımlar; Pages birleştirmeden sonra açıldıysa **Actions › pages › Run workflow**). Sonra Burox reposunda `make schema-check`.

## Burox 4.1 — RabbitMQ paketi (2026-12-03)
- Kapsam: Burox özellik önerisi 4.1 (RabbitMQ; Burox ADR-129) için Burox oturumunda yapıldı. Kararlar ADR-019'da.
- Yapılanlar: `recipes/rabbitmq` (RabbitMQ 4.4.1 + kaynaktan Erlang/OTP 29.1.3, `extras/otp.json`; `build.sh`, `smoke-test.sh`, `amqp_login.py`), `keys/upstream/rabbitmq.asc`, `build-rabbitmq.yml`, PLAN §3.1 paket listesi. `scripts/` ve `deps/` değiştirilmedi.
- Doğrulananlar (yerel, Xcode 27): sabitlemede GPG imzası (RabbitMQ), resmi `SHA256.txt` (OTP) ve GitHub sürüm özetleri; `build-package.sh rabbitmq 4.4.1` uçtan uca (derleme, `verify-relocatable` 32 Mach-O, `verify-plugin-symbols`, 24 smoke denetimi); `check-recipes`, shellcheck, actionlint, JSON, `py_compile` temiz.
- CI (taslak PR #11, `macos-15`, temiz makine): `build-rabbitmq` derleme + `verify-relocatable` + 24 smoke denetiminin hepsi geçti (~5 dk); `lint` ve `selftest-macos` geçti. İlk çalıştırmada smoke test mesajsız düştü: `lsof` başka kullanıcının süreçlerini okuyamayınca 1 döndürüyor, `pipefail` testi bitiriyordu; çıktı yine sayılıyor ve artık `set -e`'de düşen her satır adıyla yazılıyor.
- Sonraki prompta notlar (Burox): `lib/rabbitmq/sbin/rabbitmq-server`, argümansız; ortam: `PATH=<paket>/lib/erlang/bin:/usr/bin:/bin:/usr/sbin:/sbin`, `RUNNING_UNDER_SYSTEMD=true`, `RABBITMQ_CONF_ENV_FILE=/dev/null`, `RABBITMQ_CONFIG_FILE`, `RABBITMQ_ADVANCED_CONFIG_FILE`, `RABBITMQ_MNESIA_BASE`, `RABBITMQ_LOG_BASE`, `RABBITMQ_NODENAME=rabbit@localhost`, `RABBITMQ_ENABLED_PLUGINS=rabbitmq_management`, `RABBITMQ_DIST_PORT`, `ERL_EPMD_ADDRESS=127.0.0.1`, `ERL_EPMD_PORT`, `ERL_ZFLAGS` (yukarıda), `HOME` (çerez). Sağlık: AMQP portuna TCP bağlantısı (boş bağlantı logda iz bırakmıyor; yanlış protokol başlığı hata logu yazar). Durdurma SIGTERM, sonra `lib/erlang/bin/epmd -kill` (`ERL_EPMD_PORT` ortamda).

## Burox 2. liste 3.5 — MongoDB paketi (2026-12-03)
- Kapsam: Burox özellik önerisi 2. liste 3.5 (MongoDB, Burox ADR-128) için Burox oturumunda yapıldı. Kararlar ADR-020'de. Kullanıcı yayımlamayı onayladı (2026-12-03).
- Yapılanlar: `recipes/mongodb` (9.0.8, resmi `mongod`, değiştirilmeden; `mongo_client.py` smoke yardımcısı), `keys/upstream/mongodb.asc`, `build-mongodb.yml`, `scripts/verify-relocatable.sh` (etkisiz `$ORIGIN` rpath'i) + `selftest.sh` denetimleri, `advisories/sources.json`, PLAN §3.1, anahtar README'si.
- Doğrulananlar (yerel, Xcode 27): sabit SHA-256, GPG imzası (`B3B42B6C…602E502D`) ve resmi `.sha256` tuttu; `mongod` MongoDB, Inc.'in Developer ID'siyle imzalı ve paketteki dosya resmiyle bayt bayt aynı; `verify-relocatable`; smoke testinin 13 denetimi; `selftest.sh` (51); `check-recipes`, shellcheck, `advisories.py check`.
- Sonraki prompta notlar (Burox): `bin/mongod --config <mongod.conf>`; yönetici, TCP'siz bir kurulum çalıştırmasında (`--bind_ip <soket yolu> --nounixsocket`) oluşturulur; sağlık TCP bağlantısı (~0,3 sn); durdurma SIGTERM (~0,1 sn, çıkış 0); log stdout'a JSON (`"s"` önem derecesi).

## Burox 9.1 — Bun paketi (2026-12-03)
- Kapsam: Burox özellik önerisi 9.1 (Bun; Burox ADR-130) için Burox oturumunda yapıldı. Kararlar ADR-021'de.
- Yapılanlar: `recipes/bun` (1.4.5 ve 1.3.14; resmi ikili, `bin/bunx` bağlantısı, sürüm başına `licenses/<sürüm>/LICENSE.md`, `entitlements.*`), `keys/upstream/bun.asc` (Robobun, `F3DCC08A…A7B22B59`), `build-bun.yml`, PLAN §3.1 paket listesi, `site/schema/` (Burox `main`'e bayt bayt eşit: `bun`, RabbitMQ ve MongoDB servis değerleri; Burox'un `sync-schema.sh`'iyle), `scripts/check-schema.py` ("bilinmeyen servis" örneği `cassandra`; Bun için 1 kabul, 4 ret). `scripts/` değiştiği için PR bütün paketleri yeniden derler.
- Doğrulananlar (yerel, Xcode 27): iki sürümde sabit SHA-256, resmi `SHASUMS256.txt`, onun açık imzalı kopyası (`gpgv`, imzalayan Robobun) ve GitHub sürüm özeti; `bin/bun` Bun'ın Developer ID'siyle (7FRXF46ZSN) imzalı; `verify-relocatable` (1 Mach-O, yalnızca `/usr/lib`); 10 smoke denetimi; yanlış anahtarlıkla derleme kırıldı; `check-recipes`, shellcheck, `check-schema.py site` (9 kabul, 60 ret), `selftest.sh`.
- Sonraki prompta notlar (Burox): `bin/bun` doğrudan; `bunx` = `bin/bun x <paket>` (ya da `bin/bunx` bağlantısı). Kanal `major.minor`. Global kurulumlar ve önbellek `~/.bun`'da. `bun upgrade` paketi değiştirir: kısayol çalıştırmamalı.

## Burox 5.4 — nginx'te HTTP/3 (2026-12-03)
- Kapsam: Burox özellik önerisi 5.4 (HTTP/3; Burox ADR-131, kullanıcı (b) seçeneğini seçti: yüksek UDP portuna Alt-Svc, root yok) için Burox oturumunda yapıldı. Kararlar ADR-023'te.
- Yapılanlar: `recipes/nginx/build.sh` (`--with-http_v3_module`), `recipes/nginx/versions.json` (`"revision": 1` → `1.30.8_1`), `recipes/nginx/smoke-test.sh` (iki işçi, `quic reuseport`, kendi CA'sı ve `IP:127.0.0.1` SAN'lı yaprak, `lsof` ile yalnızca 127.0.0.1 denetimi, HTTP/3 isteği), `recipes/nginx/h3-probe.swift` (URLSession'lı HTTP/3 istemcisi), PLAN §3.1 modül listesi. `scripts/` ve `deps/` değiştirilmedi.
- Doğrulananlar (yerel, Xcode 27): `build-package.sh nginx 1.30.8` uçtan uca (OpenSSL 3.5.9 "OpenSSL QUIC API ... found", `verify-relocatable`, 24 smoke denetimi, zarif durdurma); `meta.modules`'ta `http_v3`; shellcheck ve `check-recipes` temiz.
- CI (taslak PR #15, `macos-15`): `build-nginx` derleme + `verify-relocatable` + smoke testi (HTTP/3 dahil) geçti, `lint` ve `selftest-macos` geçti. İlk iki çalıştırma zarif durdurmada (QUIC açıkken 10 sn) düştü; `worker_shutdown_timeout`, 20 sn bekleme ve tanı çıktısından sonra dört çalıştırmanın dördü geçti (ADR-023).
- Sonraki prompta notlar (Burox): HTTP/3 desteği `sbin/nginx -V` çıktısındaki `--with-http_v3_module`'den (ya da `PACKAGE.json` `meta.modules` içindeki `http_v3`'ten) anlaşılır; paket sürümü `1.30.8_1`. İki işçide `listen … quic` ilk sunucuda `reuseport` ile yazılmalı; `keepalive_timeout` HTTP/3'te boşta kalma süresidir, kısaltılmamalı. Açık QUIC bağlantıları zarif durdurmayı (QUIT) ve yeniden yüklemeden sonra eski işçileri bekletebilir: HTTP/3 açıkken `worker_shutdown_timeout` (smoke testte 5 sn) yazılmalı.

## Manifest imza anahtarları yenilendi (2026-12-18, ADR-024)
- Burox güvenlik incelemesinin 1. maddesi: iki özel anahtar `~/burox-manifest-keys/`'te düz dosya olarak duruyordu. Yeni birincil + yedek üretildi; `MANIFEST_SIGNING_KEY` yeni birincil; yedek kullanıcının Parolalar uygulamasında; eski ve yeni özel anahtar dosyaları silindi.
- `keys/manifest-public-*.pem`, `keys/README.md` (ham anahtarlar), README "İmza anahtarları" 3. adım. Burox tarafı: ADR-141 (gömülü public anahtarlar, test fikstürü yeni anahtarla imzalandı).
- Manifest yeni birincille yeniden yayımlandı (`publish-manifest`, elle).

## İmzalama hattı: F-13, korumalı ortam, değişmez sürümler (2026-12-18, ADR-025)
- Burox güvenlik incelemesinin 2. maddesi. PR #1 (F-13) güncel `main`'e uyarlanıp birleştirildi: salt okunur derleme, ayrı `publish` işi, hash sabitleme.
- `manifest-signing` ortamı (yalnızca `main`, onaysız); `MANIFEST_SIGNING_KEY` orada, yeni birincil (`/Qoxgs…`) yalnızca bellekte üretildi; depo düzeyindeki secret silindi. `keys/manifest-public-retired.pem` ilk yayından sonra kalkar.
- Değişmez sürümler açık; `publish-release.sh` ve `plan-builds.sh` yayımlanmış sürümü değiştirmeye çalışmaz. docs/SIGNING.md güncel ayarları ve anahtar değiştirme adımlarını anlatır.
- Burox tarafı: ADR-142 (gömülü birincil anahtar, test fikstürünün imzası).
