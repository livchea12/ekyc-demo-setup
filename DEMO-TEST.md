# Demo test flow

## Who is who

| Organization | Role | Web app (local) | Sidecar |
|---|---|---|---|
| Apple Bank | Provider | http://localhost:4010 | :4020 |
| Banana Bank | Provider | http://localhost:4013 | :4021 |
| Banana Bank | Requester | http://localhost:4011 | :4021 (same sidecar) |
| Mango Insurance | Requester | http://localhost:4012 | :4022 |

- **Provider:** holds the customer's verified identity and shares it when the customer approves.
- **Requester:** asks a provider for that identity to open an account.
- **Mango's bank list:** Apple Bank and Banana Bank.
- **Banana's bank list:** Apple Bank.
- **Customers:** the 4 mock customers live in the provider app (Sok Dara, Bopha Chan, Vannak Keo, Sovannary Pich). Picking one stands in for "logged in to the bank app".

## Before you start

Run everything from `cross-provider-ekyc-demo-setup`.

1. After a code change, rebuild the web image: `docker compose build apple-web`.
2. Start everything plus the phone tunnels: `.\tunnels.ps1`.
   - It prints 4 https URLs (Apple, Banana provider, Banana requester, Mango).
   - It sets the provider deeplinks in the Auth Service.
   - URLs change on every run. Stop the tunnels with `.\tunnels.ps1 -Stop`.
   - A 429 error means Cloudflare is rate-limiting you. Wait about 10 minutes.

Phones need the https tunnel URLs, because the camera only works on https.

## Scenario 1 · Web → App (laptop + phone)

1. **Laptop:** open the **Mango** (or Banana requester) URL, then tap **Verify with another bank**. A QR code appears.
2. **Phone:** open the **Apple** URL, then tap **Scan QR code**, pick a customer and scan the laptop QR.
3. **Phone:** **Approve and share**. You see "Shared with Mango Insurance" and the **Customer attestation: Active** card.
4. **Laptop:** moves on by itself and shows the details, with "Verified by Apple Bank". Tap **Create account**, and you see **Account created**.

Expected: the details match the chosen customer.

## Scenario 2 · App → App (one phone)

1. **Phone:** open the **Mango** URL, tap **Verify with another bank**, then tap **Apple Bank** in the list.
2. **Apple Bank** opens with the request. Tap **Approve and share**.
3. The browser returns to **Mango** by itself, with the details. Tap **Create account**.

Expected: no QR scan and no copy-paste. The return is a web redirect.

## Profile change (Web → App only)

Continue from Scenario 1, with the laptop on **Account created**.

1. **Laptop:** in the **Shared details** card, tap **Check status**. It shows **Up to date**.
2. **Phone:** on the Done screen, pick a reason, then tap **Simulate profile change**. It shows **Invalidated**.
3. **Laptop:** tap **Check again**. It shows **Out of date**, with a **Verify again** button.
4. **Laptop:** tap **Verify again** and run Scenario 1 again.
   - The details now show the "v2" data: email `+v2`, a changed phone number, and an address ending in "(Updated v2)".
   - The button says **Update details**, then **Details updated**.
5. **Check status** shows **Up to date** (this is the new attestation).
6. **Start over** resets the demo, so the next run says **Create account**.

## Reuse: same customer, another requester

1. Share **Sok Dara** from Apple to **Mango** (Scenario 1).
2. Share **Sok Dara** from Apple to **Banana** (Banana requester URL).

Expected: both work with no error. Apple reuses the same attestation (`/provider/kyc/authorize`).

After a profile change, a status check on **both** Mango and Banana shows Out of date.

## Classic version (laptop only)

Banana requester `/register` → share portal (http://localhost:3001) → Apple `/user` → paste the token → Banana `/register/info` with the details filled in.

## Quick checks if something fails

| Symptom | Check |
|---|---|
| Bad gateway | Containers stopped: `docker compose up -d` |
| New code not showing | Built in the wrong folder. Build in demo-setup: `docker compose build apple-web` |
| "Request is invalid or expired" | The QR lasts 15 minutes and the ticket 5 minutes. Start a new request |
| Bank greyed out in the list | That provider has no deeplink. Run `.\tunnels.ps1` again |
| Check status says "not supported" | The attestation was issued before status checks were enabled. Do a profile change or share a fresh customer |
| Tunnel 429 | Cloudflare rate limit. Wait and retry |
