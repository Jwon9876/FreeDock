import Foundation
import Testing

@testable import FreeDock

@Suite("Display-specific Dock policies")
struct NativeDockLockTests {
  private func display(_ frame: CGRect, main: Bool = false) -> DockDisplayDescriptor {
    DockDisplayDescriptor(
      id: UUID(), name: "Test", frame: frame, visibleFrame: frame, isPrimary: main)
  }

  @Test("Block only the selected bottom, excluding corners, on a rotated secondary screen")
  func rotated() {
    let main = display(CGRect(x: 0, y: 0, width: 1920, height: 1080), main: true)
    let right = display(CGRect(x: 1920, y: -541, width: 1080, height: 1920))
    let zones = DockTriggerZones(displays: [main, right], blocked: [right.id])
    #expect(zones.limitedLocation(.init(x: 2500, y: 1620)) == CGPoint(x: 2500, y: 1618))
    #expect(zones.limitedLocation(.init(x: 2500, y: 1618)) == nil)
    #expect(zones.limitedLocation(.init(x: 1100, y: 1079)) == nil)
    #expect(zones.limitedLocation(.init(x: 1920, y: 1620)) == nil)
    #expect(zones.limitedLocation(.init(x: 2999, y: 1620)) == nil)
    #expect(zones.limitedLocation(.init(x: 2999, y: 660)) == nil)
    #expect(zones.limitedLocation(.init(x: 2999, y: -299)) == nil)
  }

  @Test("Four displays, two blocked, with a partially shared bottom edge")
  func sharedBoundary() {
    let main = display(CGRect(x: 0, y: 0, width: 1000, height: 800), main: true)
    let left = display(CGRect(x: -1200, y: 0, width: 1200, height: 800))
    let below = display(CGRect(x: -700, y: -800, width: 900, height: 800))
    let above = display(CGRect(x: 0, y: 800, width: 1200, height: 800))
    let all = [left, main, above, below]
    let zones = DockTriggerZones(displays: all, blocked: [left.id, above.id])
    #expect(zones.limitedLocation(.init(x: -1000, y: 799)) != nil)
    #expect(zones.limitedLocation(.init(x: -600, y: 799)) == nil)
    #expect(zones.limitedLocation(.init(x: 500, y: -1)) == nil)
    #expect(zones.limitedLocation(.init(x: 1100, y: -1)) != nil)
    #expect(zones.limitedLocation(.init(x: -500, y: 1599)) == nil)
    #expect(DockTriggerZones(displays: all, blocked: []).isEmpty)
  }

  @Test("Disconnecting the last allowed display leaves the main display usable")
  func fallback() {
    let main = display(CGRect(x: 0, y: 0, width: 1000, height: 800), main: true)
    let left = display(CGRect(x: -1000, y: 0, width: 1000, height: 800))
    let blocked: Set = [main.id]
    let single = DockTriggerZones(displays: [main], blocked: blocked)
    #expect(single.isEmpty && single.allowsMainAsFallback)
    let both = DockTriggerZones(displays: [main, left], blocked: blocked)
    #expect(!both.allowsMainAsFallback)
    #expect(both.limitedLocation(.init(x: 500, y: 799)) != nil)
    let all = DockTriggerZones(displays: [main, left], blocked: [main.id, left.id])
    #expect(all.limitedLocation(.init(x: 500, y: 799)) == nil)
    #expect(all.limitedLocation(.init(x: -500, y: 799)) != nil)
  }

  @Test("Pinned docks wait for their display and independent switches survive export")
  func persistence() throws {
    let main = display(CGRect(x: 0, y: 0, width: 1000, height: 800), main: true)
    let right = display(CGRect(x: 1000, y: 0, width: 1000, height: 800))
    let dock = DockConfig(
      name: "Right",
      displayPlacement: .init(
        displayID: right.id, displayName: "External", edge: .right, alignment: .center),
      orientation: .vertical)
    var config = AppConfig(docks: [dock])
    config.hiddenFreeDockDisplays = [main.id]
    config.blockedNativeDockDisplays = [right.id]
    let copy = try ConfigFileCodec.decode(ConfigFileCodec.encode(config))
    #expect(copy.hiddenFreeDockDisplays == [main.id])
    #expect(copy.blockedNativeDockDisplays == [right.id])
    let saved = try #require(copy.docks.first)
    #expect(saved.assignedDisplay(in: [main]) == nil)
    #expect(saved.assignedDisplay(in: [main, right]) == right.id)
    let legacy = try ConfigFileCodec.decode(Data(#"{"formatVersion":11,"docks":[]}"#.utf8))
    #expect(legacy.blockedNativeDockDisplays.isEmpty && legacy.hiddenFreeDockDisplays.isEmpty)
  }
}
