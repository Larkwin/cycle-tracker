// CycleCore: the pure logic of the cycle tracker.
//
// Rules for every file in this module (design.md, "Architecture", "Layers"):
// - No UI frameworks (UIKit, SwiftUI, AppKit).
// - No I/O: no files, network, user defaults, Keychain or console output.
// - No clock access: today and the current time are always passed in as parameters.
//
// PurityTests in the CycleCoreTests target scans these sources and fails on a violation.
