# Cryptography & Key Management

Only libraries maintained upstream are used (`argon2-cffi`, `cryptography`, `PyJWT`, Dart `cryptography`). No custom primitives.

## Implemented (Phase A)

| Purpose | Mechanism | Key / secret | Where it lives |
|---|---|---|---|
| Password storage | Argon2id, m=19 MiB, t=2, p=1, random salt per hash; legacy bcrypt verified then upgraded on login (`password_needs_rehash`) | none | DB (`users.hashed_password`) |
| Access tokens | JWT HS256, 30 min default (≤60 enforced in production); validated: signature, algorithm allow-list, `exp`, `iss`, `aud`, `typ=access`, `sub`, `jti`, revocation list, user cutoff (`last_logout_all_at`, ms precision) | `SECRET_KEY` (≥32 bytes) | Server env / secret manager only |
| Offline licenses | **Ed25519** signature over the exact payload bytes; payload carries license id, type, machine ref, `iat`, `exp` (null = lifetime), features, max devices, schema version, key id | Private seed `LICENSE_SIGNING_PRIVATE_KEY` | Server secret manager only. Client has public keys only (`--dart-define=LICENSE_PUBLIC_KEYS`) |

Independent keys per purpose: JWT signing key and license signing key are separate; neither is reused for anything else.
No secret has a default value; production start-up refuses missing, short, or placeholder secrets (`Settings.validate_production_config`).

### License token format
`SBL2.<base64url(payload JSON)>.<base64url(signature)>`. Verifier checks signature with the key named by `kid`, then (client)
machine binding (`mch`), expiry (`exp`), and clock sanity. Multiple public keys can be trusted at once, which is how rotation works:
ship a new public key in the client, switch `LICENSE_SIGNING_KEY_ID` + private key on the server, retire the old public key later.

### Offline clock limits (stated plainly)
A fully offline machine has no trusted time source. The client stores the last time it saw and holds access if the clock moves more
than 24 h backwards; it cannot defeat an attacker who also edits that stored value. Lifetime licenses never expire. Nothing here ever deletes business data.

### Machine binding limits
The fingerprint is a hash of a platform seed. It identifies an installation for licensing; it is **not** proof of hardware identity.
Web builds use a constant seed and therefore cannot be machine-bound (the offline-standalone product is a desktop product).

## Migration of existing offline licenses
Keys in the old `SBILL-XXXX-…` format are HMAC-derived from a secret that was shipped inside the app and must be treated as forgeable.
They are **rejected** by new builds. Plan: (1) generate the Ed25519 pair; (2) for each paying customer in `offline_licenses`, re-issue a `SBL2` token for the same machine id
(Super Admin → licenses/generate) at no charge; (3) ship the new build; (4) keep the old build available only until each customer has migrated. Do this before releasing the new client.

## Implemented (Phase B)

| Purpose | Mechanism | Key |
|---|---|---|
| Refresh tokens | 256-bit random opaque token, only SHA-256 stored; single use; reuse revokes the session | none (random) |
| Field encryption | Envelope: per-value random 256-bit DEK, AES-256-GCM (96-bit random nonces), DEK wrapped by KEK with AES-256-GCM; envelope holds `v`, `kid`, nonces; AAD = `collection:id:field` so ciphertext can't be moved | `DATA_KEYRING` (JSON of 32-byte keys) + `DATA_ACTIVE_KEY_ID` |
| MFA secrets | TOTP secret encrypted with the envelope above | same keyring |
| Recovery codes | 10 random 50-bit codes, SHA-256 hashed, removed on use | none |

Rotation: add a key id to the keyring, set `DATA_ACTIVE_KEY_ID`, `rewrap()` stored envelopes (only DEKs are re-encrypted), then retire the old id. Tested, including "old data still readable after rotation".
Limitation: the keyring is an environment secret, so anyone who can read the Render env can decrypt; a managed KMS holding the KEK remains the target design.
Used so far only for MFA secrets; customer/tax/employee fields are encrypted when those modules are reworked (Phase C) — nothing else is application-encrypted yet.

## Not yet implemented (do not rely on these)
SQLCipher / DPAPI for the Windows local database, encrypted backups, hash-chained audit log, secure-cookie web sessions, OS secure storage for refresh tokens, WebAuthn.
Atlas encryption at rest and TLS minimums are provider/infrastructure settings that must be **verified in the Atlas and Render consoles**; code cannot prove them.

## Rotation procedure (current secrets)
- `SECRET_KEY`: change in Render → all existing access tokens become invalid (users re-login). Acceptable during an incident.
- License key: add new public key to client trust list → release → switch server key/id → re-issue as needed → remove old public key.
- DB credentials: rotate in Atlas, update `MONGODB_URL`, redeploy.
