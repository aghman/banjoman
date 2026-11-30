# Banjoman

Mac-native banjo tuning, music display, and learning app. SwiftUI + MVVM + actors, macOS 14+.

## Build & Test

```bash
make build DERIVED=.build/derivedData-devops-engineer
make test DERIVED=.build/derivedData-devops-engineer
```

## CI

Continuous Integration is defined in `.github/workflows/ci.yml`.

The workflow runs on push/PR to `main` on a macOS runner with Xcode 16:

1. Checkout code
2. Cache SwiftPM checkouts / derived data keyed on `Package.resolved`
3. `xcodebuild -scheme Banjoman -configuration Debug -derivedDataPath .build/ci -destination 'platform=macOS' build`
4. `xcodebuild -scheme Banjoman -configuration Debug -derivedDataPath .build/ci -destination 'platform=macOS' test`

Reproduce locally with:

```bash
make ci
```

`make ci` runs the exact build+test sequence used by GitHub Actions with `DERIVED=.build/ci`.

No Swift sources or `Package.swift` are modified by CI.
