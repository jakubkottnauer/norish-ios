# Norish iOS

A native SwiftUI (Liquid Glass) client for [Norish](https://github.com/norish-recipes/norish),
the self-hosted household recipe app. It talks to a Norish server's tRPC API (superjson) and
its realtime subscriptions. The server source lives in a separate checkout at `~/git/norish`.

## Upstream baseline

The app is at parity with this upstream commit. Update it whenever a parity pass lands.

| | |
|---|---|
| Upstream repo | `~/git/norish` (`norish-recipes/norish`), branch `main` |
| Baseline commit | `5d6d12bd41d49855c1a37b7dd27080fcafd98472` (2026-12-01, "docs: privacy policy page") |
| Upstream version | `v0.27.0-beta` |

### Bringing the app up to par

1. In `~/git/norish`: `git fetch` and then
   `git log --oneline <baseline>..origin/main -- packages/trpc packages/shared/src/contracts packages/api apps/web/app`
   to see what changed server-side since the baseline.
2. Compare the procedures the server offers (`packages/trpc/src/routers/*`) with the ones the
   app calls: `grep -rhoE '"[a-z]+\.[a-zA-Z]+"' Norish Shared Share | sort -u`.
3. Check the input/output schemas of changed procedures in
   `packages/shared/src/contracts/zod/` against the app's `Encodable`/`Decodable` types in
   `Norish/Core/Networking/NorishAPI.swift` and `Norish/Core/Models/`. A changed schema can
   break decoding even when no feature is missing.
4. Implement, verify in the simulator, commit, then update the baseline above and the
   coverage list below in the same commit.

### Coverage

Covered: recipes (browse by category, favorites, filters, search, detail, import from URL, the Share
extension (a web page, or photos of a recipe), pasted text, and photos picked or taken with the camera (photos when the server's AI is on), unit conversion, notes, share links, ratings, timers, cook mode, editing (details, times, ingredients, steps, notes), nutrition per serving, cookbooks: browse, create, rename, delete, file recipes), meal plan
(read, add, move, remove, notes), groceries (list, add, edit, tick, tick all, delete, by store, repeating items, Reminders sync, adding a recipe with its pantry lines left off), pantry (keep, remove,
suggestions from recipes, put on the list), household (members, join code, join, start, leave, remove,
make admin), sign-in
(password, API key, OIDC/OAuth providers).

iPad and the open iPhone Duo: a sidebar (Cookbooks and Pantry are sidebar-only tabs), a two-column recipe page
and cook mode from 640 points wide (the open Duo's inner screen is 669), the plan's days in columns, and lists kept to a readable width
(`readableWidth()`). Layouts follow the width they are given, not the device.

iOS-only, with no web counterpart: cook timers as Live Activities (Lock Screen, Dynamic Island),
widgets (today's meals, groceries to buy), App Shortcuts / Siri (add to groceries, today's meals,
open a recipe, the groceries or the plan), recipes in Spotlight, `norish://` links (`recipe/<id>`,
`groceries`, `plan`), and Reminders sync in the background (`BGAppRefreshTask`).

Not yet covered: managing stores (create, rename, reorder); correcting an ingredient's nutrition; catalogue search when adding to the pantry; ticking groceries off in the widget. Update
this list as features land.

Deliberately left to the web: admin settings, the ingredient catalogue, CalDAV setup.

## Working here

- Build: `xcodebuild -project NorishIOS.xcodeproj -scheme Norish -destination "platform=iOS Simulator,name=iPhone 18 Pro" -derivedDataPath build/dd build`
- Tests: the same with `test` instead of `build`. The test run shuts the simulator down;
  `SKIP_BUILD=1 scripts/screenshot.sh <out.png> [tab] [recipe name]` boots, reinstalls signed in
  and launches it again.
- iPad: `DEVICE="iPad Pro 13-inch (M5)" scripts/screenshot.sh …` (also `iPad mini (A17 Pro)`, the narrowest
  two-column width). The iPhone Duo simulator needs the iOS 27.1 runtime.
- Debug launch: `SIMCTL_CHILD_NORISH_DEV_TAB` (recipes, groceries, plan, search, and on iPad cookbooks, pantry),
  `SIMCTL_CHILD_NORISH_DEV_RECIPE` (a recipe name) and `SIMCTL_CHILD_NORISH_DEV_TIMER` (minutes:
  starts a cook timer, so its Live Activity shows) with `xcrun simctl launch`.
- Targets: `Norish` (the app), `NorishShare` (Share extension, `Share/`), `NorishWidgets` (widgets
  and the timer's Live Activity, `Widgets/`). `Shared/` is in all three, `Activity/` in the app
  and the widgets. The extensions read the sign-in from the shared Keychain group.
- Dev server: a local Norish at `http://localhost:3000`.
- Git: `origin` is github.com/jakubkottnauer/norish-ios (public); push `main` only when asked. The signing team lives in the gitignored
  `Config/Local.xcconfig` (included by `Config/Signing.xcconfig`, the project's base config): never set
  `DEVELOPMENT_TEAM` in `project.pbxproj`, and never commit `NorishIOS.xcodeproj/xcshareddata/`.
