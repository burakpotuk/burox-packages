# Upstream imza anahtarları

`scripts/fetch-source.sh`, kaynak tarball'larının upstream GPG imzalarını yalnızca
bu dosyalardaki anahtarlarla doğrular (`gpgv`, geçici anahtarlık). Her dosya
`gpg --export --export-options export-minimal` ile, aşağıdaki resmi kaynaktan
alınan anahtarlardan üretildi (2026-11-27).

| Dosya | Anahtar (birincil parmak izi) | Sahibi | Resmi kaynak |
|---|---|---|---|
| `nginx.asc` | `D6786CE303D9A9022998DC6CC8464D549AF75C0A` | Sergey Kandaurov | https://nginx.org/en/pgp_keys.html |
| | `43387825DDB1BB97EC36BA5D007C8D7C15D87369` | Roman Arutyunyan | 〃 |
| | `AC50DD4E7CD5D51FD00D1F4C4DB15B66AA75322B` | Sai Krishna Kumar Reddy Yadamakanti | 〃 |
| | `13C82A63B603576156E30A4EA0EA981B66B0D967` | Konstantin Pavlov | 〃 |
| | `7338973069ED3F443F4D37DFA64FD5B17ADB39A8` | Sergey Budnevitch | 〃 |
| `apache.asc` | `65B2D44FE74BD5E3DE3AC3F082781DE46D5954FA` | Eric Covener | https://downloads.apache.org/httpd/KEYS , https://downloads.apache.org/apr/KEYS |
| | `CBA1525BAA7A47BE28FF23DDD3B13FCA2CE60BED` | Graham Leggett | https://downloads.apache.org/apr/KEYS |
| `openssl.asc` | `B146647E45A7B33947AB226B2A2C87D161692D40` | OpenSSL <openssl@openssl.org> (3.x) | `packaging/common/openssl-release-keys.asc` (openssl/packages reposu) ve `doc/fingerprints.txt` |
| | `BA5473A2B0587B07FB27CF2D216094DFD0CB81EF` | OpenSSL (eski anahtar) | 〃 |
| | `EFC0A467D613CB83C7ED6D30D894E2CE8B3D79F5` | OpenSSL OMC / security team (1.1.1w) | `packaging/common/openssl-release-keys.asc` |
| `pcre2.asc` | `A95536204A3BB489715231282A98E77EB6F24CA8` | Nicholas Wilson | `SECURITY.md` (pcre2 reposu) |
| `zlib.asc` | `5ED46A6721D365587791E2AA783FCD8E58BCAFBA` | Mark Adler | https://madler.net/madler/pgp.html |
| `expat.asc` | `3176EF7DB2367F1FCA4F306B1F9B0E909AF37285` | Sebastian Pipping | libexpat sürüm imzaları |
| `php.asc` | 20 anahtar (PHP sürüm yöneticileri) | php.net | https://www.php.net/distributions/php-keyring.gpg (resmi anahtarlık). `39B641343D8C104B2B146DC3F9C39DC0B9698544` (Ben Ramsey, 8.0/8.1) için süresi 2027-01-02'ye uzatılmış öz-imza keys.openpgp.org'dan eklendi; php.net'teki kopya 2025-11-24'te bitmiş görünüyor. |
| `mariadb.asc` | `177F4010FE56CA3336300305F1656F24C74CD1D8` | MariaDB Signing Key <signing-key@mariadb.org> (2023+, kaynak tarball'ları) | https://supplychain.mariadb.com/MariaDB-Server-GPG-KEY ; parmak izi https://mariadb.com/kb/en/gpg/ ile karşılaştırıldı (2026-11-28) |
| `mysql.asc` | `BCA43417C3B485DD128EC6D4B7B3B788A8D3785C` | MySQL Release Engineering <mysql-build@oss.oracle.com> | keyserver.ubuntu.com; anahtar kimliği `B7B3B788A8D3785C` https://dev.mysql.com/doc/refman/8.4/en/checking-gpg-signature.html ile karşılaştırıldı (2026-11-28) |
| `composer.asc` | `161DFBE342889F01DDAC4E61CBB3D576F2A0946F` | Packagist Conductors <contact@packagist.com> (Composer sürüm imzaları) | keyserver.ubuntu.com. Resmi sayfada parmak izi yok; imza getcomposer.org'un `.sha256sum` dosyasıyla da eşleşiyor (2026-11-29) |
| `wp-cli.asc` | `63AF7AA15067C05616FDDD88A3A2E8F226F0BC06` | WP-CLI Releases <releases@wp-cli.org> | keyserver.ubuntu.com. İmza GitHub sürümündeki `.sha256` / `.sha512` dosyalarıyla da eşleşiyor (2026-11-29) |
| `phpmyadmin.asc` | `3D06A59ECE730EB71B511C17CE752F178259BD92` | Isaac Bennetch (phpMyAdmin sürüm yöneticisi) | https://files.phpmyadmin.net/phpmyadmin.keyring (resmi anahtarlık, 2026-11-29) |
| `libevent.asc` | `2133BC600AB133E1D826D173FE43009C4607B1FB` | Nick Mathewson (libevent'in yazarı; sürümler `6AFEE6D49E92B601` alt anahtarıyla imzalı) | keys.openpgp.org ve keyserver.ubuntu.com (aynı anahtar). libevent.org parmak izi yayımlamıyor; Tor Project'in resmi listesiyle karşılaştırıldı: https://support.torproject.org/little-t-tor/verify-little-t-tor/ (2026-11-29) |

## Yeni bir imzacı gelirse

Upstream yeni bir sürümü buradaki anahtarlardan biriyle imzalamadıysa
`scripts/add-version.sh` "GPG signature verification FAILED" ile durur. Bu
kasıtlıdır: yeni anahtarı **resmi kaynaktan** alın, parmak izini yukarıdaki
gibi bir resmi listeyle karşılaştırın, ilgili `.asc` dosyasına ekleyin ve bu
tabloyu güncelleyin.
