import SwiftUI

struct StandBadge: View {
  let text: String
  var color = StandDesign.muted
  var maximumWidth: CGFloat?

  var body: some View {
    Text(text)
      .font(StandDesign.TypeStyle.note.weight(.medium))
      .monospacedDigit()
      .lineLimit(1)
      .frame(maxWidth: maximumWidth, alignment: .leading)
      .foregroundStyle(color)
      .padding(.horizontal, StandDesign.Space.related)
      .padding(.vertical, StandDesign.Space.caption)
      .background(color.opacity(0.1), in: Capsule())
      .fixedSize()
  }
}

struct StandHostBadge: View {
  let name: String
  let id: String

  var body: some View {
    StandBadge(text: name, color: StandDesign.hostColor(id), maximumWidth: 156)
      .help(name)
  }
}

struct PageHeading<Actions: View>: View {
  let title: String
  let subtitle: String
  var hostBadge: StandHostBadge?
  @ViewBuilder let actions: Actions

  var body: some View {
    let heading = VStack(alignment: .leading, spacing: StandDesign.Space.tight) {
      HStack(spacing: StandDesign.Space.related) {
        hostBadge
        Text(title).standHeading(.h1, font: StandDesign.TypeStyle.title)
      }
      Text(subtitle)
        .font(StandDesign.TypeStyle.note)
        .monospacedDigit()
        .foregroundStyle(StandDesign.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
    let controls = HStack(spacing: StandDesign.Space.related) { actions }.fixedSize()
    ViewThatFits(in: .horizontal) {
      HStack(spacing: StandDesign.Space.field) {
        heading.frame(maxWidth: .infinity, alignment: .leading)
        controls
      }
      VStack(alignment: .leading, spacing: StandDesign.Space.related) {
        heading
        controls
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(minHeight: StandDesign.Layout.heading)
    .navigationTitle(title)
    .navigationSubtitle(subtitle)
  }
}

private struct SectionHeading<Accessory: View>: View {
  let title: String
  let accessory: Accessory
  let hostBadge: StandHostBadge?

  var body: some View {
    HStack(spacing: StandDesign.Space.related) {
      hostBadge
      Text(title).standHeading(.h2, font: StandDesign.TypeStyle.section)
      Spacer(minLength: 0)
      accessory
        .font(StandDesign.TypeStyle.note)
        .monospacedDigit()
        .foregroundStyle(StandDesign.muted)
    }
    .frame(minHeight: StandDesign.Layout.sectionHeader)
  }
}

struct CardSurface: ViewModifier {
  @Environment(\.colorSchemeContrast) private var contrast

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: StandDesign.Layout.cardRadius, style: .continuous)
    content
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, StandDesign.Space.field)
      .padding(.vertical, StandDesign.Space.related)
      .background(StandDesign.card, in: shape)
      .overlay {
        shape.strokeBorder(
          StandDesign.ink.opacity(contrast == .increased ? 0.3 : 0.05),
          lineWidth: StandDesign.Layout.rule
        )
        .allowsHitTesting(false)
      }
  }
}

struct StandCard<Accessory: View, Content: View>: View {
  let title: String
  var expanded: Binding<Bool>?
  var hostBadge: StandHostBadge?
  @ViewBuilder let accessory: Accessory
  @ViewBuilder let content: Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let expanded {
        DisclosureGroup(isExpanded: expanded) {
          VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
          SectionHeading(title: title, accessory: accessory, hostBadge: hostBadge)
            .contentShape(Rectangle())
            .onTapGesture {
              withAnimation(reduceMotion ? nil : .default) {
                expanded.wrappedValue.toggle()
              }
            }
        }
      } else {
        SectionHeading(title: title, accessory: accessory, hostBadge: hostBadge)
        content
      }
    }
    .modifier(CardSurface())
  }
}

extension StandCard where Accessory == EmptyView {
  init(title: String, @ViewBuilder content: () -> Content) {
    self.init(title: title, accessory: { EmptyView() }, content: content)
  }
}

struct EmptyRow: View {
  let message: String

  var body: some View {
    Text(message)
      .standNote()
      .frame(minHeight: StandDesign.Layout.row)
  }
}

struct ListRow: ViewModifier {
  let first: Bool

  func body(content: Content) -> some View {
    content
      .frame(minHeight: StandDesign.Layout.row)
      .overlay(alignment: .top) {
        if !first {
          StandDesign.hairline
            .opacity(0.6)
            .frame(height: StandDesign.Layout.rule)
            .padding(.leading, StandDesign.Layout.icon + StandDesign.Layout.iconGap)
            .allowsHitTesting(false)
        }
      }
  }
}

struct RowLabel: View {
  let symbol: String
  let title: String
  let detail: String
  var confirmation: String?
  var detailColor = StandDesign.muted

  var body: some View {
    HStack(spacing: StandDesign.Layout.iconGap) {
      Image(systemName: symbol)
        .font(StandDesign.TypeStyle.rowSymbol)
        .frame(width: StandDesign.Layout.icon)
        .foregroundStyle(StandDesign.muted)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: StandDesign.Layout.detailGap) {
        Text(title)
          .font(StandDesign.TypeStyle.label)
          .minimumScaleFactor(0.95)
          .lineLimit(1)
        Text(confirmation ?? detail)
          .font(StandDesign.TypeStyle.note)
          .foregroundStyle(confirmation == nil ? detailColor : StandDesign.available)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      .truncationMode(.middle)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension Text {
  func standHeading(_ level: AccessibilityHeadingLevel, font: Font) -> some View {
    self
      .font(font)
      .accessibilityHeading(level)
      .accessibilityAddTraits(.isHeader)
  }

  func standNote(color: Color = StandDesign.muted) -> some View {
    self
      .font(StandDesign.TypeStyle.note)
      .foregroundStyle(color)
      .lineSpacing(StandDesign.Layout.detailGap)
      .fixedSize(horizontal: false, vertical: true)
  }
}

extension String {
  var standLabel: String {
    let parts = components(separatedBy: " · ")
    guard parts.count > 1, let name = parts.first else { return self }
    return "\(name) (\(parts.dropFirst().joined(separator: ", ")))"
  }
}
