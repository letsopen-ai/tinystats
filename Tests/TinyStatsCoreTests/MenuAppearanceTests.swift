import Foundation
import Testing

@testable import TinyStatsCore

@Test func appThemeMigratesSafelyAndPersistsIndependentlyOfReadoutColors() throws {
  for json in [#"{}"#, #"{"theme":"future"}"#, #"{"theme":false}"#] {
    #expect(try JSONDecoder().decode(Settings.self, from: Data(json.utf8)).theme == .system)
  }
  var settings = Settings()
  settings.theme = .dark
  settings.appearances["cpu"] = .init(color: .green)
  let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
  #expect(restored.theme == .dark && restored.appearance(for: .cpu).color == .green)
}
@Test func menuAppearanceMigratesAndIsolatesDamagedPreferences() throws {
  let settings = try JSONDecoder().decode(
    Settings.self,
    from: Data(
      #"{"interval":5,"styles":{"cpu":"cores","network":"historyValue","memory":"future"},"appearances":{"cpu":{"size":"large","color":"green"},"memory":{"size":"future","color":"orange"},"network":false,"battery":{"size":"compact","color":"future"}}}"#
        .utf8))
  #expect(settings.interval == 5)
  #expect(settings.style(for: .cpu) == .cores)
  #expect(settings.style(for: .network) == .historyValue)
  #expect(settings.style(for: .memory) == .stacked)
  #expect(settings.appearance(for: .cpu) == .init(size: .large, color: .green))
  #expect(settings.appearance(for: .memory) == .init(color: .orange))
  #expect(settings.appearance(for: .network) == .init())
  #expect(settings.appearance(for: .battery) == .init(size: .compact))
  let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
  #expect(restored == settings)
  // Removed raw style strings no longer decode and fall back to the module default.
  let legacy = try JSONDecoder().decode(
    Settings.self,
    from: Data(
      #"{"styles":{"cpu":"text","network":"history","battery":"ring","gpu":"pie"}}"#
        .utf8))
  #expect(legacy.style(for: .cpu) == .text)
  #expect(legacy.style(for: .network) == .stacked)
  #expect(legacy.style(for: .battery) == .battery)
  #expect(legacy.style(for: .gpu) == .stacked)
  #expect(legacy.appearance(for: .cpu) == .init())
}

@Test func menuBarStylesAreLimitedToMetricAppropriateChoices() {
  #expect(MenuBarStyle.available(for: .clock) == [.text, .stacked, .value, .label])
  #expect(MenuBarStyle.available(for: .weather) == [.text, .stacked, .value, .label, .icon])
  #expect(
    MenuBarStyle.available(for: .battery) == [
      .battery, .batteryPlain, .text, .stacked, .historyValue,
    ])
  #expect(MenuBarStyle.available(for: .cpu) == [.text, .stacked, .historyValue, .cores])
  for module in [Module.gpu, .memory, .disks, .network, .sensors] {
    #expect(MenuBarStyle.available(for: module) == [.text, .stacked, .historyValue])
  }
  for key in ["cpu", "Tp01", "F0Ac", "PSTR", "ioreport:gpu"] {
    #expect(
      MenuBarStyle.available(for: .sensors, sensorKey: key) == [.text, .stacked, .historyValue])
  }
  #expect(!MenuBarStyle.available(for: .memory).contains(.battery))
  #expect(!MenuBarStyle.available(for: .network).contains(.cores))
  #expect(MenuBarStyle.defaultStyle(for: .battery) == .battery)
  for module in [Module.cpu, .gpu, .memory, .disks, .network, .sensors, .clock, .weather] {
    #expect(MenuBarStyle.defaultStyle(for: module) == .stacked)
  }
}

@Test func historyDeliveryFollowsVisibleEffectiveStylesWithDetailsClosed() {
  var settings = Settings()
  settings.readouts = [.cpu]
  settings.styles = ["cpu": .historyValue]
  #expect(settings.needsMenuBarHistory)
  settings.styles["cpu"] = .cores
  #expect(!settings.needsMenuBarHistory)
  settings.styles["cpu"] = .stacked
  settings.styles["memory"] = .historyValue
  #expect(!settings.needsMenuBarHistory)
  settings.readouts = [.clock]
  settings.styles["clock"] = .historyValue
  #expect(!settings.needsMenuBarHistory)
}

@Test func savedCombinedMenuRemainsOne() throws {
  let legacy = try JSONDecoder().decode(
    Settings.self,
    from: Data(#"{"separateItems":false,"readouts":["cpu","memory","network"]}"#.utf8))
  #expect(!legacy.separateItems && Settings().separateItems)
  #expect(legacy.readouts == [.cpu, .memory, .network])
}

@Test func obsoleteMenuBarSpacingIsIgnoredAndOmittedOnSave() throws {
  for value in ["\"tight\"", "\"standard\"", "\"relaxed\"", "\"future\"", "false", "null", "{}"] {
    let settings = try JSONDecoder().decode(
      Settings.self,
      from: Data(
        "{\"separateItems\":false,\"menuBarSpacing\":\(value),\"styles\":{\"cpu\":\"cores\"}}".utf8)
    )
    #expect(!settings.separateItems && settings.style(for: .cpu) == .cores)
    let encoded = try JSONEncoder().encode(settings)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(object["menuBarSpacing"] == nil)
    #expect(try JSONDecoder().decode(Settings.self, from: encoded) == settings)
  }
  for json in [#"{}"#, #"{"separateItems":"false","menuBarSpacing":false}"#] {
    #expect(try JSONDecoder().decode(Settings.self, from: Data(json.utf8)).separateItems)
  }
}
