# Karar Kayıtları (ADR)

Her önemli teknik karar için bir kayıt. PLAN.md'deki bir kararı değiştiren kayıt, PLAN.md'yi de günceller.

<!-- Şablon:
## ADR-NNN: Başlık (YYYY-MM-DD, prompt NN)
- Bağlam:
- Seçenekler:
- Karar:
- Sonuçlar / riskler:
-->

## ADR-001: Derleme düzeni ve tek giriş noktası (2026-11-27, prompt 06)
- Bağlam: Aynı adımların hem yerelde hem CI'da birebir çalışması, sürüm eklemenin tek dosya değişikliği olması isteniyor.
- Seçenekler: (a) mantığı workflow YAML'larına yazmak, (b) her şeyi scriptlerde tutup workflow'u ince bırakmak.
- Karar: (b). `scripts/build-package.sh <paket> <sürüm>` indir → doğrula → bağımlılık → derle → `package.sh` (lisans, strip, imza, `verify-relocatable`, `PACKAGE.json`, tar.xz, sidecar) → arşivi **farklı bir dizine açıp** smoke test. `recipes/<paket>/sources.json` URL şablonu + sürüm başına sabit SHA-256, `versions.json` derlenecek sürümler/kanal/bağımlılıklar. Bağımlılıklar `deps/<ad>/` altında ayrı tarifler. `scripts/add-version.sh` yeni sürümü upstream doğrulamasıyla sabitler. `versions.json` değişince ilgili `build-<paket>` workflow'u kendiliğinden çalışır; zaten yayınlanmış sürümler atlanır.
- Sonuçlar / riskler: Scriptler macOS'un bash 3.2'siyle de çalışacak şekilde yazıldı. Bağımlılık önbelleği bağımlılık başına anahtarlı (`tarif dosyaları + build-env.sh + build-deps.sh + prefix yolu + bağımlı olunanların anahtarları`); CI'da `actions/cache` ile saklanır, paketler arasında da paylaşılır.

## ADR-002: Upstream doğrulama zinciri (2026-11-27, prompt 06)
- Bağlam: Kaynaklar sabit SHA-256 ile indirilmeli; upstream imza/checksum varsa doğrulanmalı.
- Karar: SHA-256 sabitlemesi her zaman zorunlu. Ek olarak: GPG imzası (`gpgv`, yalnızca `keys/upstream/<ad>.asc` içindeki, resmi listelerle eşleştirilmiş anahtarlar; anahtar sunucusundan çalışma anında anahtar çekilmez), resmi checksum dosyası (`.sha256`, `checksums.txt`) ve sabitleme anında GitHub'ın release asset `digest` değeri. Mailpit hiçbir imza/checksum yayımlamıyor → yalnızca GitHub digest + sabit SHA. cloudflared: `.tgz` içindeki binary'nin SHA-256'sı resmi sürüm notlarındakiyle karşılaştırılır ve Cloudflare Developer ID imzası (Team `68WVV388M8`) zorunlu tutulur.
- Sonuçlar / riskler: Upstream yeni bir imzacıya geçerse `add-version.sh` bilerek durur; anahtar `keys/upstream/README.md`'deki prosedürle eklenir.

## ADR-003: Runner macos-15, hedef macOS 14.0 (2026-11-27, prompt 06)
- Bağlam: PLAN `macos-14` runner diyordu; GitHub macOS 14 arm64 runner'larını 2026-11-02'de kaldırdı.
- Karar: `macos-15` (arm64) üzerinde `MACOSX_DEPLOYMENT_TARGET=14.0` ile derleme. Yeni SDK'nın macOS 14'te olmayan fonksiyonları (ör. 15.4 SDK'daki `strchrnul`) sessizce kullanmasını engellemek için `CFLAGS` içinde `-Werror=unguarded-availability-new`; `verify-relocatable.sh` her Mach-O dosyasının `minos` değerinin ≤ 14.0 olduğunu denetler. Manifest yayını (Linux araçları yeterli) `ubuntu-latest` üzerinde.
- Sonuçlar / riskler: CI artık gerçek bir macOS 14 üzerinde smoke test yapamıyor; tam garanti için ara sıra bir macOS 14 makinesinde elle `php -v`/`nginx -V` denemesi önerilir. PLAN.md §3.1 güncellendi.

## ADR-004: Statik bağlama ayrıntıları (2026-11-27, prompt 06)
- Bağlam: Her Mach-O yalnızca `/usr/lib` ve `/System` altına bağlanabilir.
- Karar:
  - OpenSSL **3.5 LTS** (4.x değil; nginx/httpd/PHP uyumluluğu ve 2030'a kadar destek). `no-shared no-module` (sağlayıcılar libcrypto içinde), `OPENSSLDIR=/private/etc/ssl` (macOS'un kendi CA paketi varsayılan güven deposu olur; Burox yine de CA yollarını açıkça verir).
  - zlib 1.4 (1.3.2'deki güvenlik açıklarını kapatıyor).
  - APR, httpd'nin modül derlemek için kullandığı libtool'u kurduğu için **paylaşımlı+statik** derlenir; `build-deps.sh` dylib'leri siler ve `.la` dosyalarını "yalnızca statik" işaretler. httpd, APR/APR-util'i `-force_load` ile tamamen içine alır; modüller (`-undefined dynamic_lookup`) bu sembolleri httpd'den çözer. `mod_ssl`/`mod_deflate` kendi statik OpenSSL/zlib kopyalarını taşır.
  - Binary'ler `strip -x` (global semboller kalır, modüller için gerekli) + ad-hoc imza. Hazır upstream binary'lerin geçerli imzası korunur.
- Sonuçlar / riskler: OpenSSL'in derlemeye gömülü `MODULESDIR` yolu CI derleme dizinini gösterir; `no-module` olduğu için kullanılmaz. `/usr/lib/libiconv` (APR-util) kurala uygundur.

## ADR-005: Arşiv düzeni ve sürümleme (2026-11-27, prompt 06)
- Karar: Paket adları `nginx`, `apache` (httpd değil; uygulamadaki site tipiyle aynı), `mailpit`, `cloudflared`, `lego`. Kökte yalnızca `bin/ sbin/ lib/ share/ etc-default/ PACKAGE.json` olabilir (`package.sh` zorlar; `.a/.la` yasak). Derlemeye gömülü önekler (`/opt/burox/nginx`, `/opt/burox/apache`) hiç var olmayacak yollardır; uygulama her zaman `-p/-c/-e` (nginx) veya `-d/-f` (httpd) verir. nginx temp yolları öneke göredir (`temp/...`): uygulama config'te bunları ayarlamalı veya `temp/` klasörünü oluşturmalı. apachectl/apxs gömülü yollar içerdiği için paketlenmez.
- Release: tag `<paket>-<sürüm>`, önce taslak olarak oluşturulup doldurulur, sonra yayınlanır ("latest" işaretlenmez). Varlıklar: `.tar.xz`, `.tar.xz.sha256`, `.package.json` (manifest girdisi). Smoke test geçmediyse (`out/*.smoke-passed` yok) yayınlanmaz. Aynı sürümün yeniden yayını için `versions.json`'da `"revision": N` → yayın sürümü `X.Y.Z_N`. `force` girdisi yalnızca acil durum içindir.

## ADR-006: cloudflared macOS 15 gerektiriyor (2026-11-27, prompt 06)
- Bağlam: Resmi `cloudflared-darwin-arm64` binary'leri en az 2025.11'den beri `LC_BUILD_VERSION minos 15.0`. `verify-relocatable` bunu yakaladı.
- Seçenekler: (a) resmi, Cloudflare imzalı binary'yi koru; pakete `minMacOS: "15.0"` yaz, uygulama macOS 14'te tüneli "macOS 15 gerekir" diye gösterir. (b) cloudflared'i Go ile kaynaktan macOS 14 hedefiyle derle (Cloudflare imzası kaybolur, ad-hoc imza olur; Go toolchain + vendored bağımlılıklar gerekir).
- Karar: (a) (2026-11-28, kullanıcı kararı Claude'a bıraktı). `versions.json` paket başına `minMacOS` alanını yalnızca `"kind": "binary"` paketlerde kabul eder; denetim o değere göre yapılır ve manifest girdisi bunu taşır.
- Sonuçlar / riskler: macOS 14 kullanıcıları paylaşım tünelini kullanamaz. (b) istenirse ayrı bir tarif olarak eklenebilir.

## ADR-007: Manifest imzası ve barındırma (2026-11-27, prompt 06)
- Karar: `manifest.json` + `manifest.json.sig`, sabit adresli `manifest` Release'inde. İmza: manifest baytları üzerinde saf Ed25519 (`openssl pkeyutl -sign -rawin`), dosyada 64 bayt imzanın tek satır base64'ü (Apple CryptoKit `Curve25519.Signing.PublicKey.isValidSignature` ile doğrulandı). İki anahtar: birincil (GitHub Secret `MANIFEST_SIGNING_KEY`) + yedek (yalnızca parola yöneticisinde). `sign-manifest.sh` anahtarı diske yazmaz (pipe), `set +x`, ve secret'ın public yarısı repodaki `keys/manifest-public-*.pem`'lerden biriyle eşleşmezse imzalamayı reddeder. CI her yayında: imzala → doğrula → 1 baytı değiştirilmiş kopyanın **reddedildiğini** doğrula → yükle → istemcinin indirdiğini tekrar indirip doğrula.
- Sonuçlar / riskler: İki dosyanın yüklenmesi atomik değil; kısa bir anda imza uyuşmazlığı görülebilir → uygulama doğrulama hatasında eski önbelleği kullanıp sonra tekrar denemeli. Eski (geri alınmış) bir manifestin tekrar sunulmasına karşı uygulama, önbelleğindekinden daha eski `generatedAt` taşıyan manifesti reddetmeli (uygulama tarafı prompt'una not).
- Gözlem (2026-11-27, ilk CI yayını): `releases/download/manifest/manifest.json` adresi, yeni yüklemeden sonra birkaç dakika **önceki** dosyayı sunabiliyor (benzersiz bir sorgu parametresi, ör. `?v=<zaman>`, taze kopyayı getiriyor). Eski çift kendi içinde tutarlı ve imzalı olduğu için güvenlik sorunu değil. Uygulama için öneri: `manifest.json` ve `.sig`'i **aynı** benzersiz sorgu parametresiyle indir; imza tutmazsa birkaç saniye sonra yeni bir parametreyle bir kez daha dene. CI'daki "Verify what clients download" adımı da aynı yöntemi kullanıyor.

## ADR-008: PHP derleme yaklaşımı — statik bağımlılık + paylaşımlı uzantı (2026-11-28, prompt 07 spike)
- Bağlam: Her PHP dalı (7.4 → 8.6) taşınabilir olmalı ve Xdebug/OPcache gibi uzantıları **paylaşımlı** (.so) yükleyebilmeli. Ölçütler: (1) `otool -L` temiz, (2) `zend_extension=opcache.so` ve `xdebug.so` yükleniyor, (3) hem 8.x hem 7.4 için uygulanabilir.
- Seçenekler:
  - **A — static-php-cli** (2.8.5): macOS'ta `--build-shared=xdebug` ile paylaşımlı uzantı üretebiliyor, ancak **yalnızca PHP 8.1–8.6**'yı destekliyor → 7.4 ve 8.0 için ölçüt 3 sağlanamıyor. Ayrıca kaynakları kendi indirme hattıyla çekiyor (bizim sabit SHA-256 + GPG zincirimizin dışında kalır) ve ikinci bir tarif sistemi bakımı getirir.
  - **B — kendi tariflerimiz**: bağımlılıklar `deps/` ile statik derlenir (prompt 06 altyapısı), PHP bunlara karşı `./configure` ile, PECL uzantıları aynı derlemenin `phpize`'ıyla derlenir.
- Spike sonucu (B, yerelde, CI ile aynı scriptler):

  | | PHP 8.6.0 | PHP 7.4.33 |
  |---|---|---|
  | Bağımlılıklar | OpenSSL 3.5.9, PCRE2 10.49, zlib 1.4, libxml2 2.15.4, SQLite 3.54.1, oniguruma 6.9.10 | aynı, OpenSSL yerine 1.1.1w |
  | `verify-relocatable` | 3 Mach-O, yalnızca `/usr/lib` | 4 Mach-O, yalnızca `/usr/lib` |
  | OPcache | yerleşik (8.5+'da ayrı .so yok), "with Zend OPcache" | `opcache.so` paylaşımlı, yükleniyor |
  | Xdebug | 3.6.0alpha1 `.so`, "with Xdebug" | 3.1.6 `.so`, "with Xdebug" |
  | php-fpm | `-t` + unix soket üzerinden FastCGI isteği | aynı |
  | phpize/php-config | açıldığı dizini gösteriyor; açılmış paketle uzantı derlenip yüklendi | aynı |
  | Arşiv / süre | 8,4 MB / ~1,5 dk | 5,4 MB / ~1,5 dk |
- Karar: **B** (2026-11-28; kullanıcı kararı Claude'a bıraktı).
- Sonuçlar / riskler (spike'ta bulunan ve çözülenler):
  - **OPcache 8.5'ten itibaren PHP'ye gömülü**; uygulama ≥ 8.5 için `zend_extension=opcache.so` yazmamalı. `PACKAGE.json` → `meta.zendExtensions` / `meta.sharedExtensions` bunu söyler.
  - **Xdebug, PHP 8.6'yı yalnızca 3.6 dalında destekliyor ve o an için yalnızca `3.6.0alpha1` var** (PECL'de yok, GitHub etiket arşivinden). Karar: alpha ile yayınlanır, manifestte `meta.prerelease` ile işaretlenir (bkz. ADR-009).
  - 7.4/8.0 için: OpenSSL 1.1.1w (upstream EOL; imza anahtarının süresi sonradan dolmuş, imza öncesinde atılmış → kabul edilir), libxml2 ≥ 2.14'te kalkan `ATTRIBUTE_UNUSED` için zorunlu-include uyumluluk başlığı, modern clang hataları için `-Wno-error=...`.
  - Tüm dallar: `-std=gnu17` (yeni Xcode varsayılanı C23 eski PECL kodunu bozuyor), açıkça `-lresolv`, `--disable-rpath`, **harici PCRE2 10.49** (7.4'ün gömülü PCRE2'si Apple Silicon'da JIT belleği ayıramıyor; harici sürüm tüm dallara güncel regex motoru da veriyor).
  - PHP 8.6'da `mb_ereg_*` "deprecated" (oniguruma upstream'de bakımsız); yine de derleniyor.
  - Paket düzenine `include/` eklendi (phpize için başlıklar). Uzantılar `lib/php/extensions/` altında düz durur; uygulama `extension_dir`'i buna ayarlar. `phpize`/`php-config` ön eki çalışma anında kendi konumundan hesaplar.
  - PECL ve xdebug.org imza/checksum yayımlamıyor → bu kaynaklar ilk indirmede sabitlenir (`noUpstreamVerification` gerekçesiyle), sonraki her derleme o SHA-256'ya bağlıdır. SQLite yalnızca SHA3-256 yayımlıyor → sabitleme anında doğrulanır.
  - Derleme araçları: `phpize` için autoconf ve statik bağlama için pkg-config (`--static` sarmalayıcı) runner'daki Homebrew'dan özel bir araç dizini üzerinden görünür; kütüphaneleri görünmez.
  - `include/php/main/build-defs.h` derleme yollarını içerir (yalnızca `phpinfo()` "Configure Command" görüntüsü; işlevsel etkisi yok).

## ADR-009: PHP paketlerinin tam tarifi (2026-11-28, prompt 07)
- Dallar ve uzantı sürümleri (`recipes/php/versions.json`):

  | Dal | PHP | OpenSSL / curl | Xdebug | igbinary / apcu / redis / memcached | Durum |
  |---|---|---|---|---|---|
  | 7.4 | 7.4.33 | 1.1.1w / 8.17.0 | 3.1.6 | 3.2.16 / 5.1.28 / 6.3.0 / 3.4.0 | EOL |
  | 8.0 | 8.0.30 | 1.1.1w / 8.17.0 | 3.5.3 | aynı | EOL |
  | 8.1 | 8.1.34 | 3.5.9 / 8.23.0 | 3.5.3 | aynı | EOL (2025-12-31) |
  | 8.2–8.5 | 8.2.36, 8.3.37, 8.4.28, 8.5.13 | 3.5.9 / 8.23.0 | 3.5.3 | aynı | 8.2 güvenlik desteği 2026-12-31'de biter |
  | 8.6 | 8.6.0 | 3.5.9 / 8.23.0 | **3.6.0alpha1** | **upstream master** / **master** / **6.4.0RC1** / **master** | `meta.prerelease` |
- PHP 8.6 bir haftalık olduğu için PECL eklentilerinin kararlı sürümleri derlenmiyor (kaldırılan `zval_dtor`, `XtOffsetOf`, `php_smart_string.h`). 8.6'da, upstream'in 8.6'yı CI'da test ettiği commit'ler sabitlenir ve `PACKAGE.json` → `meta.prerelease` hangi uzantının ön sürüm olduğunu söyler; uygulama bunu kullanıcıya gösterebilir. Kararlı sürümler çıkınca `add-version.sh` + `"revision"` ile yeniden yayınlanır.
- Gömülü uzantılar: prompt 07'deki listenin tamamı (bcmath … zlib), ek olarak PHP'nin varsayılanları. Paylaşımlı: `opcache` (≤ 8.4), `xdebug`, `igbinary`, `apcu`, `redis` (igbinary + zstd + lzf), `memcached` (igbinary, json, session). `meta.sharedExtensionRequires`: redis ve memcached'den **önce** igbinary yüklenmeli.
- Statik bağımlılıklar (19): OpenSSL, PCRE2, zlib, libxml2, libxslt, SQLite, oniguruma, ICU 79.1, libzip, zstd, libsodium, libpng, libjpeg-turbo, libwebp, FreeType, curl, GMP, gettext (libintl), libmemcached-awesome. Sistemden (`/usr/lib`, kurala uygun): libiconv, libbz2, libedit (readline), libresolv, libc++; çerçeveler: CoreFoundation, CoreServices, SystemConfiguration.
- **Eklenti sembol denetimi** (`scripts/verify-plugin-symbols.sh`, her pakette): Yerel Xcode 27 bağlayıcısı, programın kendisinin çağırmadığı global fonksiyonları (ör. `zend_eval_string`) çıktıdan atıyordu; `-undefined dynamic_lookup` ile bağlanan uzantılarda bu semboller hata vermeden **NULL**'a bağlanıp ilk çağrıda çöküyordu (igbinary'nin MINIT'inde segfault). Çözüm: `php`/`php-fpm` `-Wl,-export_dynamic` ile bağlanır; denetim her `.so`'nun "dynamically looked up" sembollerinin paketteki bir program veya modül tarafından gerçekten dışa aktarıldığını doğrular. Apache (hem yerel hem CI derlemesi) bu denetimden geçiyor. Aynı denetim memcached'in `libhashkit` eksiğini de yakaladı.
- **CA deposu**: macOS'un `/private/etc/ssl/cert.pem` dosyası eksik (ör. example.com'un zincirlendiği SSL.com 2022 kökleri yok). OpenSSL/curl'ün varsayılan deposu bu dosya olsa da, Burox her zaman kendi Mozilla tabanlı `certs/cacert.pem`'ini `curl.cainfo` ve `openssl.cafile` ile vermeli (PLAN §3.4 zaten böyle). Smoke test de curl.se'nin Mozilla paketini kullanır.
- Boyut: ICU verisi (~30 MB) hem `php` hem `php-fpm` içinde statik olduğundan arşivler ~35 MB (xz). Paylaşılan bir `.dat` dosyası boyutu düşürürdü ama çalışma anında `ICU_DATA` yolu gerektirir; şimdilik tercih edilmedi.
- Lisans notu: libintl (LGPL-2.1+) ve GMP (LGPLv3/GPLv2) statik bağlanır. LGPL'nin "yeniden bağlayabilme" şartı, PHP kaynağının ve bu reponun derleme tariflerinin açık olmasıyla karşılanır; lisans metinleri `share/licenses/` altında, kaynak adresleri ve SHA-256'ları `PACKAGE.json` içindedir.
- Diğer: `include/` artık izinli kök dizin (phpize). PHP derlemeleri `-std=gnu17`, açıkça `-lresolv` ve sistem çerçeveleri, `--disable-rpath`, PECL modüllerinden kalan `LC_RPATH`'ler silinir, `php-config`'ten derleme yolları temizlenir; `libedit` için sistem kütüphanesini tarif eden özel bir `.pc` kullanılır. ICU ≥ 75 C++17 istediği için 8.2 öncesinin configure'ında `-std=c++11` → `-std=c++17`. Upstream anahtar notları: php.net anahtarlığındaki Ben Ramsey anahtarının uzatılmış öz-imzası keys.openpgp.org'dan eklendi (8.1.34 imzası için); libjpeg-turbo'nun imza anahtarı hiçbir resmi kaynakta bulunamadığı için GitHub release digest'iyle, libpng/libmemcached/PECL ise imza yayımlamadıkları için ilk indirmede sabitlenir.

## ADR-010: MariaDB ve MySQL paketleri (2026-11-28, prompt 08 — veritabanı kısmı)
- Bağlam: Burox Prompt 18 (veritabanı sunucuları) gerçek MariaDB ve MySQL ister. Prompt 08'in Redis, Memcached, Meilisearch, MinIO ve web araçları kısmı ayrı yapılacak; bu kayıt yalnızca iki veritabanını kapsıyor.
- Karar:
  - **MariaDB (kaynaktan, CMake):**
    - Dallar 10.11.20, 11.4.14, 11.8.10, 12.3.4 (destekteki LTS'ler).
    - Kaynak `archive.mariadb.org`'dan, sabitlenmiş SHA-256 ve resmi imza (`177F4010FE56CA3336300305F1656F24C74CD1D8`) ile.
    - OpenSSL 3 ve PCRE2 `deps/`'ten statik; zlib MariaDB'nin kendi kopyası (statik); istemci macOS'un `libedit`'ini kullanıyor.
    - **fmt:** MariaDB'nin derlemesi fmt'yi (ve sistemde yoksa pcre2'yi) derleme anında GitHub'dan indirip yalnızca MD5 ile denetliyordu. fmt, `extras/fmt` olarak SHA-256'sı sabitlenmiş resmi zip'ten (GitHub release digest'iyle aynı) veriliyor (`WITH_LIBFMT=system`); pcre2 `WITH_PCRE=system`. Derleme sırasında ağdan hiçbir şey gelmiyor.
    - **Kapalı motor ve eklentiler:** ColumnStore, Mroonga, Spider, RocksDB, CONNECT, OQGRAPH, DuckDB, S3, Sphinx, Galera; PAM/GSSAPI, anahtar yönetimi servisleri, sıkıştırma sağlayıcıları, örnek/test eklentileri.
    - Bağlayıcının istemci eklentileri `NO` değil `OFF` istiyor: GSSAPI, remote_io (curl), zstd.
    - Açık olanlar: InnoDB, Aria, MyISAM ve standart eklentiler.
    - **Homebrew sızıntısı:** İlk derlemede CMake, Homebrew'un `libzstd.1.dylib`'ini buldu ve `verify-relocatable` bunu yakaladı. `CMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local` ile CMake bu ağaçlara hiç bakmıyor.
    - Yerleşim: `bin/` (mariadbd, istemci araçları ve `mariadb-install-db` betiği), `lib/plugin/`, `share/`. Derlenen önek (`/opt/burox/mariadb`) hiç var olmuyor; Burox `basedir`'i `my.cnf` ile, `install-db`'yi `--basedir` ile çağırıyor.
  - **MySQL (Oracle'ın resmi arşivi, değiştirilmeden yeniden paketlenmiş):**
    - Dallar 8.0.46 (Nisan 2026'da EOL; `eol` ve `securityNote`), 8.4.13.1 LTS, 9.7.4.1 LTS. 26.x Innovation sürümleri kısa ömürlü olduğu için alınmadı.
    - Doğrulama:
      - Sabitlenmiş SHA-256.
      - Oracle'ın ayrık GPG imzası (`{url}.asc`, MySQL Release Engineering `BCA43417C3B485DD128EC6D4B7B3B788A8D3785C`).
      - Tutulan her Mach-O için Oracle Developer ID imzası (Team `VB5E2TV963`), `build.sh` içinde.
      - 8.4.13.1'in MD5'i resmi sayfadakiyle eşleşti.
    - Ayıklananlar: `mysqld-debug`, Perl sarmalayıcıları, test/örnek eklentileri, MeCab, başlıklar ve statik kütüphaneler.
    - Paket boyutu yaklaşık 20 MB (xz).
    - Dosya adları "macos15" olsa da bütün Mach-O dosyaları `minos 14.0`. Bu yüzden `minMacOS` 14.0'da bırakıldı; CI testleri macOS 15'te koşuyor.
    - Oracle eski sürümleri CDN'den kaldırınca adres tahmin edilemiyor. Eski bir sürümü yeniden derlemek için yeni bir sürüm sabitlenmeli.
  - **`bundledLibraries` istisnası:**
    - Oracle'ın binary'leri kendi OpenSSL 3, protobuf, Kerberos ve FIDO kütüphanelerini `@loader_path` ile yüklüyor; Prompt 08 bunu kabul ediyor.
    - `versions.json`'da `"bundledLibraries": true` yalnızca `kind: binary` paketlerde geçerli. `verify-relocatable --bundled-libs`, `@loader_path/...` / `@rpath/...` bağlantılarını ve `@loader_path` LC_RPATH'lerini yalnızca paketin **içinde** var olan bir dosyaya çözülüyorlarsa kabul ediyor.
    - Kendi kendine testler: paket içi dylib geçiyor, aynısı bayraksız reddediliyor, paket dışına çıkan `@loader_path` reddediliyor.
    - Kaynaktan derlenen paketlerde kural değişmedi.
  - **Ortak smoke test (`scripts/lib/db_smoke.sh`):**
    - Veri klasörünü kurma.
    - Sunucuyu yalnızca 127.0.0.1'de başlatma (`lsof` ile sunucunun pid dosyasındaki süreç üzerinden).
    - utf8mb4 (Türkçe karakter) satırının dump ve geri yüklemeden sağ çıkması.
    - REGEXP (MySQL'de ICU verisi, MariaDB'de PCRE2).
    - TCP üzerinden şifreli kullanıcı girişi.
    - `admin shutdown`.
    - MySQL 9'da GTID varsayılan olarak açık; aynı sunucuya geri yüklenen dump `--set-gtid-purged=OFF` ile alınıyor.
- Sonuçlar:
  - Yerelde (Xcode 27) tam smoke testten geçenler: MariaDB 10.11.20, 11.4.14, 12.3.4; MySQL 8.0.46, 8.4.13.1, 9.7.4.1. MariaDB 11.8.10 CI'da doğrulanacak.
  - Burox için notlar:
    - `!include` yolu tırnaksız yazılmalı; iki sunucu da tırnaklı yolu sessizce atlıyor.
    - MariaDB'de `--validate-config` yok; `--help --verbose` seçenekleri ayrıştırıyor ve `[ERROR]` basıyor. MySQL'de `--validate-config` var.
    - İkisi de bazı hatalarda çıkış kodu 0 döndürüyor; çıktıdaki hata satırlarına bakılmalı.
    - `mariadb-install-db --auth-root-authentication-method=normal`, `root`'u `127.0.0.1`, `::1` ve Mac'in ağ adresi için de şifresiz açıyor. İlk kurulumda silinmeleri gerekiyor.

## ADR-011: PHP web araçları — noarch paketler (2026-11-29, prompt 08 — web araçları kısmı)
- Bağlam: Burox Prompt 19 (DB yöneticisi) Adminer ve phpMyAdmin'i; Prompt 23 ve 27 Composer ve WP-CLI'yi ister. Kullanıcının seçimiyle Burox oturumunda yapıldı.
- Karar:
  - **Sürümler ve doğrulama:**
    - **Composer 2.11.3** (kanal `2`): GPG (Packagist Conductors), resmi `.sha256sum`, sabitlenmiş SHA-256.
    - **WP-CLI 2.12.0** (kanal `2`): GPG (WP-CLI Releases), resmi `.sha256`, sabit SHA-256.
    - **Adminer 6.3.1** (kanal `6`): derlenmiş tek dosya. Upstream imza ya da checksum yayımlamıyor; SHA-256, GitHub release asset digest'iyle aynı değerde sabitlendi (`noUpstreamVerification` gerekçeli).
    - **phpMyAdmin 5.2.3** (kanal `5.2`): GPG (Isaac Bennetch, resmi anahtarlık), resmi `.sha256`. `setup/` ve `examples/` ayıklandı; `config.inc.php`'yi Burox yazacak.
    - phpMyAdmin upstream'de `php <8.4` diyor; Burox'un iç havuzu bunu hesaba katmalı (meta `phpVersions`).
  - **`arch: "noarch"`** (`versions.json`): yalnızca `kind: binary` tariflerde. Pakette tek bir Mach-O bile olursa `package.sh` reddediyor. `PACKAGE.json` ve manifest kaydı `noarch` taşıyor (uygulama ADR-007'den beri `arm64` ve `noarch`'ı kabul ediyor). Arşiv adı kural gereği değişmedi (`-darwin-arm64.tar.xz`).
  - **`singleFile`** (`sources.json`): indirilen dosya arşiv değilse (phar, tek PHP dosyası) açılmadan bu adla kopyalanıyor. Adda `/` ya da baştaki nokta reddediliyor.
  - **Smoke testleri PHP ile:**
    - `smoke_php_setup`, bu deponun yayımladığı PHP 8.4 paketini indiriyor. Manifest Ed25519 imzasını uygulamanın yaptığı gibi `verify-manifest.sh` ile doğruluyor, arşivin SHA-256'sını manifestle karşılaştırıyor.
    - Composer: sürüm, komut listesi, `validate` ve path deposundan ağsız `install` + autoload.
    - WP-CLI: sürüm, `cli info`, yardım.
    - Adminer ve phpMyAdmin: `php -S 127.0.0.1` ile giriş sayfası.
    - Temizlik yalnızca `smoke_php_setup`'ın açtığı `/tmp/bxs-php.*` klasörünü siliyor. İlk taslakta PHP yolunun üç üst klasörü siliniyordu; `BUROX_SMOKE_PHP=/usr/bin/php` ile bu `rm -rf /` olurdu. Bir güvenlik denetimi yakaladı.
    - Smoke testleri yalnızca CI'da çalıştırıldı. Yerelde paketleme `--no-smoke` ile doğrulandı: indirilen üçüncü taraf PHP kodu geliştiricinin Mac'inde çalıştırılmadı.
- Sonuçlar:
  - Dört paket yerelde imza ve checksum doğrulamasıyla paketlendi: 0,3 MB (Adminer) ile 7,7 MB (phpMyAdmin) arası.
  - Smoke testleri ve yayın CI'da.

## ADR-012: Ek servis paketleri — Redis, Memcached, Meilisearch, RustFS (2026-11-29, prompt 08 — ek servisler kısmı)
- Bağlam: Burox Prompt 22 (ek servisler) bu paketlere ihtiyaç duyuyor. Prompt 08, MinIO için güncel durumun araştırılmasını ve seçimin kullanıcıya bırakılmasını istiyor.
- **MinIO yerine RustFS (kullanıcının seçimi, 2026-11-29):**
  - MinIO'nun topluluk sürümü Aralık 2025'te bakım moduna alındı, 2026'da arşivlendi. Ekim 2025'ten beri hazır derleme ve imaj yok. Mart–Nisan 2026'daki güvenlik açıkları için topluluk sürümüne düzeltme çıkmadı. Kaynaktan derlemek (AGPL) bu açıkları taşımak demekti.
  - Seçenekler kullanıcıya sunuldu: RustFS, MinIO'yu kaynaktan derleme, Garage (AGPL, konsol yok), SeaweedFS (Apache-2.0, ağır).
  - Seçilen **RustFS**:
    - Apache-2.0 lisanslı, aktif geliştiriliyor (1.0.x).
    - Resmi macOS aarch64 derlemesi var; GitHub sürüm özetiyle doğrulanıp yeniden paketleniyor.
    - MinIO gibi API'si 9000'de, konsolu 9001'de (`/rustfs/console/`).
    - Anahtarlar `RUSTFS_ACCESS_KEY` / `RUSTFS_SECRET_KEY` ortam değişkenleriyle ya da `--access-key-file` / `--secret-key-file` ile veriliyor; komut satırında görünmüyor.
  - Yerel deneme: yalnızca verilen 127.0.0.1 adreslerinde dinliyor, dışarı bağlantı açmıyor, anonim istek 403, SigV4 ile kova oluşturuluyor.
- **Redis 8.12.0:**
  - Kaynaktan, TLS ve modüller olmadan. Gömülü bağımlılıklar statik; macOS'ta sistem malloc'u.
  - Yalnızca `redis-server`, `redis-cli`, `redis-benchmark` derleniyor: 8.x'te `all` test modüllerini de derliyor ve bunlar `ld`'yi doğrudan, `-mmacosx-version-min` ile çağırıp düşüyor.
  - Doğrulama: resmi `redis-hashes` SHA-256 listesi.
  - Lisans: Redis 8 RSALv2 / SSPLv1 / AGPLv3 (ekip içi kullanım için sorun değil; PLAN §8'de Valkey alternatifi notu duruyor).
  - **`TARGET_ARCH`:** `common.sh`'nin dışa aktardığı `TARGET_ARCH=arm64`, make'in yerleşik `COMPILE.c` kuralında komut satırına giriyor. Gömülü Lua bu kuralı kullandığı için clang "arm64"ü dosya adı sanıyordu. Redis tarifinde `unset TARGET_ARCH` yapılıyor. zstd notundaki "-arch arm64'ü bozuyor" sorununun da büyük olasılıkla nedeni bu.
- **Memcached 1.6.45:**
  - libevent 2.1.13 (yeni `deps/libevent`, GPG: Nick Mathewson) statik bağlanıyor. SASL yok.
  - Upstream yalnızca `.sha1` dosyası yayımlıyor. `fetch-source.sh` artık `checksumAlgo: "sha1"`yi de denetliyor; asıl karar yine sabitlenen SHA-256'da. Öz-test: eşleşen dosya kabul ediliyor, eşleşmeyen reddediliyor.
  - Xcode 27 SDK'sına özgü iki düzeltme:
    - libevent'te `ac_cv_func_pipe2=no`: `pipe2` macOS 27'de geldi; `-Werror=unguarded-availability-new` bunu yakaladı.
    - memcached'de `ac_cv_header_sandbox_h=no`: `kSBXProfileNoInternet` artık SDK'da yok; Burox `-o drop_privileges` kullanmıyor.
  - configure'ın eklediği derleme makinesi rpath'i siliniyor.
- **Meilisearch 1.58.0:**
  - Resmi `meilisearch-macos-apple-silicon` (Community Edition), GitHub sürüm özetiyle doğrulanıyor.
  - Lisans dosyaları (MIT ve LMDB için OpenLDAP) upstream deposundan. Enterprise Edition (BUSL-1.1) derlemeleri hiç kullanılmıyor.
  - Master key `MEILI_MASTER_KEY` ortam değişkeniyle veriliyor.
  - `--dump-dir` ve `--snapshot-dir` açıkça veriliyor (varsayılanları çalışma klasörüne göre).
- **Smoke testleri:**
  - Arka planda başlatılan sunucular `clean_env` fonksiyonuyla değil doğrudan `env -i` ile başlatılıyor. Fonksiyon arka planda alt kabukta çalıştığı için `$!` sunucuyu değil alt kabuğu gösteriyordu ve sunucu test bitince ayakta kalıyordu (Mailpit testinde de vardı; düzeltildi).
  - Temizlikte süreç `wait` ile bekleniyor.
- Sonuçlar:
  - Dördü yerelde (Xcode 27) paketlendi; taşınabilirlik denetiminden ve smoke testlerinden geçti.
  - Redis ve Memcached yalnızca `libSystem`'e bağlı, minos 14.0. Meilisearch ve RustFS yalnızca sistem çerçevelerine bağlı, minos 11.0.
  - Arşivler (xz): Meilisearch ~58 MB, RustFS ~55 MB.

## ADR-013: PostgreSQL paketleri ve PHP'de pgsql / pdo_pgsql (2026-12-01, Burox özellik önerisi 3.2)
- Bağlam: Burox'a PostgreSQL ekleniyor (MariaDB/MySQL gibi sürüm başına örnek, yedek, snapshot, site kullanıcısı). Kullanıcı kararları: PHP paketleri de PostgreSQL eklentileriyle yeniden derlenir; paketler PR → CI → `main` yoluyla yayımlanır.
- Karar:
  - **PostgreSQL (kaynaktan):**
    - Dallar 15.20, 16.16, 17.12, 18.7, 19.0 (desteklenen ana sürümler; 14 Kasım 2026'da EOL oldu). Kanal ana sürüm (`15` … `19`).
    - Doğrulama: sabitlenmiş SHA-256 + ftp.postgresql.org'un resmi `.sha256` dosyası. PostgreSQL kaynak arşivlerini GPG ile imzalamıyor.
    - OpenSSL 3 ve zlib `deps/`'ten statik; psql için macOS'un libedit'i; `uuid-ossp` için libSystem'in UUID API'si (`--with-uuid=e2fs`). Kapalı: ICU, LLVM JIT, Perl/Python/Tcl, LDAP, GSSAPI, PAM, Bonjour, libxml, lz4, zstd, libcurl (OAuth).
    - `make world-bin`: sunucu, istemci araçları ve contrib eklentilerinin hepsi. ECPG (gömülü SQL; kütüphaneleri dylib) paketlenmez.
    - Derleme öneki `/opt/burox/pg` hiç var olmaz: PostgreSQL `share/postgresql` ve `lib/postgresql`'i kendi konumuna göre bulur. Önekte "postgres"/"pgsql" olmadığı için klasik düzen oluşur.
  - **Statik libpq (birleştirilmiş nesne):**
    - Upstream bütün istemci programlarını (psql, pg_dump, initdb, …) ve istemci içeren sunucu modüllerini (dblink, postgres_fdw, libpqwalreceiver) `libpq.dylib`'e bağlıyor. Paket kuralı yalnızca `/usr/lib` ve `/System`.
    - İlk deneme `libpq.a` ile yapıldı ve iki sorun çıktı:
      - Programlar libpgcommon'un ön yüz sürümünü (`pg_char_to_encoding_private`), `libpq.a` ise "shlib" sürümünü (`pg_char_to_encoding`) istiyor. İkisi birlikte bağlanınca `encnames.o` iki kez geliyor: yinelenen semboller.
      - Sunucunun yüklediği modülde `-bundle_loader` arşivlerden önce geliyor; statik libpq'nun src/common çağrıları sunucunun kendi (backend) kopyalarına bağlanıyordu. Bunu küçük bir denemeyle doğruladık.
    - Çözüm (`deps/libpq/combine-libpq.sh`): `libpq.a` ve gerçekten gereken libpgcommon_shlib/libpgport_shlib üyeleri `ld -r -exported_symbols_list exports.txt` ile tek nesneye bağlanır. Yalnızca libpq API'si (210 sembol) global kalır; yardımcılar yerel olur, tıpkı `libpq.dylib`'in içindeki gibi. OpenSSL tanımsız kalır.
    - Derlemede `libpq` make değişkeni bu nesneyi gösterir. Programlar ve modüller çakışmadan bağlanır. Sunucu modüllerinde libpq sunucunun OpenSSL'ini kullanır (süreçte tek OpenSSL kopyası).
    - Upstream'in `libpq-refs-stamp` denetimi `libpq.dylib`'de statik OpenSSL'in `atexit`/`pthread_exit` çağrılarını görüp duruyordu. O dylib hiç kullanılmadığı için bu adım kapatıldı; aynı "exit() yok" denetimi birleştirilmiş nesnede yapılır.
    - Paket hiçbir PostgreSQL dylib'i içermiyor; `bundledLibraries` gerekmedi.
  - **Smoke test (Burox'un çalıştırma biçimiyle):**
    - `initdb --auth=scram-sha-256 --username=postgres --pwfile` (17+: `--locale-provider=builtin --builtin-locale=C.UTF-8`; 15–16: `--locale=C --lc-ctype=en_US.UTF-8`).
    - Yapılandırma ayrı klasörde (`data_directory`, `hba_file`, `ident_file`). `include_if_exists = '99-user.conf'`, `postgres -C` ile okunuyor. Yalnızca 127.0.0.1, 0700 soket.
    - Şifresiz giriş reddediliyor; SCRAM ile soketten ve TCP'den giriş çalışıyor; yanlış şifre reddediliyor.
    - 15 contrib eklentisi, önceden yüklenen `pg_stat_statements`, dblink ve postgres_fdw (statik libpq sunucu içinde).
    - Türkçe büyük/küçük harf ve citext, `pg_dump` → `psql` geri yükleme (sahiplik dahil).
    - **psql kısıtlı modu:** `\restrict <anahtar>` ile başlayan girdide `\!` çalışmıyor, dosya oluşmuyor. Burox güvenilmeyen SQL'i (içe aktarılan dump'lar) bu modla verebilir.
    - SIGINT ile hızlı kapanış.
  - **PHP:**
    - `pgsql` ve `pdo_pgsql` **yerleşik** (pdo_mysql gibi): uygulamada açma/kapama gerekmez.
    - `deps/libpq` (OpenSSL 3) ve `deps/libpq-legacy` (OpenSSL 1.1.1, PHP 7.4/8.0) yalnızca istemci tarafını kurar: tek nesneli `libpq.a`, istemci başlıkları, `libpq.pc` (Requires.private: libssl, libcrypto) ve `pg_config`. PHP 8.4 öncesi configure `pg_config`'e soruyor. İki klasördeki betikler aynıdır (`recipes/php/build.sh` denetler); ayrı klasör ayrı önbellek anahtarı demek. `scripts/` değiştirilmedi: oradaki bir değişiklik PR'da bütün paketleri yeniden derletirdi.
    - libpq 18.7 (en yeni kararlı istemci; 9.x'ten 19'a kadar sunuculara bağlanır).
    - Yayınlanmış PHP sürümleri (8.1–8.6) `"revision": 1` ile yeniden yayımlanır: yayın sürümü `8.4.28_1` (ADR-005). Uygulamanın `PackageVersion.isNewer` karşılaştırması `8.4.28_1`'i `8.4.28`'den yeni sayar; kanal ve `etc/php/<dal>` aynı kalır.
    - 7.4 ve 8.0 hiç yayımlanmamıştı (CI'da ICU ≥ 75'in C++17 isteği yüzünden düşüyordu). `main`'de commit edilmemiş kalan düzeltme PHP tarifine alındı: configure'dan sonra Makefile'da `-std=c++11/0x → c++17`, ayrıca `-Wl,-no_deduplicate` (Apple bağlayıcısının küçük configure test programlarını SIGILL ile bozması; PHP 7.4'te "GD build test failed"). İkisi de yalnızca PHP tarifinde, `build-env.sh`'e dokunulmadı; böylece bütün bağımlılık önbellekleri geçerli kaldı.
    - Smoke test: `php -m`'de pgsql ve pdo_pgsql; `php --ri pgsql` libpq sürümünü gösteriyor; libpq eksik soketi doğru raporluyor. Bu deponun imzalı manifestinde (ya da `BUROX_SMOKE_POSTGRES` ile verilen pakette) PostgreSQL varsa: PDO ile TCP + SCRAM, `pg_connect` ile soket, Türkçe satır, yanlış şifre reddi. Yoksa test bunu atladığını yazar.
- Sonuçlar / riskler:
  - Arşiv yaklaşık 12–13 MB (xz), açılınca ~155 MB. Statik OpenSSL her programda ayrı kopya.
  - ICU yok: `CREATE COLLATION … (provider = icu)` kullanan dump'lar geri yüklenmez. 17+ `builtin` C.UTF-8 harf dönüşümü Unicode'a göre; 15–16'da LC_CTYPE en_US.UTF-8.
  - Burox için notlar:
    - Sunucu `postgres -D <config klasörü>` ile başlar; `data_directory` config'te. Durdurma SIGINT (hızlı), yeniden yükleme SIGHUP.
    - `postgres -D <config> -C <param>` veri klasörü olmadan (hatta klasör yokken) çalışır. Sözdizimi hatası, bilinmeyen parametre, geçersiz ya da aralık dışı değer çıkış kodu 1 ve dosya/satırlı `LOG:` satırı verir. Noktalı özel parametreler (`myapp.x`) kabul edilir.
    - `-C` sonucu etkin değerdir; `99-user.conf` `listen_addresses = '*'` yazarsa `-C listen_addresses` `*` döner. Uygulama bu anahtarları reddetmeli ya da `-C` ile denetlemeli. `postgresql.auto.conf` (ALTER SYSTEM) de okunur; 17+ `allow_alter_system = off`.
    - `pg_dump` düz çıktısı `\restrict` / `\unrestrict` satırları içerir; aynı paketin psql'i ile geri yüklenmeli.

## ADR-014: Valkey paketi (2026-12-01, Burox özellik önerisi 4.1)
- Bağlam: Burox'ta ekip, Redis yerine Valkey'i seçebilecek (Redis 8 RSALv2 / SSPLv1 / AGPLv3; Valkey Linux Foundation altında BSD-3-Clause). Kullanıcı, paketin de Burox oturumunda yapılmasını ve PR → CI → `main` yoluyla yayımlanmasını seçti.
- Karar:
  - **Valkey 9.2.1** (en yeni kararlı), kaynaktan, Redis tarifiyle aynı biçimde: TLS, RDMA ve zstd yok; gömülü bağımlılıklar (libvalkey, Lua, linenoise, hdr_histogram, fpconv, lz4) statik; macOS'ta sistem malloc'u. `unset TARGET_ARCH` (ADR-012'deki Lua sorunu).
  - Yalnızca `valkey-server`, `valkey-cli`, `valkey-benchmark` derleniyor. `USE_REDIS_SYMLINKS=no`: `redis-*` adları Redis paketinde.
  - Lua 9.x'te bir modül; varsayılan derlemede sunucuya statik bağlı (`libvalkeylua.a`, `-force_load`), ayrı `.so` yok.
  - **Doğrulama:** sabitlenmiş SHA-256 + resmi `valkey-io/valkey-hashes` listesi. Liste dosyaya `valkey-9.2.1.tar.gz` diyor; satırdaki URL (`…/archive/refs/tags/9.2.1.tar.gz`) indirdiğimiz adresle bittiği için `fetch-source.sh` satırı değişiklik gerekmeden buluyor.
  - Lisanslar: `COPYING` ve upstream'in `LICENSES/*.txt` dosyaları (REUSE).
  - **Smoke test (Burox'un çalıştırma biçimiyle):** Burox'un yazdığı ACL satırıyla (`user default on resetpass #<sha256> …`) şifre; şifresiz `PING` → `NOAUTH` (Burox'un sağlık denetimi bunu bekliyor); kimlik doğrulamayla PING/SET/GET; Laravel'in kuyruk ve kilitleri için `EVAL` (Lua); `INFO server`'da `valkey_version`.
- Sonuçlar:
  - Yerelde (Xcode 27) paketlendi; üç Mach-O yalnızca `libSystem`'e bağlı, minos 14.0. Arşiv ~1,3 MB (xz).
  - RDB dosyaları karşılıklı okunamıyor: Valkey 9.2 RDB 81 yazıyor; Redis 8'in RDB 12+ dosyalarını "yabancı" sayıp varsayılan `rdb-version-check strict` ile reddediyor. Redis de 81'i tanımıyor. Burox iki sunucuya ayrı veri klasörü vermeli.

## ADR-015: Typesense paketi (2026-12-01, Burox özellik önerisi 4.2)
- Bağlam: Burox'a Meilisearch'ün yanına ikinci arama motoru ekleniyor. Kullanıcı Typesense'i seçti (OpenSearch yerine) ve paketin de Burox oturumunda yapılmasını, PR → CI → `main` yoluyla yayımlanmasını istedi.
- Karar:
  - **Typesense 30.2** (en yeni kararlı, 2026-04-19). Resmi `typesense-server-30.2-darwin-arm64.tar.gz` (dl.typesense.org) değiştirilmeden yeniden paketleniyor (`"kind": "binary"`). Kaynaktan derleme (Bazel, onlarca C++ bağımlılığı) gerekmedi: resmi binary yalnızca `/usr/lib` ve `/System` çerçevelerine bağlı, minos 13.1, linker'ın ad-hoc imzasıyla geliyor (`package.sh` imzayı olduğu gibi bırakıyor).
  - **Doğrulama:**
    - Sabitlenmiş SHA-256 (`7d8d6d0c…52fa7e`).
    - Upstream'in tek resmi checksum'ı: Typesense'in kendi Homebrew tap'i (`typesense/homebrew-tap`, `Formula/typesense-server@30.2.rb`, darwin-arm64 `url` satırının hemen altındaki `sha256`). dl.typesense.org arşivin yanında checksum ya da imza yayımlamıyor (`.sha256`, `.asc`, `SHA256SUMS` 404), GitHub sürümlerinde de dosya yok (dolayısıyla GitHub sürüm özeti de yok). S3'ün ETag'i çok parçalı yükleme özeti, içerik özeti değil.
    - `fetch-source.sh`'nin checksum dosyası ayrıştırıcısı bu biçimi (özet bir sonraki satırda) okuyamıyor. `scripts/` değişikliği PR'da bütün paketleri yeniden derletirdiği için (ADR-013) denetim cloudflared'deki gibi tarifin `build.sh`'inde: her derlemede formül indiriliyor, sürümü ve arşivin tam adresi eşleşmeli, özet arşivinkiyle (`records/typesense.json`) aynı olmalı. Tutmazsa derleme kırılıyor (yanlış özetle ve yanlış MD5'le denendi).
    - Bu yüzden `sources.json`'da `noUpstreamVerification` gerekçesi var: `add-version.sh` sabitlerken upstream denetimi bulamıyor, ama ardından gelen her derleme formülle karşılaştırıyor; yanlış bir sabit paketlenemez.
    - Ek olarak arşivin içindeki `typesense-server.md5.txt` binary'yle karşılaştırılıyor (yalnızca açılan dosyanın bütünlüğü; karar SHA-256'larda).
  - **Lisans:** GPL-3.0. Arşivde lisans yok; `LICENSE.txt` upstream deposundan `v30.2` etiketiyle alındı. `share/licenses/typesense/SOURCE` karşılık gelen kaynak kodun yerini (`v30.2` etiketi ve arşivi) söylüyor (GPLv3 §6(d): nesne kodu ile aynı yerden kaynağa yönlendirme).
  - **Smoke test (Burox'un çalıştırma biçimiyle):** API anahtarı yalnızca `TYPESENSE_API_KEY` ortam değişkeninde; `--api-address 127.0.0.1` ve `--peering-address 127.0.0.1` (Raft eşleme dinleyicisi; boş bırakılırsa Typesense makinenin IP'sini seçiyor), geçici veri klasörü. Denetimler: sürüm, `/health` → `{"ok":true}`, dinleyiciler yalnızca iki `127.0.0.1` portu (`lsof`), anahtar süreç argümanlarında yok, anahtarsız ve yanlış anahtarla 401, anahtarla koleksiyon + belge + yazım hatasına dayanıklı arama, SIGTERM ile temiz kapanış (çıkış 0, 30 sn içinde), anahtar logda yok, yeniden başlatınca belge yerinde.
- Sonuçlar / riskler:
  - Yerelde (Xcode 27) paketlendi; `verify-relocatable` (1 Mach-O) ve 11 kontrollü smoke testi geçti. Arşiv ~24 MB (xz), binary 130 MB.
  - Typesense tek düğümde bile Raft lideri seçiyor: `/health` başlangıçtan ~4 sn sonra `{"ok":true}` oluyor, o ana kadar 503. Burox'un sağlık denetimi bunu beklemeli.
  - Varsayılan `--enable-cors` açık (`Access-Control-Allow-Origin: *`); tarayıcıdaki arama arayüzleri (InstantSearch) için gerekli. Anahtarsız istek 401.
  - Typesense `sysctl`'ü PATH'te arıyor (`/usr/sbin`); yoksa yalnızca logda uyarı çıkıyor.
  - Resmi binary'ye gömülü üçüncü taraf kütüphanelerin (RocksDB, brpc/braft, h2o, …) lisans bildirimleri upstream arşivinde yok; pakette de yok.
  - Kaynak kod için upstream'e yönlendiriliyor; upstream etiketi kaldırırsa kaynağı ayrıca sunmak gerekir (gerekirse kaynak arşivi sürüm varlığı olarak eklenebilir).

## ADR-016: Node.js paketi (2026-12-01, Burox özellik önerisi 9.2)
- Bağlam: Burox'ta `node`, `npm`, `npx` ve `corepack` için PHP'deki gibi projeye göre sürüm seçen kısayollar (shim) geliyor (Burox ADR-084). Node.js'in imzalı paket listesine girmesi gerekiyordu; paket Burox oturumunda, PR → CI → `main` yoluyla yayımlanacak.
- Karar:
  - **Sürümler:** desteklenen bütün LTS dalları, her birinin son yaması: **22.23.5** (Jod, bakım LTS'i, 2027-04-30'a kadar), **24.23.0** (Krypton, bakım LTS'i, 2028-04-30'a kadar), **26.14.0** (Lithium, etkin LTS, 2029-04-30'a kadar). Kanal ana sürüm (`22`, `24`, `26`). "Current" dal yok: Node.js'in yeni takviminde 27 şu an yalnızca alfa (27.0.0-alpha), kararlı değil. 20 (Iron) 2026-04-30'da bitti, alınmadı.
  - `meta.lts` (küçük harfle kod adı) ve `meta.endOfLife` `versions.json`'da; Burox `.nvmrc`'deki `lts/krypton` ve `lts/*`'ı bununla çözer. `build.sh` `meta.npm`, `meta.corepack`, `meta.checksumSigner` ekler.
  - **Kaynak:** nodejs.org'un resmi `node-v<sürüm>-darwin-arm64.tar.gz` arşivi, `"kind": "binary"`, hiçbir dosya değiştirilmeden. Resmi düzen korunur: `bin/` (`node`; `npm`, `npx`, `corepack` bağlantıları), `include/node` (yerel eklentiler için başlıklar), `lib/node_modules` (npm, Corepack), `share/` (man sayfası). Kökteki `LICENSE` → `share/licenses/node/LICENSE`; `README.md` ve `CHANGELOG.md` alınmadı.
  - **Doğrulama (her derlemede):**
    1. Sabitlenmiş SHA-256 (`fetch-source.sh`).
    2. Resmi `SHASUMS256.txt` (`checksumFile`; `fetch-source.sh` satırı karşılaştırır, `add-version.sh` sabitlerken de kullanır).
    3. `build.sh`, `SHASUMS256.txt` ile ayrık imzası `SHASUMS256.txt.sig`'i yeniden indirir ve `gpgv` ile **yalnızca** `keys/upstream/node.asc`'a karşı doğrular. Bu anahtarlık, `nodejs/release-keys` deposunun README'sinde "etkin" olarak listelenen 8 yayıncının birincil anahtarı (commit `481637f`, `export-minimal`). Üç sürümün üçü de Antoine du Hamel'in `5BE8A3F6…B168D356` anahtarıyla imzalı. Süresi dolmuş anahtar için `fetch-source.sh`'nin kuralı (imza süre dolmadan atılmışsa kabul).
    4. İmzalı dosyada `node-v<sürüm>-darwin-arm64.tar.gz` için tam olarak bir satır olmalı ve özeti arşivinkine eşit olmalı.
    5. Tek Mach-O (`bin/node`) Node.js Foundation'ın Developer ID imzasını taşımalı (`codesign --verify --strict`, Team `HX7739G8FX`); `package.sh` geçerli imzayı olduğu gibi bırakır. Resmi imza Hardened Runtime'lı ve JIT yetkileriyle.
    - Node.js arşivin kendisini imzalamıyor; zincir imzalı özet dosyası üzerinden kuruluyor. `scripts/` değiştirilmedi (PR'da bütün paketler yeniden derlenmesin diye, ADR-013/015); imzalı özet denetimi bu yüzden tarifin `build.sh`'inde. `sources.json`'daki `checksumSignature` ve `checksumKeyring` alanlarını yalnızca bu betik okur.
  - **Taşınabilirlik:** `bin/node` yalnızca `/usr/lib` (`libc++`, `libSystem`) ve `/System` (CoreFoundation, Security) kütüphanelerine bağlı; minos 11.0 (22) ve 13.5 (24, 26). `verify-relocatable` olduğu gibi geçti; `bundledLibraries` gerekmedi.
  - **İleride paket imzası** (`release/package-signing` dalı, `sign-package.sh`): `bin/node` Burox'un Developer ID'siyle Hardened Runtime altında yeniden imzalanırsa V8'in JIT'i ve yerel eklentiler için yetki gerekir. `recipes/node/entitlements.txt` + `entitlements.plist` resmi imzadaki yetkilerin aynısını (`allow-jit`, `allow-unsigned-executable-memory`, `disable-executable-page-protection`, `disable-library-validation`, `allow-dyld-environment-variables`) `get-task-allow` olmadan veriyor. `main`'de bu dosyaları okuyan betik henüz yok.
  - **Lisans:** MIT (Node.js) ve arşivin `LICENSE` dosyasındaki üçüncü taraf bildirimleri; npm ve Corepack'in lisansları kendi klasörlerinde.
  - **Smoke test (Burox'un shim'lerinin çalıştırma biçimiyle, ağsız):** `bin/node` doğrudan, npm/npx/Corepack `bin/node` + `lib/node_modules` betiğiyle; paketin `bin/`'i PATH'te önde; HOME ve npm önbelleği geçici, kayıt adresi `127.0.0.1:9`, `npm_config_offline`. Denetimler: sürüm; ES modülünde crypto + fs; tam ICU (Türkçe `İ` → `i`, "Aralık"); PATH'ten bulunan aynı `node` ile alt süreç, WebAssembly, arm64; `npm --version` (betikle ve `bin/npm` bağlantısıyla); `npx --version`; `npm init -y`, `npm pkg set`, `npm run` (betik PATH'teki `node`'u çağırıyor); Corepack varsa sürümü, yoksa `bin/corepack` da yok; paket klasöründe hiçbir dosya değişmedi.
- Sonuçlar:
  - Yerelde (Xcode 27) üç sürüm paketlendi, smoke testlerinin hepsi geçti. Arşivler 25,8 MB (22), 27,4 MB (24), 30,6 MB (26); açılmış hali ~200 MB (yarısından çoğu `bin/node`, `include/` ~64 MB).
  - Yanlış anahtarlıkla (`checksumKeyring: mysql`) derleme `NO_PUBKEY` ile kırıldı.
  - **Corepack 25'ten beri Node.js'te yok:** 26'da `bin/corepack` ve `lib/node_modules/corepack` bulunmuyor (`meta.corepack: false`). Burox'un `corepack` kısayolu bunu söylemeli.
  - npm'in global kurulumları varsayılan olarak paketin içine yazar (`<önek>/lib/node_modules`); Burox paketleri salt okunur kabul ettiği için Burox kısayolu npm'in global yapılandırmasını kendi klasörüne yönlendiriyor (Burox ADR-084).

## ADR-017: İmzalı manifestte güvenlik bilgisi: NVD + endoflife.date, yayında üretilir (2026-12-02, Burox özellik önerisi 8.3)
- Bağlam: Burox, kurulu PHP, web sunucusu ve veritabanı sürümü için yayımlanmış bir güvenlik açığı varsa Paketler ekranında ve Doktor'da uyarmalı (Burox ADR-092). Uygulama imzası doğrulanmamış hiçbir veriye güvenmez (değişmez 6) ve yeni bir ağ adresi açmamalı. Güvenlik açıkları paket derlemesinden bağımsız ortaya çıkar; bu yüzden bilgi paketin `PACKAGE.json`/`meta`'sına değil, manifestin kendisine konmalı ve paket derlenmeden de yenilenmeli.
- Karar:
  - **Yer:** manifestin isteğe bağlı üst düzey `security` alanı (biçim PLAN §3.1). Paketlerle aynı baytlarda, aynı Ed25519 imzasıyla. `schemaVersion` 1 kalır: eski uygulamalar bilinmeyen alanı görmezden gelir; yeni uygulama alanı olmayan manifesti "güvenlik bilgisi yok" diye gösterir.
  - **Kaynak:** NVD CVE API 2.0. Manifestteki her paket sürümü için `virtualMatchString=cpe:2.3:a:<vendor>:<product>:<sürüm>`: NVD kendi aralık mantığıyla o sürümü etkileyen CVE'leri verir. Gönderilen yalnızca ürünün CPE adı ve sürüm numarası. Burox'un yeniden derleme eki (`_1`) atılır; MySQL'in `8.4.13.1`'i NVD'de `8.4.13` (`versionParts: 3`). Hangi paketin hangi CPE'yle sorulacağı `advisories/sources.json`'da: php, nginx (f5 + eski nginx adı), apache, mariadb, mysql (mysql_server + mysql), postgresql, redis, valkey, node.
    - Her CVE'den: kimlik, GitHub danışma kimliği (referanslardan `GHSA-…`), CVSS sınıfı ve puanı (v4.0 → v3.1 → v3.0 → v2; NVD'ninki varsa o), İngilizce açıklama (boşluklar tek, kontrol ve yön değiştirme karakterleri atılır, en çok 1000 karakter), yayım tarihi, NVD sayfası, etkilenen aralıklar (OSV biçimi: `introduced` + `fixed` ya da `lastAffected`).
    - Atılanlar: `Rejected`; yalnızca başka bir işletim sisteminde (AND ile Windows/Linux) geçerli yapılandırmalar; ön sürüm (`rc1`) ölçütleri; başı da sonu da olmayan "her sürüm" aralıkları; Burox'un yayımladığı hiçbir sürümü içermeyen aralıklar (ve bunlar yüzünden boş kalan CVE'ler).
    - **NVD'nin özet aralıkları:** NVD bazen "8.4.0'a kadar her sürüm" yazar, oysa üretici desteklenen her dalı ayrı düzeltmiştir (MySQL CVE-2024-21176: MySQL 8.0.46'yı da kapsıyor). Bir aralık başka bir dalda bitiyorsa ve sürümün kendi dalı CVE yayımlandığında hâlâ destekleniyorsa (endoflife.date), o sürüm için aralık sayılmaz. Aralıkta başka, gerçekten etkilenen bir sürüm varsa aralık olduğu gibi kalır (uygulama o sürümü de işaretler; gerekirse `overrides.json`).
  - **Destek sonu:** endoflife.date `api/v1/products/<ürün>/` → her dalın `eolFrom`'u, yalnızca Burox'un yayımladığı sürümlerin dalları. Gelecekteki tarihler de yazılır; uygulama yalnızca geçmişte kalanı işaretler.
  - **Elle düzeltme:** `advisories/overrides.json`: `ignore` (kimlik + isteğe bağlı paket + zorunlu gerekçe) ve `advisories` (NVD'nin henüz incelemediği bir üretici duyurusu, aynı biçimde, `manual` kaynağı). Lint (`advisories.py check`) her PR'da denetler.
  - **Yayın:** `publish-manifest` (paket derlemesinden sonra, elle ve artık **her gün 05:17 UTC**): `make-manifest.py` → `advisories.py build` → `advisories.py embed` → imza. Bir kaynağa ulaşılamazsa yayımlanmış manifest indirilir, imzası doğrulanır ve onun `security` alanı aynen kullanılır (ağ sorunu uyarıları silmez). O da yoksa manifest güvenlik alanı olmadan çıkar (paket yayını hiçbir zaman güvenlik bilgisi yüzünden durmaz). `embed`, uygulamanın kurallarının aynısıyla denetler ve geçersiz bir girdide durur.
  - İsteğe bağlı GitHub Secret `NVD_API_KEY` (ücretsiz) NVD'nin sınırını 30 saniyede 5 istekten 50'ye çıkarır. Anahtarsız 44 paket sürümüyle bir çalışma ~4 dakika; sürüm sayısı arttıkça uzar (zaman aşımı 45 dk).
  - **Sürüm kuralları uygulamayla aynı** (Burox `AdvisoryMatcher`): doğal sıra; `_N` yeniden derlemesi aynı üst sürümdür (sınır `_N` adlandırmıyorsa); `lastAffected` sürümün üreticinin yeniden derlemesini de kapsar (`8.4.13` → `8.4.13.1`). `selftest.sh` iki tarafın örneklerini aynı tutar.
- Sonuç:
  - `scripts/advisories.py` (yalnızca Python standart kütüphanesi), `advisories/sources.json`, `advisories/overrides.json` (boş), `publish-manifest.yml` (günlük çalışma, güvenlik adımı, özet), `lint.yml` (JSON + `advisories.py check`), `selftest.sh` bölüm 4 (26 denetim: hazır NVD/endoflife.date cevaplarıyla üretim, aralık kırpma, Windows-yalnız/ret/ön sürüm/başka dal ayıklama, yok sayma, gömme, imza, düşürülen önem derecesinin imzayı bozması, geçersiz veride ret, kesintide önceki verinin korunması, sürüm kuralları).
  - Gerçek NVD ve endoflife.date'e karşı (2026-12-02, yayımlanmış manifestin 44 sürümü, anahtarsız ~3,7 dakika): 4 CVE, yalnızca desteği bitmiş PHP dallarında (7.4, 8.0, 8.1: CVE-2022-4900, CVE-2024-5458, CVE-2026-109618, CVE-2026-109619); güncel sürümlerde bilinen CVE yok. NVD'nin MySQL 8.0.46'yı da kapsayan CVE-2024-21176 aralığı ("8.4.0'a kadar") yukarıdaki kuralla ayıklandı. 24 dalın destek sonu tarihi.
  - Bilinen sınırlar: NVD'nin inceleme kuyruğu yeni CVE'lere CPE eklemeyi haftalarca geciktirebilir (o arada `overrides.json`); NVD aralıkları kaba olabilir (yukarıdaki kural yalnızca bir kısmını ayıklar); nginx/redis gibi `stable` kanallarında destek sonu dalı sürümden okunur.
  - Workflow'lar gerçek `workflow_dispatch` ile denenmedi (bu oturum push edemez): birleştirmeden sonra `publish-manifest`'i elle çalıştırıp özetteki "Security data" satırına bakılmalı.

## ADR-018: `.burox.json` şeması GitHub Pages'te: yalnızca `site/` yayımlanır, doğrulanmadan yayımlanmaz (2026-12-02, Burox özellik önerisi 6.4)
- Bağlam: Burox'un yazdığı her `.burox.json` `"$schema"` olarak `https://burakpotuk.github.io/burox-packages/schema/burox.schema.json` taşıyor; şemanın `$id`'si de bu (Burox ADR-041). Adres yayımlanmamıştı, bu yüzden editörler şemayı indiremiyor, otomatik tamamlama ve hata gösterimi çalışmıyordu. Kullanıcı kararı: bu public reponun GitHub Pages'i, aynı adres; SchemaStore'a başvuru yok; var olan dosyalar değişmeden çalışmalı. GitHub'ın kendi runner'ları bu public repoda ücretsiz.
- Karar:
  - **Yayımlanan tek klasör `site/`:** `index.html` (kısa açıklama, betiksiz, CSP `default-src 'none'`), `schema/burox.schema.json`, `schema/examples/{minimal,full,proxy}.burox.json`. Tarifler, betikler ve anahtarlar yayımlanmaz.
    - `.nojekyll` yok: Actions ile yayımlanan Pages'te Jekyll çalışmaz ve `upload-pages-artifact` v5 gizli dosyaları zaten arşive almaz. Denetleyici `site/`'da gizli dosyaya, bağlantıya ve `.html`/`.json` dışı dosyaya izin vermez (klasördeki her şey yayımlanır).
  - **Asıl kopya Burox reposunda:** şema `Packages/Core/Sources/CoreAgent/Resources/schema/burox.schema.json`, örnekler `Tests/CoreTests/Projects/Fixtures/schema-examples/` (Burox'un birim testi örnekleri gerçek ayrıştırıcıyla okur). Buraya yalnızca Burox'un `scripts/sync-schema.sh <bu reponun klasörü>` betiği kopyalar; burada elle değiştirilmez.
    - Güncelleme akışı: Burox'ta şema değişir (testler şemayı ayrıştırıcıyla karşılaştırır) → `scripts/sync-schema.sh` → bu repoda PR (`pages` doğrular) → `main` → yayın ve yayımlanan dosyanın denetimi → Burox'ta `make schema-check` (yayımlanan = paketteki).
    - Adres değişmez: Burox'un yazdığı dosyalarda sabit. Şemaya yalnızca eklenir; bir anahtar kaldırılırsa (Burox `version` 2) yeni bir dosya adı gerekir, bu dosya eski sürümleri anlatmaya devam eder.
  - **`pages` workflow'u:** `main`'e push'ta (`site/**`, `scripts/check-schema.py`, `scripts/schema-requirements.txt` ya da workflow değişince) ve elle (`workflow_dispatch`); aynı yollar değişen PR'larda yalnızca doğrulama.
    - `validate` işi (yalnızca `contents: read`): `jsonschema==4.25.1` bir venv'e kurulur, `scripts/check-schema.py site` çalışır:
      - site içeriği (yukarıdaki kural) ve katı JSON (yinelenen anahtar ve NaN yok);
      - şemanın `$schema`'sı draft 2020-12, `$id`'si yukarıdaki adres, meta-şema denetimi (`Draft202012Validator.check_schema`);
      - her örnek geçerli ve `"$schema"`'sı o adres;
      - Burox'un okuduğu 8 sınır örneği kabul edilir (boş `public`, `"true"`/`512m` gibi php.ini yazımları, PostgreSQL ana sürümü…), 56 düşmanca ya da yanlış dosya beklenen yerde reddedilir (bilinmeyen anahtar, `version: 2`, `burox` adı, `../etc`, satır enjeksiyonu, sistem veritabanı, `11.4` PostgreSQL sürümü, boş `policy`…). Böylece şema sessizce gevşeyemez.
    - `deploy` işi (`needs: validate`, yalnızca `main` ve PR dışı; `contents: read`, `pages: write`, `id-token: write`; ortam `github-pages`; `concurrency: pages`, iptal yok): depoyu yeniden çeker, `configure-pages` v6.0.0 → `upload-pages-artifact` v5.0.0 (`path: site`) → `deploy-pages` v5.0.1. Sonra yayımlanan adresin Burox'un yazdığı adres olduğunu denetler, dosyayı indirip `site/schema/burox.schema.json` ile bayt bayt karşılaştırır (CDN önbelleği için benzersiz sorgu dizgisi, 10 saniye arayla 6 deneme).
    - Eylemler reponun diğer workflow'ları gibi commit SHA'sıyla sabit (yorumda sürüm etiketi).
    - pip'in kurduğu paketler yalnızca `validate` işinde ve salt okunur jetonla çalışır; yayımlanan dosyalara dokunamaz (`deploy` ayrı bir makinede temiz checkout'tan yükler). Bu yüzden yalnızca `jsonschema` sabitlendi, bağımlılıkları ve hash'ler sabitlenmedi. 4.25.1, macOS'un kendi Python 3.9'unda çalışan son sürüm: aynı komut Mac'te ve CI'da çalışır.
  - `lint.yml`: JSON denetimi `site/`'ı da kapsar; `py_compile` yeni betiği derler, actionlint `pages.yml`'i denetler.
- Sonuç:
  - Yerelde (macOS, Python 3.9.6, jsonschema 4.25.1): `check-schema.py site` geçti (şema, 3 örnek, 8 kabul, 56 ret). Bozulmuş kopyalarla kırıldığı görüldü: yanlış `$id`; `additionalProperties: true` ve sistem veritabanı kuralı silinmiş şema (3 düşmanca örnek kabul edildi diye); gizli dosya; bağlantı; yinelenen anahtar. actionlint, JSON (`jq empty`) ve `py_compile` temiz.
  - **Pages henüz açık değil.** Bir kez: `gh api -X POST repos/burakpotuk/burox-packages/pages -f build_type=workflow` (ya da Settings › Pages › Source: **GitHub Actions**). Açılmadan çalışan `deploy` işi `configure-pages`'te kırılır, hiçbir şey yayımlanmaz; açıldıktan sonra **Actions › pages › Run workflow**.
  - Workflow gerçek bir çalıştırmayla denenmedi (bu oturum push edemez).
  - GitHub Pages dosyayı `application/json` ve `Access-Control-Allow-Origin: *` ile verir (tarayıcıdaki editörler de indirebilir); CDN eski kopyayı 10 dakikaya kadar verebilir.

## ADR-019: RabbitMQ paketi: kendi Erlang/OTP'siyle tek paket (2026-12-03, Burox özellik önerisi 4.1, Burox ADR-129)
- Bağlam: Burox'a kuyruk için RabbitMQ ekleniyor (Laravel ve Symfony projeleri Redis yerine RabbitMQ kullanabilsin; yönetim arayüzü 127.0.0.1'de). RabbitMQ bir Erlang/OTP çalışma ortamı istiyor; taşınabilir (her yere açılabilen) resmi bir macOS arm64 Erlang derlemesi yok. Paket kuralları: her Mach-O yalnızca `/usr/lib` ve `/System`'e bağlı, bağımlılıklar statik, kaynaklar sabit SHA-256'yla, smoke test, lisans dosyaları.
- Seçenekler: (a) iki paket (`erlang` + `rabbitmq`, bağımlılıkla); (b) tek paket, Erlang içinde. Uygulamanın paket sistemi paketler arası bağımlılık bilmiyor ve Erlang'ı RabbitMQ'dan başka bir şey kullanmıyor; RabbitMQ'nun her serisi belirli Erlang aralığını istiyor.
- Karar: **(b) tek paket `rabbitmq`** (kanal `4`).
  - **Sürümler:** RabbitMQ **4.4.1** (en yeni, 2026-11-16) + Erlang/OTP **29.1.3** (2026-11-24) + OpenSSL 3.5.9 (`deps/openssl`, değişmedi). RabbitMQ'nun uyumluluk tablosu: 4.4.x için Erlang 27.0–29.x. Resmi Docker imajı (`docker-library/rabbitmq`, 4.4) tam olarak RabbitMQ 4.4.1 + OTP 29.1.3 kullanıyor; RabbitMQ'nun "generic-unix-latest-toolchain" arşivi de onunla aynı (en yeni Erlang ile derlenmiş).
  - **Erlang/OTP kaynaktan** (`extras/otp.json`, sürümü `versions.json`'daki `extras`): `--with-ssl=<deps> --disable-dynamic-ssl-lib` (OpenSSL crypto NIF'ine statik), `--enable-builtin-zlib`, `--enable-jit`, `--enable-deterministic-build`, termcap için macOS'un ncurses'ı (`/usr/lib`). RabbitMQ'nun kullanmadığı uygulamalar (wx, ODBC, Java, common_test, debugger, dialyzer, diameter, edoc, et, eunit, ftp, megaco, observer, reltool, snmp, ssh, tftp) resmi Docker imajındaki gibi dışarıda. `src/`, `include/`, `examples/`, `doc/`, `.a` dosyaları ve `Install`/`start` betikleri silinir. Derleme öneki `/opt/burox/erlang` hiç var olmaz: OTP 29'un `bin/erl`'i kökünü kendi yolundan yukarı `erts-<sürüm>` klasörünü arayarak bulur.
  - **RabbitMQ** resmi `rabbitmq-server-generic-unix-latest-toolchain-<sürüm>.tar.xz` arşivi, değiştirilmeden `lib/rabbitmq/` altına (`sbin/`, `escript/`, `plugins/`, `etc/`). Yerel kod yok (`build.sh` denetler). Sunucu `lib/rabbitmq/sbin/rabbitmq-server`; `PATH`'teki ilk `erl`'i çalıştırır, çağıran `lib/erlang/bin`'i başa koyar.
  - **Doğrulama:** RabbitMQ: sabit SHA-256 + resmi GPG imzası (`.asc`, RabbitMQ Release Signing Key `0A9AF2115F4687BD29803A206B73A36E6026DFCA`; `keys/upstream/rabbitmq.asc` GitHub'daki `rabbitmq/signing-keys` 3.0 sürümünden ve rabbitmq.com'dan, ikisi aynı, parmak izi https://www.rabbitmq.com/docs/signatures ile karşılaştırıldı) + sabitlerken GitHub sürüm özeti. Erlang/OTP: sabit SHA-256 + resmi `SHA256.txt` (her derlemede) + sabitlerken GitHub sürüm özeti; özet Docker imajının sabitlediğiyle aynı (`44d8ee7f…ba70d2`). `scripts/` değiştirilmedi (ADR-013).
  - **Lisanslar:** `share/licenses/rabbitmq/` (MPL-2.0 ve arşivdeki bütün `LICENSE-*` bildirimleri), `share/licenses/erlang/` (Apache-2.0 `LICENSE.txt` ve OTP'nin `LICENSES/` klasörü), `share/licenses/openssl/` (package.sh).
  - **Smoke test (Burox'un çalıştırma biçimiyle, yalnızca ortam değişkenleri ve üretilen dosyalar):**
    - `RUNNING_UNDER_SYSTEMD=true` (betik `exec erl` yapar: süreç beam.smp olur, sinyal doğrudan ona gider), `RABBITMQ_CONF_ENV_FILE=/dev/null` (hiçbir `rabbitmq-env.conf` kabukta çalıştırılmaz), yapılandırma, veri ve `HOME` (Erlang çerezi) geçici klasörde, log stdout'a.
    - `rabbitmq.conf`: AMQP `127.0.0.1:<port>`, yönetim `127.0.0.1:<port>`, Erlang dağıtımı `distribution.listener.interface = 127.0.0.1` ve tek port; `definitions.local.path` ile kullanıcı tanımları.
    - **guest yok:** tanım dosyası verildiğinde RabbitMQ varsayılan kullanıcıyı hiç oluşturmuyor ("Will not seed default virtual host and user: have definitions to load"). Tek kullanıcı `burox` (administrator); dosyada şifrenin kendisi değil tuzlu SHA-256'sı (`rabbit_password_hashing_sha256`).
    - **epmd:** `ERL_EPMD_ADDRESS=127.0.0.1` ve ayrı bir `ERL_EPMD_PORT`: RabbitMQ'nun başlattığı epmd yalnızca `127.0.0.1` ve `[::1]`'de dinler. epmd düğümden sonra da yaşar; düğüm durunca `epmd -kill` (ortamda aynı port) onu kapatır, düğüm çalışırken kapatmayı reddeder.
    - **`ERL_ZFLAGS="-kernel inet_dist_use_interface {127,0,0,1} -syslog protocol {rfc3164,udp,[{ip,{127,0,0,1}}]}"`:** bu ortamda başlayan her Erlang programı (sunucu, RabbitMQ'nun epmd'yi başlatmak için açtığı kısa `erl`, CLI) dağıtım dinleyicisini 127.0.0.1'e bağlar. İkinci kısım ilk denemede bulundu: RabbitMQ'nun taşıdığı `syslog` kütüphanesi açılışta gönderim için bir UDP soketini `*:<rastgele>`'ye bağlıyordu (sahibi `syslog_logger`, düğüme RPC ile bulundu; açılış bitince kapanıyor). Artık 127.0.0.1'de.
    - Denetimler (24): Erlang 29 + kendi OpenSSL 3'ü; açılış boyunca ve çalışırken paketin bütün TCP/UDP soketleri yalnızca 127.0.0.1 / ::1 (`lsof`); dört port gerçekten dinliyor; şifre süreç argümanlarında ve logda yok; yönetim API'si `guest:guest` ve yanlış şifreye 401, `burox`'a 200; kullanıcı listesi yalnızca `burox`; AMQP 0-9-1 PLAIN girişi (`amqp_login.py`, şifre stdin'den) guest ve yanlış şifreyi reddediyor, `burox`'u kabul ediyor; `rabbitmq_version` 4.4.1; yönetim arayüzü sayfası; kalıcı kuyrukta kalıcı ileti; `rabbitmq-diagnostics ping` loopback üzerinden; `epmd -kill` düğüm çalışırken reddediliyor; SIGTERM'de çıkış 0; durunca `epmd -kill` epmd'yi kapatıyor ve paketten hiçbir şey dinlemiyor; Erlang çerezi yalnızca sahibine açık; yeniden başlatmada ileti yerinde ve hâlâ guest yok.
- Sonuçlar / riskler:
  - Yerelde (Xcode 27, 18 çekirdek) ~4 dakikada derlendi; `verify-relocatable` (32 Mach-O; `libSystem`, `libutil`, `libncurses`, `libc++`, Cocoa/Carbon çerçeveleri; minos 14.0), `verify-plugin-symbols` (6 NIF/sürücü) ve 24 smoke denetimi geçti. Arşiv ~45 MB (xz), açılmış ~120 MB (Erlang 43 MB, RabbitMQ 78 MB). Boşluk içeren gerçek bir yolun üstündeki kısa bir takma addan (`~/.burox` gibi) çalıştırma da denendi.
  - Açılış (AMQP dinleyicisi açılana kadar) bu Mac'te ~2 sn; SIGTERM'de durma bir saniyenin altında.
  - JIT: ad-hoc imzayla (Hardened Runtime yok) çalışıyor. İleride Developer ID + Hardened Runtime ile imzalanırsa `beam.smp` için `allow-jit` yetkisi gerekir (Node.js'teki gibi, ADR-016).
  - `bin/erl` içinde derleme öneki yalnızca yer değiştirmemiş kurulumda kullanılan bir yedek olarak kalıyor (PostgreSQL'deki gibi, hiç var olmayan yol).
  - Kullanıcı aynı makinede Burox'un ortamı olmadan bir `erl -sname …` ya da `rabbitmqctl` çalıştırırsa ve Burox'un epmd'si o anda yoksa, o program kendi epmd'sini Erlang'ın varsayılanıyla (bütün arayüzler) başlatır; bu Burox'un başlattığı bir süreç değil. Burox kendisi hiçbir Erlang CLI'ını çalıştırmıyor.

## ADR-020: MongoDB paketi: resmi `mongod` değiştirilmeden, SSPL'in kaynak yönlendirmesiyle; ELF `$ORIGIN` rpath'i yalnızca etkisizse kabul (2026-12-03, Burox özellik önerisi 2. liste 3.5)
- Bağlam:
  - Burox'a MongoDB Community Server ek servis olarak geliyor (Burox ADR-128). İmzalı paket listesinde yoktu.
  - Lisans **SSPL-1.0** (2018-10-16'dan sonraki her sürüm). OSI onaylı değil; Debian, Fedora ve Homebrew'un çekirdeği bu yüzden dağıtmıyor (yasak olduğu için değil, kendi "özgür lisans" kuralları yüzünden). MongoDB'nin kendi Homebrew tap'i (`mongodb/brew`) resmi arşivi fastdl.mongodb.org'dan indiriyor.
  - Resmi `mongodb-macos-arm64-<sürüm>.tgz`: `bin/mongod` yalnızca `/usr/lib` ve `/System`'e bağlı, minos 14.0, MongoDB, Inc.'in Developer ID'siyle (Team `4XWMY46275`) Hardened Runtime altında imzalı (tek yetki `allow-unsigned-executable-memory`; `disable-library-validation` yok). Arşivin yanında GPG imzası (`.sig`) ve `.sha256` var.
- Seçenekler:
  - (a) Bu repoda Burox düzeninde yeniden paketlemek (Typesense, Node.js, MySQL gibi), GitHub Releases'ta yayımlamak.
  - (b) Manifestte resmi adres + SHA-256: her Mac fastdl.mongodb.org'dan doğrudan indirir, bu repo hiçbir şey dağıtmaz. Ama Burox'un kurucusu yalnızca `PACKAGE.json`'lu `.tar.xz` açar (Burox PLAN §3.1, ADR-026); `.tgz`, üst klasör ve MongoDB imzası için kurucuya ikinci bir yol, `make-manifest.py`'ye de sürüm varlığı olmayan girdi gerekir. Lisans açısından en temizi, ama Burox PLAN §3.1'in "GitHub Releases'a yüklenir" kararıyla çelişir.
  - (c) Kaynaktan derlemek: saatler süren Bazel derlemesi, MongoDB'nin imzası kaybolur; lisans sorusu aynen kalır.
- Karar: **(a)**. Burox kullanıcısı yeniden barındırmayı ve yayımlamayı onayladı (2026-12-03; Burox ADR-128 "Kullanıcı kararları" 1).
  - **Lisans gerekçesi (kaynaklar 2026-12-03'te okundu):**
    - SSPL §2: değiştirilmemiş programı çalıştırma izni sınırsız (yalnızca §13'e tabi). §4: birebir kopyalar lisans ve bildirimlerle dağıtılabilir. §6(d): nesne kodu bir ağ sunucusundan sunulduğunda karşılık gelen kaynak başka bir sunucuda (üçüncü tarafın da olabilir) durabilir, yeter ki nesne kodunun yanında nerede olduğu açıkça yazsın; kaynak gerektiği sürece erişilebilir kalmalı. (https://www.mongodb.com/legal/licensing/server-side-public-license)
    - §13 (programı hizmet olarak sunmak) Burox'u ilgilendirmiyor: Burox MongoDB'yi kimseye hizmet olarak sunmuyor; kullanıcının kendi Mac'inde, yalnızca 127.0.0.1'de çalışıyor. MongoDB'nin SSPL SSS'si: "§13'ün copyleft koşulu yalnızca MongoDB'nin işlevi üçüncü taraflara hizmet olarak sunulduğunda geçerli; MongoDB'yi veritabanı olarak kullanan uygulamalar için yok." (https://www.mongodb.com/legal/licensing/server-side-public-license/faq)
    - MongoDB'nin lisans sayfası: "MongoDB Database Server and Tools: Server Side Public License (2018-10-16 sonrası)". (https://www.mongodb.com/legal/licensing/community-edition) Arşivin kendi `LICENSE-Community.txt`'si de SSPL.
    - **Bir pürüz:** arşiv indirme sayfasında "MongoDB müşterisi olmayanlar için indirme ve kullanım Customer Agreement'ın kabulü sayılır" cümlesi var (https://www.mongodb.com/try/download/community-edition/releases/archive). Customer Agreement'ın "Software" tanımı ise "MongoDB Enterprise ve bir Subscription'a dahil yazılım; kendi lisansı olan açık kaynak bileşenler hariç" (§1) ve dağıtım yasağı (§4(b)) bu "Software" için (https://www.mongodb.com/customer-agreement). Community Server'ın lisansı arşivin içindeki SSPL olduğu için yasağın onu kapsamadığı okunuyor; ama bu bir hukuk görüşü değil, kalan risk olarak kayıtlı.
    - Benzer dağıtımlar: Docker'ın resmi `mongo` imajı (Docker Hub, `docker-library/mongo`), Laravel Herd Pro'nun MongoDB servisi (2024-10), ServBay'in MongoDB paketi.
  - **Uyum:** pakette `share/licenses/mongodb/` altında `LICENSE-Community.txt`, `MPL-2`, `THIRD-PARTY-NOTICES`, `README` ve `SOURCE` (SSPL §6(d) yönlendirmesi: `r<sürüm>` etiketi ve arşivi). MongoDB kodunu GitHub'a aynalıyor: 9.0.8'in `mongod --version` `gitVersion`'ı (`115a0fe2…`) GitHub'daki `r9.0.8` etiketinin commit'inde (`ace0d09a…`) `GitOrigin-RevId` olarak yazılı (elle denetlendi). Upstream etiketi kaldırırsa kaynak arşivi sürüm varlığı olarak eklenmeli (Typesense'teki gibi).
  - **Sürüm:** 9.0.8, kanal `9.0` (en yeni ana dal; endoflife.date'e göre 2031-10-31'e kadar). Ara sürümler (8.2, 8.3) ve 8.0 alınmadı: Burox servis başına tek sürüm çalıştırıyor (ADR-128).
  - **Doğrulama (her derlemede):** sabit SHA-256; arşivin ayrık GPG imzası yalnızca `keys/upstream/mongodb.asc`'ye karşı (MongoDB 9 Release Signing Key, `B3B42B6C…602E502D`, pgp.mongodb.com ve mongodb.org'daki iki resmi kopya aynı); resmi `.sha256`; `build.sh`'de arşiv adı, `mongod`'un bildirdiği sürüm ve MongoDB, Inc.'in Developer ID imzası (`codesign --verify --strict`, Team `4XWMY46275`). `package.sh` geçerli imzayı olduğu gibi bırakıyor: paketteki `mongod` resmi dosyayla bayt bayt aynı.
  - **Yalnızca `bin/mongod`:** Burox tek sunucu çalıştırıyor; `mongos` ve `install_compass` (Python betiği) alınmadı. Kabuk (`mongosh`) ve araçlar (`mongodump` …) ayrı ürünler (Apache-2.0); bu sürümde yok.
  - **`$ORIGIN` rpath'i:** resmi `mongod`'da ELF'e özgü `LC_RPATH $ORIGIN/../lib` var; `verify-relocatable` bunu reddetti. dyld `$ORIGIN`'i genişletmez; binary hiçbir `@rpath/` kütüphanesine bağlı değil ve kütüphane doğrulamalı Hardened Runtime altında (Apple'ınki ya da aynı ekibinki dışında kütüphane yüklenmez). Binary'yi değiştirmek MongoDB'nin imzasını bozacağı için kural daraltıldı: `$ORIGIN` ile başlayan bir rpath yalnızca dosyada `@rpath/` başvurusu yoksa, imza Hardened Runtime'lıysa ve `disable-library-validation` yetkisi yoksa yok sayılır. `selftest.sh`'ye üç denetim eklendi (Hardened Runtime'la geçer; onsuz ve `@rpath/` başvurusuyla reddedilir).
  - **Smoke test (Burox'un çalıştırma biçimiyle, `mongo_client.py`: Python standart kütüphanesiyle OP_MSG, BSON ve SCRAM-SHA-256):** sürüm; Burox'un `mongod.conf`'u `--outputConfig`'ten geçer, bilinmeyen seçenek reddedilir, veri klasörüne dokunulmaz; kurulum çalıştırması yalnızca 0700 klasördeki 0700 unix soketinde (TCP yok), yönetici orada oturum açmadan oluşturulur, SIGTERM'le temiz durur; asıl çalıştırma yalnızca `127.0.0.1:<port>`'ta (IPv6, UDP, `/tmp` soketi yok); oturumsuz `listDatabases` ve `createUser` reddedilir (localhost istisnası kapalı); şifreyle SCRAM-SHA-256 → yazma + okuma; yanlış şifre reddedilir; şifre argümanlarda, yapılandırmada ve loglarda yok; SIGTERM'le temiz kapanış; yeniden başlatınca belge yerinde.
  - **Güvenlik bilgisi:** `advisories/sources.json`'a `mongodb` (NVD `mongodb:mongodb`, endoflife.date `mongodb`).
- Sonuçlar / riskler:
  - Yerelde (Xcode 27) paketlendi: arşiv 54,7 MB (xz; `mongod` açık hali 396 MB). `verify-relocatable`, smoke testinin 13 denetimi, `selftest.sh` (51 denetim), `check-recipes`, shellcheck ve `advisories.py check` geçti.
  - `scripts/verify-relocatable.sh` değiştiği için PR'da bütün paket iş akışları derleme + smoke testi yapar (yayın yok).
  - Lisans: yukarıdaki Customer Agreement pürüzü kalan risk olarak kayıtlı; kullanıcı bunu bilerek yayımlamayı onayladı.
  - Burox'un şeması `.burox.json` `services`'e `mongodb` ekliyor: şema bu repoya eşitlenirken `scripts/check-schema.py`'deki "unknown service" örneği (`["mongodb"]`) başka bir adla değiştirilmeli (bu PR'da yapılmadı; `scripts/` değişikliği yine bütün paketleri derletir, şema eşitlemesi ayrı PR).

## ADR-021: Bun paketi: resmi ikili değiştirilmeden, imzalı `SHASUMS256.txt.asc` ve Developer ID ile doğrulanarak; kanal `major.minor` (2026-12-03, Burox özellik önerisi 9.1, Burox ADR-130)
- Bağlam: Burox'ta Node.js sürümlerinin yanında Bun isteniyor: `bun` ve `bunx` kısayolları projenin `.burox.json`'daki `"bun"` hattını (`"1.3"`), yoksa kurulu en yeniyi çalıştıracak; kurulum listesi `bun.lock`/`bun.lockb` olan projeye `bun install` önerecek (Burox ADR-130). Bun'ın imzalı paket listesine girmesi gerekiyordu. Numara: 019 RabbitMQ'nun, 020 MongoDB'nin; 021'i alan SPX (PR #10) birleşmeden kapandı, numaralar boşluksuz kalsın diye bu ADR 021.
- Karar:
  - **Sürümler ve kanal:** kanal `major.minor` (Bun'ın özellik hatları; yamalar `1.4.x`). **1.4.5** (en yeni, 2026-11-19) ve **1.3.14** (1.3'ün son sürümü, 2026-05-13). Bun eski hatlara yama yayımlamıyor; 1.3.14 `eol: true` ve `securityNote` ile işaretli, yalnızca `"bun": "1.3"` sabitleyen projeler için. 1.2 ve öncesi alınmadı.
  - **Kaynak:** GitHub'daki resmi `bun-darwin-aarch64.zip` (`"kind": "binary"`, `strip: 1`), ikili değiştirilmeden. Arşivde yalnızca `bun` var (`build.sh` fazlasını reddeder). Paket: `bin/bun`, `bin/bunx → bun` (göreli bağlantı; Bun'ın kendi kurucusu gibi, `bunx` adıyla çağrılınca `bun x` olur), `share/licenses/bun/LICENSE.md`. `-profile` (sembollü) arşiv alınmadı.
  - **Doğrulama (her derlemede):**
    1. Sabitlenmiş SHA-256 (`fetch-source.sh`; sabitlerken `add-version.sh` resmi `SHASUMS256.txt` ve GitHub sürüm özetiyle doğruladı).
    2. Resmi `SHASUMS256.txt` (`checksumFile`; imzasız kopya).
    3. `build.sh`, aynı listenin açık imzalı (clear-signed) kopyası `SHASUMS256.txt.asc`'yi indirir, `gpgv` ile **yalnızca** `keys/upstream/bun.asc`'a karşı doğrular ve imzalayanın `F3DCC08A8572C0749B3E18888EAB4D40A7B22B59` (Robobun <robobun@oven.sh>) olmasını ister. Anahtar bloğu ve parmak izi Bun'ın kendi deposundaki resmi Docker tariflerinden (`dockerhub/*/Dockerfile`, commit `eb788fc`; dört tarifte aynı; orada da `gpg --assert-signer` ile kullanılıyor).
    4. Arşivin satırı, ayrı indirilen dosyadan değil `gpgv`'nin imzalı diye çıkardığı metinden okunur (`--output -`, durum ayrı bir tanımlayıcıda): `bun-darwin-aarch64.zip` için tam bir satır, özeti arşivinkine eşit.
    5. Tek Mach-O (`bin/bun`) Bun'ın Developer ID imzasını taşımalı: `codesign --verify --strict`, Team `7FRXF46ZSN`, `Authority=Developer ID Application: Jarred Sumner (7FRXF46ZSN)`. İmza Hardened Runtime'lı ve JIT yetkileriyle; `package.sh` geçerli imzayı olduğu gibi bırakır.
    - Node.js'teki gibi (ADR-016) imzalı özet denetimi tarifin `build.sh`'inde; `scripts/fetch-source.sh` değişmedi.
  - **Taşınabilirlik:** `bin/bun` yalnızca `/usr/lib` (`libicucore`, `libresolv`, `libc++`, `libSystem`) kütüphanelerine bağlı, minos 13.0. `verify-relocatable` olduğu gibi geçti; `bundledLibraries` gerekmedi. ICU macOS'unki (Türkçe büyük/küçük harf ve ay adları smoke testte).
  - **Lisans:** arşivde lisans dosyası yok. Bun deposunun o sürümün etiketindeki `LICENSE.md`'si (`bun-v1.4.5`, `bun-v1.3.14`; iki sürümde farklı) `recipes/bun/licenses/<sürüm>/LICENSE.md` olarak tarifte; yeni sürüm eklerken o etiketten kopyalanmalı (`build.sh` eksikse kırılır). Bun MIT; dosya statik bağlı kütüphaneleri ve LGPL-2 JavaScriptCore'un yeniden bağlanması için Bun'ın WebKit çatalını gösterir.
  - **İleride paket imzası:** `entitlements.txt` + `entitlements.plist` resmi imzadaki yetkilerin aynısı (`allow-jit`, `allow-unsigned-executable-memory`, `disable-executable-page-protection`, `disable-library-validation`, `allow-dyld-environment-variables`), `get-task-allow` olmadan.
  - **Smoke test (Burox'un kısayollarının çalıştırma biçimiyle, ağsız):** `HOME`, `TMPDIR` ve Bun önbelleği geçici, kayıt adresi `127.0.0.1:9`, `DO_NOT_TRACK=1`. Denetimler (10): `bun --version`; `bin/bunx` bağlantısı; yerel `file:` bağımlılığının (komutuyla) `bun install`'ı ve `bun.lock`; `bun install --frozen-lockfile` (Burox'un kurulum adımı); TypeScript + CommonJS bağımlılık + `node:crypto` + `Bun.write`/`Bun.file`; ICU; PATH'teki aynı `bun`'ı bulan alt süreç ve arm64; `bun run` ile bağımlılığın komutu; `bun x` ile kurulu komut; paket klasöründe hiçbir dosya değişmedi.
- Sonuçlar:
  - Yerelde (Xcode 27) iki sürüm uçtan uca derlendi, smoke testlerinin hepsi geçti. Arşivler 25,3 MB (1.4.5) ve 14,5 MB (1.3.14); açılmış `bin/bun` 89 MB (1.4.5).
  - Yanlış anahtarlıkla (`checksumKeyring: node`) derleme `NO_PUBKEY` ile kırıldı; bir baytı değiştirilmiş `.asc` `BADSIG` verir (elle denendi).
  - `bun upgrade` paketin kendi ikilisini değiştirirdi; Burox'un `bun` kısayolu onu çalıştırmaz ("Paketler'den güncellenir", Burox ADR-130). Global kurulumlar ve önbellek `~/.bun`'da, paketin dışında.
  - Güvenlik bilgisi (ADR-017) Bun için eklenmedi (`advisories/sources.json`); NVD'deki adı doğrulanınca eklenebilir.
  - Şema: `site/schema/` Burox'un `scripts/sync-schema.sh`'iyle Burox `main`'e eşitlendi (bayt bayt aynı): yeni `bun` anahtarı ve `full` örneğinde `"bun": "1.4"`, ayrıca henüz yayımlanmamış RabbitMQ ve MongoDB servis değerleri (Burox ADR-129/128). `check-schema.py`: "bilinmeyen servis" ret örneği `mongodb`'den (artık geçerli bir servis) `cassandra`'ya geçti; Bun için bir kabul (`"1.10"`) ve dört ret (`"1.3.14"`, `"v1.3"`, `"1"`, `1.3`) örneği eklendi. `scripts/` değiştiği için bu PR bütün paketleri yeniden derler (`build-*.yml` `scripts/**`'i izliyor); kabul edildi.

## ADR-023: nginx'te HTTP/3 (QUIC): OpenSSL 3.5'in kendi QUIC API'si, Swift URLSession'lı HTTP/3 smoke testi; aynı sürüm `1.30.8_1` olarak yeniden yayımlanır (2026-12-03, Burox özellik önerisi 5.4, Burox ADR-131)
- Bağlam: Burox'ta siteler isteğe bağlı olarak HTTP/3 ile de sunulacak (Burox ADR-131, kullanıcı (b) seçeneğini seçti): ön nginx, HTTP/3'ü açık en az bir site varken UDP `127.0.0.1` ve `[::1]` üzerinde HTTPS portunda (18443) `quic` dinler, siteler yalnızca bu Mac'e `Alt-Svc: h3=":18443"` gönderir. Root ya da pf değişikliği yok. Bunun için nginx paketinin `ngx_http_v3_module` ile derlenmesi gerekiyor. Numara: 019–021 birleşmiş ADR'lerin, 022'yi açık PR #14 (FrankenPHP) aldı.
- Karar:
  - **Modül:** `recipes/nginx/build.sh`'te `MODULES`'a `--with-http_v3_module`. `meta.modules` kendiliğinden `http_v3`'ü içerir. Sürümler değişmedi: nginx 1.30.8, OpenSSL 3.5.9 (`deps/openssl`), PCRE2, zlib.
  - **TLS kütüphanesi:** nginx'in `configure`'ı "checking for OpenSSL QUIC API ... found" diyor; OpenSSL ≥ 3.5.0'da `NGX_QUIC_OPENSSL_API` kullanılır (`src/event/quic/ngx_event_quic.h`). nginx'in OpenSSL uyum katmanı (compat, 0-RTT'siz) devreye girmez; quictls ya da BoringSSL gerekmez. nginx'in belgesi OpenSSL 3.5.1+ öneriyor (https://nginx.org/en/docs/quic.html).
  - **Dinleyici:** modül, yapılandırma `listen … quic` demedikçe hiçbir yerde dinlemez; paketin `etc-default/nginx.conf`'u değişmedi. Burox yalnızca loopback adreslerine `quic` yazar (Burox ADR-131).
  - **Yeniden yayım:** upstream sürüm aynı kaldığı için `versions.json`'daki 1.30.8 girdisine `"revision": 1` (README'deki kural; yayın adı ve paket sürümü `1.30.8_1`). Kurulu uygulamalar `_1` son ekini güncelleme olarak görür (PHP'nin `8.x.y_1`'i gibi, ADR-013).
  - **Smoke test:**
    - CI makinelerinin ve macOS'un curl'ü HTTP/3'süz; Homebrew'a bağımlılık da eklenmesin diye istemci Apple'ın URLSession'ı: `recipes/nginx/h3-probe.swift`, testte `swiftc` ile geçici klasöre derlenir (Xcode ya da Komut Satırı Araçları; `-module-cache-path` geçici klasörde), `perl alarm 45` ile süre sınırlı çalışır.
    - İstemci `assumesHTTP3Capable` ile doğrudan HTTP/3 ister, yalnızca testin kendi CA'sına güvenir (`SecTrustSetAnchorCertificates` + `AnchorCertificatesOnly`; sistem ya da kullanıcı kökü yok), geçici (ephemeral) oturum kullanır ve yanıt `h3` ile ve beklenen gövdeyle (`h3-ok HTTP/3.0`) gelmedikçe 1 ile çıkar; bitince oturumu kapatır ki zarif durdurma QUIC'in boşta kalma süresini beklemesin.
    - Sertifika: test kendi CA'sını ve `IP:127.0.0.1` SAN'lı, `serverAuth`'lu bir yaprak üretir (`scripts/lib/smoke.sh`'in `make_cert`'i SAN'sız; `scripts/` değişmesin diye testin içinde).
    - Yapılandırma Burox'unkine benzer: **iki işçi**, `worker_shutdown_timeout 5s` ve `listen 127.0.0.1:<port> quic reuseport` (macOS'ta eBPF yönlendirmesi yok; `reuseport`'suz iki işçi bir bağlantının paketlerini bölüyor, Burox ADR-131'de 12 el sıkışmanın 1'i tuttu), HTTPS ile aynı port numarası, `keepalive_timeout` varsayılan.
    - Yeni denetimler: `-V`'de `--with-http_v3_module`; UDP soketi **yalnızca** `127.0.0.1:<port>` (`lsof`; `*:` ya da başka adres testi kırar); gerçek bir HTTP/3 isteği.
- Sonuçlar / riskler:
  - Yerelde (Xcode 27) `scripts/build-package.sh nginx 1.30.8` uçtan uca: derleme, `verify-relocatable` (1 Mach-O), smoke testinin bütün denetimleri (yeni üçü dahil; QUIC soketi yalnızca `127.0.0.1:<port>`, URLSession yanıtı `h3`) ve zarif durdurma geçti. `sbin/nginx` 6.378.416 → 6.466.560 bayt (+86 KB); arşiv 2,5 MB.
  - Kabul edilen saldırı yüzeyi: nginx'in 2026'da HTTP/3'e özgü dört güvenlik düzeltmesi var (CVE-2026-40460, CVE-2026-90439 yalnızca OpenSSL ≤ 3.5.0, CVE-2026-95101, CVE-2026-121810); 1.30.8 hepsini içeriyor. Kod yolu yalnızca bir `quic` dinleyicisi varken çalışır ve Burox'ta o dinleyici yalnızca loopback'te ve yalnızca kullanıcı bir sitede HTTP/3'ü açınca vardır.
  - **Zarif durdurma ve QUIC:** CI'daki (`macos-15`) ilk iki çalıştırmada HTTP/3 isteği geçti ama `nginx -s quit`'ten sonra pid dosyası 10 sn'de silinmedi (ikincisinde `worker_shutdown_timeout 5s` vardı); yerelde hiç görülmedi. Açık bir QUIC bağlantısı duran işçiyi boşta kalma süresi dolana kadar yaşatabiliyor. Smoke yapılandırması `worker_shutdown_timeout 5s` kullanır, test 20 sn bekler ve bekleme dolarsa ana süreci, işçilerini, UDP soketini ve `error.log`'un sonunu yazar. Bu hâliyle CI'da dört çalıştırmanın dördü geçti (durma 0,2–0,6 sn); kök neden kesinleşmedi. Burox'un ön nginx'i de HTTP/3 açıkken `worker_shutdown_timeout` kullanmalı (QUIT ve HUP'tan sonra eski işçiler beklemesin).
  - Smoke test artık `swiftc` istiyor (GitHub'ın `macos-15` imajında ve bu Mac'te var); yoksa açık bir iletiyle düşer.
  - Burox uygulaması HTTP/3 desteğini kurulu paketin `sbin/nginx -V` çıktısındaki `--with-http_v3_module`'den anlar; eski (`1.30.8`) pakette anahtar kapalı ve açıklamalı kalır.

## ADR-024: Manifest imza anahtarları yenilendi; birincilin tek kopyası GitHub secret'ı (2026-12-18, Burox güvenlik incelemesi madde 1, Burox ADR-141)

- **Bağlam:** 2026-11-27'de üretilen iki özel anahtar (birincil ve yedek) README'nin 3. adımı yapılmadığı için `~/burox-manifest-keys/` içinde düz dosya olarak kaldı. O Mac'te self-hosted runner'ın CI işleri, projelerin npm/Composer betikleri ve PECL derlemeleri kullanıcının hesabıyla çalışıyor: herhangi biri iki anahtarı da okuyup her Burox'un kabul edeceği bir manifest imzalayabilirdi. Yedek de aynı yerde olduğu için yedeğe geçmek işe yaramazdı. Burox henüz yalnızca geliştiricinin Mac'inde kurulu.
- **Karar:** iki anahtar çifti de yeniden üretildi (OpenSSL 3, Ed25519; özel anahtarlar yalnızca kullanıcıya açık geçici bir klasörde). Birincil yalnızca `MANIFEST_SIGNING_KEY` secret'ında; yedek yalnızca kullanıcının Parolalar uygulamasında. Diskteki dört özel anahtar dosyası (eski ve yeni) silindi. `keys/manifest-public-*.pem` ve `keys/README.md` yeni anahtarları taşır; manifest yeni birincille yeniden yayımlandı.
- **Sonuç:** eski anahtarlar çalınmış olsa da yeni Burox onlara güvenmez. Eski anahtarlı bir Burox yeni manifesti reddeder ve yeni sürüm kurulana kadar paket listesini yenileyemez (kurulu paketler çalışır). README'nin 3. adımı artık "hemen" der ve anahtarların CI makinesinde durmamasını ister. Birincilin onay gerektiren bir ortama (`manifest-signing`) taşınması F-13 düzeltmesiyle (PR #1) gelir: o birleşmeden secret'ı ortama taşımak bugünkü iş akışını bozar.

## ADR-025: İmzalama yalnızca kendi derlediğimiz arşivlere, anahtar korumalı ortamda, yayımlanan sürümler değişmez (2026-12-18, Burox güvenlik incelemesi madde 2 / F-13, Burox ADR-142)

- **Bağlam:** Günlük `publish-manifest` işi GitHub Releases'te ne varsa ondan manifest üretip imzalıyordu; SHA-256 ve boyut, arşivle birlikte yüklenen `.package.json`'dan geliyordu. Derleme işi üçüncü parti derleme sistemlerini, Homebrew araçlarını ve smoke testlerini `contents: write` token'ıyla çalıştırıyordu: bunlardan birine sızan kod ya da sızan bir token bir arşivi değiştirebilir, en geç ertesi gün imzalanırdı. Önceki denetimin düzeltmesi (PR #1) 2 Aralık'tan beri birleştirilmemişti; `MANIFEST_SIGNING_KEY` depo düzeyinde bir secret'tı.
- **Karar:**
  - PR #1 güncel `main`'e uyarlandı: derleme işinin token'ı salt okunur; yayımlamayı üçüncü parti kod çalıştırmayan ayrı `publish` işi yapar ve yayımladığı hash'i kaydeder; `make-manifest.py --previous/--fresh` bir paketi yalnızca hash'i son imzalı manifestten beri değişmediyse ya da bu çalışma tam o hash'i yayımladıysa imzalar (`scripts/test-manifest-pinning.py`). Güvenlik verisi adımı önceki manifesti ayrıca indirmez, imzası doğrulanmış olanı kullanır.
  - `manifest-signing` ortamı: yalnızca `main` dalı; **onay adımı yok** (kullanıcının seçimi): günlük güvenlik verisi çalışması kendiliğinden sürer, sabitleme değişen arşivi zaten reddeder, günlük çalışma paket ekleyemez ya da değiştiremez.
  - Anahtar ortamın secret'ında. Depo düzeyindeki secret geri okunamadığı için ortama taşınamazdı: birincil yeniden üretildi (`/Qoxgs…`), yalnızca bellekte, doğrudan ortamın secret'ına; diske hiç yazılmadı. Yedek (`sPQpyN…`, kullanıcının Parolalar uygulamasında) değişmedi. Bir önceki birincil (`caTrNG…`) `keys/manifest-public-retired.pem` olarak ilk yayına kadar kalır, sonra silinir; depo düzeyindeki secret silinir.
  - Değişmez sürümler (immutable releases) açık: yayımlanmış bir paket sürümünün dosyaları değişmez, etiketi yeniden kullanılamaz. `publish-release.sh` yayımlanmış bir sürümü artık silip yeniden oluşturmaz (etiket geri gelmez, paket kaybolurdu); `plan-builds.sh` `force` + yayımla isteğini yayımlanmış sürümde reddeder. Aynı sürümün yeni derlemesi `revision`'ı artırır. `manifest` sürümü ayardan önce var olduğu için güncellenebilir kalır; silinmemeli (docs/SIGNING.md).
- **Sonuç:** Bir derleme adımına sızan kod artık sürüm yazamaz; GitHub'da değiştirilmiş bir arşiv imzalanmaz ve manifest yayımlanmaz; imza anahtarını yalnızca `main`'deki `publish-manifest` görür. Kalan: sahibinin `repo`+`workflow` yetkili token'ı her şeyi yapabilir (ortam ayarı dahil). Paket ikililerinin Developer ID imzası (PR #2) ve Burox'ta `signedBy`'ın zorunlu olması Developer ID sertifikası alınınca.
