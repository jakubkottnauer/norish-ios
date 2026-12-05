# Norish for iOS

A native iPhone app for [Norish](https://github.com/norish-recipes/norish), the self-hosted, household-first
recipe app for planning meals, sharing groceries and cooking together.

Norish runs on your own server. This app is a client for it, written in SwiftUI for iOS 26 and its Liquid Glass
design, and it uses the same API as Norish's web app.

> [!NOTE]
> **Not on the App Store yet.** For now you build it with Xcode and run it on your own iPhone (see
> [Building it](#building-it)). It is an independent project, not an official Norish app.

<p align="center">
  <img src="docs/screenshots/recipe.png" width="280" alt="A recipe with its servings stepper and ingredients">
  &nbsp;&nbsp;
  <img src="docs/screenshots/groceries.png" width="280" alt="The household grocery list">
</p>
<p align="center">
  <img src="docs/screenshots/ipad-recipe.png" width="600" alt="On iPad, a recipe's ingredients sit beside its method">
</p>

## Why a native app

- **It feels like an iPhone app**, because it is one: the system tab bar, a search tab, sheets, swipe actions,
  haptics, Dynamic Type and VoiceOver labels, light and dark mode.
- **It uses what only iOS can do**: widgets, Live Activities for cook timers, Siri and Shortcuts, Spotlight, the
  share sheet, and two-way sync with a Reminders list.
- **Live, for the whole household.** Changes arrive over Norish's realtime connection as they happen. A grocery
  ticked off by someone at the shop disappears from your list straight away.
- **No telemetry.** There are no analytics, no crash reporters, no ads and no third-party dependencies at all.
  The app talks to your Norish server and nothing else, apart from fetching YouTube thumbnails for recipes that
  link a video. Your sign-in is stored in the iOS Keychain.
- **Made for iPad too**, and for the open iPhone Duo. On a big screen it uses the space: a sidebar with your
  cookbooks and pantry, recipes laid out like a cookbook spread with the ingredients beside the method, cook mode
  with the ingredients always in view, and the week's plan in columns you can drag meals between.
- **Sign in the way your server does**, including single sign-on (see below).

## Features

**Sign-in**
- **OIDC single sign-on** with your server's identity provider (Authentik, Authelia, Keycloak, Pocket ID and the
  like), as well as GitHub and Google if the server offers them. The app reads which methods the server supports
  as you type its address.
- Email and password, or an API key.
- Works with servers on your home network over plain http, and with servers under a sub-path.

**Recipes**
- Browse by category, favourites and cookbooks; filter and search titles and ingredients.
- Scale servings, convert between metric and US units, tick off ingredients, rate, and keep notes.
- **Cook mode**: one step at a time in large type, the screen kept awake, and timers started from the times
  written in the steps. Running timers count down on the Lock Screen and in the Dynamic Island.
- Nutrition per serving, worked out by your server.
- Edit a recipe's details, times, ingredients, steps and notes.
- Share a recipe with anyone as a link.

**Import**
- From a web page, from pasted text, or from photos of a cookbook page or a handwritten card, taken with the
  camera or picked from your library. Photos and plain text need your server's AI features to be turned on.
- From any app's share sheet: share a page from Safari, or photos from Photos, to Norish.

**Groceries and pantry**
- The household's shared list: add, edit, tick off, group by store, repeat items on a schedule.
- Add a recipe's ingredients in one go, leaving off what you keep in the pantry.
- **Reminders sync**: keep the list and a Reminders list the same in both directions, even in the background.
  Add an item with Siri or on your Apple Watch through Reminders, and it lands in Norish.

**Meal plan**
- Plan breakfast, lunch, dinner and snacks; move meals between days, add notes. Tonight's dinner sits just above
  the tab bar.

**Household**
- See members, hand out a join code, join or start a household, leave, and manage members as an admin.

**Around the system**
- Widgets for today's meals and the groceries still to buy, on the Home Screen and the Lock Screen.
- Siri and Shortcuts: "Add to my groceries in Norish", "What's for dinner in Norish", "Open Thai Green Curry in
  Norish".
- Recipes show up in Spotlight search.

Some things stay in Norish's web app: admin settings, the ingredient catalogue and CalDAV setup.

## Building it

You need a Mac with Xcode 27, an iPhone or iPad on iOS 26.1 or later, and a running
[Norish server](https://github.com/norish-recipes/norish) (v0.27 or later).

1. Clone this repository and open `NorishIOS.xcodeproj`.
2. Put your Apple developer team ID in a local config file, which git ignores:
   `cp Config/Local.xcconfig.example Config/Local.xcconfig` and edit it. Every target signs with it; leave the
   targets' own Team setting in Xcode empty. If Xcode says a bundle identifier is taken, change `dev.norish.ios`
   to something of your own in all three targets, and the Keychain group to match.
3. Pick your iPhone and run. On first launch, enter your server's address and sign in.

OIDC, GitHub and Google sign-in need no extra server setup: Norish already trusts the `norish://` callback that
its own mobile app uses.

---

## Development

The rest of this file is for working on the app. Requirements: Xcode 27, iOS 26.1+, no third-party dependencies.
The project uses folder-synchronised groups, so new files are picked up without editing the project.

### App icon

`swift scripts/make-app-icon.swift` renders the light, dark and tinted icons from Norish's brand mark
(`scripts/assets/brand-glyph.png`, from the Expo app's `adaptive-icon.png`). The accent colour is the brand green
(`#336640` light, `#62ab74` dark).

### Developing against a local server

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

### Tests

```bash
xcodebuild -project NorishIOS.xcodeproj -scheme Norish -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

`FormattingTests` cover headings and sections, amounts and units, durations and server addresses; other suites
cover the pantry, recipe editing, links, and photo resizing.
`ProviderSignInTests` cover reading the browser sign-in's callback. `LiveServerTests` and `RealtimeLiveTests` sign
in to the local dev server and exercise recipes, the plan, the grocery mutations, events arriving over the socket,
the server's keepalive (one test idles for 27 s) and a refused credential; they pass without doing anything when no
server answers at `localhost:3000`.

### Releasing to TestFlight

1. Raise the build number (`CURRENT_PROJECT_VERSION`, the same in all three targets) for every upload, and
   `MARKETING_VERSION` for a new version.
2. In Xcode choose **Any iOS Device**, then **Product › Archive**. In the Organizer, **Distribute App ›
   App Store Connect › Upload**.

The app declares its export compliance (`ITSAppUsesNonExemptEncryption = NO`: it only uses HTTPS) and ships a
privacy manifest (`Norish/PrivacyInfo.xcprivacy`: no tracking, no data collected, `UserDefaults` for its own
settings). In App Store Connect's privacy questions, the answer is "Data Not Collected": everything the app sends
goes to the user's own server.

### Layout

```
Norish/App           entry point, root switch, tab shell, debug launch hooks
Norish/Core          tRPC client, Better Auth sign-in, models, image pipeline
Norish/Features      Onboarding, Recipes, Import, Cookbooks, Groceries, Plan, Settings, System (links, Shortcuts, Spotlight)
Share/               the Share extension (web pages and photos)
Widgets/             the widgets and the cook timer's Live Activity
Activity/            what the app and the widgets share about a running timer
Shared/              in every target: the tRPC client, sign-in storage, import API, ingredient formatting,
                     units.json (Norish's unit table, from packages/config/src/units.default.json)
```
