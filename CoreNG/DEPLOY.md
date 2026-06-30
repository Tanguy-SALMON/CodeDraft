# CodeDraft (CoreNG) — Build, Sign & Ship

Everything needed to go from source to a runnable, signed, notarizable `CodeDraft.app`.
The CoreNG editor is a SwiftPM package at `Editor/`; `build.sh` wraps it into a real macOS app.

---

## TL;DR

```bash
cd CoreNG
make run        # fastest inner loop — swift run TextCore, no bundle
make app        # build CodeDraft.app (release), sign, launch
make install    # same, but copy into /Applications and launch there
```

No Apple account is needed for local development — the script **ad-hoc signs** automatically when no
Developer ID is present. With a Developer ID in your keychain, it uses it automatically.

---

## Daily development

| Command | What it does |
|---|---|
| `make run` | `swift run TextCore` — no `.app`, no signing. Fastest. |
| `make debug` | Debug `.app`, signed, launched. Faster compile than release. |
| `make app` | Release `.app`, signed, launched. |
| `make test` | Whole-package `swift test`. |
| `make features` | Just the ported-feature tests (`FeaturesTests`). |
| `make clean` | Remove `.build/`, `CodeDraft.app`, zips. |

`build.sh` flags (what the Makefile calls underneath):

```
./build.sh                      release .app, auto-sign, launch
./build.sh --debug              debug build
./build.sh --run                swift run only (no bundle)
./build.sh --no-launch          build but don't open
./build.sh --install            also copy to /Applications
./build.sh --zip                also produce CodeDraft.zip
./build.sh --adhoc              force ad-hoc signing
./build.sh --sign "Developer ID Application: NAME (TEAMID)"   explicit identity
./build.sh --release --notarize Developer-ID sign + notarize + staple
```

Output: `CoreNG/CodeDraft.app`.

---

## Certification (Apple code signing) — made easy

`build.sh` picks the signing identity automatically:

1. `--adhoc` flag, or `CODESIGN_IDENTITY=-` → **ad-hoc** (`codesign -s -`). No account, local only.
2. `--sign "<identity>"` or `CODESIGN_IDENTITY="<identity>"` → that exact identity.
3. **Auto (default):** the first `Developer ID Application: …` identity in your keychain, else ad-hoc.

This machine already has **`Developer ID Application: Tanguy SALMON (BXH6425K7L)`**, so `make app`
produces a Developer-ID-signed, hardened-runtime build with no extra setup.

- **App Sandbox is intentionally OFF** (`Resources/CodeDraft.entitlements`) — CodeDraft spawns the
  `claude` CLI and runner/terminal subprocesses, which a sandbox would block.
- Developer-ID builds get the **hardened runtime** (`--options runtime --timestamp`) automatically,
  which is what notarization requires. Ad-hoc builds skip it (not needed locally).

### One-time: notarization credentials

Create an **app-specific password** at <https://appleid.apple.com> (Sign-In & Security → App-Specific
Passwords), then store it once in the keychain:

```bash
xcrun notarytool store-credentials codedraft-notary \
  --apple-id "<your-apple-id-email>" \
  --team-id  BXH6425K7L \
  --password "<app-specific-password>"
```

(Override the profile name with `NOTARY_PROFILE=<name>` if you prefer.)

### Ship a notarized build

```bash
make notarize          # = ./build.sh --release --notarize
# → signs with Developer ID, submits to Apple, waits, staples the ticket onto CodeDraft.app
```

Then distribute `CodeDraft.app` (or `make zip` for `CodeDraft.zip`). A stapled app launches on any Mac
with no Gatekeeper warning.

---

## Versioning

- `CFBundleShortVersionString` ← latest git tag (e.g. `v0.3.0` → `0.3.0`), default `0.1.0`.
- `CFBundleVersion` ← `git rev-list --count HEAD` (monotonic build number).

Tag a release to bump the user-facing version:

```bash
git tag v0.3.0 && make notarize
```

---

## Files

| File | Role |
|---|---|
| `build.sh` | Build → bundle → sign → (notarize/install) → launch. |
| `Makefile` | Friendly shortcuts over `build.sh`. |
| `Resources/Info.plist.in` | Bundle Info.plist template (`@VERSION@`/`@BUILD@`/`@MIN_OS@` substituted at build). |
| `Resources/CodeDraft.entitlements` | Sandbox-off + hardened-runtime exceptions for the helper subprocesses. |
| `Editor/` | The CoreNG SwiftPM package (the editor itself). |

App icon is generated from `../app-icon.png` at build time (the website logo — see the project memory
"app-icon-from-website-logo"); no committed `.icns`.

---

## Troubleshooting

- **"BUILD FAILED — ': error:' found"** — the script greps the raw compiler output, which `swift build`'s
  exit code can hide. Read the log above the failure line.
- **Notarization rejected** — run `xcrun notarytool log <submission-id> --keychain-profile codedraft-notary`
  for the per-issue detail (usually a missing hardened-runtime flag or an unsigned nested binary).
- **"app is damaged" on another Mac** — the build wasn't notarized/stapled; run `make notarize`.
- **`claude` chat or a runner does nothing** — confirm the build is **not** sandboxed (it isn't by
  default) and that `claude` resolves on your `$PATH` (`$SHELL -ilc 'command -v claude'`).
