import DeviceStandCore
import SwiftUI

struct CLIGuide: View {
  @Environment(\.appLanguage) private var lang

  var body: some View {
    command(lang("Check devices and the queue"), "devicestand status")
    command(
      lang("Reserve an iOS device for 10 minutes"),
      "devicestand acquire ios --minutes 10 --owner 'UI' --json",
      note: lang(
        "For Android, replace ios with android. In T3, find your assigned device with device_list and open it with device_open."
      )
    )
    command(
      lang("Release a device"),
      "devicestand release 'LEASE'",
      note: lang(
        "Close only your own session with device_close. Replace LEASE with the lease value returned by acquire."
      )
    )
    command(
      lang("Release automatically when a command finishes"),
      "devicestand run android --minutes 5 -- printenv DEVICESTAND_ID"
    )
  }

  private func command(_ title: String, _ value: String, note: String? = nil) -> some View {
    StandCard(title: title) {
      CopyButton(value: value, title: lang("Copy command: \(title)"))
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
  @Environment(\.appLanguage) private var lang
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
    .help(copied ? lang("Copied") : title + "\n" + value)
    .accessibilityLabel(copied ? lang("Copied") : title)
    .task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .seconds(1.4))
      copied = false
    }
  }
}
