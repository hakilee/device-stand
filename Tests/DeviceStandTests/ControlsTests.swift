import DeviceStandCore
import Testing

@testable import DeviceStand

struct ControlsTests {
  @Test(arguments: ["", "0", "-1", "1.5", "1441", "invalid"])
  func invalidDurationPreservesTheDraft(_ text: String) {
    var input = NumberInput(Order.defaultMinutes, in: Order.minuteRange)
    input.text = text
    #expect(input.value == nil)
    #expect(input.text == text)
    input.text = "1440"
    #expect(input.value == 1440)
  }

  @Test func settingsApplyAndDiscardOnlyTheEditedTab() {
    var editor = SettingsPage.Editor()
    editor.iosLimit = NumberInput(0, in: 0...Int.max)
    editor.policy = .fifo
    editor.agingMinutes = NumberInput(8, in: PoolSettings.agingRange)
    var settings = PoolSettings()
    settings.androidLimit = 3
    editor.tab = .devices
    editor.apply(to: &settings)
    #expect(settings.iosLimit == 0)
    #expect(settings.androidLimit == 3)
    #expect(settings.policy == .balanced)
    #expect(settings.agingMinutes == 5)
    editor.tab = .queue
    settings.iosLimit = 4
    editor.apply(to: &settings)
    #expect(settings.iosLimit == 4)
    #expect(settings.policy == .fifo)
    #expect(settings.agingMinutes == 8)
    editor.discard(.queue)
    #expect(editor.policy == nil)
    #expect(editor.agingMinutes == nil)
    #expect(editor.iosLimit?.value == 0)
    editor.policy = .balanced
    editor.discard(.devices)
    #expect(editor.iosLimit == nil)
    #expect(editor.policy == .balanced)
  }

  @Test func restoredSidebarStaysInBounds() {
    #expect(StandDesign.Sidebar.width(-1) == 200)
    #expect(StandDesign.Sidebar.width(224) == 224)
    #expect(StandDesign.Sidebar.width(500) == 256)
  }

  @Test func deviceAndHostLabelsReplaceSeparatorsForDisplay() {
    let original = "Phone · DeviceStand 2"
    #expect(original.standLabel == "Phone (DeviceStand 2)")
    #expect("T3 · project".standLabel == "T3 (project)")
    #expect("Model_A".standLabel == "Model_A")
  }
}
