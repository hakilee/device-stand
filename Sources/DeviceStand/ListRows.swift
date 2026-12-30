import DeviceStandCore
import SwiftUI

struct DeviceRow: View {
  @Environment(\.appLanguage) private var lang
  let device: Device
  let holder: Request?
  let atLimit: Bool
  let remote: RemoteHost?
  let book: () -> Void
  let manage: (DeviceAction) -> Void
  @State private var hovering = false
  @State private var confirmation: String?

  private var actionTitle: String {
    holder == nil && device.blocker == nil && !atLimit ? lang("Reserve") : lang("Join Queue")
  }

  private var status: StandBadge {
    if device.blocker == "unknown" {
      return StandBadge(text: lang("Unknown"), color: StandDesign.alert)
    }
    if holder != nil { return StandBadge(text: lang("In Use"), color: StandDesign.ink) }
    if let usage = device.usage, usage.phase != .inactive || !atLimit {
      return StandBadge(
        text: usage.title(lang),
        color: usage.phase == .inactive ? StandDesign.available : StandDesign.busy
      )
    }
    if device.blocker != nil {
      return StandBadge(
        text: device.externalOwner == nil ? lang("Preparing") : lang("In use elsewhere"),
        color: StandDesign.busy
      )
    }
    if atLimit { return StandBadge(text: lang("At limit")) }
    return StandBadge(text: lang("Available"), color: StandDesign.available)
  }

  private var detail: String {
    let owners = [holder?.owner, device.externalOwner?.standLabel].compactMap { $0 }
    if !owners.isEmpty { return owners.joined(separator: ", ") }
    if let usage = device.usage { return device.version + " · " + usage.detail(lang) }
    return device.version + " " + (device.booted ? lang("Running") : lang("Off"))
  }

  private func copy(_ value: String, message: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
    confirmation = message
  }

  var body: some View {
    let name = device.name.standLabel
    HStack(spacing: StandDesign.Space.related) {
      Button(action: book) {
        HStack(spacing: StandDesign.Space.related) {
          RowLabel(
            symbol: device.platform.symbol,
            title: name,
            detail: detail,
            confirmation: confirmation
          )
          status.frame(minWidth: StandDesign.Layout.actions)
          Text(actionTitle)
            .font(StandDesign.TypeStyle.action)
            .lineLimit(1)
            .underline(hovering)
            .fixedSize()
            .frame(minWidth: StandDesign.Layout.action)
        }
        .frame(minHeight: StandDesign.Layout.row)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { hovering = $0 }
      .accessibilityLabel("\(name), \(detail), \(status.text), \(actionTitle)")
      .help("\(name) \(actionTitle)\n\(detail)\n\(device.id)")
      let more = Menu {
        Button(lang("Copy Device ID")) { copy(device.id, message: lang("Device ID copied")) }
        Button(lang("Copy Reservation Command")) {
          let target = device.key.replacingOccurrences(of: "'", with: "'\\''")
          copy(
            "devicestand" + (remote.map { " --host \($0.sshAlias)" } ?? "")
              + " acquire \(device.platform.rawValue) --minutes 10"
              + " --device '\(target)' --json",
            message: lang("Reservation command copied")
          )
        }
        if remote == nil {
          Divider()
          Group {
            if device.booted {
              Button(lang("Shut Down") + "…") { manage(.shutdown) }
            } else {
              Button(lang("Start")) { manage(.start) }
            }
            Button(lang("Delete") + "…", role: .destructive) { manage(.delete) }
              .disabled(device.booted)
          }
          .disabled(holder != nil || device.blocker == "live-owner")
        }
      } label: {
        Label(lang("Options for \(name)"), systemImage: "ellipsis")
          .labelStyle(.iconOnly)
          .font(StandDesign.TypeStyle.label)
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .frame(width: StandDesign.Layout.accessory, height: StandDesign.Layout.accessory)
      .help(lang("Options for \(name)"))
      if #available(macOS 26, *) {
        more.glassEffect(.regular.interactive(), in: .circle)
      } else {
        more
      }
    }
    .task(id: confirmation) {
      guard confirmation != nil else { return }
      do {
        try await Task.sleep(for: .seconds(1.5))
        confirmation = nil
      } catch {}
    }
  }
}

struct RequestRow: View {
  @Environment(\.appLanguage) private var lang
  let ticket: Request
  let model: Dashboard
  let scope: Dashboard.DeviceScope
  let position: Int?

  var body: some View {
    let target = scope.board.inventory.devices.first { $0.key == ticket.target }
    let name = (ticket.reservation?.device.name ?? target?.name ?? ticket.targetLabel).standLabel
    HStack(spacing: StandDesign.Space.related) {
      RowLabel(
        symbol: ticket.requester.symbol,
        title: ticket.owner,
        detail: name
      )
      .help("\(ticket.owner)\n\(name)")
      VStack(alignment: .leading, spacing: StandDesign.Layout.detailGap) {
        if let position {
          let protected = ticket.protected(by: scope.board.settings)
          StandBadge(
            text: protected ? lang("#\(position) Priority") : lang("#\(position)"),
            color: protected ? StandDesign.ink : StandDesign.busy
          )
          .help(lang("Times skipped for this device: \(ticket.bypasses ?? 0)"))
          HStack(spacing: StandDesign.Space.related) {
            Text(lang.time(ticket.createdAt, style: .shortened)).standNote()
            Text(lang("\(ticket.estimatedMinutes) min")).standNote()
          }
        } else if let end = ticket.reservation?.expiresAt {
          Text(lang("Until \(lang.time(end))")).standNote()
        } else {
          Text(lang("Until command ends")).standNote()
        }
      }
      .monospacedDigit()
      .frame(width: StandDesign.Layout.requestDetails, alignment: .leading)
      HStack(spacing: StandDesign.Space.related) {
        if ticket.source == .app {
          if ticket.reservation != nil {
            Button("+" + lang("\(15) min")) {
              Task {
                _ = await model.submit(hostId: scope.id) {
                  try Stand.changeManual(id: ticket.id, extend: 900)
                }
              }
            }
            .frame(minWidth: StandDesign.Layout.action)
            .accessibilityLabel(lang("Extend \(ticket.owner) by 15 minutes"))
          }
          let action = ticket.reservation == nil ? lang("Cancel") : lang("Release")
          Button(action) {
            Task {
              _ = await model.submit(hostId: scope.id) { try Stand.changeManual(id: ticket.id) }
            }
          }
          .frame(minWidth: StandDesign.Layout.accessory)
          .accessibilityLabel("\(ticket.owner) \(action)")
        } else {
          Label(
            ticket.requester == .cli ? lang("CLI only") : ticket.requester.title,
            systemImage: "lock"
          )
          .font(StandDesign.TypeStyle.note)
          .foregroundStyle(StandDesign.muted)
          .lineLimit(1)
          .help(lang("Use the requesting CLI to release the device or cancel the wait."))
        }
      }
      .buttonStyle(.borderless)
      .disabled(model.saving)
      .fixedSize()
      .frame(minWidth: StandDesign.Layout.actions, alignment: .trailing)
    }
  }
}

extension RequestApp {
  var symbol: String { self == .deviceStand ? "person" : "terminal" }
}
