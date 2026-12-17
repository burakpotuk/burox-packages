# Anahtarlar

- `manifest-public-primary.pem`, `manifest-public-backup.pem` — manifest imzasını doğrulayan
  Ed25519 **public** anahtarlar (uygulamaya da gömülür). `scripts/generate-signing-keys.sh`
  üretir. Özel anahtarlar bu repoya **asla** girmez (`.gitignore` yalnızca `keys/*.pem`'e izin verir;
  özel anahtarlar zaten repo dışında üretilir).
- `upstream/` — kaynak tarball'larının GPG imzalarını doğrulamak için upstream anahtarları
  (bkz. `upstream/README.md`).

## Uygulamaya gömülecek ham public anahtarlar (2026-12-18, ADR-024)

2026-11-27'de üretilen ilk çift (`A8Zx9g…`, `0aIXti…`) yenilendi: özel anahtarları aylarca bir geliştirme
Mac'inde düz dosya olarak durdu (Burox güvenlik incelemesi, 2026-12-18, madde 1). Eski anahtarlara artık hiçbir
Burox güvenmez.

CryptoKit: `Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: ...)!)`

| Anahtar | Ham (32 bayt, base64) |
|---|---|
| birincil (`manifest-public-primary.pem`) | `caTrNGBSgqOk9YrK5qUl7ClxwCbgrlhCMZuQMKKf5eo=` |
| yedek (`manifest-public-backup.pem`) | `sPQpyNqubamEaaOn1zcvs0BPZecQgBv2bntRzVrs+gc=` |
