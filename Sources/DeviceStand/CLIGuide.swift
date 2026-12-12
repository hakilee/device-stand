import SwiftUI

struct CLIGuide: View {
  var body: some View {
    command("기기와 대기열 확인", "devicestand status")
    command(
      "iOS 기기를 10분간 예약",
      "devicestand acquire ios --minutes 10 --owner 'UI' --json",
      note: "Android는 ios 대신 android를 입력하세요. T3에서는 device_list로 배정된 기기를 확인하고 device_open으로 엽니다."
    )
    command(
      "예약 반납",
      "devicestand release '예약키'",
      note: "직접 연 세션만 device_close로 닫은 뒤, 예약키를 발급받은 lease 값으로 바꿔 실행하세요."
    )
    command("명령이 끝나면 자동 반납", "devicestand run android --minutes 5 -- printenv DEVICESTAND_ID")
  }

  private func command(_ title: String, _ value: String, note: String? = nil) -> some View {
    StandCard(title: title) {
      CopyButton(value: value, title: "\(title) 명령 복사")
    } content: {
      VStack(alignment: .leading, spacing: StandDesign.Space.related) {
        Text(value)
          .font(StandDesign.TypeStyle.code)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
        if let note { Text(note).standNote() }
      }
      .padding(.bottom, StandDesign.Space.related)
    }
  }
}

private struct CopyButton: View {
  let value: String
  let title: String
  @State private var copied = false

  var body: some View {
    Button {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(value, forType: .string)
      copied = true
    } label: {
      Image(systemName: copied ? "checkmark" : "doc.on.doc")
        .foregroundStyle(copied ? StandDesign.available : StandDesign.muted)
        .frame(width: StandDesign.Layout.accessory, height: StandDesign.Layout.accessory)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(copied ? "복사했습니다" : title + ": " + value)
    .accessibilityLabel(copied ? "복사했습니다" : title)
    .task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .seconds(1.4))
      copied = false
    }
  }
}
