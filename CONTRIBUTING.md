# Contributing to Wex

A short reproduction, a clearer setup step or a focused fix all help.

## Report a problem or suggest a change

Check [Support](SUPPORT.md) and search [open and closed issues](https://github.com/getwex/wex/issues?q=is%3Aissue). If you find a match, add any new steps or version details there. Otherwise [choose a form](https://github.com/getwex/wex/issues/new/choose). For a feature, describe one task and where you get stuck.

For text rendering or input bugs, mention whether the same example fails in unmodified [Ghostty](https://github.com/ghostty-org/ghostty). [Report security problems privately](SECURITY.md).

## Send a change

Discuss large changes first so the maintainer can confirm the scope. Fork the repository, branch from main and keep each pull request to one change. Explain how to see the difference, include [relevant test results](#test) and crop any UI captures to remove private data. Follow the [code of conduct](CODE_OF_CONDUCT.md).

## Develop Wex

How to build, test and debug Wex.

### Build from source

To build Wex from this repo instead of downloading it:

```sh
git clone https://github.com/getwex/wex.git
cd wex
macos/setup.sh
```

`setup.sh` installs the prerequisites below (except Nushell, which only `macos/build.nu` needs), then builds Wex into `/Applications`. A copy built this way never checks for updates. To update it, `git pull`, run `macos/install.sh --stable` (plain `macos/install.sh` builds Wex Beta; see [Stable and beta](#stable-and-beta)), then choose **Restart to Update** in Wex's menu bar. Don't Quit Wex to update: quitting ends every terminal session.

### Prerequisites

- macOS with **Xcode 26** (macOS 26 SDK and iOS SDK). You can run Xcode 26
  on macOS 15.
- The Metal Toolchain: `xcodebuild -downloadComponent MetalToolchain`
- **Zig 0.15.2** and **Nushell**: `brew install zig@0.15 nushell`. Homebrew
  doesn't link `zig@0.15`, so put it on your `PATH`:
  `export PATH="$(brew --prefix zig@0.15)/bin:$PATH"`
- tmux, for the phone features: `brew install tmux`

If the build picks up the wrong Xcode:

```sh
sudo xcode-select --switch /Applications/Xcode.app
```

### Build

Wex has two halves: the terminal engine (Zig, in `src/`), built into
`macos/GhosttyKit.xcframework`, and the apps (Swift, in `macos/`).

1. Build the engine. Do this first, and again whenever code outside
   `macos/` changes:

   ```sh
   macos/engine.sh
   ```

2. Build the Mac app with `macos/build.nu`, not `zig build`:

   ```sh
   macos/build.nu                              # Debug build of the Lostty scheme
   macos/build.nu --configuration Release
   macos/build.nu --action clean
   ```

   Flags: `--scheme` (`Lostty`, `Lostty-iOS`, `DockTilePlugin`),
   `--configuration` (`Debug`, `Release`, `ReleaseLocal`) and `--action`
   (any `xcodebuild` action). The app lands in
   `macos/build/<configuration>/Wex.app`.

3. Build the iPhone app in Xcode: open `macos/Lostty.xcodeproj`, pick the
   `Lostty-iOS` scheme and a simulator or your phone, and run.

To build a release copy and install it as `/Applications/Wex.app`:

```sh
macos/install.sh            # Wex Beta, as people download it
macos/install.sh --stable   # Wex without its beta features (see Stable and beta)
```

### Test

| What                    | Command                               |
| ----------------------- | ------------------------------------- |
| Zig (engine and CLI)    | `zig build test -Dtest-filter=<name>` |
| Mac app (`LosttyTests`) | `macos/build.nu --action test`        |
| One Mac test suite      | `macos/skins-test.sh <SuiteName>`     |
| Phone's shared package  | `cd macos/LosttyRemote && swift test` |

The full Zig suite is slow, so prefer `-Dtest-filter`. Add
`-Demit-macos-app=false` to skip building the app bundle.
`macos/skins-test.sh` writes its full log to `macos/build/last-test.log`.

### Format

- Zig: `zig fmt .`
- Swift: `swiftlint lint --strict --fix` (if you have
  [SwiftLint](https://github.com/realm/SwiftLint) installed)
- Everything else: `prettier -w .`

### Repo layout

| Path                  | What's there                                                      |
| --------------------- | ----------------------------------------------------------------- |
| `src/`                | Ghostty's terminal engine, plus Wex's CLI additions in `src/cli/` |
| `macos/`              | The Wex Mac and iPhone apps (`macos/Lostty.xcodeproj`)            |
| `macos/LosttyRemote/` | Swift package the phone uses for SSH and tmux                     |
| `docs/`               | Wex docs; `docs/skins/` has the example skins config              |

Wex still merges from upstream Ghostty, so code for other platforms
(`src/apprt/gtk`, `flatpak/`, `snap/` and so on) stays even though Wex is
Mac-only. Leave it in place. Ghostty's project tooling that the build never
uses (Nix, Doxygen, examples) was removed. See [UPGRADING.md](UPGRADING.md)
for merging a new Ghostty release.

### Logging

Debug builds log to `stderr`. On macOS, logs also go to the unified log.
To watch them live:

```sh
log stream --level debug --process wex
```

The `GHOSTTY_LOG` environment variable picks where logs go: `stderr`,
`macos` (the unified log), or both separated by a comma. Prefix one with
`no-` to turn it off, or use `true` / `false` for all or none. For example,
`GHOSTTY_LOG=stderr,no-macos`.

### Debugging tips

- Run the Debug app straight from the terminal to see `stderr`:
  `macos/build/Debug/Wex.app/Contents/MacOS/wex`
- Don't launch a dev build from inside another Wex or Ghostty pane with
  `open`: it inherits that app's `GHOSTTY_RESOURCES_DIR`, and the `skins`
  shell function breaks in every new pane.
- For memory leaks (Zig can't see leaks in the engine's C libraries), run
  the Debug app under Instruments' Leaks template.

### Stable and beta

Wex comes in two builds of the same `main`:

- **Wex Beta**: the build people download today, with everything the README shows.
- **Wex**, stable: the same without the features still marked beta, which today are Branches and the canvas. Nothing is released from it until the canvas is.

Both are `/Applications/Wex.app` with the same settings, terminals and phone pairing, so a Mac has one or the other. The beta says "Wex Beta" and has a BETA band on its icon. Each follows its own update feed; to switch, download the other one.

- `macos/install.sh` builds the beta; `macos/install.sh --stable` builds stable. `macos/setup.sh` installs stable.
- Debug builds from Xcode are the beta.
- To keep a feature in the beta, check `LosttyChannel.current` (add a named check like `hasBranches`) and make sure stable does none of its work.
- `macos/make-beta-icon.swift` remakes the beta icon after the icon changes.

### Editions

Wex Beta also comes in editions. **Core** is `main`: the owner's own Wex. Each other edition is Core with one agent harness integrated, built from its own branch, `edition/<name>`. Editions stay local; only `main` is pushed, and releases are built from `main`, so what people download is never one of these.

- The full edition, code name `orca`, is in `main` and has no branch: `macos/install.sh` builds it by default (`--edition core` for plain Wex), and beta releases are built from it. Stable is Core.
- Start an edition from main: `git branch edition/<name> main`. Build it from that branch, or from a worktree branched from it, with `macos/install.sh` (the name comes from the branch) or `macos/install.sh --edition <name>`.
- A build carries its edition in its Info.plist (`LosttyEdition`, read by `LosttyEdition.current`). The Edition menu calls `orca` "Full": it's a code name, kept for the folders and saved data.
- `install.sh` keeps every beta edition it installs in `~/Library/Application Support/Wex/Editions/<name>.app`. The first install that uses this keeps the Core build it replaces there too. Once the library holds more than one edition, the menu bar shows **Edition** to switch between them; switching restarts into the other edition, keeping every terminal.
- An edition's code goes in `macos/Sources/Editions/<Name>/` and `src/cli/editions/<name>/`, and its data in `Application Support/Wex/editions/<name>/`, never in Core's files. `macos/edition-core-diff.sh <name>` shows what an edition changes outside its folders.
- After each merge into `main`, merge `main` into every edition branch. Nothing moves from an edition into `main` except a feature the owner promotes, ported as its own change.

### Release

Releases are made on the owner's Mac with `macos/release.sh`. It builds Wex, signs it as Developer ID, has Apple notarize `Wex.dmg`, and publishes it with Sparkle's `appcast.xml` as a GitHub release. Installed copies find it through that feed.

Export `WEX_TEAM_ID` with your Apple Developer team ID for both release and phone shipping. For Mac releases also export `WEX_NOTARY_PROFILE` with your notarytool keychain profile name. Keep these in your local shell configuration.

1. **Developer ID Application certificate:** Xcode → Settings → Accounts → Manage Certificates → **+** → Developer ID Application. Only the Account Holder can make it.
2. **Notarization login:** make an app-specific password at [account.apple.com](https://account.apple.com), then run `xcrun notarytool store-credentials "$WEX_NOTARY_PROFILE" --apple-id <your Apple ID> --team-id "$WEX_TEAM_ID"`.
3. **Update-signing key:** `macos/release.sh --make-key` puts the key in your login keychain and its public half in `macos/Lostty-Info.plist`. Commit that and push it to main.

Then, from a clean checkout of GitHub's `main`:

```sh
macos/release.sh --beta --dry-run   # everything but publishing
macos/release.sh --beta             # Wex Beta, what the README links to
macos/release.sh                    # stable: 0.2, 0.3, …; --version 1.0 to jump
```

It opens the release notes in `$EDITOR` first; an empty file stops it.

Each stable release also publishes its matching beta (`vX.Y-beta.1`, as a pre-release, plus the fixed `beta` release that holds the beta's feed). To publish a beta by itself, run `macos/release.sh --beta`: the next beta of the newest release, with notes since that one. Before a version's first beta, name it: `macos/release.sh --beta --version 0.3`.
