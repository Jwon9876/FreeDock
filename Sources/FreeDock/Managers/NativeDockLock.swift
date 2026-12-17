import Cocoa

struct DockTriggerZones {
  private let bottoms: [CGRect]
  private let screens: [CGRect]
  let allowsMainAsFallback: Bool

  init(displays: [DockDisplayDescriptor], blocked: Set<UUID>) {
    // AppKit measures up from the main display's bottom. Quartz measures down from its top.
    let top = displays.first(where: \.isPrimary)?.frame.maxY ?? 0
    let fallback = !displays.isEmpty && displays.allSatisfy { blocked.contains($0.id) }
    allowsMainAsFallback = fallback
    screens = displays.map { display in
      let frame = display.frame
      return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
    bottoms = zip(displays, screens).compactMap { display, bounds in
      guard blocked.contains(display.id), !(display.isPrimary && fallback),
        bounds.width > 16, bounds.height > 3
      else { return nil }
      // Leave each hot corner reachable, including when sliding along the bottom.
      return CGRect(x: bounds.minX + 8, y: bounds.maxY - 2, width: bounds.width - 16, height: 2)
    }
  }

  var isEmpty: Bool { bottoms.isEmpty }

  func limitedLocation(_ point: CGPoint) -> CGPoint? {
    guard let strip = bottoms.first(where: { $0.contains(point) }) else { return nil }
    let below = CGPoint(x: point.x, y: strip.maxY)
    guard !screens.contains(where: { $0.contains(below) }) else { return nil }
    return CGPoint(x: point.x, y: strip.minY - 1)
  }
}

@MainActor
final class NativeDockLock {
  private var zones = DockTriggerZones(displays: [], blocked: [])
  private var tap: CFMachPort?
  private var timer: Timer?
  private(set) var status = "" {
    didSet { if status != oldValue { onStatusChange?(status) } }
  }
  var onStatusChange: ((String) -> Void)?

  func update(displays: [DockDisplayDescriptor], blocked: Set<UUID>) {
    zones = DockTriggerZones(displays: displays, blocked: blocked)
    guard !zones.isEmpty else {
      stop()
      status =
        zones.allowsMainAsFallback ? "The main display stays available for the macOS Dock." : ""
      return
    }
    if timer == nil {
      timer = .scheduledTimer(
        timeInterval: 1, target: self, selector: #selector(checkAccess),
        userInfo: nil, repeats: true)
    }
    checkAccess()
  }

  func stop() {
    timer?.invalidate()
    timer = nil
    removeTap()
  }

  private func removeTap() {
    if let tap { CFMachPortInvalidate(tap) }
    tap = nil
  }

  @objc private func checkAccess() {
    guard AXIsProcessTrusted() else {
      removeTap()
      status = "Paused. Allow Accessibility in Privacy to block the macOS Dock."
      return
    }
    let orientation =
      CFPreferencesCopyAppValue(
        "orientation" as CFString,
        "com.apple.dock" as CFString) as? String
    guard orientation == nil || orientation == "bottom" else {
      removeTap()
      status = "Paused. Set the macOS Dock position to Bottom."
      return
    }

    if let tap, !CFMachPortIsValid(tap) { removeTap() }
    if tap == nil {
      guard
        let port = CGEvent.tapCreate(
          tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
          eventsOfInterest: 1 << CGEventType.mouseMoved.rawValue,
          callback: { _, type, event, context in
            if let context {
              let owner = Unmanaged<NativeDockLock>.fromOpaque(context).takeUnretainedValue()
              MainActor.assumeIsolated { owner.handle(type, event) }
            }
            return Unmanaged.passUnretained(event)
          }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0)
      else {
        status = "Paused. Could not start mouse filtering. Check Accessibility and reopen FreeDock."
        return
      }
      tap = port
      CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
    guard let tap else { return }
    if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
    guard CGEvent.tapIsEnabled(tap: tap) else {
      removeTap()
      status = "Paused. Retrying mouse filtering."
      return
    }
    status =
      zones.allowsMainAsFallback
      ? "Active. The main display stays available for the macOS Dock."
      : "Active. If the macOS Dock is already here, reveal it once on an allowed display."
  }

  private func handle(_ type: CGEventType, _ event: CGEvent) {
    // A timeout or user disable is retried by checkAccess outside the event callback.
    guard type == .mouseMoved, let point = zones.limitedLocation(event.location) else { return }
    event.location = point
    event.setIntegerValueField(.mouseEventDeltaY, value: 0)
  }
}
