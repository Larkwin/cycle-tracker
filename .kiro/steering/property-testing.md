---
inclusion: auto
name: property-testing
description: How to write SwiftCheck property tests for the correctness properties in design.md. Use when writing, running or fixing property-based tests.
---

# Property tests

tech.md has the file, tag and iteration rules. design.md, "Correctness Properties", is the spec for each property.

- **SwiftCheck 0.12.0, in test targets only.** `NetworkAllowListTests` allows SwiftCheck as the one outside package because no app target links it.
- **One test per property, named after its number** (design.md, "Property-based tests": exactly one test per property). Name the file and class `Property<N><Topic>Tests`, for example `Property26RevocationTests`. Below the tag, copy the property's "Validates" line, so a failure points at the requirement it breaks.
- **Shared generators go in the test target's `TestSupport.swift`.** That includes `LocalDay`s, day entries, histories and Circle settings. Then every property meets the same edge cases from design.md's generator list: gaps, long runs, ten-year spans, empty sets and overlapping pauses. CycleCore's already holds the grant ledger op sequences (`LedgerScenario`), with one `MARK` section per kind of generator.
- **Keep runs fast enough for `swift test`.** With eleven properties at 500 cases each, the CycleCore suite takes about 13 s on a Mac. The slowest are Properties 20 and 21, at about 3 to 4 s each, because they project every history many times. Keep generator sizes small rather than going below tech.md's iteration counts.
- **Fix a seed to reproduce a failure.** SwiftCheck's failure message ends "Replay with 173648780 10323 and size 2". Take the replay back out before committing.

```swift
// Before
CheckerArguments(maxAllowableSuccessfulTests: 500)
// After, while reproducing
CheckerArguments(replay: (StdGen(173648780, 10323), 2), maxAllowableSuccessfulTests: 500)
```

- **When a property fails, stop and ask before changing anything.** Report the shrunk counterexample, which SwiftCheck prints in the test log after "*** Failed!". The XCTest message may show the input before shrinking. Then ask whether the code, the test or the spec is wrong. Loosening a property until it passes hides the bug it found.
- **No property-testing library in the sharing service without asking.** The service checks the same rules by replaying `fixtures/transitions/` (design.md, "Property-based tests").
