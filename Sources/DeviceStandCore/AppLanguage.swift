import Foundation

package enum AppLanguage: String, CaseIterable, Sendable {
  case english = "en"
  case korean = "ko"
  case japanese = "ja"
  case simplifiedChinese = "zh-Hans"
  case traditionalChinese = "zh-Hant"
  case spanish = "es"
  case french = "fr"
  case german = "de"
  case portuguese = "pt-BR"
  case russian = "ru"

  package static let preferenceKey = "appLanguage"

  package static func preferred(_ preferences: [String]) -> Self {
    Bundle.preferredLocalizations(from: allCases.map(\.rawValue), forPreferences: preferences)
      .compactMap(Self.init(rawValue:)).first ?? .english
  }

  package static var current: Self {
    let defaults = UserDefaults(suiteName: "dev.hakilee.DeviceStand")
    return defaults?.string(forKey: preferenceKey).flatMap(Self.init(rawValue:))
      ?? preferred(Locale.preferredLanguages)
  }

  package var name: String {
    switch self {
    case .english: "English"
    case .korean: "한국어"
    case .japanese: "日本語"
    case .simplifiedChinese: "简体中文"
    case .traditionalChinese: "繁體中文"
    case .spanish: "Español"
    case .french: "Français"
    case .german: "Deutsch"
    case .portuguese: "Português (Brasil)"
    case .russian: "Русский"
    }
  }

  package var locale: Locale {
    Locale(identifier: rawValue)
  }

  private static let bundles = Dictionary(
    uniqueKeysWithValues: allCases.compactMap { language -> (Self, Bundle)? in
      guard let url = Bundle.module.url(forResource: language.rawValue, withExtension: "lproj"),
        let bundle = Bundle(url: url)
      else { return nil }
      return (language, bundle)
    }
  )

  package func callAsFunction(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: Self.bundles[self], locale: locale)
  }

  package func time(_ date: Date, style: Date.FormatStyle.TimeStyle = .standard) -> String {
    date.formatted(Date.FormatStyle(date: .omitted, time: style).locale(locale))
  }
}
