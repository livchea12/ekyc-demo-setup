# Cross-Provider eKYC — Local Demo

One Docker Compose setup for the full demo with three organizations. Everything runs on your PC — no real domains, no real CamDX.

| Organization | Code | Domain | CamDX member code | Roles | Runs on dev as |
|---|---|---|---|---|---|
| **Apple Bank** | `APPLE_BANK` | `apple.test` | `CAMBODIA/COM/APPLE-BANK/CPEKYC` | Provider + Requester | **Provider**: `apple-web` :4010 → `sidecar-apple` :4020 |
| **Banana Bank** | `BANANA_BANK` | `banana.test` | `CAMBODIA/COM/BANANA-BANK/CPEKYC` | Provider + Requester | **Requester**: `banana-web` :4011 → `sidecar-banana` :4021 |
| **Mango Insurance** | `MANGO_INSURANCE` | `mango.test` | `CAMBODIA/COM/MANGO-INSURANCE/CPEKYC` | Requester | **Requester**: `mango-web` :4012 → `sidecar-mango` :4022 |

On dev, **Banana Bank and Mango Insurance ask Apple Bank** for the user's verified eKYC. Each web app shows its own name and colour (`ORG_CODE` in compose).

See `../ekyc-request-flow.md` for how the request flows.

---

## Identities: `identities/`

Each organization has its own identity. The sidecars read the shared sidecar `.env` first, then their own files on top:

| File | Holds |
|---|---|
| `identities/apple.env` | `ISS_CODE`, `ISSUER`, `CAMDX_MEMBER_CODE` for Apple. Its key and wallet are the ones in the sidecar `.env` and `apps/server/tests/resources/wallet.json` |
| `identities/banana.env` | Same for Banana |
| `identities/banana.secrets.env` | Banana's own `JWT_PRIVATE_KEY` and `WALLET_PASS` (**private**) |
| `identities/banana-wallet.json` | Banana's encrypted wallet (**private**) |
| `identities/mango.env`, `mango.secrets.env` | Mango's code, domain and key (**secrets file is private**). No wallet: Mango never signs data, so its sidecar logs "Wallet file not found" on start — expected |

The CamDX member code is sent as the `X-Road-Client` header. The receiving sidecar looks up a partner with **exactly** that code.

## DNS: `apple.test`, `banana.test`, `mango.test`

The sidecars and Auth Service always look up DNS TXT records to check keys. The `dns` container (CoreDNS, `172.28.0.53`) answers the three `.test` domains from `dns/db.<domain>` and forwards everything else to public DNS.

| Domain | `ekyc_pub` (checks login tokens and tickets) | `openatts` (checks the stamp on KYC data) |
|---|---|---|
| `apple.test` | ✅ | ✅ wallet `0xc1d30A90…` |
| `banana.test` | ✅ | ✅ wallet `0x750e2f88…` |
| `mango.test` | ✅ | — requester only, never signs data |

> If you change a key or wallet, regenerate that domain's records.

**Check it works:**
```bash
docker compose exec sidecar-apple node -e "for (const d of ['apple.test','banana.test','mango.test']) require('dns').promises.resolveTxt(d).then(r=>console.log(d, r.length, 'records'))"
```

---

## Services and ports

| Service | Port | What |
|---|---|---|
| `apple-web` | 4010 | Apple Bank web app (provider) |
| `banana-web` | 4011 | Banana Bank web app (requester) |
| `banana-provider-web` | 4013 | Banana Bank web app (provider), same sidecar |
| `mango-web` | 4012 | Mango Insurance web app (requester) |
| `sidecar-apple` | 4020 | Apple Bank sidecar |
| `sidecar-banana` | 4021 | Banana Bank sidecar |
| `sidecar-mango` | 4022 | Mango Insurance sidecar |
| `sidecar-apple-backoffice` | 4030 | Apple Bank sidecar admin |
| `sidecar-banana-backoffice` | 4031 | Banana Bank sidecar admin |
| `sidecar-mango-backoffice` | 4032 | Mango Insurance sidecar admin |
| `auth-service` | 3000 | Auth Service backend |
| `auth-web` | 3001 | Auth Service web (share portal: QR / Open in app) |
| `auth-backoffice` | 3002 | Auth Service admin |
| `seaweedfs` | 9000 / 8888 | Local S3-compatible object storage (`:9000` S3 API, `:8888` Filer UI) for member logos |
| `mockserver` | 1080 | Mock CamDX — dashboard: http://localhost:1080/mockserver/dashboard |
| `dns` | — | Local DNS for the `.test` domains (internal only) |
| PostgreSQL | 5432 | **Runs on your PC**, not in Compose |

`seaweedfs` replaces MinIO as an S3-compatible object store for Auth Service member logos (bucket `ekyc-portal`, credentials and anonymous public read configured in `seaweedfs/s3.json`, data persisted in the `seaweedfs-data` volume).

## Databases (local PostgreSQL)

| Service | Database |
|---|---|
| Apple Bank sidecar | `ekyc_sidecar_dev_apple` |
| Banana Bank sidecar | `ekyc_sidecar_dev_banana` |
| Mango Insurance sidecar | `ekyc_sidecar_dev_mango` |
| Auth Service | `ekyc_auth` |

Create them once with `init-db.sql`. Tables are created by migrations on startup.

After Auth Service has started once, load its reference data (member types + roles), or the member form has nothing to pick:
```bash
psql -U postgres -d ekyc_auth -f seed-auth-reference.sql
```

## Where settings come from

| Service | Base `.env` | On top |
|---|---|---|
| Sidecars | `../cross-provider-ekyc-sidecar/apps/server/.env` | `identities/<org>.env` (+ secrets), and in compose: `NODE_ENV`, `ADMIN_JWT_SECRET`, `DATABASE_NAME`, `DATABASE_HOST`, `CAMDX_SECURITY_SERVER`, `SERVER_URL`, `CORS_ORIGIN`, wallet path |
| Auth Service backend | `../cross-provider-ekyc-auth-portal/apps/auth-service/.env` | `NODE_ENV`, `DATABASE_HOST`, URLs |
| Bank web apps | `../cross-provider-ekyc-web-demo/.env` | `APP_MODE`, `SIDECAR_URL`, callback, API key |
| This folder's `.env` | — | `KYC_API_KEY`, `KYC_API_SECRET` (= sidecar `API_KEY` / `API_SECRET`), `SIDECAR_ADMIN_JWT_SECRET` |

---

## First run

1. **Start Docker Desktop.**
2. **Create the databases:**
   ```bash
   psql -U postgres -f init-db.sql
   ```
   PostgreSQL must accept connections from Docker (`listen_addresses`, `pg_hba.conf`).
3. **Check `.env`** in this folder (see `.env.example`).
4. **Build and start:**
   ```bash
   docker compose up -d --build
   ```
5. **Check all are running:** `docker compose ps`

## Partner and member records

These are already in the databases. Use the tables below to check them, or to add them again in the backoffices.

### Apple Bank sidecar backoffice: http://localhost:4030

Login: `admin@example.com` / `INITIAL_ADMIN_PASSWORD` from the sidecar `.env`. Partners (enabled, max tier `3`):

| Code | Name | CamDX member code | Provider | Requester | Domain |
|---|---|---|---|---|---|
| `BANANA_BANK` | Banana Bank | `CAMBODIA/COM/BANANA-BANK/CPEKYC` | ✅ | ✅ | `banana.test` |
| `MANGO_INSURANCE` | Mango Insurance | `CAMBODIA/COM/MANGO-INSURANCE/CPEKYC` | — | ✅ | `mango.test` |

### Banana Bank sidecar backoffice: http://localhost:4031

Same login. Partners (enabled, max tier `3`):

| Code | Name | CamDX member code | Provider | Requester | Domain |
|---|---|---|---|---|---|
| `APPLE_BANK` | Apple Bank | `CAMBODIA/COM/APPLE-BANK/CPEKYC` | ✅ | ✅ | `apple.test` |
| `MANGO_INSURANCE` | Mango Insurance | `CAMBODIA/COM/MANGO-INSURANCE/CPEKYC` | — | ✅ | `mango.test` |

### Mango Insurance sidecar backoffice: http://localhost:4032

Same login. Partners (enabled, max tier `3`):

| Code | Name | CamDX member code | Provider | Requester | Domain |
|---|---|---|---|---|---|
| `APPLE_BANK` | Apple Bank | `CAMBODIA/COM/APPLE-BANK/CPEKYC` | ✅ | — | `apple.test` |
| `BANANA_BANK` | Banana Bank | `CAMBODIA/COM/BANANA-BANK/CPEKYC` | ✅ | — | `banana.test` |

The tick boxes say what **that partner** does toward this sidecar. A partner marked Provider is offered in this sidecar's bank list.

### Auth Service backoffice: http://localhost:3002

Login: `BACKOFFICE_ADMIN_USERNAME` (or `_EMAIL`) / `BACKOFFICE_ADMIN_PASSWORD` from the Auth Service `.env`. Members (all `ACTIVE`; owner issuer = allowed issuer = domain):

| Member code | Name | Type | Role | Domain | Deeplink scheme |
|---|---|---|---|---|---|
| `APPLE_BANK` | Apple Bank | `BANK` | Provider + Requester | `apple.test` | `https://<apple url>/app` (set by `tunnels.ps1`; locally `http://localhost:4010/app`) |
| `BANANA_BANK` | Banana Bank | `BANK` | Provider + Requester | `banana.test` | none on dev (no Banana provider app runs) |
| `MANGO_INSURANCE` | Mango Insurance | `INSURANCE` | Requester | `mango.test` | none (requester only) |

### Test the connection

- Banana Bank sidecar backoffice → partner **Apple Bank** → **Ping** (and the other way round).
- Watch http://localhost:1080/mockserver/dashboard.

## Demo scenarios (new flow)

Each organization has its own domain and opens on an **entry page** that shows its name, colour and role, and lists both scenarios. Apple Bank is **green** (provider), Banana Bank **amber** (requester), Mango Insurance **orange** (requester).

The requester shows the QR code and the bank list **itself**, like a real app. Its backend gets the login token from its sidecar, registers it with the Auth Service (`POST /auth-portal/intake`, which returns the QR image and the provider banks with their deeplinks), then checks `GET /auth-portal/sessions/{id}/verify` every 2 s until the user approves. The share portal is not used here and is not changed; the classic flow still uses it.

| Path | Banana Bank / Mango Insurance (requester) | Apple Bank (provider) |
|---|---|---|
| `/` | Entry page with **Verify with another bank** | Entry page with **Scan QR code** |
| `/app` | Laptop: QR code. Phone: bank list (tap opens Apple Bank) + "Show QR code". Waits for approval | Signed-in customer → live QR scan → approve |
| `/app?q=<token>` | — | Deep link target: request opened from the requester's bank list, no scan |
| `/app/result?q=<ticket>` | Callback: fetch through its sidecar → **Create account** → **Start over** (back to `/`) | — |

The bank list shows the requester's provider partners: Mango Insurance lists **Apple Bank and Banana Bank**, Banana Bank lists Apple Bank.

The callback for `/app` is built from the address the requester was opened on (`<that origin>/app/result`), so it works on localhost and through tunnels with no env change.

### Phones need https (tunnels)

The camera only works on https (or localhost), and the phone must reach every page.

**Quick way:** run `.\tunnels.ps1`. It starts all containers, starts four Cloudflare quick tunnels one by one — providers **Apple** (4010) and **Banana** (4013), requesters **Banana** (4011) and **Mango** (4012) — sets both provider deeplinks in the Auth Service DB and prints the URLs. No account and no warning page. Stop the tunnels with `.\tunnels.ps1 -Stop`. URLs change on every start, so run it again after a restart.

**Manual way (ngrok):** `cp ngrok.yml.example ngrok.yml`, add your token, run `ngrok start --all --config ngrok.yml`, then in the Auth Service backoffice set member `APPLE_BANK` → **Deeplink scheme** = `https://<apple url>/app`. Free ngrok may not allow three tunnels at once, and shows a "Visit site" page the first time each domain opens.

### Scenario 1 · Web → App (laptop + phone)

1. Laptop: `https://<banana>/` (or `<mango>`) → **Verify with another bank** → a QR code appears.
2. Phone: `https://<apple>/` → **Scan QR code** → allow the camera → point it at the laptop QR.
3. Phone: **Approve and share** → "Shared with Banana Bank" → **Done** (back to Apple's home page).
4. Laptop: the requester moves on by itself → **Create account** → **Start over**.

### Profile change (Web → App only)

Each mock customer has a fixed ID, and a provider keeps **one active attestation per customer**. Sharing the same customer again (to any requester) reuses it: the web demo calls `/provider/kyc/authorize` when submit returns 409.

1. After Scenario 1, the phone's Done screen shows **Customer attestation: Active**.
2. Laptop: **Check status** → **Current**.
3. Phone: pick a reason → **Simulate profile change** → **Invalidated** (calls `/provider/kyc/invalidate`).
4. Laptop: **Check status** → "Your details have changed" → **Verify again**. The next share sends updated details (`(Updated v2)` address) as a new attestation.

Status checks need `ATTESTATION_STATUS_CHECKS: camdx` (set for all sidecars in compose) and 4-part CamDX member codes (`CAMBODIA/COM/<MEMBER>/CPEKYC`, with `r1` in `CAMDX_SECURITY_SERVER`). Attestations issued before that setting report `not_supported`.

### Scenario 2 · App → App (one phone, web mode)

1. Phone: `https://<banana>/` (or `<mango>`) → **Verify with another bank** → tap **Apple Bank**.
2. Apple Bank opens with the request (`https://<apple>/app?q=…`) → **Approve and share**.
3. Apple Bank sends the browser straight back to the requester (`{callback}?q=<ticket>`), a **web callback**, not a mobile app link → **Create account** → **Start over**.

## Run the demo — classic (laptop only)

Unchanged; use it when there is no phone.

1. http://localhost:4011/register → **Register with eKYC** → **Open Login Portal URL**.
2. Share portal (:3001) shows the QR. Copy the token or screenshot the QR **from this tab** — every new portal session has a new token.
3. **New tab:** http://localhost:4010/user → paste token or screenshot → pick a mock user → **Consent** (click once).
4. **Switch back to the same portal tab.** It pauses checking while hidden and checks again when you return, then redirects to http://localhost:4011/register/info?q=… with the form filled from the Apple sidecar.

The requester's classic callback is `/register/info` (real fetch through its sidecar). `/callback` in the web demo is a mock with hard-coded data.

---

## Mock CamDX (`mockserver/initializer.json`)

One set of routes per organization that can be asked for data (the CamDX member code is the start of the path), plus the consent route to the Auth Service:

| Incoming (to `http://mockserver:1080`) | Forwarded to |
|---|---|
| `POST /r1/CAMBODIA/COM/APPLE-BANK/CPEKYC/resolve/t3` | Apple sidecar (:4020) `/api/v1/provider/kyc/resolve/t3` |
| `POST /r1/CAMBODIA/COM/APPLE-BANK/CPEKYC/kyc-status-v1` | Apple sidecar `/api/v1/provider/kyc/status` |
| `GET /r1/CAMBODIA/COM/APPLE-BANK/CPEKYC/ping` | Apple sidecar `/api/v1/provider/kyc/ping` |
| Same three for `BANANA-BANK` | Banana sidecar (:4021) |
| `POST /api/v1/provider/consent` and `/r1/api/v1/provider/consent` | Auth Service (:3000) `/api/v1/provider/consent` |

- Only **tier 3** is routed. The team's old t0–t2 rules (for the old member code) were removed; they used an invalid `httpForward` and never worked.
- Mango has no routes: nobody fetches from a requester-only organization.
- Targets use `host.docker.internal:<port>` (the host ports).
- The file is watched — edits apply without a restart.

---

## Fixes already applied (why compose looks the way it does)

| Problem | Fix |
|---|---|
| Sidecars + Auth Service crashed: `unable to determine transport target for "pino-pretty"` | `.env` has `NODE_ENV=development`, which loads a dev-only logger missing from the images. Compose sets `NODE_ENV=production`. |
| Sidecars crashed: `ADMIN_JWT_SECRET must be ... at least 32 bytes` | Production needs a long secret. Compose uses `SIDECAR_ADMIN_JWT_SECRET` from this folder's `.env`. |
| **502 Bad Gateway** in backoffices / share portal | These pages call their API **from their own server**, where `localhost` is the container itself. Build args now use service names: `sidecar-apple:3000`, `sidecar-banana:3000`, `auth-service:3000`. |
| Token / identity checks need DNS | Local `dns` container for `apple.test`, `banana.test`, `mango.test`. |
| MinIO image could not be pulled | Removed. Only logos are affected. |
| Test connection shows error, but the API call is 200 | The 200 is the requester sidecar's reply to its backoffice; the body says `reachable: false`. Cause 1: no `/ping` rule in the mock CamDX (added). Cause 2: `CAMDX_MEMBER_CODE` was `KH/GOV/EXAMPLE`, not matching the partner's code (set in compose). |
| Auth Service member form: OAuth Base URL "required" | Empty box is sent as `""`, which fails the URL check. Enter any URL, e.g. `http://localhost:4010`. |

**Rule:** `NEXT_PUBLIC_*` values are baked in at build time — after changing one, rebuild that service: `docker compose up -d --build <service>`.

## Useful commands

```bash
docker compose up -d --build           # build all + start
docker compose up -d                   # apply env/compose changes (no rebuild)
docker compose down && docker compose up -d   # needed after network changes
docker compose up -d --build auth-web  # rebuild one image
docker compose logs -f sidecar-apple
docker compose ps
```

## Known gaps

- **Classic Apple Bank `/user` page** does not read `?q=`. Use the new `/app` page for "Open in app".
- **Decline** on Apple Bank `/app` only shows a screen; the Auth Service is not told, so the portal keeps waiting until it expires.
- **Every provider app shows the same 4 mock customers.** Create account on a requester saves nothing, so a requester cannot pass on customers it received.
- **Only tier 3** works through the mock CamDX.
