# Repository Guidelines

## Project Structure & Module Organization

`BeagleSuite/Sources/` contains shared `BeagleCore` models, networking, and stores; `BeagleWorkbenchKit` UI; and the Cockpit, Watch, VisionOS, Widgets, Share, and SounioMissionControl clients. Keep reusable logic in the shared modules. Package tests live in `BeagleSuite/Tests/`; app and UI tests live in `BeagleCockpitTests/` and `BeagleCockpitUITests/`. Shared artwork lives in `Assets.xcassets`, capabilities in `Entitlements/`, and documentation in `docs/`. `project.yml` defines the XcodeGen app project; `BeagleSuite/Package.swift` defines package targets and dependencies.

## Build, Test, and Development Commands

Run from the repository root with Xcode and a Swift 6.2-compatible toolchain:

- `xed BeagleSuite.xcodeproj`: open the app project. Select `BeagleCockpit` and a destination; use ⌘B to build, ⌘R to run, and ⌘U for app unit and UI tests.
- `xcodegen generate`: regenerate the project after editing `project.yml`; requires XcodeGen.
- `bash scripts/testar.sh`: run shared package tests on macOS.
- `bash scripts/testar.sh --filter LaneStateTests`: run a focused package suite.

Package tests do not replace iOS validation of platform-specific inference dependencies.

## Coding Style & Naming Conventions

Use four-space indentation, PascalCase types, and camelCase members. Match surrounding English or Portuguese domain names. Prefer `let`, explicit access control, and `@State private var` for SwiftUI state. Use async/await and Observation rather than introducing Combine. Respect Swift 6 concurrency isolation; avoid force unwraps. No repository-wide SwiftLint or SwiftFormat configuration was found; follow existing formatting.

## Testing Guidelines

Use Swift Testing (`@Suite`, `@Test`, `#expect`) for unit tests and XCTest with XCUIAutomation for UI flows. Name files `<Feature>Tests.swift`, describe behavior in unit test names, and prefix UI methods with `test`. Add regression coverage for changed behavior, including failure paths. No numeric coverage threshold is configured. Report commands, destinations, results, and skipped checks.

## Commit & Pull Request Guidelines

Recent commits use component-prefixed summaries, often in Portuguese, such as `FleetEndpoint: ...`. Follow that style with a concrete behavioral change. Keep commits focused. PRs should explain the problem and result, link relevant issues, list validation, and include screenshots for visible changes.

## Agent Work Memory

Beagle is cluster-canonical: never store canonical memory on the MacBook or GitHub. Use Beagle MCP for Home, GraphRAG++ search, Governor, audit/trust, and work-memory capture. Capture session start, plans, decisions, implementation slices, checks, and final summary/next action. Redact restricted content. When available, use `scripts/beagle-agent-session --agent codex -- codex` or `scripts/beagle-work-memory-capture`; if unavailable, report that limitation without creating local canonical substitutes.
