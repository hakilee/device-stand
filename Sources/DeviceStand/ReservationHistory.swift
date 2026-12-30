import DeviceStandCore
import SwiftUI

struct ReservationHistory: View {
  @Environment(\.appLanguage) private var lang
  private struct Load: Equatable {
    let host: RemoteHost?
    let query: HistoryQuery
    let revision: UUID?
    let attempt: Int
  }

  let host: RemoteHost?
  let hostBadge: StandHostBadge?
  let revision: UUID?
  let navigate: () -> Void
  @State private var query: HistoryQuery
  @State private var result: HistoryPage?
  @State private var failure: String?
  @State private var attempt = 0
  @State private var expanded = true

  init(
    host: RemoteHost?,
    hostBadge: StandHostBadge?,
    revision: UUID?,
    preview: Bool,
    navigate: @escaping () -> Void
  ) {
    self.host = host
    self.hostBadge = hostBadge
    self.revision = revision
    self.navigate = navigate
    _query = State(initialValue: HistoryQuery(page: preview ? nil : 1))
  }

  var body: some View {
    let load = Load(host: host, query: query, revision: revision, attempt: attempt)
    Group {
      if query.page == nil {
        StandCard(title: lang("Completed"), expanded: $expanded, hostBadge: hostBadge) {
          if let result { StandBadge(text: lang("\(result.total)")) }
        } content: {
          rows
          if let result, result.total > HistoryPage.previewCount {
            Button(lang("Show More"), action: navigate)
              .help(lang("View all completed reservations"))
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
            try RemoteHost.$current.withValue(load.host) {
              try Stand.history(load.query)
            }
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
        title: lang("Reservation History"),
        subtitle: result.map { lang("Total: \($0.total)") }
          ?? lang("Review completed reservations."),
        hostBadge: hostBadge
      ) {
        Button(lang("Task Queue"), systemImage: "chevron.backward", action: navigate)
          .modifier(GlassAction())
          .keyboardShortcut("[")
      }
      .padding(.horizontal, StandDesign.Layout.inset)
      HStack(spacing: StandDesign.Space.related) {
        Picker(lang("Requesting app"), selection: $query.requester) {
          Text(lang("All apps")).tag(RequestApp?.none)
          ForEach(RequestApp.allCases, id: \.self) { app in
            Text(app.title).tag(Optional(app))
          }
        }
        .onChange(of: query.requester) { query.page = 1 }
        Picker(lang("Platforms"), selection: $query.platform) {
          Text(lang("All platforms")).tag(Platform?.none)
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
            .accessibilityLabel(lang("Page \(result.page) of \(result.pages)"))
          ControlGroup {
            Button(lang("Previous Page"), systemImage: "chevron.backward") {
              query.page = result.page - 1
            }
            .disabled(result.page <= 1)
            Button(lang("Next Page"), systemImage: "chevron.forward") {
              query.page = result.page + 1
            }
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
        Button(lang("Try Again")) { attempt += 1 }
      }
      .frame(minHeight: StandDesign.Layout.row)
    } else if let result {
      if result.records.isEmpty {
        EmptyRow(
          message: query.page == nil
            ? lang("No completed reservations.") : lang("No matching reservations.")
        )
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
  @Environment(\.appLanguage) private var lang
  let entry: CompletedReservation

  private var reason: String {
    switch entry.reason {
    case .returned: lang("Released")
    case .expired: lang("Expired")
    case .commandEnded: lang("Command ended")
    case .borrowerExited: lang("Terminal closed")
    case .sessionClosed: lang("Session closed")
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
        Text(
          entry.endedAt,
          format: .dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour().minute()
        )
        .lineLimit(1)
        .minimumScaleFactor(0.9)
        .font(StandDesign.TypeStyle.note)
        .monospacedDigit()
        .foregroundStyle(StandDesign.muted)
      }
      .frame(minWidth: StandDesign.Layout.requestDetails, alignment: .leading)
      StandBadge(text: reason).frame(minWidth: StandDesign.Layout.actions, alignment: .trailing)
    }
    .accessibilityElement(children: .combine)
    .help(
      """
      \(entry.owner)
      \(entry.platform.title) / \(entry.deviceName.standLabel)
      \(entry.since.formatted(.dateTime.locale(lang.locale))) – \(entry.endedAt.formatted(.dateTime.locale(lang.locale)))
      """
    )
  }
}
