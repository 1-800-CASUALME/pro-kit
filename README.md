# ProKit

One small Swift package that gives a free, MIT-licensed Mac app a paid Pro tier through
[Polar](https://polar.sh) licence keys. Used by Ties, Cue, Twin and Ghostty Opacity.

- The app is free. A Polar licence key unlocks Pro on up to 3 Macs per key.
- Local Pro features run on an honour system. People who build from source get them.
- Anything that costs money (hosted AI, credits, a sync relay) is checked on your server.
- Offline, a one-time licence never locks anyone out, and a subscription keeps working for
  14 days without a check.

Swift 6 with strict concurrency, macOS 13 or later, no dependencies, no resource bundle.

## What's inside

| Type | Job |
|---|---|
| `ProConfig` | Per-app settings: organization id and slug, benefits with their product ids and plan, checkout URL, app name, `sandbox` switch. Nothing secret. |
| `Pro` | `ObservableObject` for SwiftUI: `isActive`, `plan`, `benefits`, `expiresAt`, `renewsAt`, `status`, `has(_:)`, and `activate(key:)`, `refresh()`, `restore()`, `deactivate()`, `startChecking()`. |
| `ProActivationView` | The one screen: status in one sentence, a key field, Buy, Restore, Deactivate this Mac. English and Arabic, light and dark. |
| `PolarLicenseClient` | `POST /v1/customer-portal/license-keys/activate`, `validate`, `deactivate`. No token. |
| `KeychainLicenseStore` | Key, activation id and the last good validation in the Keychain, plus a per-install id. |
| `Entitlement` | The offline rules as a pure function, so they are easy to test. |

## Use it

```swift
import ProKit
import SwiftUI

extension ProConfig {
    static let ties = ProConfig(
        appName: "Ties",
        organizationID: "00000000-0000-0000-0000-000000000000",  // Polar: Settings, Identifiers
        organizationSlug: "sanada-labs",                           // for the portal link behind Restore
        benefits: [
            ProBenefit(id: "<ties licence-key benefit id>", plan: .oneTime,
                       unlocks: ["drafts", "smart-lists"], productIDs: ["<ties product>", "<bundle product>"]),
        ],
        checkoutURL: URL(string: "<checkout link for the Ties product>")!,
        sandbox: true,                       // sandbox ids first; production ids when you flip it
        officialTeamID: "<your Apple team id>" // builds not signed by it count as source builds
    )
}

@main struct TiesApp: App {
    @StateObject private var pro = Pro(config: .ties)
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(pro).task { pro.startChecking() } }
        Settings { ProActivationView(pro: pro) }
    }
}

// Anywhere:
if pro.has("drafts") { DraftButton() }
```

`startChecking()` checks the key at launch and then hourly, asking Polar at most once a day.
`pro.has(_:)` is for local features. For hosted ones, send `pro.licenseKey` and
`pro.activationID` to your server and let it decide (below).

Set `\.locale` and `\.layoutDirection` at the root when the app has its own language setting;
the screen follows them, not the device language.

## Per app

Add the package once it is public (see the note at the end), then put the screen where the
app keeps its settings. Each app needs its own `ProConfig` with its own benefit id.

**Ties** (XcodeGen, macOS 15)
1. In `project.yml` add `ProKit: { url: https://github.com/1-800-CASUALME/pro-kit, from: 0.1.0 }` under `packages`, and `- package: ProKit` to the Ties target.
2. Add `ProConfig.ties` with `unlocks` for the local AI features (drafts, smart lists, more sources).
3. Hold one `Pro` in the app and show `ProActivationView` as a Settings tab.
4. Gate local features with `pro.has(...)`. Hosted contact research (credits) goes through your server with `pro.licenseKey`.
5. `make build` regenerates the project with XcodeGen and builds as usual.

**Cue** (XcodeGen, macOS 26, Swift 5 mode is fine: the package builds in its own mode)
1. In `app/project.yml` add the same `ProKit` package entry and `- package: ProKit` to the Cue target only (not the Safari extension).
2. Add `ProConfig.cue` with a one-time benefit (`multi-video`, `history`, `export`) and, once it exists, a subscription benefit for Cue Cloud with `unlocks: ["cloud"]`.
3. Show `ProActivationView` from the menu bar menu or Settings.
4. Cue Cloud requests carry `pro.licenseKey` and `pro.activationID`; the server checks them before calling Claude.
5. Bring-your-own-key and the local Claude CLI stay free. `app/build.sh` regenerates the project.

**Twin** (SwiftPM in `mac/`, macOS 15)
1. In `mac/Package.swift` add `.package(url: "https://github.com/1-800-CASUALME/pro-kit", from: "0.1.0")` and `.product(name: "ProKit", package: "pro-kit")` to the Twin target.
2. Add `ProConfig.twin` with `unlocks: ["machines", "schedule", "conflicts"]`.
3. Show `ProActivationView` in Twin's settings screen.
4. Gate the third Mac, scheduled sync and the conflict view with `pro.has(...)`; basic two-machine sync stays free.
5. `mac/build.sh` needs no change.

**Ghostty Opacity** (one `main.swift` built with `swiftc`, macOS 13)
1. No package manager needed: ProKit has no resource bundle. Add it as a git submodule at `vendor/pro-kit` and compile it in: `swiftc -O -parse-as-library main.swift vendor/pro-kit/Sources/ProKit/*.swift -o ...` in `build.sh`.
2. Don't write `import ProKit` (it is the same module), or wrap it in `#if canImport(ProKit)`.
3. Add `ProConfig.ghosttyOpacity` with `productName: "Ghostty Opacity Supporter"` and a benefit with empty `unlocks`: the key unlocks nothing and the screen says thanks.
4. Open `ProActivationView` in a small window from the menu bar item.
5. Price it as a supporter licence; nothing is gated.

## The honour system

Every Pro check that runs on the Mac lives in MIT code. Anyone can delete it, so ProKit doesn't
pretend otherwise. Instead it makes source builds a first-class case:

- Set `officialTeamID` to the Apple team id that signs your releases. A build signed by anyone
  else (ad-hoc, self-signed, unsigned) is a source build: `pro.isSourceBuild` is `true`,
  `pro.has(_:)` returns `true` for every local feature, and the screen says "Built from
  source, so everything is on." with Buy still there for people who want to pay.
- With `officialTeamID` left `nil`, nothing counts as a source build; people who build from
  source can still flip the check in code, and that's fine.
- `pro.isActive` stays `false` without a real key, and `pro.licenseKey` is `nil`, so hosted
  features don't come for free.
- Your own dev builds are source builds too. Pass `sourceBuild: false` to `Pro(...)` to test
  the locked state.

Suggested README line for each app: *Building from source? You get Pro. If it helps you, buy a
licence.*

## Offline rules

| Plan | Online | Offline |
|---|---|---|
| One-time | Polar's answer decides: a refund, revoke or disable turns Pro off | Never locks out after the first activation |
| Subscription | Polar revokes the key when the subscription ends | Works for 14 days after the last good check, then pauses until a check succeeds. If Polar already said the subscription ends on a date, Pro ends on that date |

- ProKit asks Polar once a day, and an hour after a failed attempt.
- Only Polar's own `404 ResourceNotFound` (validate) turns Pro off. Network errors, timeouts,
  5xx, 429, unreadable responses and a `404` without Polar's error body (an unknown API
  version answers that way) count as offline. Nobody is locked out by an outage.
- After a `404` the key stays in the Keychain and Restore activates this Mac again. That
  covers a customer removing this Mac in Polar's portal.
- Activation validates the key first, which uses no slot, so an unknown key or another app's
  key is refused before it takes one. Pasting the key already on this Mac checks it instead
  of activating again.
- If the Keychain can't be read (locked, or a prompt was refused), ProKit writes nothing and
  activates nothing until a read succeeds, so a stored key is never overwritten.
- Background checks run on their own task and never lock the screen; only what the user
  asked for sets `isWorking`.
- Paused or ended Pro never touches the user's data; it only switches Pro features off.

## Checking a key on your server

Hosted features run on your server, which holds the Polar access token (scope
`license_keys:write`) and your Claude key. The app sends the key with each request.

```ts
// Check a Pro key before spending money. The app sends pro.licenseKey and pro.activationID.
const POLAR_API = process.env.POLAR_SANDBOX === "1" ? "https://sandbox-api.polar.sh" : "https://api.polar.sh";

export async function checkProKey(key: string, activationId: string | null, benefitId: string, spend = 0) {
  const res = await fetch(`${POLAR_API}/v1/license-keys/validate`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${process.env.POLAR_ACCESS_TOKEN}`, // server only, never in the app
      "Content-Type": "application/json",
      "Polar-Version": "2026-10", // servers pin; move to 2027-01 in January
    },
    body: JSON.stringify({
      key,
      organization_id: process.env.POLAR_ORGANIZATION_ID,
      benefit_id: benefitId, // a Ties key can't pay for Cue Cloud
      ...(activationId ? { activation_id: activationId } : {}),
      ...(spend > 0 ? { increment_usage: spend } : {}), // only with Limit Usage on the benefit
    }),
  });
  if (res.ok) return { ok: true as const, customerId: (await res.json()).customer_id as string };
  if (res.status === 404) return { ok: false as const, reason: "invalid" };
  if (res.status === 400) return { ok: false as const, reason: "out_of_credits" };
  throw new Error(`Polar answered ${res.status}`); // fail closed: no yes, no AI call
}

// In the route, before calling Claude:
const check = await checkProKey(req.headers.get("x-pro-key") ?? "", req.headers.get("x-pro-activation"),
                                process.env.CUE_CLOUD_BENEFIT_ID!, 1);
if (!check.ok) return Response.json({ error: check.reason }, { status: 402 });
```

Cache a yes for a few minutes per key if requests come often. For monthly caps on hosted AI,
use a Polar meter with credits and refuse at zero yourself; Polar doesn't stop usage for you.

## Polar setup, sandbox first

1. At [sandbox.polar.sh](https://sandbox.polar.sh/start) create an account and an
   organization. Copy its id (Settings, Identifiers) and its slug.
2. Catalog, Benefits: one **License Keys** benefit per app. Prefix (TIES, CUE, TWIN, GHOP),
   **Limit Activations 3**, **Enable user to deactivate instances via Polar** on, Expires off,
   Limit Usage off.
3. Catalog, Products: one product per app with a one-time price, carrying that app's benefit.
   A bundle product carries all four benefits.
4. Catalog, Checkout Links: one per product. Its URL is `checkoutURL`.
5. Put the ids in each app's `ProConfig` with `sandbox: true`, buy with card
   `4242 4242 4242 4242`, copy the key from the customer portal, and activate.
6. Repeat in production (the ids differ), then set `sandbox: false`.

## Design notes

- **No API version pinned in the app.** Polar retires each API version about nine months after
  it ships, and a removed version answers `404`. A pinned desktop app would stop validating
  when that happens. ProKit sends no `Polar-Version` (Polar's Current), decodes only the
  fields it needs, all optional except `id` and `benefit_id`, and reads 2027-01's
  `subscription` and `order` fields when they appear. `ProConfig.apiVersion` pins it if you
  ever need to. Servers should pin.
- **Plan.** API 2027-01 says whether a subscription or an order granted the key. Until then
  the plan comes from `ProBenefit.plan`.
- **Device label.** The Mac's name plus six characters of a per-install id, for example
  `Asim's MacBook Pro (3F2A9C)`. The full id, app, app version and macOS version go in `meta`.
- **Keychain.** The data protection Keychain when the build is signed with a team and a
  Keychain entitlement (no prompts), otherwise the login Keychain, which works for ad-hoc and
  self-signed builds. An ad-hoc signature changes with every build, so the login Keychain may
  ask once after an update; a stable signing identity (Developer ID, or a persistent
  self-signed certificate as Ghostty Opacity's `build.sh` makes) avoids that. Items move over
  by themselves when a build gains the entitlement.

## Tests

```sh
swift test                                                   # mocked HTTP and clock
PROKIT_KEYCHAIN_TESTS=1 swift test --filter Keychain         # real login Keychain, cleans up
PROKIT_SNAPSHOTS=/tmp/prokit swift test --filter Snapshot    # PNGs of every state, en/ar, light/dark
```

Snapshots are offscreen bitmaps: they show layout, wording and direction but not the glass,
which the window server draws. Check that in a running app.

## Before an app depends on this

The apps are public and MIT. If this repo stays private, nobody can build them from source.
Make it public (it carries the MIT licence) before the first app adds it.
