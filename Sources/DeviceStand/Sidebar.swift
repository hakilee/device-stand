import AppKit
import SwiftUI

struct RelayMark: View {
  private static func layer(_ name: String) -> NSImage? {
    let url =
      Bundle.main.url(forResource: name, withExtension: "svg")
      ?? URL(fileURLWithPath: "Design/Icons/02-relay/DeviceStand.icon/Assets/\(name).svg")
    return NSImage(contentsOf: url)
  }

  private static let paper = layer("Paper")
  private static let ink = layer("Ink")
  private static var lastIcon: (waiting: Int, running: Int, image: NSImage)?

  static func menuIcon(waiting: Int, running: Int) -> NSImage {
    if let lastIcon, lastIcon.waiting == waiting, lastIcon.running == running {
      return lastIcon.image
    }
    let renderer = ImageRenderer(
      content:
        HStack(alignment: .bottom, spacing: StandDesign.Space.tight) {
          Image(
            nsImage: ink ?? NSImage(systemSymbolName: "infinity", accessibilityDescription: nil)
              ?? NSImage()
          )
          .renderingMode(.template)
          .resizable()
          .frame(
            width: StandDesign.Layout.menuIcon * 1254 / 826,
            height: StandDesign.Layout.menuIcon * 1254 / 826
          )
          .frame(width: StandDesign.Layout.menuIcon, height: StandDesign.Layout.menuHeight)
          HStack(spacing: StandDesign.Space.caption) {
            Image(systemName: "clock")
            Text(verbatim: String(waiting))
          }
          HStack(spacing: StandDesign.Space.caption) {
            Image(systemName: "play.fill")
            Text(verbatim: String(running))
          }
        }
        .font(StandDesign.TypeStyle.menuCount)
        .foregroundStyle(StandDesign.ink)
        .fixedSize()
    )
    let icon = NSImage(size: .zero)
    for scale: CGFloat in [1, 2] {
      renderer.scale = scale
      guard let image = renderer.cgImage else { continue }
      let bitmap = NSBitmapImageRep(cgImage: image)
      if scale == 1 { icon.size = bitmap.size }
      bitmap.size = icon.size
      icon.addRepresentation(bitmap)
    }
    icon.isTemplate = true
    lastIcon = (waiting, running, icon)
    return icon
  }

  var body: some View {
    let width = StandDesign.Layout.icon
    ZStack {
      if let paper = Self.paper, let ink = Self.ink {
        Image(nsImage: paper)
          .resizable()
        Image(nsImage: ink)
          .renderingMode(.template)
          .resizable()
          .foregroundStyle(StandDesign.ink)
      } else {
        Image(nsImage: NSApp.applicationIconImage).resizable()
      }
    }
    .frame(width: width * 1254 / 976, height: width * 1254 / 976)
    .frame(width: width, height: width * 792 / 976)
    .accessibilityHidden(true)
  }
}

struct SidebarSurface: View {
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: StandDesign.Sidebar.radius, style: .continuous)
    if #available(macOS 26, *) {
      Color.clear.glassEffect(.regular, in: shape)
    } else {
      shape.fill(StandDesign.navigation)
    }
  }
}

struct SidebarSelection: ViewModifier {
  let selected: Bool
  @State private var hovering = false
  @Environment(\.colorSchemeContrast) private var contrast

  func body(content: Content) -> some View {
    content
      .frame(maxWidth: .infinity, minHeight: StandDesign.Sidebar.row, alignment: .leading)
      .contentShape(Rectangle())
      .onHover { hovering = $0 }
      .listRowBackground(background)
  }

  private var background: some View {
    let shape = RoundedRectangle(cornerRadius: StandDesign.Sidebar.radius / 2, style: .continuous)
    return ZStack {
      if #available(macOS 26, *), selected {
        Color.clear.glassEffect(
          .regular.tint(StandDesign.ink.opacity(0.1)).interactive(),
          in: shape
        )
      } else if selected || hovering {
        shape.fill(StandDesign.ink.opacity(selected ? 0.14 : 0.05))
      }
      if selected && contrast == .increased {
        shape.strokeBorder(StandDesign.ink.opacity(0.6), lineWidth: StandDesign.Layout.rule)
      }
    }
    .background {
      if selected { SuppressListHighlight().allowsHitTesting(false) }
    }
    .padding(.horizontal, StandDesign.Sidebar.inset)
    .padding(.vertical, StandDesign.Layout.rule)
    .accessibilityHidden(true)
  }
}

private struct SuppressListHighlight: NSViewRepresentable {
  final class Anchor: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let list = enclosingScrollView?.documentView as? NSTableView,
        list.selectionHighlightStyle != .none
      else { return }
      list.selectionHighlightStyle = .none
    }
  }

  func makeNSView(context: Context) -> Anchor { Anchor() }
  func updateNSView(_ view: Anchor, context: Context) {}
}
