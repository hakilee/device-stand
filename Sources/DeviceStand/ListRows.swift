import DeviceStandCore
import SwiftUI

struct DeviceRow: View {
  let device: Device
  let holder: Request?
  let atLimit: Bool
  let book: () -> Void
  @State private var hovering = false
  @State private var confirmation: String?

  private var actionTitle: String {
    holder == nil && device.blocker == nil && !atLimit ? "예약" : "대기 신청"
  }

  private var status: StandBadge {
    if device.blocker == "unknown" { return StandBadge(text: "확인 불가", color: StandDesign.alert) }
    if holder != nil { return StandBadge(text: "예약 중", color: StandDesign.ink) }
    if device.blocker != nil {
      return StandBadge(
        text: device.externalOwner == nil ? "준비 중" : "외부 사용 중",
        color: StandDesign.busy
      )
    }
    if atLimit { return StandBadge(text: "상한 도달") }
    return StandBadge(text: "사용 가능", color: StandDesign.available)
  }

  private var detail: String {
    let owners = [holder?.owner, device.externalOwner?.standLabel].compactMap { $0 }
    if !owners.isEmpty { return owners.joined(separator: ", ") }
    return "\(device.version) \(device.booted ? "실행 중" : "전원 꺼짐")"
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
            .frame(width: StandDesign.Layout.action)
        }
        .frame(minHeight: StandDesign.Layout.row)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { hovering = $0 }
      .accessibilityLabel("\(name), \(detail), \(status.text), \(actionTitle)")
      .help("\(name) \(actionTitle)\n\(detail)\n\(device.id)")
      Menu {
        Button("기기 ID 복사") { copy(device.id, message: "기기 ID를 복사했습니다") }
        Button("예약 명령 복사") {
          let target = device.key.replacingOccurrences(of: "'", with: "'\\''")
          copy(
            "devicestand acquire \(device.platform.rawValue) --minutes 10"
              + " --device '\(target)' --json",
            message: "예약 명령을 복사했습니다"
          )
        }
      } label: {
        Label("\(name) 복사 메뉴", systemImage: "ellipsis")
          .labelStyle(.iconOnly)
          .font(StandDesign.TypeStyle.label)
          .frame(width: StandDesign.Layout.accessory, height: StandDesign.Layout.accessory)
          .contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .frame(width: StandDesign.Layout.accessory, height: StandDesign.Layout.accessory)
      .help("\(name) 기기 ID 또는 예약 명령 복사")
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
  let ticket: Request
  let model: Dashboard
  let position: Int?

  var body: some View {
    let target = model.board.inventory.devices.first { $0.key == ticket.target }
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
          let protected = ticket.protected(by: model.board.settings)
          StandBadge(
            text: protected ? "\(position)순위 대기 보호" : "\(position)순위",
            color: protected ? StandDesign.ink : StandDesign.busy
          )
          .help("같은 기기 추월 \(ticket.bypasses ?? 0)회")
          HStack(spacing: StandDesign.Space.related) {
            Text("\(ticket.createdAt.formatted(date: .omitted, time: .shortened)) 접수").standNote()
            Text("\(ticket.estimatedMinutes)분").standNote()
          }
        } else if let end = ticket.reservation?.expiresAt {
          Text("\(end.formatted(date: .omitted, time: .standard)) 반납").standNote()
        } else {
          Text("명령 종료 시 반납").standNote()
        }
      }
      .monospacedDigit()
      .frame(width: StandDesign.Layout.requestDetails, alignment: .leading)
      HStack(spacing: StandDesign.Space.related) {
        if ticket.source == .app {
          if ticket.reservation != nil {
            Button("+15분") {
              Task { _ = await model.submit { try Stand.changeManual(id: ticket.id, extend: 900) } }
            }
            .frame(width: StandDesign.Layout.action)
            .accessibilityLabel("\(ticket.owner) 15분 연장")
          }
          let action = ticket.reservation == nil ? "취소" : "반납"
          Button(action) {
            Task { _ = await model.submit { try Stand.changeManual(id: ticket.id) } }
          }
          .frame(width: StandDesign.Layout.accessory)
          .accessibilityLabel("\(ticket.owner) \(action)")
        } else {
          Label(ticket.requester == .cli ? "CLI 관리" : ticket.requester.title, systemImage: "lock")
            .font(StandDesign.TypeStyle.note)
            .foregroundStyle(StandDesign.muted)
            .lineLimit(1)
            .help("요청한 CLI에서 반납하거나 대기를 취소하세요.")
        }
      }
      .buttonStyle(.borderless)
      .disabled(model.saving)
      .frame(width: StandDesign.Layout.actions, alignment: .trailing)
    }
  }
}

extension RequestApp {
  var symbol: String { self == .deviceStand ? "person" : "terminal" }
}
