# Wiggle Room

Wiggle Room is a SwiftUI app for tracking a quantity against the pace needed to reach a target at the end of a fixed period. Every tracker is one of seven types — Spending Money, Spending Credit, Saving Money, Mileage, Weight loss, Rising Number, or Falling Number — chosen when it is created. The type sets the units, which way the number travels, which side of the pace line is the good side, and the wording used everywhere it appears.

The app runs on iPhone and iPad with iOS 26.5 or later, Mac with macOS 26.5 or later, and Apple Watch with watchOS 26 or later. SwiftData and CloudKit keep a user's trackers and reading history in sync across their own devices.

## Features

- Seven tracker types: Spending Money, Spending Credit, Saving Money, Mileage, Weight loss, and plain Rising and Falling Numbers
- Manual readings, optional Starling Bank balance integration, Apple Health weight readings on iPhone and iPad, and Tesla mileage through MyTeslaMate
- Pace, target, and projected-final calculations, with a traffic-light status that knows whether higher or lower is better
- Reading history and trend charts, with month, week and three-day zoom centred on today
- iOS and macOS apps, Apple Watch companion app, widgets, complications, Live Activities, Siri Shortcuts, and Spotlight integration
- Cross-device sync through the user's private CloudKit database
- Per-tracker colours, symbols, reminders, and custom ordering
- JSON export and import of complete trackers and reading history

## Requirements

- Xcode 27 or later
- An Apple ID configured in Xcode
- Apple Developer Program membership for CloudKit on physical devices and TestFlight distribution
- An optional Starling personal access token to use the Starling provider
- The HealthKit capability on the App ID for iOS builds that use Apple Health
- An optional MyTeslaMate API token to use the Tesla provider (see [`docs/tesla-setup.md`](docs/tesla-setup.md))

## Getting started

1. Open `src/WiggleRoom.xcodeproj` in Xcode.
2. Select the `WiggleRoom` scheme.
3. Choose an iOS simulator, a Mac, or a connected device.
4. Build and run.

The app can be used entirely with manual trackers. Starling credentials are entered at runtime under **Settings → Connected Sources**, and app appearance can be set to System, Light, or Dark under **Settings → General**. Never hard-code or commit personal access tokens.

Apple Health is added under the same **Settings → Connected Sources**, on iPhone and iPad only — HealthKit does not exist on macOS. It supplies the latest weight recorded in Health to a Weight loss tracker, read-only: nothing is ever written back to Health, and a weight added by hand in the app stays in the app. A Mac or Apple Watch shows a Health-backed tracker as a read-only view of the readings an iPhone or iPad fetched, with manual entry and editing working as normal. Readings are polled once a day in the evening, and whenever the tracker is opened.

CloudKit, App Groups, signing identities, and bundle identifiers are tied to the original developer account. Forks must configure their own Apple Developer identifiers and capabilities before CloudKit or device builds work.

**Settings → About** identifies the running build: marketing version, the build number TestFlight shows, and the commit it was built from, including the commit subject, branch and a link to the originating workflow run. Builds made locally say so instead of offering a run link.

Tracker backups and transfers are available under **Settings → Export & Import**. Exports contain tracker configuration and reading history, but never connected-source credentials. During import, external trackers can be reassigned to an existing source of the same type or imported read-only until a source is connected from Edit Tracker.

## Continuous integration

Pull requests targeting `main` run a build check that compiles the app for iOS and macOS in the Release configuration, unsigned. It needs no repository secrets, so it also covers pull requests raised from forks and by coding agents. Merging a branch that does not compile is what this check exists to prevent, since the distribution workflows below only run after a merge has already landed.

Every workflow runs on GitHub's `xcode-27` runner image, currently a public preview, because the general `macos-latest` image stops at Xcode 26. Each job fails early if its Xcode is older than 27, rather than building against older SDKs.

The build check also runs `CloudKitSchemaTests` on an iOS Simulator. It fails when a SwiftData model has a field that the committed CloudKit schema, [`cloudkit/schema.ckdb`](cloudkit/schema.ckdb), lacks. Any change that adds a model, or adds or renames a stored property, must update that file in the same pull request. Removing a property needs no change, because CloudKit keeps deployed fields for good. The build specification's [CloudKit schema](docs/wiggleroom-build-spec.md#cloudkit-schema) section lists which changes need an update.

## TestFlight deployment

Pushes to `main` start separate GitHub Actions workflows for iOS and macOS. Both workflows also support manual dispatch from the GitHub Actions interface.

Every workflow attempt receives a new build number derived from the monotonic GitHub Actions workflow run number, workflow attempt, and platform. This keeps iOS and macOS archive numbers distinct, including reruns. The number is applied consistently to the app and all embedded extensions before the workflow creates a signed archive and uploads it to the existing App Store Connect record.

A change that adds a SwiftData model, or adds or renames a stored property, needs its CloudKit schema deployed to Production in CloudKit Console before the TestFlight build ships, or every upload from that build is rejected. Both workflows enforce this: before any signing step they export the Production schema and fail if it lacks anything in `cloudkit/schema.ckdb`. The deploy itself stays manual. See the build specification's [CloudKit schema](docs/wiggleroom-build-spec.md#cloudkit-schema) section.

Each archive carries the triggering commit into TestFlight's "What to Test" notes, written as `TestFlight/WhatToTest.en-US.txt` inside the archive before export, so testers can see which change the build contains. The notes hold the commit message, the short commit hash and branch, and a link to the workflow run that produced the build.

The workflows require GitHub repository secrets for App Store Connect authentication, signing, and the CloudKit schema check. The schema check's `CLOUDKIT_MANAGEMENT_TOKEN` expires after a year, so replace it before then. For the complete list, purpose, setup, certificate export, fork configuration, rotation, and troubleshooting instructions, see the [GitHub Actions TestFlight setup guide](docs/github-actions-setup.md).

## Project structure

```text
wiggle-room/
├── cloudkit/
│   └── schema.ckdb             # Committed CloudKit schema, checked in CI
├── docs/
│   ├── github-actions-setup.md
│   └── wiggleroom-build-spec.md
├── scripts/                    # Project maintenance and icon generation
├── src/
│   ├── WiggleRoom.xcodeproj
│   ├── WiggleRoom/             # iOS, iPadOS and macOS app
│   ├── WiggleRoomShared/       # Shared models, services and UI
│   ├── WiggleRoomWidgets/      # iOS/macOS widgets and Live Activity
│   ├── WiggleRoomWatch/        # watchOS companion app
│   ├── WiggleRoomComplication/ # watchOS complication
│   ├── WiggleRoomTests/
│   └── WiggleRoomUITests/
└── README.md
```

The concise product and architecture specification is in [`docs/wiggleroom-build-spec.md`](docs/wiggleroom-build-spec.md).

## Security and privacy

- User data is stored locally with SwiftData and synced through the user's private CloudKit database.
- Starling requests go directly from the app to Starling over HTTPS.
- Tesla requests go from the app to MyTeslaMate's Fleet API proxy over HTTPS, only read vehicle data, and never wake or command the car.
- Apple Health is read-only and limited to body mass. Health data is never sent anywhere, and Health readings are stored alongside every other reading in the user's own private CloudKit database.
- The project contains no API credentials. Test credentials are synthetic.
- Do not include real balances, account identifiers, tokens, screenshots, or other personal data in issues, tests, documentation, or commits.

## Licence

Wiggle Room is available under the [MIT Licence](LICENSE). Bundled fonts retain their own SIL Open Font Licence files under `src/WiggleRoomShared/Fonts`.
