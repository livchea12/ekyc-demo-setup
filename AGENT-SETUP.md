# Cross-Provider eKYC Demo — Agent Setup Guide

This runbook gives an AI agent everything required to set up, configure, build, and tunnel the full local Cross-Provider eKYC demo from scratch.

---

## 1. Workspace Layout & Architecture

All four repositories must be cloned as sibling directories under the same parent folder:

```text
<parent-dir>/
├── cross-provider-ekyc-demo-setup/   # This directory (compose, dns, identities, mockserver, scripts)
├── cross-provider-ekyc-sidecar/      # Sidecar server + sidecar backoffice
├── cross-provider-ekyc-auth-portal/  # Auth Service + Share Portal (auth-web) + Auth Backoffice
└── cross-provider-ekyc-web-demo/     # Demo bank/insurance web apps (PROVIDER & REQUESTER modes)
```

### Demo Organizations

> **Scaling / Customizing Organizations:** The setup below uses 3 organizations (2 providers, 2 requesters) as a reference. Depending on how many providers and requesters you want to run, the configuration scales as follows:
> - **Databases:** 1 PostgreSQL database per sidecar instance + 1 for `ekyc_auth`.
> - **Identities & Wallets:** 1 `identities/<org>.env` (+ secrets) per org; an encrypted Ethereum wallet (`wallet.json`) is only needed for **providers**.
> - **DNS (`dns/`):** 1 zone file + `Corefile` block per org (`ekyc_pub` TXT record for every org; `openatts` TXT record only for **providers**).
> - **Mock CamDX (`mockserver/initializer.json`):** Add `resolve/t3`, `kyc-status-v1`, and `ping` forwarding rules only for **providers** (requesters do not need incoming CamDX routes).
> - **Docker Compose:** 1 sidecar + backoffice per org, and 1 `bank-web` container per org role (`PROVIDER` and/or `REQUESTER`).

| Organization | `ISS_CODE` | Domain (`ISSUER`) | `CAMDX_MEMBER_CODE` | Roles | Web App Ports | Sidecar / Backoffice Ports |
|---|---|---|---|---|---|---|
| **Apple Bank** | `APPLE_BANK` | `apple.test` | `CAMBODIA/COM/APPLE-BANK/CPEKYC` | Provider + Requester | `4010` (provider) | `4020` / `4030` |
| **Banana Bank** | `BANANA_BANK` | `banana.test` | `CAMBODIA/COM/BANANA-BANK/CPEKYC` | Provider + Requester | `4011` (requester), `4013` (provider) | `4021` / `4031` |
| **Mango Insurance** | `MANGO_INSURANCE` | `mango.test` | `CAMBODIA/COM/MANGO-INSURANCE/CPEKYC` | Requester only | `4012` (requester) | `4022` / `4032` |

### Shared Infrastructure Services

| Service | Port | Notes |
|---|---|---|
| `auth-service` | `3000` | Auth Service API |
| `auth-web` | `3001` | Share Portal (QR / Open in app) |
| `auth-backoffice` | `3002` | Auth Service Admin UI |
| `mockserver` | `1080` | Mock CamDX — dashboard at `http://localhost:1080/mockserver/dashboard` |
| `dns` | `53` (internal) | CoreDNS at static IP `172.28.0.53` on `172.28.0.0/16` |
| PostgreSQL | `5432` (host) | Runs on the host OS, reached by containers via `host.docker.internal` |
| MinIO (optional) | `9000` / `9001` | Optional; only needed for bank logo uploads (see Section 7) |

### Prerequisites

- **Docker Desktop** running (Linux containers).
- **Local PostgreSQL** running on port `5432` and configured to accept connections from Docker containers:
  - `postgresql.conf`: `listen_addresses = '*'`
  - `pg_hba.conf`: allow Docker subnet (e.g., `host all all 172.16.0.0/12 scram-sha-256` or `md5`)
- **CLI tools**: `psql`, `openssl`, `node` (if generating fresh keys/wallets), and `cloudflared` (`winget install Cloudflare.cloudflared`) or `ngrok` (`winget install ngrok.ngrok`) for HTTPS phone tunnels.

---

## 2. Databases (4 Required)

The demo requires **4 PostgreSQL databases** on the host PostgreSQL instance:

| # | Database Name | Used By |
|---|---|---|
| 1 | `ekyc_sidecar_dev_apple` | `sidecar-apple` |
| 2 | `ekyc_sidecar_dev_banana` | `sidecar-banana` |
| 3 | `ekyc_sidecar_dev_mango` | `sidecar-mango` |
| 4 | `ekyc_auth` | `auth-service` |

> **Note:** Check `init-db.sql` before running — ensure `ekyc_sidecar_dev_mango` is included so all 4 databases exist.

### `init-db.sql`

```sql
-- Run once against your local PostgreSQL (same user as in the sidecar / auth-service .env).
-- Tables are created automatically by each service's migrations on startup.
CREATE DATABASE ekyc_sidecar_dev_apple;
CREATE DATABASE ekyc_sidecar_dev_banana;
CREATE DATABASE ekyc_sidecar_dev_mango;
CREATE DATABASE ekyc_auth;
```

Run once:

```powershell
psql -U postgres -f init-db.sql
```

### `seed-auth-reference.sql` (Run AFTER `auth-service` starts once)

After `auth-service` boots and runs its migrations, seed member types and roles (otherwise the Auth Backoffice member creation form has empty dropdowns):

```sql
INSERT INTO member_types (code, name_en, name_km, description) VALUES
  ('BANK',             'Bank',             'ធនាគារ',                      'Traditional banking institutions'),
  ('FINTECH',          'Fintech',          'ស្ថាប័នហិរញ្ញវត្ថុឌីជីថល',          'Digital financial companies'),
  ('COMPANY',          'Company',          'ក្រុមហ៊ុន',                     'Corporate or business entity'),
  ('INDIVIDUAL',       'Individual',       'បុគ្គល',                       'Personal user'),
  ('GOVERNMENT',       'Government',       'រដ្ឋាភិបាល',                    'Government institutions or agencies'),
  ('NGO',              'NGO',              'អង្គការមិនមែនរដ្ឋាភិបាល',            'Non-profit organizations'),
  ('MERCHANT',         'Merchant',         'អ្នកលក់',                      'Vendors or sellers'),
  ('PARTNER',          'Partner',          'ភាគីដៃគូ',                     'Strategic business partners'),
  ('INSURANCE',        'Insurance',        'ក្រុមហ៊ុនធានារ៉ាប់រង',              'Insurance providers'),
  ('PAYMENT_PROVIDER', 'Payment Provider', 'អ្នកផ្ដល់សេវាបង់ប្រាក់',            'Payment service providers'),
  ('EDUCATION',        'Education',        'ស្ថាប័នអប់រំ',                   'Schools, universities, or training institutes')
ON CONFLICT (code) DO NOTHING;

INSERT INTO member_roles (code, name_en, name_km, description) VALUES
  ('REQUESTER', 'Requester', 'អ្នកស្នើសុំ',   'Sends requests in the system'),
  ('PROVIDER',  'Provider',  'អ្នកផ្ដល់សេវា', 'Provides data or services')
ON CONFLICT (code) DO NOTHING;
```

Run after first boot:

```powershell
psql -U postgres -d ekyc_auth -f seed-auth-reference.sql
```

---

## 3. Environment Files & Required Credentials

Four `.env` files must be configured before starting Docker Compose. Keep all secrets out of Git.

### 3.1 Demo Setup `.env` (`cross-provider-ekyc-demo-setup/.env`)

Copy from `.env.example`. **Important:** Save as UTF-8 **without BOM** (a UTF-8 BOM breaks the first variable in Docker Compose).

```dotenv
# Must EXACTLY match API_KEY and API_SECRET in ../cross-provider-ekyc-sidecar/apps/server/.env
KYC_API_KEY=<same-as-sidecar-API_KEY>
KYC_API_SECRET=<same-as-sidecar-API_SECRET>

# Sidecar admin JWT signing secret — MUST be >= 32 bytes in production (e.g. `openssl rand -hex 32`)
SIDECAR_ADMIN_JWT_SECRET=<at-least-32-byte-random-secret>

# Leave empty for localhost:3001; automatically managed by tunnels.ps1 for phone scenarios
PORTAL_PUBLIC_URL=
```

### 3.2 Sidecar Base `.env` (`../cross-provider-ekyc-sidecar/apps/server/.env`)

All three sidecars read this base file first, then overlay `identities/<org>.env` (+ secrets) and `docker-compose.yaml` overrides (`NODE_ENV=production`, `DATABASE_HOST=host.docker.internal`, `DATABASE_NAME`, `CAMDX_SECURITY_SERVER`, `ADMIN_JWT_SECRET`, `WALLET_FILE_PATH`).

Required variables to set:

```dotenv
NODE_ENV=development
NODE_PORT=3000
SERVER_URL=http://localhost:3000
CORS_ORIGIN=http://localhost:3001
LOG_LEVEL=info
TZ=UTC

# PostgreSQL credentials (must match your local PostgreSQL user/password)
DATABASE_HOST=localhost
DATABASE_PORT=5432
DATABASE_USER=postgres
DATABASE_PASSWORD=<your_postgres_password>
DATABASE_NAME=ekyc_sidecar_dev_apple

# Apple Bank default identity (overridden for Banana/Mango via identities/*.env)
ISSUER=apple.test
ISS_CODE=APPLE_BANK
# EC P-521 private key PEM with escaped \n (must match ekyc_pub in dns/db.apple.test)
JWT_PRIVATE_KEY="-----BEGIN EC PRIVATE KEY-----\n...\n-----END EC PRIVATE KEY-----"
REQUEST_TOKEN_EXPIRY_MINUTES=15

# CamDX (overridden per-org in identities/*.env and compose)
CAMDX_MEMBER_CODE=CAMBODIA/COM/APPLE-BANK/CPEKYC
CAMDX_SECURITY_SERVER=http://mockserver:1080/r1

# Core system -> sidecar API credentials (MUST match KYC_API_KEY / KYC_API_SECRET in demo-setup .env)
API_KEY=<generate-random-api-key>
API_SECRET=<generate-random-api-secret>

# Sidecar backoffice admin (seeded on first boot per DB)
ADMIN_JWT_SECRET=<at-least-32-byte-random-secret>
INITIAL_ADMIN_EMAIL=admin@example.com
INITIAL_ADMIN_PASSWORD=<your_sidecar_admin_password>

# Attestation signing wallet (Apple's default; Banana overrides via banana.secrets.env + banana-wallet.json)
WALLET_FILE_PATH=tests/resources/wallet.json
WALLET_PASS=<apple_wallet_password>

# AES-256-GCM PII encryption key — MUST be EXACTLY 32 UTF-8 characters
PII_ENCRYPTION_KEY=<exact-32-char-encryption-key>
```

### 3.3 Auth Service `.env` (`../cross-provider-ekyc-auth-portal/apps/auth-service/.env`)

```dotenv
APP_NAME=ekyc-auth-service
NODE_ENV=development
NODE_PORT=3000
LOG_LEVEL=info
CORS_ORIGIN=http://localhost:3001
PORTAL_BASE_URL=http://localhost:3001
CORS_ALLOW_ALL=true

REQUEST_TOKEN_EXPIRY_MINUTES=15
SESSION_EXPIRY_MINUTES=30

# Backoffice JWT signing secrets (generate with `openssl rand -hex 32`)
BACKOFFICE_JWT_SECRET=<random-secret-1>
BACKOFFICE_JWT_EXPIRES_MINUTES=60
BACKOFFICE_REFRESH_TOKEN_SECRET=<random-secret-2>
BACKOFFICE_REFRESH_TOKEN_EXPIRES_DAYS=7

# Initial Auth Backoffice admin user (seeded on first boot)
BACKOFFICE_ADMIN_USERNAME=admin
BACKOFFICE_ADMIN_EMAIL=admin@example.com
BACKOFFICE_ADMIN_PASSWORD=<your_auth_admin_password>
BACKOFFICE_ADMIN_FIRST_NAME=System
BACKOFFICE_ADMIN_LAST_NAME=Admin
BACKOFFICE_ADMIN_PHONE_NUMBER=012345678
BACKOFFICE_ADMIN_GENDER=UNSPECIFIED

# PostgreSQL credentials (DATABASE_HOST is overridden to host.docker.internal in compose)
DATABASE_HOST=localhost
DATABASE_PORT=5432
DATABASE_USER=postgres
DATABASE_PASSWORD=<your_postgres_password>
DATABASE_NAME=ekyc_auth

# MinIO configuration (required by env schema even if MinIO is not running;
# if you add the optional MinIO container, set MINIO_ENDPOINT=minio and match root creds)
MINIO_ENDPOINT=localhost
MINIO_PORT=9000
MINIO_ACCESS_KEY=minioadmin
MINIO_SECRET_KEY=minioadmin
MINIO_BUCKET_NAME=ekyc-portal
MINIO_USE_SSL=false
```

### 3.4 Web Demo `.env` (`../cross-provider-ekyc-web-demo/.env`)

Copy from `../cross-provider-ekyc-web-demo/.env.example`. Most runtime values (`APP_MODE`, `ORG_CODE`, `SIDECAR_URL`, `KYC_API_KEY`, `KYC_API_SECRET`, etc.) are overridden per container in `docker-compose.yaml`, but the file must exist because `docker-compose.yaml` mounts it via `env_file`.

---

## 4. Identities (`identities/`)

Each organization has its own identity files under `identities/`.

### `identities/apple.env`

Apple Bank uses the base sidecar `.env` `JWT_PRIVATE_KEY` and `../cross-provider-ekyc-sidecar/apps/server/tests/resources/wallet.json`.

```dotenv
# Apple Bank: provider + requester. Runs as sidecar-apple (:4020) on dev.
# Keys: JWT_PRIVATE_KEY and the wallet come from the sidecar .env / tests/resources/wallet.json.
ISS_CODE=APPLE_BANK
ISSUER=apple.test
CAMDX_MEMBER_CODE=CAMBODIA/COM/APPLE-BANK/CPEKYC
```

### `identities/banana.env`

```dotenv
# Banana Bank: provider + requester. Runs as sidecar-banana (:4021) on dev.
# Keys: banana.secrets.env (JWT_PRIVATE_KEY, WALLET_PASS) and banana-wallet.json.
ISS_CODE=BANANA_BANK
ISSUER=banana.test
CAMDX_MEMBER_CODE=CAMBODIA/COM/BANANA-BANK/CPEKYC
```

### `identities/banana.secrets.env` (Private — do not commit)

```dotenv
# Banana Bank generated demo identity. Keep private.
JWT_PRIVATE_KEY="-----BEGIN EC PRIVATE KEY-----\n...\n-----END EC PRIVATE KEY-----"
WALLET_PASS=<password-for-banana-wallet.json>
```

### `identities/banana-wallet.json` (Private — do not commit)

Encrypted Ethereum JSON keystore (v3) used by `sidecar-banana` to sign OpenAttestation KYC documents. Mounted at `/app/wallet.json:ro` in `sidecar-banana`.

### `identities/mango.env`

```dotenv
# Mango Insurance: requester only. Runs as sidecar-mango (:4022).
# Key: mango.secrets.env (JWT_PRIVATE_KEY). No wallet needed (requester only).
ISS_CODE=MANGO_INSURANCE
ISSUER=mango.test
CAMDX_MEMBER_CODE=CAMBODIA/COM/MANGO-INSURANCE/CPEKYC
```

### `identities/mango.secrets.env` (Private — do not commit)

```dotenv
# Mango Insurance generated demo identity. Keep private.
JWT_PRIVATE_KEY="-----BEGIN EC PRIVATE KEY-----\n...\n-----END EC PRIVATE KEY-----"
```

> **Note:** Mango is a requester only and does not sign attestations. `sidecar-mango` sets `WALLET_FILE_PATH: /app/no-wallet.json` and logs `"Failed to load wallet"` on startup — this is expected.

### Generating Fresh Keys & Wallets (If Setting Up From Scratch)

1. **Generate an EC P-521 keypair and compressed base64 `ekyc_pub` for DNS:**

   ```bash
   # Generate private key PEM
   openssl ecparam -name secp521r1 -genkey -noout -out org-jwt.pem

   # Format for .env (single line with escaped \n)
   awk 'NF {sub(/\r/, ""); printf "%s\\n",$0;}' org-jwt.pem

   # Extract compressed public key in base64 (for DNS TXT `ekyc_pub=<output>`)
   node -e "
     const crypto = require('crypto');
     const fs = require('fs');
     const priv = crypto.createPrivateKey(fs.readFileSync('org-jwt.pem'));
     const pub = crypto.createPublicKey(priv);
     const jwk = pub.export({ format: 'jwk' });
     const x = Buffer.from(jwk.x, 'base64url');
     const y = Buffer.from(jwk.y, 'base64url');
     const prefix = (y[y.length - 1] & 1) ? 0x03 : 0x02;
     const compressed = Buffer.concat([Buffer.from([prefix]), x]);
     console.log('ekyc_pub=' + compressed.toString('base64'));
   "
   ```

2. **Generate an encrypted Ethereum wallet (`banana-wallet.json`) for a provider:**
   Use `ethers` (available in the sidecar repo) to create a random wallet, encrypt it with `WALLET_PASS`, save the JSON to `identities/banana-wallet.json`, and put its `0x...` address in `dns/db.banana.test` under `openatts a=dns-did; p=did:ethr:<address>#controller`.

---

## 5. Local DNS (`dns/`)

Sidecars and Auth Service verify JWTs (`ekyc_pub`) and OpenAttestation signatures (`openatts`) via DNS TXT lookups. CoreDNS runs at `172.28.0.53` and serves `apple.test`, `banana.test`, and `mango.test`, forwarding all other domains to `8.8.8.8` / `1.1.1.1`.

> If you generated new keys or wallets in Section 4, replace the `ekyc_pub` and `openatts` values below with your newly generated public key / wallet address.

### `dns/Corefile`

```text
# Local fake DNS for the demo. One zone per organization (ekyc_pub + openatts TXT records).
# Everything else -> normal public DNS.
apple.test:53 {
    file /etc/coredns/db.apple.test
    log
    errors
}

banana.test:53 {
    file /etc/coredns/db.banana.test
    log
    errors
}

mango.test:53 {
    file /etc/coredns/db.mango.test
    log
    errors
}

.:53 {
    forward . 8.8.8.8 1.1.1.1
    errors
}
```

### `dns/db.apple.test`

```bind
$ORIGIN apple.test.
$TTL 60
@   IN SOA ns.apple.test. admin.apple.test. ( 1 7200 3600 1209600 60 )
@   IN NS  ns.apple.test.
ns  IN A   172.28.0.53

; Apple Bank: public key of its JWT_PRIVATE_KEY (compressed P-521, base64)
@   IN TXT "ekyc_pub=AgHGgm9mgylJk0zhAz549kYwvSHRQnOEM1jalY+byvsOAGZSVKmQamX0gXREOCd3u+G742AS1i2LYaGshAnKsiUf7Q=="

; Apple Bank: wallet that signs attestations (providers only)
@   IN TXT "openatts a=dns-did; p=did:ethr:0xc1d30A90BBED39ebcB660310890A43e00Bb8b3C8#controller"
```

### `dns/db.banana.test`

```bind
$ORIGIN banana.test.
$TTL 60
@   IN SOA ns.banana.test. admin.banana.test. ( 1 7200 3600 1209600 60 )
@   IN NS  ns.banana.test.
ns  IN A   172.28.0.53

; Banana Bank: public key of its JWT_PRIVATE_KEY (compressed P-521, base64)
@   IN TXT "ekyc_pub=AwA9rSlmCifmQ9slF8hzwhwbkeK11zSmFGyzYjwjVq3YjG1pJpGgd9RF6RGh58rhx5cWj1ejgvFeXJpYCbjdhqpfjg=="

; Banana Bank: wallet that signs attestations (providers only)
@   IN TXT "openatts a=dns-did; p=did:ethr:0x750e2f8809c58fe1E9cA397c25E4A1552ca4295F#controller"
```

### `dns/db.mango.test`

```bind
$ORIGIN mango.test.
$TTL 60
@   IN SOA ns.mango.test. admin.mango.test. ( 1 7200 3600 1209600 60 )
@   IN NS  ns.mango.test.
ns  IN A   172.28.0.53

; Mango Insurance: public key of its JWT_PRIVATE_KEY (compressed P-521, base64)
@   IN TXT "ekyc_pub=AgE5/usnk5qQURqr8EfajEqfABo6QEAxLx1J3ydkc+w65zoLwAP8Se+wrCewgIIGV/NkSecKPrVH/t4FpLymEmo2Gg=="

; Mango Insurance is a requester only: no openatts record (it never signs attestations)
```

### Verify DNS Resolution (After Containers Start)

```powershell
docker compose exec sidecar-apple node -e "for (const d of ['apple.test','banana.test','mango.test']) require('dns').promises.resolveTxt(d).then(r=>console.log(d, r.length, 'records'))"
```

---

## 6. Mock CamDX Initializer (`mockserver/initializer.json`)

MockServer watches this file (`MOCKSERVER_WATCH_INITIALIZATION_JSON: "true"`) and routes CamDX-style paths to the provider sidecars (`:4020`, `:4021`) and Auth Service (`:3000`) via `host.docker.internal`.

Create `mockserver/initializer.json`:

```json
[
  {
    "httpRequest": {
      "method": "GET",
      "path": "/health"
    },
    "httpResponse": {
      "statusCode": 200,
      "headers": {
        "Content-Type": [
          "application/json"
        ]
      },
      "body": {
        "status": "ok",
        "service": "mockserver"
      }
    }
  },
  {
    "priority": 10,
    "httpRequest": {
      "method": "GET",
      "path": "/example",
      "queryStringParameters": {
        "scenario": [
          "error"
        ]
      }
    },
    "httpResponse": {
      "statusCode": 500,
      "headers": {
        "Content-Type": [
          "application/json"
        ]
      },
      "body": {
        "error": "simulated failure — the scenario=error route rule matched"
      }
    }
  },
  {
    "priority": 1,
    "httpRequest": {
      "method": "GET",
      "path": "/example"
    },
    "httpResponse": {
      "statusCode": 200,
      "headers": {
        "Content-Type": [
          "application/json"
        ]
      },
      "body": {
        "message": "Default mock response. Add ?scenario=error to trigger the higher-priority rule, or replace httpResponse with a forward action to reroute traffic to a real backend."
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/CAMBODIA/COM/APPLE-BANK/CPEKYC/resolve/t3",
      "method": "POST"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "POST",
        "secure": false,
        "path": "/api/v1/provider/kyc/resolve/t3",
        "headers": {
          "Host": [
            "host.docker.internal:4020"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/CAMBODIA/COM/APPLE-BANK/CPEKYC/kyc-status-v1",
      "method": "POST"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "POST",
        "secure": false,
        "path": "/api/v1/provider/kyc/status",
        "headers": {
          "Host": [
            "host.docker.internal:4020"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/CAMBODIA/COM/APPLE-BANK/CPEKYC/ping",
      "method": "GET"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "GET",
        "secure": false,
        "path": "/api/v1/provider/kyc/ping",
        "headers": {
          "Host": [
            "host.docker.internal:4020"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/CAMBODIA/COM/BANANA-BANK/CPEKYC/resolve/t3",
      "method": "POST"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "POST",
        "secure": false,
        "path": "/api/v1/provider/kyc/resolve/t3",
        "headers": {
          "Host": [
            "host.docker.internal:4021"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/CAMBODIA/COM/BANANA-BANK/CPEKYC/kyc-status-v1",
      "method": "POST"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "POST",
        "secure": false,
        "path": "/api/v1/provider/kyc/status",
        "headers": {
          "Host": [
            "host.docker.internal:4021"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/CAMBODIA/COM/BANANA-BANK/CPEKYC/ping",
      "method": "GET"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "GET",
        "secure": false,
        "path": "/api/v1/provider/kyc/ping",
        "headers": {
          "Host": [
            "host.docker.internal:4021"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/api/v1/provider/consent",
      "method": "POST"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "POST",
        "secure": false,
        "path": "/api/v1/provider/consent",
        "headers": {
          "Host": [
            "host.docker.internal:3000"
          ]
        }
      }
    }
  },
  {
    "httpRequest": {
      "path": "/r1/api/v1/provider/consent",
      "method": "POST"
    },
    "httpOverrideForwardedRequest": {
      "requestOverride": {
        "method": "POST",
        "secure": false,
        "path": "/api/v1/provider/consent",
        "headers": {
          "Host": [
            "host.docker.internal:3000"
          ]
        }
      }
    }
  }
]
```

---

## 7. Optional MinIO Container (If Bank Logos Are Needed)

MinIO is **not** included by default in `docker-compose.yaml` (without it, `auth-service` logs a non-fatal MinIO connection error on boot and everything except bank logo uploads works normally).

If you want bank logos to work, add a `minio` service to `docker-compose.yaml` and wire `auth-service` to it:

```yaml
  minio:
    image: minio/minio:latest # or quay.io/minio/minio:latest if Docker Hub pull fails
    command: server /data --console-address ":9001"
    environment:
      MINIO_ROOT_USER: ${MINIO_ACCESS_KEY:-minioadmin}
      MINIO_ROOT_PASSWORD: ${MINIO_SECRET_KEY:-minioadmin}
    ports:
      - "9000:9000" # S3 API
      - "9001:9001" # MinIO Console UI
    volumes:
      - minio-data:/data
```

And under `auth-service` in `docker-compose.yaml`:

```yaml
    environment:
      # ...existing env vars...
      MINIO_ENDPOINT: minio
      MINIO_PORT: "9000"
      MINIO_USE_SSL: "false"
    depends_on:
      - dns
      - minio
```

Also declare the named volume at the bottom of `docker-compose.yaml`:

```yaml
volumes:
  minio-data:
```

Ensure `MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`, and `MINIO_BUCKET_NAME` in `../cross-provider-ekyc-auth-portal/apps/auth-service/.env` match `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD`.

---

## 8. Build, Startup & Tunnel Scripts

### 8.1 Build & Start Locally (Without Tunnels)

```powershell
# From cross-provider-ekyc-demo-setup/
docker compose up -d --build
docker compose ps
```

Key compose notes:
- `NODE_ENV: production` is set in compose for all sidecars and `auth-service` because production images omit dev dependencies like `pino-pretty`.
- `NEXT_PUBLIC_*` build args (`NEXT_PUBLIC_SERVER_URL`) are baked in at build time; if changed, rebuild the specific service with `docker compose up -d --build <service>`.
- `ATTESTATION_STATUS_CHECKS: camdx` is enabled on all sidecars so requesters can check attestation status via Mock CamDX.

### 8.2 Build & Start With HTTPS Tunnels (`tunnels.ps1` — Optional, Only Needed for Other Devices)

> **When to skip tunnels:** If you only want to run and access the demo locally on the same PC (e.g. `http://localhost:4010`–`4013`, `http://localhost:3001`), **you can skip tunnels completely**. Leave `PORTAL_PUBLIC_URL=` empty in `.env`, keep `http://localhost:<port>/app` as the provider `deeplink_scheme` in the Auth Service backoffice, and just run `docker compose up -d --build`.

Tunnels are only required when accessing the demo from another device (such as a phone scanning QR codes, where mobile browsers require HTTPS for camera access). `tunnels.ps1` builds/starts all Docker containers, launches 4 Cloudflare quick tunnels (`cloudflared`), updates `PORTAL_PUBLIC_URL` in `.env` (UTF-8 without BOM), restarts `auth-service` and `mango-web` if the portal URL changed, and updates `member.deeplink_scheme` in `ekyc_auth` via `psql`.

Usage:
```powershell
.\tunnels.ps1          # Build/start containers + start/reuse 4 Cloudflare quick tunnels
.\tunnels.ps1 -Fresh   # Stop existing tunnels and create 4 fresh ones
.\tunnels.ps1 -Stop    # Stop all cloudflared tunnels
```

Complete `tunnels.ps1`:

```powershell
# Start Cloudflare quick tunnels for the phone scenarios and wire them in.
#
#   .\tunnels.ps1          start all containers and ensure 4 tunnels (2 providers, 1 requester, share portal) are running, reusing existing ones
#   .\tunnels.ps1 -Fresh   stop existing tunnels and start 4 fresh tunnels
#   .\tunnels.ps1 -Stop    stop all tunnels

param(
    [switch]$Stop,
    [switch]$Fresh
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$logDir = Join-Path $root ".tunnels"
$authEnv = Join-Path $root "..\cross-provider-ekyc-auth-portal\apps\auth-service\.env"

if ($Stop) {
    Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force
    Write-Host "Tunnels stopped."
    exit 0
}

# --- make sure every container is up (tunnels point at their ports) ---
Push-Location $root
try {
    docker compose up -d --build
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Pop-Location
}

# --- find cloudflared ---
$cf = (Get-Command cloudflared -ErrorAction SilentlyContinue).Source
if (-not $cf) {
    $cf = @(
        "${env:ProgramFiles(x86)}\cloudflared\cloudflared.exe",
        "$env:ProgramFiles\cloudflared\cloudflared.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $cf) { throw "cloudflared not found. Install it: winget install Cloudflare.cloudflared" }

# --- start or reuse tunnels ---
if ($Fresh) {
    Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force
}
New-Item -ItemType Directory -Force $logDir | Out-Null

$tunnels = [ordered]@{
    "Apple Bank (provider)"       = 4010
    "Banana Bank (provider)"      = 4013
    "Mango Insurance (requester)" = 4012
    "Share Portal (auth-web)"     = 3001
}

function Get-TunnelUrlFromLog {
    [OutputType([string])]
    param([string]$LogPath)
    if (-not (Test-Path $LogPath)) { return "" }
    $m = Select-String -Path $LogPath -Pattern "https://[a-z0-9-]+\.trycloudflare\.com" | Select-Object -First 1
    if ($m) { return [string]$m.Matches[0].Value }
    return ""
}

function Get-RunningTunnelUrl {
    [OutputType([string])]
    param(
        [int]$Port,
        [string]$LogPath
    )
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'cloudflared.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match "http://localhost:$Port(?![0-9])" })
    if ($procs.Count -eq 0) { return "" }

    $url = Get-TunnelUrlFromLog -LogPath $LogPath
    if ($url) { return $url }

    foreach ($p in $procs) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
    return ""
}

function Start-QuickTunnel {
    [OutputType([string])]
    param(
        [string]$Name,
        [int]$Port
    )
    $log = Join-Path $logDir "tunnel-$Port.log"
    if (Test-Path $log) { Remove-Item $log -Force }
    $proc = Start-Process -FilePath $cf -ArgumentList "tunnel", "--url", "http://localhost:$Port" `
        -RedirectStandardError $log -RedirectStandardOutput "$log.out" -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds(40)
    while ((Get-Date) -lt $deadline -and -not $proc.HasExited) {
        Start-Sleep -Milliseconds 500
        $url = Get-TunnelUrlFromLog -LogPath $log
        if ($url) { return $url }
    }
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    $reason = ""
    if (Test-Path $log) {
        $hit = Select-String -Path $log -Pattern "429|failed|error" | Select-Object -Last 1
        if ($hit) { $reason = $hit.Line }
    }
    Write-Host "$Name tunnel failed: $reason (See $log)"
    return ""
}

$urls = @{}
$startedNew = $false
foreach ($name in $tunnels.Keys) {
    $port = $tunnels[$name]
    $log = Join-Path $logDir "tunnel-$port.log"
    $existing = Get-RunningTunnelUrl -Port $port -LogPath $log
    if ($existing) {
        $urls[$name] = $existing
        Write-Host "$name -> $existing (reused)"
        continue
    }
    if ($startedNew) {
        Start-Sleep -Seconds 5 # gap between new requests to Cloudflare
    }
    $url = Start-QuickTunnel -Name $name -Port $port
    if (-not $url) {
        exit 1
    }
    $urls[$name] = $url
    $startedNew = $true
    Write-Host "$name -> $url"
}

$apple = $urls["Apple Bank (provider)"]
$bananaProv = $urls["Banana Bank (provider)"]
$mango = $urls["Mango Insurance (requester)"]
$portal = $urls["Share Portal (auth-web)"]
$appleLink = "$apple/app"
$bananaLink = "$bananaProv/app"

# --- wire Share Portal tunnel URL into .env so Mango redirects to it for QR / bank list ---
$envFile = Join-Path $root ".env"
$oldLines = if (Test-Path $envFile) { @(Get-Content $envFile) } else { @() }
$targetLine = "PORTAL_PUBLIC_URL=$portal"
$currentLine = $oldLines | Where-Object { $_ -match '^PORTAL_PUBLIC_URL=' } | Select-Object -First 1
if ($currentLine -ne $targetLine) {
    $lines = @($oldLines | Where-Object { $_ -notmatch '^PORTAL_PUBLIC_URL=' }) + $targetLine
    # UTF-8 without BOM: a BOM would break the first variable for docker compose.
    [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
    Push-Location $root
    try { docker compose up -d auth-service mango-web } finally { Pop-Location }
}

# --- Auth Service: provider deeplinks (where tapping a bank in the list opens) ---
$db = @{}
Get-Content $authEnv | Where-Object { $_ -match '^(DATABASE_\w+)=(.*)$' } | ForEach-Object {
    $db[$Matches[1]] = $Matches[2].Trim('"', "'")
}
$psql = (Get-Command psql -ErrorAction SilentlyContinue).Source
if ($psql) {
    $env:PGPASSWORD = $db["DATABASE_PASSWORD"]
    & $psql -h $db["DATABASE_HOST"] -p $db["DATABASE_PORT"] -U $db["DATABASE_USER"] -d $db["DATABASE_NAME"] `
        -c "UPDATE member SET deeplink_scheme = '$appleLink' WHERE member_code = 'APPLE_BANK';" `
        -c "UPDATE member SET deeplink_scheme = '$bananaLink' WHERE member_code = 'BANANA_BANK';"
    Remove-Item Env:PGPASSWORD
} else {
    Write-Host "psql not found. Set the deeplinks by hand in the Auth Service backoffice: APPLE_BANK $appleLink, BANANA_BANK $bananaLink"
}

# --- summary ---
Write-Host ""
Write-Host "Providers"
Write-Host "  Apple Bank:      $apple"
Write-Host "  Banana Bank:     $bananaProv"
Write-Host "Requester"
Write-Host "  Mango Insurance: $mango"
Write-Host ""
Write-Host "Stop tunnels: .\tunnels.ps1 -Stop"
```

### 8.3 Alternative: ngrok Tunnels (`tunnels-ngrok.ps1`)

If Cloudflare quick tunnels are rate-limited (HTTP 429), use `.\tunnels-ngrok.ps1` (supports `-Fresh` and `-Stop`). Configure an authtoken first via `ngrok config add-authtoken <token>`, `$env:NGROK_AUTHTOKEN`, or `ngrok.yml` (copied from `ngrok.yml.example`). It exposes ports `4010`, `4013`, `4011`, and `4012` and updates provider deeplinks in `ekyc_auth`.

---

## 9. Post-Startup Registration & Verification

After the first boot and running `seed-auth-reference.sql`, register partners and members in the backoffices (if starting from fresh databases).

### 9.1 Sidecar Backoffices

Login for all three: `admin@example.com` / `INITIAL_ADMIN_PASSWORD` from the sidecar `.env`. Add each partner as **enabled** with **max tier `3`**:

- **Apple Bank (`http://localhost:4030`)**:
  - `BANANA_BANK` | `Banana Bank` | `CAMBODIA/COM/BANANA-BANK/CPEKYC` | Provider ✅ | Requester ✅ | `banana.test`
  - `MANGO_INSURANCE` | `Mango Insurance` | `CAMBODIA/COM/MANGO-INSURANCE/CPEKYC` | Provider — | Requester ✅ | `mango.test`
- **Banana Bank (`http://localhost:4031`)**:
  - `APPLE_BANK` | `Apple Bank` | `CAMBODIA/COM/APPLE-BANK/CPEKYC` | Provider ✅ | Requester ✅ | `apple.test`
  - `MANGO_INSURANCE` | `Mango Insurance` | `CAMBODIA/COM/MANGO-INSURANCE/CPEKYC` | Provider — | Requester ✅ | `mango.test`
- **Mango Insurance (`http://localhost:4032`)**:
  - `APPLE_BANK` | `Apple Bank` | `CAMBODIA/COM/APPLE-BANK/CPEKYC` | Provider ✅ | Requester — | `apple.test`
  - `BANANA_BANK` | `Banana Bank` | `CAMBODIA/COM/BANANA-BANK/CPEKYC` | Provider ✅ | Requester — | `banana.test`

### 9.2 Auth Service Backoffice (`http://localhost:3002`)

Login: `BACKOFFICE_ADMIN_USERNAME` (or `_EMAIL`) / `BACKOFFICE_ADMIN_PASSWORD` from the Auth Service `.env`.

Create members (status `ACTIVE`, owner issuer = allowed issuer = domain; for OAuth Base URL enter any valid URL such as `http://localhost:4010` to pass form validation):

| Member Code | Name | Type | Role | Domain | Deeplink Scheme |
|---|---|---|---|---|---|
| `APPLE_BANK` | Apple Bank | `BANK` | Provider + Requester | `apple.test` | `http://localhost:4010/app` (auto-updated by `tunnels.ps1`) |
| `BANANA_BANK` | Banana Bank | `BANK` | Provider + Requester | `banana.test` | `http://localhost:4013/app` (auto-updated by `tunnels.ps1`) |
| `MANGO_INSURANCE` | Mango Insurance | `INSURANCE` | Requester | `mango.test` | *(none)* |

### 9.3 Verification Checklist

1. **All containers running:** `docker compose ps` — verify `dns`, `mockserver`, `auth-service`, `auth-web`, `auth-backoffice`, `sidecar-{apple,banana,mango}`, `sidecar-{apple,banana,mango}-backoffice`, `apple-web`, `banana-web`, `banana-provider-web`, `mango-web` are `Up`.
2. **DNS check:** Run the `resolveTxt` command in Section 5 — expect `apple.test 2 records`, `banana.test 2 records`, `mango.test 1 records`.
3. **Mock CamDX check:** Open `http://localhost:1080/mockserver/dashboard` and test **Ping** from Banana Bank sidecar backoffice (`:4031`) → partner **Apple Bank** (and vice versa).
4. **End-to-end smoke test:** Open `http://localhost:4011` (Banana requester) or the tunnel URLs printed by `.\tunnels.ps1`.
