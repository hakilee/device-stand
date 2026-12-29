import AppKit
import DeviceStandCore
import SwiftUI

extension EnvironmentValues {
  @Entry var appLanguage = AppLanguage.current
}

enum StandDesign {
  static let canvas = neutral(0xFF, 0x19)
  static let card = neutral(0xF7, 0x23)
  static let navigation = neutral(0xF1, 0x26)
  static let ink = neutral(0x14, 0xF7)
  static let muted = neutral(0x68, 0xB7)
  static let hairline = neutral(0xE4, 0x3B)
  static let available = adaptive(0x237555, 0x70CE9F)
  static let busy = adaptive(0x95500F, 0xF6B775)
  static let alert = adaptive(0xAE342B, 0xFF9A90)

  static func hostColor(_ id: String) -> Color {
    if id == "local" { return adaptive(0x245B9D, 0xA3C7FF) }
    let palette = [
      adaptive(0x176B68, 0x7AD7CF),
      adaptive(0x82541C, 0xF1BD77),
      adaptive(0x86506A, 0xEFA8C7),
      adaptive(0x4C6334, 0xB9D294),
    ]
    let index = id.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
    return palette[index & (palette.count - 1)]
  }

  private static func neutral(_ light: UInt8, _ dark: UInt8) -> Color {
    adaptive(Int(light) * 0x010101, Int(dark) * 0x010101)
  }

  private static func adaptive(_ light: Int, _ dark: Int) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(hex >> 16) / 255,
          green: CGFloat((hex >> 8) & 255) / 255,
          blue: CGFloat(hex & 255) / 255,
          alpha: 1
        )
      }
    )
  }

  enum TypeStyle {
    static let title = Font.title.bold()
    static let sheet = Font.title2.bold()
    static let section = Font.title3.weight(.semibold)
    static let rowSymbol = Font.title2
    static let label = Font.body.weight(.medium)
    static let body = Font.body
    static let action = Font.body.weight(.semibold)
    static let menuCount = Font.caption.weight(.semibold).monospacedDigit()
    static let note = Font.callout
    static let code = Font.body.monospaced()
  }

  enum Space {
    static let caption: CGFloat = 2
    static let tight: CGFloat = 4
    static let related: CGFloat = 8
    static let row: CGFloat = 12
    static let field: CGFloat = 16
    static let section: CGFloat = 24
  }

  enum Layout {
    static let minimumWindow = CGSize(width: 780, height: 550)
    static let defaultWindow = CGSize(width: 960, height: 640)
    static let sheetWidth: CGFloat = 480
    static let inset = Space.section
    static let heading: CGFloat = 46
    static let rule: CGFloat = 1
    static let sectionHeader: CGFloat = 36
    static let row: CGFloat = 56
    static let detailGap = Space.caption
    static let cardGap = Space.field
    static let cardRadius = Space.field
    static let icon = Space.section
    static let menuIcon: CGFloat = 24
    static let menuHeight: CGFloat = 18
    static let iconGap = Space.row
    static let accessory: CGFloat = 32
    static let number: CGFloat = 64
    static let requestDetails: CGFloat = 112
    static let action: CGFloat = 56
    static let actions = action + Space.related + accessory
  }

  enum Sidebar {
    static let brandGap = Space.tight
    static let defaultWidth = 216.0
    static let inset = Space.related
    static let row: CGFloat = 32
    static let listInset: CGFloat = 10
    static let radius: CGFloat = 20

    static func width(_ proposed: CGFloat) -> CGFloat {
      min(256, max(200, proposed))
    }
  }
}
