import Carbon.HIToolbox
import Cocoa
import SwiftUI
import UniformTypeIdentifiers

extension AppDelegate {
  func updateNativeDockLock() {
    nativeDockLock.update(
      displays: DockDisplayManager.connectedDisplays,
      blocked: configManager.config.blockedNativeDockDisplays)
  }

  func setFreeDockEnabled(_ enabled: Bool, on id: UUID) {
    let displays = DockDisplayManager.connectedDisplays
    guard let display = displays.first(where: { $0.id == id }) else { return }
    if enabled {
      configManager.config.hiddenFreeDockDisplays.remove(id)
      let assigned = configManager.config.docks.filter { $0.assignedDisplay(in: displays) == id }
      if assigned.isEmpty {
        let dock = DockConfig(
          name: suggestedDockName(),
          displayPlacement: .init(
            displayID: id, displayName: display.label, edge: .right, alignment: .center),
          orientation: .vertical)
        configManager.config.docks.append(dock)
        showDock(dock)
        preferencesStore?.selectedDockID = dock.id
      } else {
        for dock in assigned where dockPanels[dock.id] == nil { showDock(dock) }
      }
    } else {
      configManager.config.hiddenFreeDockDisplays.insert(id)
      for dock in configManager.config.docks where dockPanels[dock.id] != nil && !canShowDock(dock)
      {
        suspendedDockIDs.insert(dock.id)
        hideDock(dock.id)
      }
    }
    configManager.save()
    rebuildMenu()
  }

  func canShowDock(_ dock: DockConfig) -> Bool {
    guard
      let id = dock.assignedDisplay(
        in: DockDisplayManager.connectedDisplays,
        frame: dockPanels[dock.id]?.frameForPersistence)
    else { return false }
    return !configManager.config.hiddenFreeDockDisplays.contains(id)
  }

  func setPreferredDisplay(_ displayID: UUID?, for dockID: UUID) {
    guard let index = configManager.config.docks.firstIndex(where: { $0.id == dockID }) else {
      return
    }

    var dock = configManager.config.docks[index]
    if displayID == nil {
      dock.displayPlacement = nil
      if let panel = dockPanels[dockID] {
        panel.pinnedPlacement = nil
        let frame = panel.frameForPersistence
        dock.position = frame.origin
        let descriptor = DockDisplayGeometry.bestDisplay(
          for: frame,
          among: DockDisplayManager.connectedDisplays
        )
        runtimeDisplayStates[dockID] = RuntimeDisplayState(
          effectiveDisplayID: descriptor?.id,
          isUsingFallback: false
        )
      }
      configManager.config.docks[index] = dock
      if suspendedDockIDs.contains(dockID) { showDock(dock) }
      configManager.save()
      rebuildMenu()
      return
    }

    guard let displayID,
      let targetScreen = DockDisplayManager.screen(withID: displayID),
      let targetDisplay = DockDisplayManager.descriptor(for: targetScreen)
    else {
      return
    }

    let existingPlacement = dock.displayPlacement
    let panel = dockPanels[dockID]
    let currentFrame = panel?.frameForPersistence
    let currentDisplay = currentFrame.flatMap {
      DockDisplayGeometry.bestDisplay(
        for: $0,
        among: DockDisplayManager.connectedDisplays
      )
    }
    let normalizedCenter =
      if let currentFrame, let currentDisplay {
        DockDisplayGeometry.normalizedCenter(
          of: currentFrame,
          in: currentDisplay.visibleFrame
        )
      } else {
        existingPlacement?.normalizedCenter ?? CGPoint(x: 0.5, y: 0.5)
      }
    let edge: DockScreenEdge? =
      if let existingPlacement, existingPlacement.alignment != nil {
        existingPlacement.edge
      } else if dock.autoHideWhenDocked,
        let currentFrame,
        let currentDisplay
      {
        DockDisplayGeometry.nearestEdge(
          of: currentFrame,
          in: currentDisplay.visibleFrame,
          orientation: dock.orientation
        )
      } else {
        dock.autoHideWhenDocked ? existingPlacement?.edge : nil
      }

    dock.displayPlacement = DockDisplayPlacement(
      displayID: displayID,
      displayName: targetDisplay.label,
      normalizedCenter: normalizedCenter,
      edge: edge,
      alignment: existingPlacement?.alignment
    )
    configManager.config.docks[index] = dock

    _ = reconcileDisplay(for: dock, animate: dock.displayPlacement?.alignment == nil)
    configManager.save()
    rebuildMenu()
  }

  func reconcileDisplayTopology() {
    TooltipManager.shared.hide()
    var configChanged = false
    for dock in configManager.config.docks {
      if reconcileDisplay(for: dock) { configChanged = true }
    }
    if configChanged { configManager.save() }
    rebuildMenu()
  }

  // Only restore panels suspended by display policy. A user-hidden panel stays hidden.
  func reconcileDisplay(for dock: DockConfig, animate: Bool = false) -> Bool {
    guard let panel = dockPanels[dock.id] else {
      if suspendedDockIDs.contains(dock.id) { showDock(dock) }
      return false
    }
    guard canShowDock(dock),
      let resolution = displayResolution(for: dock, panelFrame: panel.frameForPersistence)
    else {
      suspendedDockIDs.insert(dock.id)
      hideDock(dock.id)
      return false
    }
    placePanel(
      panel, using: dock, on: resolution.screen, display: resolution.display,
      isFallback: resolution.isFallback, animate: animate)
    return !resolution.isFallback && mirrorPanelPosition(panel, on: resolution.display)
  }

  func displayResolution(
    for dock: DockConfig,
    panelFrame: CGRect
  ) -> (screen: NSScreen, display: DockDisplayDescriptor, isFallback: Bool)? {
    guard
      let resolution = DockDisplayGeometry.resolveDisplay(
        for: dock.displayPlacement,
        panelFrame: panelFrame,
        among: DockDisplayManager.connectedDisplays
      ),
      let screen = DockDisplayManager.screen(withID: resolution.display.id)
    else {
      return nil
    }
    return (screen, resolution.display, resolution.isFallback)
  }

  func placePanel(
    _ panel: DockPanel,
    using dock: DockConfig,
    on screen: NSScreen,
    display: DockDisplayDescriptor,
    isFallback: Bool,
    animate: Bool
  ) {
    panel.revealImmediately()

    var targetFrame: CGRect
    let placement = dock.displayPlacement?.respecting(
      orientation: dock.orientation,
      autoHideWhenDocked: dock.autoHideWhenDocked
    )
    panel.pinnedPlacement = placement?.alignment == nil ? nil : placement
    if let aligned = placement?.alignedFrame(
      size: panel.frame.size, screen: display.frame, visible: display.visibleFrame
    ) {
      targetFrame = aligned
    } else if var placement {
      let preferredEdge = placement.edge
      placement.edge = nil
      targetFrame = DockDisplayGeometry.frame(
        size: panel.frame.size,
        placement: placement,
        in: display.visibleFrame
      )

      if dock.autoHideWhenDocked {
        let exposedEdges = DockDisplayGeometry.exposedEdges(
          for: targetFrame,
          on: display,
          among: DockDisplayManager.connectedDisplays
        )
        let edge =
          if let preferredEdge,
            exposedEdges.contains(preferredEdge)
          {
            preferredEdge
          } else {
            DockDisplayGeometry.preferredDockingEdge(
              of: targetFrame,
              on: display,
              among: DockDisplayManager.connectedDisplays,
              orientation: dock.orientation
            )
          }
        if let edge {
          targetFrame = DockDisplayGeometry.dockedFrame(
            targetFrame,
            at: edge,
            in: display.visibleFrame
          )
        }
      }
    } else {
      targetFrame = panel.frameForPersistence
      targetFrame.origin = dock.position
      targetFrame = DockDisplayGeometry.clamped(
        targetFrame,
        to: display.visibleFrame
      )
    }

    if dock.autoHideWhenDocked, placement == nil {
      targetFrame = frameDockedToNearestEdge(
        targetFrame,
        orientation: dock.orientation,
        on: screen
      )
    }

    panel.setFrame(targetFrame, display: true, animate: animate)
    runtimeDisplayStates[dock.id] = RuntimeDisplayState(
      effectiveDisplayID: display.id,
      isUsingFallback: isFallback
    )

    if animate {
      DispatchQueue.main.asyncAfter(
        deadline: .now() + 0.35
      ) { [weak self, weak panel] in
        guard let self, let panel else { return }
        self.updateAutoHideGeometry(for: panel, on: display)
        if dock.autoHideWhenDocked {
          panel.scheduleAutoHide()
        }
      }
    } else {
      updateAutoHideGeometry(for: panel, on: display)
      if dock.autoHideWhenDocked {
        DispatchQueue.main.asyncAfter(
          deadline: .now() + 0.12
        ) { [weak panel] in
          panel?.scheduleAutoHide()
        }
      }
    }
  }

  @discardableResult
  func mirrorPanelPosition(
    _ panel: DockPanel,
    on display: DockDisplayDescriptor
  ) -> Bool {
    guard runtimeDisplayStates[panel.dockID]?.isUsingFallback != true,
      let index = configManager.config.docks.firstIndex(where: {
        $0.id == panel.dockID
      })
    else {
      return false
    }

    var dock = configManager.config.docks[index]
    dock.position = panel.frameForPersistence.origin
    if var placement = dock.displayPlacement {
      if placement.alignment != nil {
        placement.normalizedCenter = DockDisplayGeometry.normalizedCenter(
          of: panel.frameForPersistence, in: display.visibleFrame)
      }
      if placement.displayID == display.id {
        placement.displayName = display.label
        dock.displayPlacement = placement
      } else if placement.matchesDisplayName(of: display) {
        // The display came back on a different port, hub or KVM, so its CG
        // UUID changed while its label did not. Rewrite the stored UUID to the
        // display the panel is actually on, so the repair happens once instead
        // of the dock resolving by name on every launch.
        placement.displayID = display.id
        placement.displayName = display.label
        dock.displayPlacement = placement
      }
    }

    guard dock != configManager.config.docks[index] else { return false }
    configManager.config.docks[index] = dock
    preferencesStore?.replaceDock(dock)
    return true
  }

  @discardableResult
  func persistPanelPlacement(
    _ panel: DockPanel,
    userInitiated: Bool
  ) -> Bool {
    guard
      let index = configManager.config.docks.firstIndex(where: {
        $0.id == panel.dockID
      })
    else {
      return false
    }

    let runtimeState = runtimeDisplayStates[panel.dockID]
    if runtimeState?.isUsingFallback == true, !userInitiated {
      return false
    }

    let frame = panel.frameForPersistence
    guard
      let display = DockDisplayGeometry.bestDisplay(
        for: frame,
        among: DockDisplayManager.connectedDisplays
      )
    else {
      return false
    }

    var dock = configManager.config.docks[index]
    // A stale UUID under the same label is the re-plugged-monitor case, not
    // drift onto another screen, so it falls through to the write below and
    // repoints the stored UUID at the display the dock is on.
    if let placement = dock.displayPlacement,
      !userInitiated,
      placement.displayID != display.id,
      !placement.matchesDisplayName(of: display)
    {
      return false
    }

    dock.position = frame.origin
    if dock.displayPlacement != nil, userInitiated || dock.displayPlacement?.alignment == nil {
      dock.displayPlacement = DockDisplayPlacement(
        displayID: display.id,
        displayName: display.label,
        normalizedCenter: DockDisplayGeometry.normalizedCenter(
          of: frame,
          in: display.visibleFrame
        ),
        edge: dock.autoHideWhenDocked
          ? DockDisplayGeometry.nearestEdge(
            of: frame,
            in: display.visibleFrame,
            orientation: dock.orientation
          )
          : nil
      )
    }

    guard dock != configManager.config.docks[index] else { return false }
    configManager.config.docks[index] = dock
    preferencesStore?.replaceDock(dock)
    runtimeDisplayStates[panel.dockID] = RuntimeDisplayState(
      effectiveDisplayID: display.id,
      isUsingFallback: false
    )
    return true
  }

  func effectiveScreen(for panel: DockPanel) -> NSScreen? {
    if let displayID = runtimeDisplayStates[panel.dockID]?.effectiveDisplayID,
      let screen = DockDisplayManager.screen(withID: displayID)
    {
      return screen
    }
    return DockDisplayManager.screen(containing: panel.frameForPersistence)
  }

  func updateAutoHideGeometry(
    for panel: DockPanel,
    on preferredDisplay: DockDisplayDescriptor? = nil
  ) {
    let displays = DockDisplayManager.connectedDisplays
    let display =
      preferredDisplay
      ?? DockDisplayGeometry.bestDisplay(
        for: panel.frameForPersistence,
        among: displays
      )
    guard let display else {
      panel.allowedAutoHideEdges = []
      panel.updateAutoHideEdge()
      return
    }

    panel.allowedAutoHideEdges = Set(
      DockDisplayGeometry.exposedEdges(
        for: panel.frameForPersistence,
        on: display,
        among: displays
      ).filter {
        $0.isCompatible(with: panel.dockOrientation)
      }
    )
    panel.updateAutoHideEdge()
  }

  var snapDistance: CGFloat { 15 }

  func snapFrame(
    _ frame: NSRect,
    on preferredScreen: NSScreen? = nil
  ) -> NSRect {
    guard let screen = preferredScreen ?? DockDisplayManager.screen(containing: frame) else {
      return frame
    }

    return DockDisplayGeometry.snapped(
      frame,
      to: screen.visibleFrame,
      distance: snapDistance
    )
  }

  func frameDockedToNearestEdge(
    _ frame: NSRect,
    orientation: Orientation,
    on preferredScreen: NSScreen? = nil
  ) -> NSRect {
    guard
      let screen = preferredScreen
        ?? DockDisplayManager.screen(containing: frame),
      let display = DockDisplayManager.descriptor(for: screen)
    else {
      return frame
    }

    guard
      let edge = DockDisplayGeometry.preferredDockingEdge(
        of: frame,
        on: display,
        among: DockDisplayManager.connectedDisplays,
        orientation: orientation
      )
    else {
      return DockDisplayGeometry.clamped(
        frame,
        to: display.visibleFrame
      )
    }

    return DockDisplayGeometry.dockedFrame(
      frame,
      at: edge,
      in: display.visibleFrame
    )
  }

}
