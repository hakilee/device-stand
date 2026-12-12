import Foundation
import ImageIO
import SwiftOperators
import SwiftParser
import SwiftSyntax

let messages = try PropertyListDecoder()
  .decode(
    [String: String].self,
    from: Data(
      contentsOf: URL(
        fileURLWithPath: "Sources/DeviceStandCore/Resources/en.lproj/Localizable.strings"
      )
    )
  )
let messageKeys = Set(messages.keys.map { $0.replacingOccurrences(of: "%lld", with: "%@") })

final class DesignLint: SyntaxVisitor {
  private let source: SourceLocationConverter
  private let app: Bool
  private let tokens: Bool
  private(set) var failed = false

  init(path: String, tree: SourceFileSyntax) {
    source = SourceLocationConverter(fileName: path, tree: tree)
    app = path.hasPrefix("Sources/DeviceStand/")
    tokens = path == "Sources/DeviceStand/DesignSystem.swift"
    super.init(viewMode: .sourceAccurate)
  }

  private func report(_ position: AbsolutePosition, _ message: String) {
    let location = source.location(for: position)
    print("\(location.file):\(location.line):\(location.column): error: \(message)")
    failed = true
  }

  override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
    for (trivia, start) in [
      (token.leadingTrivia, token.position),
      (token.trailingTrivia, token.endPositionBeforeTrailingTrivia),
    ] {
      var position = start
      for piece in trivia {
        if piece.isComment {
          report(position, "Remove the comment or express the constraint in code.")
        }
        position = position.advanced(by: piece.sourceLength.utf8Length)
      }
    }
    return .skipChildren
  }

  override func visit(_ expression: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
    var parent = expression.parent
    while let ancestor = parent, !ancestor.is(CodeBlockItemSyntax.self) {
      if ancestor.is(TernaryExprSyntax.self) {
        report(
          expression.questionMark.positionAfterSkippingLeadingTrivia,
          "[NestedTernary] Use if or switch instead of a nested ternary."
        )
        break
      }
      parent = ancestor.parent
    }
    return .visitChildren
  }

  override func visit(_ call: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
    if ["lang", "AppLanguage.current"].contains(call.calledExpression.trimmedDescription),
      let literal = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)
    {
      let key = literal.segments.map { $0.as(StringSegmentSyntax.self)?.content.text ?? "%@" }
        .joined()
      if !messageKeys.contains(key) {
        report(literal.positionAfterSkippingLeadingTrivia, "Missing localization: \(key)")
      }
    }
    guard app else { return .visitChildren }
    let member = call.calledExpression.as(MemberAccessExprSyntax.self)
    let name = member?.declName.baseName.text ?? call.calledExpression.trimmedDescription
    let position = call.calledExpression.endPositionBeforeTrailingTrivia
    if name == "StandCard" {
      var parent = call.parent
      while let ancestor = parent {
        if ancestor.as(FunctionCallExprSyntax.self)?.calledExpression.trimmedDescription
          == "StandCard"
        {
          report(position, "Use rows inside a StandCard, not another card.")
          break
        }
        parent = ancestor.parent
      }
    }
    if name == "fontDesign" || name == "system",
      call.arguments.contains(where: { $0.expression.trimmedDescription == ".serif" })
    {
      report(position, "Use the system sans-serif type styles.")
    }
    if name == "system" && call.arguments.contains(where: { $0.label?.text == "size" }) {
      report(position, "Use a semantic type style instead of a fixed font size.")
    }
    if name == "textFieldStyle", let style = call.arguments.first?.expression,
      [".plain", "PlainTextFieldStyle()"].contains(style.trimmedDescription)
    {
      report(style.positionAfterSkippingLeadingTrivia, "Keep the native text field and focus ring.")
    }
    guard !tokens else { return .visitChildren }
    if ["Color", "NSColor", "Font"].contains(name) {
      report(position, "Define colors and text styles in StandDesign.")
    }
    let styleModifier = [
      "font", "foregroundStyle", "foregroundColor", "tint", "fill", "background",
    ]
    .contains(name)
    for argument in call.arguments {
      let value = argument.expression
      let label = argument.label?.text
      if label == "font" || (label == nil && styleModifier),
        value.trimmedDescription.hasPrefix(".")
      {
        report(value.positionAfterSkippingLeadingTrivia, "Use a StandDesign style.")
      }
      guard
        ["padding", "frame", "lineSpacing"].contains(name)
          || ["spacing", "cornerRadius", "lineWidth"].contains(label ?? "")
      else { continue }
      let number = value.as(PrefixOperatorExprSyntax.self)?.expression ?? value
      if (number.is(IntegerLiteralExprSyntax.self) || number.is(FloatLiteralExprSyntax.self))
        && number.trimmedDescription != "0"
      {
        report(
          value.positionAfterSkippingLeadingTrivia,
          "Use a StandDesign layout or spacing token."
        )
      }
    }
    return .visitChildren
  }

  override func visit(_ member: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
    guard app && !tokens, let base = member.base?.as(DeclReferenceExprSyntax.self),
      ["Color", "NSColor", "Font"].contains(base.baseName.text),
      member.declName.baseName.text != "clear"
    else { return .visitChildren }
    report(member.positionAfterSkippingLeadingTrivia, "Use a StandDesign color or text style.")
    return .visitChildren
  }
}

var failed = false
for directory in ["Sources", "Tests", "scripts"] {
  for file in try FileManager.default.subpathsOfDirectory(atPath: directory).sorted()
  where file.hasSuffix(".swift") {
    let path = directory + "/" + file
    let tree = Parser.parse(source: try String(contentsOfFile: path, encoding: .utf8))
    let lint = DesignLint(path: path, tree: tree)
    let folded = OperatorTable.standardOperators.foldAll(tree) { error in
      print("\(path): warning: \(error.message)")
    }
    lint.walk(folded)
    if lint.failed { failed = true }
  }
}

let foreground = "Design/Foreground"
for file in try FileManager.default.contentsOfDirectory(atPath: foreground)
where file.hasSuffix(".png") {
  let path = "\(foreground)/\(file)"
  guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
    let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
    properties[kCGImagePropertyPixelHeight as String] as? Int == width,
    properties[kCGImagePropertyHasAlpha as String] as? Bool == true
  else {
    print("\(path): error: Expected a square foreground PNG with an alpha channel.")
    failed = true
    continue
  }
}

let icons = "Design/Icons"
let icon = "\(icons)/02-relay/DeviceStand.icon"
var values: [Any] = []
for name in try FileManager.default.contentsOfDirectory(atPath: icons).sorted()
where !name.hasPrefix(".") {
  let path = "\(icons)/\(name)/DeviceStand.icon"
  let data = try Data(contentsOf: URL(fileURLWithPath: "\(path)/icon.json"))
  guard let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
    let groups = manifest["groups"] as? [[String: Any]], groups.count == 1,
    groups.first?["name"] as? String == "Foreground",
    let layers = groups.first?["layers"] as? [[String: Any]],
    layers.count == 2,
    layers.compactMap({ $0["image-name"] as? String }) == ["Ink.svg", "Paper.svg"]
  else {
    print("\(path): error: Expected one Foreground group with Ink.svg above Paper.svg.")
    failed = true
    continue
  }
  if path == icon { values.append(manifest) }
  for image in ["Ink.svg", "Paper.svg"]
  where !FileManager.default.isReadableFile(atPath: "\(path)/Assets/\(image)") {
    print("\(path): error: Missing \(image).")
    failed = true
  }
}

while let item = values.popLast() {
  if let object = item as? [String: Any] {
    values.append(contentsOf: object.values)
  } else if let array = item as? [Any] {
    values.append(contentsOf: array)
  } else if let color = item as? String, color.hasPrefix("extended-srgb:") {
    let components = color.dropFirst("extended-srgb:".count).split(separator: ",")
      .compactMap {
        Double($0)
      }
    if components.count != 4 || Set(components.prefix(3)).count != 1 {
      print("\(icon)/icon.json: error: Relay needs a neutral RGB color, found '\(color)'.")
      failed = true
    }
  }
}
for layer in ["Ink", "Paper"] {
  let path = "\(icon)/Assets/\(layer).svg"
  let svg = try XMLDocument(contentsOf: URL(fileURLWithPath: path))
  let paths = try svg.nodes(forXPath: "//*[local-name()='path']")
  guard !paths.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
  for element in paths {
    let fill = (element as? XMLElement)?.attribute(forName: "fill")?.stringValue ?? ""
    guard fill.count == 7, fill.first == "#", let rgb = Int(fill.dropFirst(), radix: 16),
      rgb == (rgb & 255) * 0x010101
    else {
      print("\(path): error: Relay needs a neutral RGB fill, found '\(fill)'.")
      failed = true
      continue
    }
  }
}
if failed { exit(1) }
print("Swift and DeviceStand design checks passed.")
