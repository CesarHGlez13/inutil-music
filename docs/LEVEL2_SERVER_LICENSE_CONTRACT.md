# Inutix Music — Contrato Nivel 2: Licencia Firmada por Servidor (ES256) + Integridad APK

Este documento define el contrato exacto entre el cliente Flutter (`inutil_music/`) y el servidor (`inutil_relay/` en `https://api.inutix.com`) para lograr **bloqueo real controlado por servidor** sin saturar el ancho de banda de la PC 24/7.

---

## 1. Principio de Seguridad
- El servidor (`inutil_relay`) posee un par de llaves **ECDSA P-256 (`secp256r1`)** guardado en `inutil_relay/secrets/license_ec_private.pem` (`chmod 600`).
- El cliente Flutter (`inutil_music`) **solo embebe la llave pública** (nunca la llave privada). Nadie puede forjar un pase válido ni alterar su expiración o estado aunque descompile el APK.
- El pase firmado vincula:
  1. `uid` (usuario autenticado)
  2. `status == "active"` (o `role == "admin"`)
  3. `deviceId` (1 teléfono por cuenta)
  4. `apkCertSha256` (firma criptográfica del APK oficial en Android: `64279ecd07b29f38429f0a49b1a521b9ad7f465c92be644a58e4525265b13676`)
  5. Ventanas de validez: `expMs` (+24 h online) y `offlineExpMs` (+72 h descargas offline)
  6. `playbackConfig.profiles` (perfiles dinámicos de resolución InnerTube actualizables sin OTA)

---

## 2. Endpoint de Servidor: `POST https://api.inutix.com/v1/music/license-ticket`

> [!CAUTION]
> **Contrato único:** este endpoint acepta **exclusivamente `POST`** con JSON en el cuerpo y credencial en cabecera `Authorization: Bearer <idToken>`. Está **prohibido** agregar variantes `GET`, enviar tokens/payload en parámetros de consulta URL (`?idt=`, `?access_token=`, `?payload=`) o montar lógica de licencias/diagnóstico encima de `app_config/*` (ver [`../../docs/POSTMORTEM_Y_REGLAS_PROHIBIDAS.md`](../../docs/POSTMORTEM_Y_REGLAS_PROHIBIDAS.md)).

### Headers obligatorios
- `Authorization: Bearer <idToken>` (token de sesión Inutix `inutix_ses_*` o Firebase ID Token válido)
- `Content-Type: application/json`

### Request Body (JSON)
```json
{
  "deviceId": "dev_a1b2c3d4",
  "platform": "android",
  "appVersion": "2.6.0+6400",
  "packageName": "com.inutilmusic.app",
  "apkCertSha256": "64279ecd07b29f38429f0a49b1a521b9ad7f465c92be644a58e4525265b13676"
}
```

### Validaciones obligatorias en servidor (en orden)
1. **Autenticación:** verificar `Bearer` → obtener `uid` real. Si falta o es inválido → `401 {"ok": false, "code": "UNAUTHORIZED"}`.
2. **Integridad de firma APK (solo cuando `platform == "android"`):**
   - `packageName` debe ser `"com.inutilmusic.app"`.
   - `apkCertSha256` (lowercase 64-hex) debe estar en la lista blanca del servidor (`INUTIX_ALLOWED_APK_CERTS`, por defecto `["64279ecd07b29f38429f0a49b1a521b9ad7f465c92be644a58e4525265b13676"]`).
   - Si no coincide → `403 {"ok": false, "code": "INVALID_APP_SIGNATURE", "message": "Versión no oficial de la aplicación."}`.
3. **Licencia en SQLite (`users/{uid}`):**
   - Si `role == "admin"` → autorizado.
   - Si no es admin:
     - `status == "pending"` → `403 {"ok": false, "code": "LICENSE_PENDING", "message": "Tu cuenta está pendiente de aprobación por el administrador."}`
     - `status == "blocked"` o `isActive != True` → `403 {"ok": false, "code": "LICENSE_BLOCKED", "message": "Tu cuenta fue suspendida por el administrador."}`
     - `accountExpiresAt == None` o `accountExpiresAt <= now` → `403 {"ok": false, "code": "LICENSE_EXPIRED", "message": "Tu licencia ha vencido."}`
     - Política de inactividad vencida → `403 {"ok": false, "code": "INACTIVITY_PAUSED", "message": "Acceso en pausa por inactividad."}`
4. **Un solo teléfono (solo cuando `platform == "android"` y `role != "admin"`):**
   - Si `currentPhoneDeviceId` no está vacío y `currentPhoneDeviceId != deviceId` → `403 {"ok": false, "code": "PHONE_CONFLICT", "message": "Otro teléfono tiene el control activo de esta cuenta."}`.

### Respuesta Exitosa (`200 OK`)
```json
{
  "ok": true,
  "keyId": "k1",
  "serverNowMs": 1795750000000,
  "ticket": "<payloadB64>.<sigB64>"
}
```

### Formato Criptográfico Exacto del `ticket`
1. `payloadJson`: UTF-8 de JSON compacto del objeto payload:
   ```json
   {
     "v": 1,
     "kid": "k1",
     "uid": "<uid>",
     "role": "user",
     "status": "active",
     "deviceId": "<deviceId>",
     "platform": "android",
     "apkCertSha256": "64279ecd07b29f38429f0a49b1a521b9ad7f465c92be644a58e4525265b13676",
     "iatMs": 1795750000000,
     "expMs": 1795836400000,
     "offlineExpMs": 1796009200000,
     "allowStreaming": true,
     "allowDownloads": true,
     "profileVersions": {
       "androidSdkless": "21.26.364",
       "visionOS": "1.02",
       "webMusic": "1.20260707.12.00"
     }
   }
   ```
2. `payloadB64 = base64url_no_padding(payloadJsonBytes)`
3. Firma **ES256** sobre los bytes ASCII de `payloadB64` (no sobre el JSON crudo):
   - En Python (`cryptography`):
     ```python
     from cryptography.hazmat.primitives import hashes
     from cryptography.hazmat.primitives.asymmetric import ec
     from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

     der_sig = private_key.sign(payload_b64.encode("ascii"), ec.ECDSA(hashes.SHA256()))
     r, s = decode_dss_signature(der_sig)
     raw_sig = r.to_bytes(32, "big") + s.to_bytes(32, "big")
     sig_b64 = base64.urlsafe_b64encode(raw_sig).rstrip(b"=").decode("ascii")
     ticket = f"{payload_b64}.{sig_b64}"
     ```
4. **Llave pública para embeber en el cliente:**
   - Punto sin comprimir SEC1 de 65 bytes (`0x04 || x(32B) || y(32B)`) codificado en **130 caracteres hex minúsculas** (fácil y exacto para `pointycastle` sin parsers ASN.1 complejos):
     ```python
     from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
     pub_hex = public_key.public_bytes(Encoding.X962, PublicFormat.UncompressedPoint).hex()
     ```

---

## 3. Reglas Adicionales de Servidor (Nivel 1 + Nivel 2)
- En `inutil_relay/relay.py` (`POST /auth/google`): toda cuenta nueva no-admin DEBE crearse con `status: "pending"`, `isActive: False`, `accountExpiresAt: None`, `accountDurationDays: 0`.
- Todos los endpoints protegidos de `inutil_relay` (`data/*`, `devices/*`, `playback_session/*`, `rooms/*`, `metrics_daily/*`, `/v1/tun`) y de `inutix_media_vault` (`/v1/media/*`) deben devolver `403 LICENSE_REQUIRED` si el usuario no tiene licencia activa en SQLite.
- Única excepción para cuentas `pending`/`blocked`/`expired`: `GET users/{uid}` (leer su propio estado) y `POST /v1/music/license-ticket` (que devolverá el `403` específico del motivo).
