# Building

Needs Xcode 26 or later and XcodeGen. The Makefile sets `DEVELOPER_DIR` to `/Applications/Xcode.app`, so it works even when `xcode-select` points at the Command Line Tools.

```sh
make project   # Dott.xcodeproj from project.yml (the project is git-ignored)
make mac       # Debug Mac app, ad-hoc signed, local store
make run       # …and launch it
make ios       # iOS simulator build (generic destination)
make test      # swift test in Packages/DottKit
make install-cli  # symlink the bundled dott into /usr/local/bin
```

Products land in `build/DerivedData/Build/Products/`. The CLI is copied to `Dott.app/Contents/Helpers/dott`, not `Contents/MacOS`: on a case-insensitive disk `MacOS/dott` and the app's `MacOS/Dott` would be the same file.

Running on a simulator needs an iOS 26+ simulator runtime (Xcode ▸ Settings ▸ Components); only building works without one.

Source folders are Xcode *synchronized folders*: new files under `App/Shared`, `App/macOS` and `App/iOS` are picked up without regenerating the project.

## iCloud sync

Data is SwiftData. With `DOTT_CLOUDKIT=YES` the store syncs through the user's private CloudKit database (`iCloud.app.thedott`); otherwise it's local. The flag reaches the app as Info.plist `DottCloudKit`, and if CloudKit can't open (no iCloud account, container missing) the app falls back to a local store rather than failing.

One-time setup (team `VLK59P2HMP`):

1. Xcode ▸ Settings ▸ Accounts: sign in with the team's Apple ID. Your Apple Development certificates on this Mac are revoked, so let Xcode create a new one (Manage Certificates ▸ +).
2. developer.apple.com ▸ Certificates, Identifiers & Profiles:
   - Identifiers ▸ iCloud Containers ▸ + → `iCloud.app.thedott`.
   - Identifiers ▸ App IDs: `app.thedott` with **iCloud** (CloudKit, assign the container) and **Push Notifications**. Automatic signing creates the App ID on first build if it's missing; you then only add the container to it.
3. Build with iCloud:
   ```sh
   make mac-cloud   # Mac, automatic signing, Dott.Cloud.entitlements
   make ios-cloud   # iPhone/iPad device build
   ```
4. In the CloudKit Console, deploy the development schema to production before shipping.

CloudKit rules the models follow: every property has a default or is optional, relationships are optional, nothing is `.unique`.

## The Mac app isn't sandboxed

Like The Browser, the Mac app isn't sandboxed: Settings ▸ Agents ▸ Connect writes your Claude Code and Codex config and skill files and runs `claude` / `codex`, and the CLI must find the socket at a fixed path in `~/Library/Application Support/Dott`. A Mac App Store build would need an App Group container for the socket and manual connect instructions.
