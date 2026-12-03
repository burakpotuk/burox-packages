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
| `node.asc` | `5BE8A3F6C8A5C01D106C0AD820B1A390B168D356`, `DD792F5973C6DE52C432CBDAC77ABFA00DDBF2B7`, `CC68F5A3106FF448322E48ED27F5E38D5B0A215F`, `890C08DB8579162FEE0DF9DB8BEAB4DFCF555EF4`, `C82FA3AE1CBEDC6BE46B9360C43CEC45C17AB93C`, `108F52B48DB57BB0CC439B2997B01419BD92F80A`, `655F3B5C1FB3FA8D1A0CA6BDE4A7D232B936D2FD`, `A363A499291CBBC940DD62E41F10027AF002F8B0` | Node.js'in etkin sürüm yayıncıları (Antoine du Hamel, Juan José Arboleda, Marco Ippolito, Rafael Gonzaga, Richard Lau, Ruy Adorno, Stewart X Addison, Ulises Gascón). `SHASUMS256.txt` dosyasının ayrık imzasını (`SHASUMS256.txt.sig`) doğrular; arşivin kendisi imzalı değildir (`recipes/node/build.sh`). | https://github.com/nodejs/release-keys (`keys/<parmak izi>.asc`, README'deki "Active releasers" listesi, commit `481637f`; 2026-12-01). Emekli anahtarlar alınmadı. |
| `libevent.asc` | `2133BC600AB133E1D826D173FE43009C4607B1FB` | Nick Mathewson (libevent'in yazarı; sürümler `6AFEE6D49E92B601` alt anahtarıyla imzalı) | keys.openpgp.org ve keyserver.ubuntu.com (aynı anahtar). libevent.org parmak izi yayımlamıyor; Tor Project'in resmi listesiyle karşılaştırıldı: https://support.torproject.org/little-t-tor/verify-little-t-tor/ (2026-11-29) |
| `rabbitmq.asc` | `0A9AF2115F4687BD29803A206B73A36E6026DFCA` | RabbitMQ Release Signing Key <info@rabbitmq.com> | https://github.com/rabbitmq/signing-keys/releases/download/3.0/rabbitmq-release-signing-key.asc ve https://www.rabbitmq.com/rabbitmq-release-signing-key.asc (ikisi aynı); parmak izi https://www.rabbitmq.com/docs/signatures ile karşılaştırıldı (2026-12-03) |
| `mongodb.asc` | `B3B42B6C39E5CDDEC0A27E3CF366D55B602E502D` | MongoDB 9 Release Signing Key <packaging@mongodb.com> (MongoDB 9.x sunucu arşivlerinin ayrık `.sig` imzaları; süresiz) | https://pgp.mongodb.com/server-9.asc ve https://www.mongodb.org/static/pgp/server-9.asc (iki resmi adres, bayt bayt aynı). 9.0.8 arşivinin imzası bu anahtarla doğrulandı; MongoDB'nin `.sha256` dosyası da aynı özeti veriyor (2026-12-03) |
| `bun.asc` | `F3DCC08A8572C0749B3E18888EAB4D40A7B22B59` | Robobun <robobun@oven.sh> (Bun'ın sürüm anahtarı). `SHASUMS256.txt.asc` dosyasının açık (clear-signed) imzasını doğrular; arşivin kendisi imzalı değildir (`recipes/bun/build.sh`). | Bun'ın resmi Docker imajları anahtarı bu parmak iziyle `gpg --assert-signer` diyerek doğrular: https://github.com/oven-sh/bun/blob/eb788fcfeac80f6e701a25086672237775e02fe3/dockerhub/debian/Dockerfile (anahtar bloğu oradan, 2026-12-03); dört resmi tarifte (alpine, debian, debian-slim, distroless) aynı blok ve aynı parmak izi. |

## Yeni bir imzacı gelirse

Upstream yeni bir sürümü buradaki anahtarlardan biriyle imzalamadıysa
`scripts/add-version.sh` "GPG signature verification FAILED" ile durur. Bu
kasıtlıdır: yeni anahtarı **resmi kaynaktan** alın, parmak izini yukarıdaki
gibi bir resmi listeyle karşılaştırın, ilgili `.asc` dosyasına ekleyin ve bu
tabloyu güncelleyin.
