import DeviceStandCore
import SwiftUI

struct ReservationHistory: View {
  private struct Load: Equatable {
    let query: HistoryQuery
    let revision: UUID?
    let attempt: Int
  }

  let revision: UUID?
  let navigate: () -> Void
  @State private var query: HistoryQuery
  @State private var result: HistoryPage?
  @State private var failure: String?
  @State private var attempt = 0
  @State private var expanded = true

  init(revision: UUID?, preview: Bool, navigate: @escaping () -> Void) {
    self.revision = revision
    self.navigate = navigate
    _query = State(initialValue: HistoryQuery(page: preview ? nil : 1))
  }

  var body: some View {
    let load = Load(query: query, revision: revision, attempt: attempt)
    Group {
      if query.page == nil {
        StandCard(title: "완료", expanded: $expanded) {
          if let result { StandBadge(text: "\(result.total)건") }
        } content: {
          rows
          if let result, result.total > HistoryPage.previewCount {
            Button("더 보기", action: navigate)
              .help("완료 내역 \(result.total)건 모두 보기")
              .frame(maxWidth: .infinity, minHeight: StandDesign.Layout.row)
          }
        }
      } else {
        archive
      }
    }
    .task(id: load) {
      failure = nil
      do {
        let next =
          try await Task.detached(priority: .userInitiated) {
            try Stand.history(load.query)
          }
          .value
        guard !Task.isCancelled else { return }
        result = next
      } catch {
        guard !Task.isCancelled else { return }
        result = nil
        failure = error.localizedDescription
      }
    }
  }

  private var archive: some View {
    VStack(alignment: .leading, spacing: StandDesign.Layout.cardGap) {
      PageHeading(
        title: "완료 내역",
        subtitle: result.map { "총 \($0.total)건" } ?? "완료된 예약을 확인합니다."
      ) {
        Button("작업 대기열", systemImage: "chevron.backward", action: navigate)
          .modifier(GlassAction())
          .keyboardShortcut("[")
      }
      .padding(.horizontal, StandDesign.Layout.inset)
      HStack(spacing: StandDesign.Space.related) {
        Picker("요청 앱", selection: $query.requester) {
          Text("모든 요청 앱").tag(RequestApp?.none)
          ForEach(RequestApp.allCases, id: \.self) { app in
            Text(app.title).tag(Optional(app))
          }
        }
        .onChange(of: query.requester) { query.page = 1 }
        Picker("플랫폼", selection: $query.platform) {
          Text("모든 플랫폼").tag(Platform?.none)
          ForEach(Platform.allCases, id: \.self) { platform in
            Text(platform.title).tag(Optional(platform))
          }
        }
        .onChange(of: query.platform) { query.page = 1 }
        Spacer(minLength: 0)
        if let result, result.pages > 1 {
          Text("\(result.page) / \(result.pages)")
            .font(StandDesign.TypeStyle.note)
            .monospacedDigit()
            .foregroundStyle(StandDesign.muted)
            .accessibilityLabel("\(result.pages)페이지 중 \(result.page)페이지")
          ControlGroup {
            Button("이전 페이지", systemImage: "chevron.backward") { query.page = result.page - 1 }
              .disabled(result.page <= 1)
            Button("다음 페이지", systemImage: "chevron.forward") { query.page = result.page + 1 }
              .disabled(result.page >= result.pages)
          }
          .labelStyle(.iconOnly)
          .fixedSize()
        }
      }
      .labelsHidden()
      .pickerStyle(.menu)
      .padding(.horizontal, StandDesign.Layout.inset)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) { rows }
          .modifier(CardSurface())
          .padding([.horizontal, .bottom], StandDesign.Layout.inset)
      }
      .id(query)
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  @ViewBuilder private var rows: some View {
    if let failure {
      HStack {
        Text(failure).standNote(color: StandDesign.alert)
        Button("다시 시도") { attempt += 1 }
      }
      .frame(minHeight: StandDesign.Layout.row)
    } else if let result {
      if result.records.isEmpty {
        EmptyRow(message: query.page == nil ? "완료된 예약이 없습니다." : "조건에 맞는 예약이 없습니다.")
      }
      ForEach(result.records) { entry in
        CompletedRow(entry: entry)
          .modifier(ListRow(first: entry.id == result.records.first?.id))
      }
    } else {
      ProgressView()
        .controlSize(.small)
        .frame(maxWidth: .infinity, minHeight: StandDesign.Layout.row)
    }
  }
}

private struct CompletedRow: View {
  let entry: CompletedReservation

  private var reason: String {
    switch entry.reason {
    case .returned: "반납"
    case .expired: "시간 만료"
    case .commandEnded: "명령 종료"
    }
  }

  var body: some View {
    HStack(spacing: StandDesign.Space.related) {
      RowLabel(
        symbol: entry.requester.symbol,
        title: entry.owner,
        detail: entry.deviceName.standLabel
      )
      VStack(alignment: .leading, spacing: StandDesign.Layout.detailGap) {
        Text(entry.requester.title).font(StandDesign.TypeStyle.label)
        let date = entry.endedAt.formatted(
          .dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits)
        )
        Text("\(date) \(entry.endedAt.formatted(date: .omitted, time: .shortened))")
          .lineLimit(1)
          .minimumScaleFactor(0.9)
          .font(StandDesign.TypeStyle.note)
          .monospacedDigit()
          .foregroundStyle(StandDesign.muted)
      }
      .frame(width: StandDesign.Layout.requestDetails, alignment: .leading)
      StandBadge(text: reason).frame(width: StandDesign.Layout.actions, alignment: .trailing)
    }
    .accessibilityElement(children: .combine)
    .help(
      """
      \(entry.owner)
      \(entry.platform.title) / \(entry.deviceName.standLabel)
      \(entry.since.formatted()) – \(entry.endedAt.formatted())
      """
    )
  }
}
