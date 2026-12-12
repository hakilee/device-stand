import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
  @Binding var showInMenuBar: Bool
  @Environment(\.scenePhase) private var phase
  @State private var status = SMAppService.Status.notRegistered
  @State private var error: String?

  private var launchAtLogin: Binding<Bool> {
    Binding(
      get: { status == .enabled },
      set: { enabled in
        error = nil
        if enabled && status == .requiresApproval {
          SMAppService.openSystemSettingsLoginItems()
          return
        }
        do {
          if enabled {
            try SMAppService.mainApp.register()
          } else {
            try SMAppService.mainApp.unregister()
          }
        } catch {
          self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
      }
    )
  }

  var body: some View {
    StandCard(title: "실행 및 표시") {
      Toggle(isOn: launchAtLogin) {
        RowLabel(
          symbol: "power",
          title: "로그인 시 자동 실행",
          detail: status == .requiresApproval
            ? "시스템 설정의 로그인 항목에서 허용하세요." : "Mac에 로그인할 때 DeviceStand를 엽니다.",
          detailColor: status == .requiresApproval ? StandDesign.busy : StandDesign.muted
        )
      }
      .accessibilityLabel("로그인 시 자동 실행")
      .modifier(ListRow(first: true))

      if status == .requiresApproval || error != nil {
        VStack(alignment: .leading, spacing: StandDesign.Space.related) {
          if let error { Text(error).standNote(color: StandDesign.alert) }
          Button("로그인 항목 열기") { SMAppService.openSystemSettingsLoginItems() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, StandDesign.Layout.icon + StandDesign.Layout.iconGap)
        .padding(.bottom, StandDesign.Space.related)
      }

      Toggle(isOn: $showInMenuBar) {
        RowLabel(
          symbol: "menubar.rectangle",
          title: "메뉴 막대에 표시",
          detail: showInMenuBar
            ? "메뉴 막대에서 기기 상태와 대기열을 확인합니다." : "아이콘을 숨겨도 Dock에서 앱을 다시 열 수 있습니다."
        )
      }
      .accessibilityLabel("메뉴 막대에 표시")
      .modifier(ListRow(first: false))
    }
    .toggleStyle(.switch)
    .onChange(of: phase, initial: true) {
      status = SMAppService.mainApp.status
      if phase == .active { error = nil }
    }
  }
}
