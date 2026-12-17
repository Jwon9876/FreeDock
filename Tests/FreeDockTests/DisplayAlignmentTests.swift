import Foundation
import Testing

@testable import FreeDock

@Suite("Pinned display edges")
struct DisplayAlignmentTests {
  let screen = CGRect(x: 1920, y: -541, width: 1080, height: 1920)
  let visible = CGRect(x: 1920, y: -541, width: 1080, height: 1890)

  @Test("A right shelf stays centered on the rotated screen as applications come and go")
  func rightCenter() throws {
    var dock = DockConfig(name: "Display", displayPlacement: .init(displayID: UUID()))
    dock.apply(.edge(.right, .center))
    dock.apply(.autoHideWhenDocked(false))
    let saved = try ConfigFileCodec.encode(AppConfig(docks: [dock]))
    let restored = try #require(ConfigFileCodec.decode(saved).docks.first)
    #expect(restored.orientation == .vertical)
    for height in [200, 949, 1550] {
      let frame = try #require(
        restored.displayPlacement?.alignedFrame(
          size: CGSize(width: 90, height: height), screen: screen, visible: visible))
      #expect(frame.midY == screen.midY)
      #expect(frame.maxX == visible.maxX)
    }
  }

  @Test("Start and end follow reading order and respect the usable area")
  func allEdges() throws {
    for edge in DockScreenEdge.allCases {
      for alignment in DockEdgeAlignment.allCases {
        let placement = DockDisplayPlacement(displayID: UUID(), edge: edge, alignment: alignment)
        let rect = try #require(
          placement.alignedFrame(
            size: CGSize(width: 90, height: 90), screen: screen, visible: visible))
        #expect(visible.contains(rect))
        switch edge {
        case .top: #expect(rect.maxY == visible.maxY)
        case .bottom: #expect(rect.minY == visible.minY)
        case .left: #expect(rect.minX == visible.minX)
        case .right: #expect(rect.maxX == visible.maxX)
        }
        if edge.isCompatible(with: .vertical) {
          if alignment == .start { #expect(rect.maxY == visible.maxY) }
          if alignment == .end { #expect(rect.minY == visible.minY) }
        } else {
          if alignment == .start { #expect(rect.minX == visible.minX) }
          if alignment == .center { #expect(rect.midX == screen.midX) }
          if alignment == .end { #expect(rect.maxX == visible.maxX) }
        }
      }
    }
  }

  @Test("Manual placements keep their coordinates and can be unpinned")
  func manual() throws {
    let data = Data(
      #"{"displayID":"F8CCF00C-3001-4D86-B572-1B5E4B5DBFEA","edge":"right","normalizedCenter":[0.95,0.28]}"#
        .utf8)
    let manual = try JSONDecoder().decode(DockDisplayPlacement.self, from: data)
    #expect(manual.alignedFrame(size: .zero, screen: screen, visible: visible) == nil)
    var dock = DockConfig(name: "Legacy", displayPlacement: manual, orientation: .vertical)
    dock.apply(.edge(.top, .end))
    #expect(dock.orientation == .horizontal)
    dock.apply(.edge(nil, .center))
    #expect(dock.displayPlacement?.alignment == nil)
    #expect(dock.displayPlacement?.normalizedCenter == manual.normalizedCenter)
  }
}
