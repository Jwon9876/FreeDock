import SwiftUI

extension DockPreferencesView {
  var displaySection: some View {
    settingsSection(title: "Displays", symbol: "display.2") {
      ForEach(store.displays) { display in
        let id = display.id
        let label = store.displayLabel(for: display)
        let assigned = store.docks.contains { $0.assignedDisplay(in: store.displays) == id }
        VStack(alignment: .leading, spacing: 8) {
          Text(label).fontWeight(.medium)
          HStack(spacing: 20) {
            Toggle(
              "Allow macOS Dock",
              isOn: Binding(
                get: { !store.blockedNativeDockDisplays.contains(id) },
                set: { store.perform(.setNativeDockAllowed(id, $0)) }
              )
            )
            .accessibilityLabel("Allow macOS Dock on \(label)")
            .disabled(
              !store.blockedNativeDockDisplays.contains(id)
                && !store.displays.contains {
                  $0.id != id && !store.blockedNativeDockDisplays.contains($0.id)
                })
            Spacer()
            if assigned {
              Toggle(
                "FreeDock",
                isOn: Binding(
                  get: { !store.hiddenFreeDockDisplays.contains(id) },
                  set: { store.perform(.setFreeDockEnabled(id, $0)) }
                )
              )
              .accessibilityLabel("Enable FreeDock on \(label)")
            } else {
              Button("Add FreeDock") { store.perform(.setFreeDockEnabled(id, true)) }
                .accessibilityLabel("Add FreeDock on \(label)")
            }
          }
          .toggleStyle(.switch)
          .controlSize(.small)
        }
        Divider()
      }
      VStack(alignment: .leading, spacing: 5) {
        Text(
          "Leave one display available for the macOS Dock. Blocking uses Accessibility to limit mouse movement at the bottom edge, except at hot corners and shared edges. Clicks and drags pass through."
        )
        Text(
          "FreeDock controls all assigned docks on a display. Use Layout to choose an edge and alignment."
        )
        if !store.nativeDockStatus.isEmpty {
          Text(store.nativeDockStatus).foregroundStyle(.primary)
          if store.permissionState.snapshot.accessibility == .notGranted {
            Button("Enable Accessibility…") { store.performPermissionAction(.accessibility) }
          }
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  func placementSection(for dock: DockConfig) -> some View {
    settingsSection(
      title: "Placement",
      symbol: "display.2"
    ) {
      VStack(alignment: .leading, spacing: 5) {
        settingRow("Display") {
          Picker(
            "Display",
            selection: displaySelectionBinding(for: dock)
          ) {
            Text("Automatic").tag(UUID?.none)

            ForEach(store.displays) { display in
              Text(store.displayLabel(for: display))
                .tag(Optional(display.id))
            }

            if let placement = dock.displayPlacement,
              !store.isDisplayConnected(placement.displayID)
            {
              Label(
                "\(placement.displayName ?? "Display") — Not Connected",
                systemImage: "exclamationmark.triangle.fill"
              )
              .tag(Optional(placement.displayID))
              .disabled(true)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .frame(width: 250)
        }

        Text(displayHelpText(for: dock))
          .font(.caption)
          .foregroundStyle(
            isPreferredDisplayUnavailable(for: dock)
              ? Color.orange
              : Color.secondary
          )
      }

      Divider()

      if let placement = dock.displayPlacement {
        settingRow("Edge") {
          Picker(
            "Edge",
            selection: Binding<DockScreenEdge?>(
              get: { placement.alignment == nil ? nil : placement.edge },
              set: { store.updateSelected(.edge($0, placement.alignment ?? .center)) }
            )
          ) {
            Text("Manual").tag(DockScreenEdge?.none)
            ForEach(DockScreenEdge.allCases, id: \.self) { edge in
              Text(edge.rawValue.capitalized).tag(Optional(edge))
            }
          }
          .labelsHidden()
          .frame(width: 250)
        }
        if let alignment = placement.alignment, let edge = placement.edge {
          settingRow("Alignment") {
            Picker(
              "Alignment",
              selection: Binding(
                get: { alignment },
                set: { store.updateSelected(.edge(edge, $0)) }
              )
            ) {
              ForEach(DockEdgeAlignment.allCases, id: \.self) { value in
                Text(value.rawValue.capitalized).tag(value)
              }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 250)
          }
          Text("Dragging this dock returns it to manual placement. Shared edges stay visible.")
            .font(.caption).foregroundStyle(.secondary)
        }
        Divider()
      }

      settingRow("Orientation") {
        Picker("Orientation", selection: orientationBinding) {
          Label("Horizontal", systemImage: "rectangle.split.3x1").tag(Orientation.horizontal)
          Label("Vertical", systemImage: "rectangle.split.1x2").tag(Orientation.vertical)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(width: 250)
        .disabled(dock.displayPlacement?.alignment != nil)
      }
    }

  }
}
