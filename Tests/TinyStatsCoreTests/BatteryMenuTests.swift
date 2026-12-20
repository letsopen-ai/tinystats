import Foundation
import Testing

@testable import TinyStatsCore

private func battery(
  percent: Double = 72, external: Bool = false, charging: Bool = false,
  charged: Bool? = nil, minutes: Int? = 195, watts: Double? = -8.4
) -> BatteryReading {
  .init(
    name: "Fixture", percent: percent, charging: charging, externalPower: external,
    minutesRemaining: minutes, cycles: nil, health: nil, watts: watts, fullyCharged: charged)
}

@Test func batteryStatesUseOSChargeCompletionRatherThanCapacityOrACAlone() {
  #expect(BatteryMenuState.state(for: battery()) == .draining)
  #expect(BatteryMenuState.state(for: battery(external: true, charging: true)) == .charging)
  #expect(
    BatteryMenuState.state(for: battery(percent: 95, external: true, charged: true)) == .charged)
  for charged in [nil, false] as [Bool?] {
    #expect(
      BatteryMenuState.state(for: battery(percent: 100, external: true, charged: charged))
        == .externalPower)
    #expect(
      BatteryMenuState.state(for: battery(percent: 80, external: true, charged: charged))
        == .externalPower)
  }
  #expect(BatteryMenuState.state(for: battery(external: false, charged: true)) == .draining)
  #expect(
    BatteryMenuState.state(for: battery(external: true, charging: true, charged: true)) == .charging
  )
}

@Test func batteryTextKeepsStateTimeAndSignedPowerSemanticsAndRejectsUnknowns() {
  let draining = battery()
  #expect(BatteryMenuText(reading: draining, format: .percent).value == "72%")
  #expect(BatteryMenuText(reading: draining, format: .time).value == "3:15")
  #expect(BatteryMenuText(reading: draining, format: .time).label == "LEFT")
  #expect(BatteryMenuText(reading: draining, format: .percentAndTime).secondary == "↓ 3:15")
  let charging = battery(external: true, charging: true, minutes: 65, watts: 17.2)
  #expect(BatteryMenuText(reading: charging, format: .time).label == "TO FULL")
  #expect(BatteryMenuText(reading: charging, format: .percentAndTime).secondary == "↑ 1:05")
  #expect(BatteryMenuText(reading: charging, format: .power).value == "+17.2 W")
  #expect(BatteryMenuText(reading: draining, format: .power).value == "-8.4 W")
  for minutes in [nil, -1, 0, Int.max, 10_081] as [Int?] {
    let unknown = battery(minutes: minutes)
    #expect(BatteryMenuText(reading: unknown, format: .time).value == "—")
    #expect(BatteryMenuText(reading: unknown, format: .percentAndTime).secondary == "—")
  }
  #expect(BatteryMenuText(reading: battery(minutes: 10_080), format: .time).value == "168:00")
  for invalid in [Double.nan, .infinity, -.infinity, 10_001] {
    #expect(BatteryMenuText(reading: battery(watts: invalid), format: .power).value == "—")
  }
  #expect(BatteryMenuText(reading: battery(percent: .nan), format: .percent).value == "—")
  #expect(
    BatteryMenuText(reading: battery(external: true, charged: true), format: .time).value == "Full")
  #expect(
    BatteryMenuText(reading: battery(external: true, charged: false), format: .time).value == "AC")
  #expect(
    BatteryMenuText(reading: battery(external: true, charged: false), format: .status).value
      == "On AC")
  #expect(BatteryMenuText(reading: nil, format: .time).value == "AC")
}

@Test func batteryMenuMigrationIsPerFieldAndPreservesOtherPreferencesAndDisabledDefaults() throws {
  // A removed raw style falls back to the Power default, while the restored ring gauge is kept.
  let removed = try JSONDecoder().decode(
    Settings.self, from: Data(#"{"styles":{"battery":"bar"}}"#.utf8))
  #expect(!removed.batteryMenu.customizeStates)
  #expect(removed.style(for: .battery) == .battery)
  #expect(
    removed.batteryMenu.preset(for: battery(), defaultStyle: removed.style(for: .battery)).style
      == .battery)
  let gauged = try JSONDecoder().decode(
    Settings.self, from: Data(#"{"styles":{"battery":"ring"}}"#.utf8))
  #expect(gauged.style(for: .battery) == .ring)
  #expect(
    gauged.batteryMenu.preset(for: battery(), defaultStyle: gauged.style(for: .battery)).style
      == .ring)
  let data = Data(
    #"{"theme":"dark","worldClocks":["UTC"],"worldClockNames":{"UTC":"Build server"},"batteryMenu":{"format":"power","customizeStates":true,"draining":{"format":"time","style":"historyValue"},"charging":{"format":7,"style":"pie"},"charged":false,"externalPower":{"format":"status","style":"horizontal"}}}"#
      .utf8)
  let saved = try JSONDecoder().decode(Settings.self, from: data)
  #expect(saved.batteryMenu.format == .power && saved.batteryMenu.customizeStates)
  #expect(saved.batteryMenu.draining == .init(format: .time, style: .historyValue))
  #expect(saved.batteryMenu.charging == .init(format: .percent, style: .pie))
  #expect(saved.batteryMenu.charged == BatteryMenuSettings().charged)
  #expect(saved.batteryMenu.externalPower.style == .battery)
  #expect(saved.theme == .dark && saved.worldClockNames["UTC"] == "Build server")
  #expect(!saved.alerts && !saved.calendarEvents && !saved.weather.enabled && !saved.publicIPChecks)
  #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(saved)) == saved)
}

@Test func batteryIconValueKeyFromOlderProfilesIsIgnored() throws {
  for legacyJSON in [
    #"{"batteryMenu":{"format":"power"}}"#,
    #"{"batteryMenu":{"showIconValue":"yes"}}"#,
    #"{"batteryMenu":{"showIconValue":true}}"#,
  ] {
    let legacy = try JSONDecoder().decode(Settings.self, from: Data(legacyJSON.utf8))
    let encoded = try JSONEncoder().encode(legacy)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    let menu = try #require(object["batteryMenu"] as? [String: Any])
    #expect(menu["showIconValue"] == nil)
  }
}

@Test func batteryStateHistoriesStayAvailableAcrossTransitionsButNeverRequestHiddenReadouts() {
  var settings = Settings()
  settings.readouts = [.battery]
  settings.batteryMenu.customizeStates = true
  settings.batteryMenu.charging.style = .historyValue
  #expect(settings.needsMenuBarHistory)
  #expect(settings.batteryMenu.preset(for: battery(), defaultStyle: .battery).style == .stacked)
  #expect(
    settings.batteryMenu.preset(
      for: battery(external: true, charging: true), defaultStyle: .battery
    )
    .style == .historyValue)
  settings.batteryMenu.customizeStates = false
  #expect(!settings.needsMenuBarHistory)
  settings.styles["battery"] = .historyValue
  #expect(settings.needsMenuBarHistory)
  settings.batteryMenu.customizeStates = true
  settings.batteryMenu.charging.style = .stacked
  #expect(settings.needsMenuBarHistory)  // The no-reading fallback still uses the base style.
  settings.readouts = [.cpu]
  #expect(!settings.needsMenuBarHistory)
  settings.batteryMenu.customizeStates = true
  settings.batteryMenu.draining.style = .cores
  #expect(settings.batteryMenu.preset(for: battery(), defaultStyle: .battery).style == .battery)
}

@Test func powerDefaultRevisionMigratesOnlyTheOldExplicitStackedChoiceOnce() throws {
  func defaults(_ json: String) throws -> (UserDefaults, String) {
    let suite = "TinyStats-battery-default-" + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    store.set(Data(json.utf8), forKey: "settings")
    return (store, suite)
  }
  let (store, suite) = try defaults(
    #"{"menuBarDefaultsRevision":0,"styles":{"battery":"stacked","cpu":"cores"}}"#)
  defer { store.removePersistentDomain(forName: suite) }
  let migrated = Settings.load(from: store)
  #expect(migrated.menuBarDefaultsRevision == 1)
  #expect(migrated.styles["battery"] == .battery)
  #expect(migrated.style(for: .battery) == .battery)
  #expect(migrated.styles["cpu"] == .cores)
  let saved = try #require(store.data(forKey: "settings"))
  let object = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
  #expect(object["menuBarDefaultsRevision"] as? Int == 1)
  #expect((object["styles"] as? [String: String])?["battery"] == "battery")
  // A later explicit Stacked choice is kept because the revision is already current.
  migrated.save(to: store)
  var later = Settings.load(from: store)
  later.styles["battery"] = .stacked
  later.save(to: store)
  let reopened = Settings.load(from: store)
  #expect(reopened.styles["battery"] == .stacked)
  #expect(reopened.style(for: .battery) == .stacked)
  #expect(reopened.menuBarDefaultsRevision == 1)
}

@Test func powerDefaultRevisionLeavesEveryOtherExplicitBatteryStyleAlone() throws {
  for (raw, expected) in [
    ("text", MenuBarStyle.text), ("stacked", .stacked), ("historyValue", .historyValue),
    ("batteryPlain", .batteryPlain), ("battery", .battery), ("pie", .pie), ("ring", .ring),
  ] {
    let suite = "TinyStats-battery-revision-" + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set(
      Data(#"{"styles":{"battery":"\#(raw)"}}"#.utf8), forKey: "settings")
    let loaded = Settings.load(from: store)
    #expect(loaded.menuBarDefaultsRevision == 1)
    if expected == .stacked {
      #expect(loaded.styles["battery"] == .battery)
      #expect(loaded.style(for: .battery) == .battery)
    } else {
      #expect(loaded.styles["battery"] == expected)
      #expect(loaded.style(for: .battery) == expected)
    }
  }
  let suite = "TinyStats-battery-revision-" + UUID().uuidString
  let store = try #require(UserDefaults(suiteName: suite))
  defer { store.removePersistentDomain(forName: suite) }
  store.set(Data(#"{"batteryMenu":{"format":"percent"}}"#.utf8), forKey: "settings")
  let missing = Settings.load(from: store)
  #expect(missing.menuBarDefaultsRevision == 1)
  #expect(missing.style(for: .battery) == .battery)
}
