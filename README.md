# Norish for iOS

A native SwiftUI client for [Norish](https://github.com/norish-recipes/norish), built for iOS 26's Liquid Glass.
It talks to a self-hosted Norish server over the same tRPC API the web and Expo apps use.

## What's here

- **Sign in** with email and password (Better Auth session cookie), or with an API key for servers that only offer
  OIDC/GitHub/Google. Credentials live in the Keychain; the server address is checked against `/api/v1/health` first.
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

## Developing against a local server

```bash
scripts/dev-server.sh up      # Norish (published image) + Postgres + Valkey on Docker, http://localhost:3000
scripts/seed-recipes.py       # sample recipes (with sections), a meal plan and groceries
scripts/screenshot.sh /tmp/plan.png plan            # build, run signed in, screenshot a tab
scripts/screenshot.sh /tmp/r.png recipes "Thai Green Curry" 1   # open a recipe's cook mode
scripts/dev-server.sh down    # remove it all
```

The test account is defined in `scripts/dev-server.sh`. Debug builds read `NORISH_DEV_*` environment variables
(see `Norish/App/DebugLaunch.swift`) to sign in and open a screen without taps.

## Tests

```bash
xcodebuild -project NorishIOS.xcodeproj -scheme Norish -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

`FormattingTests` cover headings and sections, amounts and units, durations and server addresses.
`LiveServerTests` sign in to the local dev server and exercise recipes, the plan and the grocery mutations; they
pass without doing anything when no server answers at `localhost:3000`.

## Layout

```
Norish/App           entry point, root switch, tab shell, debug launch hooks
Norish/Core          tRPC client, Better Auth sign-in, Keychain, models, image pipeline
Norish/Features      Onboarding, Recipes (grid, detail, cook mode, search), Groceries, Plan, Settings
Norish/Resources     units.json, Norish's unit table (from packages/config/src/units.default.json)
```
