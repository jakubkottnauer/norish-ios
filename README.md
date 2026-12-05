# Norish for iOS

A native SwiftUI client for [Norish](https://github.com/norish-recipes/norish), built for iOS 26's Liquid Glass.
It talks to a self-hosted Norish server over the same tRPC API the web and Expo apps use.

## What's here

- **Sign in** with email and password, with the server's OIDC provider, GitHub or Google, or with an API key.
  The welcome screen reads the server's sign-in methods (`config.authProviders`) as you type its address. Browser
  sign-ins follow the Expo app's flow: Better Auth's `/sign-in/social`, opened in an ephemeral
  `ASWebAuthenticationSession` through the Expo plugin's authorization proxy, ending on `norish:///?cookie=…`.
  Credentials live in the Keychain.
- **Live sync** over Norish's realtime WebSocket (`/trpc`, tRPC subscriptions): groceries merge event by event by
  row version; recipes, the plan and stores re-read on change; an open recipe reloads when someone edits it.
  Subscriptions resume from their cursor after a reconnect, refetch when the server reports it lagged, answer the
  server's `PING`, back off up to 30 s, and close while the app is in the background.
- **Recipes**: an adaptive grid with a zoom transition into each recipe, pull to refresh, and pagination.
- **Recipe detail**: a hero photo that extends under the toolbar, glass time/servings chips, a servings stepper that
  scales every amount, ingredients you can tick off, **Headings** (`#` lines) shown as sections in both ingredients
  and method, steps numbered through the sections, and "add ingredients to groceries".
- **Cook mode**: one step per page in large type, the screen kept awake, timers started from the durations written
  in a step, and the scaled ingredient list in a sheet.
- **Groceries**: the household list with optimistic ticking (stale versions re-read the list), swipe to delete,
  clear the basket, and a floating glass field for adding items.
- **Plan**: the next two weeks of planned recipes and notes; tonight's dinner sits in the tab bar's bottom accessory.
- **Search**: the system search tab, searching titles and ingredients on the server.

## Requirements

Xcode 27, iOS 26.1+. No third-party dependencies. The project uses folder-synchronised groups, so new files under
`Norish/` and `NorishTests/` are picked up without editing the project.

## App icon

`swift scripts/make-app-icon.swift` renders the light, dark and tinted icons from Norish's brand mark
(`scripts/assets/brand-glyph.png`, from the Expo app's `adaptive-icon.png`). The accent colour is the brand green
(`#336640` light, `#62ab74` dark).

## Developing against a local server

```bash
scripts/dev-server.sh up      # Norish (published image) + Postgres + Valkey + a mock OIDC provider, http://localhost:3000
scripts/dev-server.sh trust-sim   # trust the throwaway dev CA in the booted simulator, for OIDC sign-in
scripts/seed-recipes.py       # sample recipes (with sections), a meal plan and groceries
scripts/screenshot.sh /tmp/plan.png plan            # build, run signed in, screenshot a tab
scripts/screenshot.sh /tmp/r.png recipes "Thai Green Curry" 1   # open a recipe's cook mode
scripts/dev-server.sh down    # remove it all
```

The test account is defined in `scripts/dev-server.sh`. The mock OIDC provider signs everyone in as
`oidc-tester@norish.test` without a login form; it is served over https (with a CA in `scripts/.dev-tls`, git-ignored)
because Better Auth's Expo proxy only accepts https providers, at the Mac's LAN address so that the Norish container
and the simulator reach it under one name. `NORISH_DEV_SERVER=http://localhost:3000 NORISH_DEV_PROVIDER=1` starts that
sign-in on launch. Debug builds read `NORISH_DEV_*` environment variables
(see `Norish/App/DebugLaunch.swift`) to sign in and open a screen without taps.

## Tests

```bash
xcodebuild -project NorishIOS.xcodeproj -scheme Norish -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

`FormattingTests` cover headings and sections, amounts and units, durations and server addresses.
`ProviderSignInTests` cover reading the browser sign-in's callback. `LiveServerTests` and `RealtimeLiveTests` sign
in to the local dev server and exercise recipes, the plan, the grocery mutations, events arriving over the socket,
the server's keepalive (one test idles for 27 s) and a refused credential; they pass without doing anything when no
server answers at `localhost:3000`.

## Layout

```
Norish/App           entry point, root switch, tab shell, debug launch hooks
Norish/Core          tRPC client, Better Auth sign-in, Keychain, models, image pipeline
Norish/Features      Onboarding, Recipes (grid, detail, cook mode, search), Groceries, Plan, Settings
Norish/Resources     units.json, Norish's unit table (from packages/config/src/units.default.json)
```
