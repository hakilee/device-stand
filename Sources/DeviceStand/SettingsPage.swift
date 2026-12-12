import DeviceStandCore
import SwiftUI

struct SettingsPage: View {
  enum Tab: String, CaseIterable {
    case general = "일반"
    case devices = "기기"
    case queue = "대기열"

    var subtitle: String {
      switch self {
      case .general: "변경 사항은 이 Mac에 바로 적용됩니다."
      case .devices: "앱과 CLI가 같은 기기 상한을 사용합니다."
      case .queue: "기기가 비었을 때 먼저 배정할 작업을 정합니다."
      }
    }
  }

  struct Editor {
    var tab = Tab.general
    var iosLimit: NumberInput?
    var androidLimit: NumberInput?
    var policy: QueuePolicy?
    var agingMinutes: NumberInput?
    var maxBypasses: NumberInput?

    func apply(to settings: inout PoolSettings) {
      switch tab {
      case .general: break
      case .devices:
        if let limit = iosLimit?.value { settings.iosLimit = limit }
        if let limit = androidLimit?.value { settings.androidLimit = limit }
      case .queue:
        if let policy { settings.policy = policy }
        if let minutes = agingMinutes?.value { settings.agingMinutes = minutes }
        if let bypasses = maxBypasses?.value { settings.maxBypasses = bypasses }
      }
    }

    mutating func discard(_ tab: Tab) {
      switch tab {
      case .general: break
      case .devices:
        iosLimit = nil
        androidLimit = nil
      case .queue:
        policy = nil
        agingMinutes = nil
        maxBypasses = nil
      }
    }
  }

  let model: Dashboard
  @Binding var editor: Editor
  @Binding var showInMenuBar: Bool

  private var settings: PoolSettings { model.board.settings }

  var body: some View {
    if editor.tab == .general {
      GeneralSettings(showInMenuBar: $showInMenuBar)
    } else if let error = model.offline {
      Text(error.standLabel).standNote(color: StandDesign.alert)
    } else if model.loading {
      ProgressView().frame(maxWidth: .infinity)
    } else {
      VStack(alignment: .leading, spacing: StandDesign.Layout.cardGap) {
        if editor.tab == .devices { devices } else { queue }
      }
      .disabled(model.saving)
    }
  }

  private var devices: some View {
    let ios = number($editor.iosLimit, saved: settings.iosLimit, in: 0...Int.max)
    let android = number($editor.androidLimit, saved: settings.androidLimit, in: 0...Int.max)
    return Group {
      StandCard(title: "플랫폼별 상한") {
        count(
          "iOS 시뮬레이터",
          symbol: Platform.ios.symbol,
          input: ios,
          unit: "대",
          detail: "등록된 기기 \(model.board.deviceCount(.ios))대"
        )
        .modifier(ListRow(first: true))
        count(
          "Android 에뮬레이터",
          symbol: Platform.android.symbol,
          input: android,
          unit: "대",
          detail: "등록된 기기 \(model.board.deviceCount(.android))대"
        )
        .modifier(ListRow(first: false))
        Text(
          "꺼진 기기도 상한에 포함됩니다. 0대로 설정하면 기존 기기와 예약은 유지하고 새 배정만 중지합니다. 새 iOS 기기는 처음 한 번만 자동으로 부팅합니다."
        )
        .standNote()
        .padding(.vertical, StandDesign.Space.related)
      }
      actions(
        changed: editor.iosLimit != nil || editor.androidLimit != nil,
        valid: ios.wrappedValue.value != nil && android.wrappedValue.value != nil
      ) {
        let defaults = PoolSettings()
        ios.wrappedValue.text = String(defaults.iosLimit)
        android.wrappedValue.text = String(defaults.androidLimit)
      }
    }
  }

  private var queue: some View {
    let policy = Binding(
      get: { editor.policy ?? settings.policy },
      set: { editor.policy = $0 == settings.policy ? nil : $0 }
    )
    let minutes = number(
      $editor.agingMinutes,
      saved: settings.agingMinutes,
      in: PoolSettings.agingRange
    )
    let bypasses = number($editor.maxBypasses, saved: settings.maxBypasses, in: 1...Int.max)
    let balanced = policy.wrappedValue == .balanced
    return Group {
      StandCard(title: "배정 순서") {
        HStack(spacing: StandDesign.Space.related) {
          RowLabel(
            symbol: "arrow.up.arrow.down",
            title: "우선순위",
            detail: balanced ? "사용 시간이 짧은 작업부터 배정합니다." : "먼저 요청한 작업부터 배정합니다."
          )
          StandSegments(title: "배정 순서", selection: policy, label: \.title)
        }
        .modifier(ListRow(first: true))
        if balanced {
          count(
            "대기 보호 시간",
            symbol: "clock",
            input: minutes,
            unit: "분",
            detail: "이 시간 이상 기다린 작업을 우선합니다."
          )
          .modifier(ListRow(first: false))
          count(
            "허용할 추월 횟수",
            symbol: "arrow.turn.up.right",
            input: bypasses,
            unit: "회",
            detail: "뒤에 온 작업이 먼저 배정될 수 있는 횟수입니다."
          )
          .modifier(ListRow(first: false))
          Text("두 조건 중 하나라도 충족한 작업을 먼저 배정합니다. 보호받는 작업끼리는 접수순입니다.")
            .standNote()
            .padding(.vertical, StandDesign.Space.related)
        }
      }
      actions(
        changed: editor.policy != nil || editor.agingMinutes != nil || editor.maxBypasses != nil,
        valid: !balanced
          || (minutes.wrappedValue.value != nil && bypasses.wrappedValue.value != nil)
      ) {
        let defaults = PoolSettings()
        policy.wrappedValue = defaults.policy
        minutes.wrappedValue.text = String(defaults.agingMinutes)
        bypasses.wrappedValue.text = String(defaults.maxBypasses)
      }
    }
  }

  private func number(
    _ edit: Binding<NumberInput?>,
    saved: Int,
    in range: ClosedRange<Int>
  ) -> Binding<NumberInput> {
    let original = NumberInput(saved, in: range)
    return Binding(
      get: { edit.wrappedValue ?? original },
      set: { edit.wrappedValue = $0 == original ? nil : $0 }
    )
  }

  private func count(
    _ title: String,
    symbol: String,
    input: Binding<NumberInput>,
    unit: String,
    detail: String
  ) -> some View {
    let range = input.wrappedValue.range
    let invalid = input.wrappedValue.value == nil
    let error =
      range.upperBound == Int.max
      ? "\(range.lowerBound) 이상의 정수를 입력하세요."
      : "\(range.lowerBound)~\(range.upperBound) 사이의 정수를 입력하세요."
    return HStack(spacing: StandDesign.Space.related) {
      RowLabel(
        symbol: symbol,
        title: title,
        detail: invalid ? error : detail,
        detailColor: invalid ? StandDesign.alert : StandDesign.muted
      )
      NumberField(label: title, input: input, unit: unit)
    }
  }

  private func actions(changed: Bool, valid: Bool, restore: @escaping () -> Void) -> some View {
    HStack(spacing: StandDesign.Space.related) {
      Button("기본값 복원", action: restore)
      Spacer()
      if changed {
        Button("되돌리기") { editor.discard(editor.tab) }
      }
      Button("저장") {
        Task { [draft = editor] in
          let saved = await model.submit {
            try Stand.configure(draft.apply)
          }
          if saved { editor.discard(draft.tab) }
        }
      }
      .buttonStyle(.borderedProminent)
      .tint(StandDesign.ink)
      .keyboardShortcut("s")
      .disabled(!valid || !changed)
    }
  }
}
