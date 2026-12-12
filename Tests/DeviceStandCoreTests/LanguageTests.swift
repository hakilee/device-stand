import Foundation
import Testing

@testable import DeviceStandCore

struct LanguageTests {
  @Test func systemPreferencesRespectOrderRegionAndScript() {
    #expect(AppLanguage.preferred(["nl-NL", "ko-KR", "en-US"]) == .korean)
    #expect(AppLanguage.preferred(["zh-HK"]) == .traditionalChinese)
    #expect(AppLanguage.preferred(["zh-TW"]) == .traditionalChinese)
    #expect(AppLanguage.preferred(["zh-CN"]) == .simplifiedChinese)
    #expect(AppLanguage.preferred(["zh-SG"]) == .simplifiedChinese)
    #expect(AppLanguage.preferred(["zh-Hant-CN"]) == .traditionalChinese)
    #expect(AppLanguage.preferred(["pt-PT"]) == .portuguese)
    #expect(AppLanguage.preferred(["es-MX"]) == .spanish)
    #expect(AppLanguage.preferred(["nl-NL"]) == .english)
    #expect(AppLanguage.preferred([]) == .english)
  }

  @Test func interpolatedValuesFollowTheSelectedLanguage() {
    let total = 5
    let available = 2
    #expect(AppLanguage.korean("Available: \(available) of \(total)") == "5대 중 2대 사용 가능")
    #expect(AppLanguage.japanese("Available: \(available) of \(total)") == "5 台中 2 台が利用可能")
    #expect(AppLanguage.simplifiedChinese("All Devices") == "所有设备")
    #expect(AppLanguage.traditionalChinese("All Devices") == "所有裝置")
    #expect(AppLanguage.portuguese("All Devices") == "Todos os dispositivos")
    let name = "UI 100% %@"
    #expect(AppLanguage.korean("In Use") == "사용 중")
    #expect(AppLanguage.german("In use by \(name)") == "Wird von UI 100% %@ verwendet")
    var settings = PoolSettings()
    settings.maxBypasses = 1
    #expect(settings.prioritySummary(in: .english).contains("one skip"))
    settings.maxBypasses = 3
    #expect(settings.prioritySummary(in: .english).contains("3 skips"))
  }

  @Test func everyLanguageIncludesAllMessagesAndFormatArguments() throws {
    func strings(_ language: AppLanguage) throws -> [String: String] {
      let localization = try #require(
        Bundle.module.localizations.first {
          $0.caseInsensitiveCompare(language.rawValue) == .orderedSame
        }
      )
      let folder = try #require(
        Bundle.module.url(forResource: localization, withExtension: "lproj")
      )
      let data = try Data(contentsOf: folder.appendingPathComponent("Localizable.strings"))
      return try PropertyListDecoder().decode([String: String].self, from: data)
    }

    let arguments = /%(?:[0-9]+\$)?(?<type>lld|@)/
    let original = try strings(.english)
    for language in AppLanguage.allCases {
      let table = try strings(language)
      #expect(table.keys == original.keys, "\(language)")
      #expect(language("Settings") == table["Settings"])
      for (key, value) in table {
        #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let expected = key.matches(of: arguments).map(\.output.type)
        #expect(value.matches(of: arguments).map(\.output.type) == expected, "\(language): \(key)")
      }
    }
  }
}
