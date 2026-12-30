# Demo scenarios

Requesters: **Mango Insurance**, **Banana Bank**. Providers: **Apple Bank**, **Banana Bank**.
Use the https URLs printed by `.\tunnels.ps1`.

## Scenario 1 · Web → App (laptop + phone)

1. **Laptop:** open Mango, then tap **Verify with another bank**. A QR code appears.
2. **Phone:** open Apple, then tap **Scan QR code**, pick a customer and scan the QR.
3. **Phone:** **Approve and share**.
4. **Laptop:** shows the details. Tap **Create account**, and you see **Account created**.

## Scenario 2 · App → App (one phone)

1. **Phone:** open Mango, tap **Verify with another bank**, then tap **Apple Bank**.
2. **Apple Bank** opens with the request. Tap **Approve and share**.
3. The browser returns to Mango with the details. Tap **Create account**.

## Scenario 3 · Profile change (after Scenario 1)

1. **Laptop:** tap **Check status**. It shows **Up to date**.
2. **Phone:** tap **Simulate profile change**. It shows **Invalidated**.
3. **Laptop:** tap **Check again**. It shows **Out of date**.
4. **Laptop:** tap **Verify again** and repeat Scenario 1. You see the updated details, then **Update details**.
5. **Start over** resets the demo.
