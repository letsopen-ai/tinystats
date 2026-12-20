import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

@MainActor private func batteryViews(_ root: NSView) -> [NSView] {
  var result = root.subviews
  for child in root.subviews { result.append(contentsOf: batteryViews(child)) }
  return result
}
@MainActor private func batteryPopup(_ root: NSView, _ name: String) throws -> NSPopUpButton {
  try #require(
    batteryViews(root).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == name }
  )
}
@MainActor private func batteryStyle(_ root: NSView, _ name: String) throws -> MenuBarStylePicker {
  try #require(
    batteryViews(root).compactMap { $0 as? MenuBarStylePicker }.first {
      $0.accessibilityLabel() == name
    })
}
@MainActor private func batteryAction(_ control: NSControl) throws {
  let action = try #require(control.action)
  #expect(NSApplication.shared.sendAction(action, to: control.target, from: control))
}
private func menuBattery(external: Bool = false, charging: Bool = false, charged: Bool? = nil)
  -> BatteryReading
{
  .init(
    name: "Fixture", percent: 72, charging: charging, externalPower: external,
    minutesRemaining: 250, cycles: nil, health: nil, watts: -8.4, fullyCharged: charged)
}

@Test @MainActor func batteryIconStylesAlwaysOrNeverPrintThePercentage() {
  var settings = Settings()
  settings.styles["battery"] = .battery
  var snapshot = Snapshot()
  snapshot.batteries = [menuBattery()]
  let printed = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(printed.style == .battery && printed.batteryIconCaption == "72")
  settings.styles["battery"] = .batteryPlain
  let plain = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(plain.style == .batteryPlain && plain.batteryIconCaption == nil)
  // The battery default prints the number without any extra setting.
  settings.styles.removeValue(forKey: "battery")
  let defaulted = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(defaulted.style == .battery && defaulted.batteryIconCaption == "72")
  // A per-state text style keeps the icon treatment out of the readout.
  settings.batteryMenu.customizeStates = true
  settings.batteryMenu.draining = .init(format: .percentAndTime, style: .stacked)
  let text = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(text.style == .stacked && text.batteryIconCaption == nil)
  // An invalid level reports the missing-value dash rather than a fabricated number.
  settings.batteryMenu.customizeStates = false
  snapshot.batteries = [
    .init(
      name: "Fixture", percent: .nan, charging: false, externalPower: false,
      minutesRemaining: nil, cycles: nil, health: nil, watts: nil, fullyCharged: nil)
  ]
  let invalid = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(invalid.batteryIconCaption == "—")
  // The no-battery plug never gains a caption.
  snapshot.batteries = []
  let absent = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(absent.batteryAbsent && absent.batteryIconCaption == nil)
}

@Test @MainActor func batteryFormatsWindowOffersBothIconStylesWithoutACaptionSwitch() throws {
  var settings = Settings()
  settings.readouts = [.battery]
  var snapshot = Snapshot()
  snapshot.batteries = [menuBattery()]
  let editor = BatteryMenuController(settings: settings, snapshot: snapshot, history: [])
  defer { editor.close() }
  editor.updateMenuBarContext(appearance: NSAppearance(named: .aqua), height: 22, paused: false)
  editor.showWindow(nil)
  let root = try #require(editor.window?.contentView)
  #expect(
    !batteryViews(root).compactMap { $0 as? SystemSettingSwitch }.contains {
      $0.title.contains("percentage")
    })
  let switches = batteryViews(root).compactMap { $0 as? SystemSettingSwitch }.map(\.title)
  #expect(switches == ["Use different displays for each power state"])
  let pickers = batteryViews(root).compactMap { $0 as? MenuBarStylePicker }
  #expect(pickers.count == BatteryMenuState.allCases.count)
  for picker in pickers {
    #expect(
      picker.styles == [.battery, .batteryPlain, .text, .stacked, .historyValue, .pie, .ring])
    #expect(picker.tiles.map(\.style) == picker.styles)
  }
  // The default Power icon tile previews its percentage; the plain tile omits it.
  let battery = try #require(pickers.first?.tiles.first { $0.style == .battery })
  let plain = try #require(pickers.first?.tiles.first { $0.style == .batteryPlain })
  #expect(battery.renderer.readouts.first?.batteryIconCaption == "72")
  #expect(plain.renderer.readouts.first?.batteryIconCaption == nil)
  #expect(battery.renderer.preferredWidth == plain.renderer.preferredWidth)
}

@Test @MainActor func batteryRendererUsesCurrentStateTextAndStyleWithoutChangingPercentageHistory()
{
  var settings = Settings()
  settings.batteryMenu.customizeStates = true
  settings.batteryMenu.draining = .init(format: .power, style: .historyValue)
  settings.batteryMenu.charging = .init(format: .time, style: .stacked)
  var snapshot = Snapshot()
  snapshot.batteries = [menuBattery()]
  var point = snapshot.historyPoint
  point.battery = 65
  let drain = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [point])
  #expect(drain.style == .historyValue && drain.value == "-8.4 W")
  #expect(drain.values == [65] && drain.progress == 72 && !drain.charging)
  snapshot.batteries = [menuBattery(external: true, charging: true)]
  let charge = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [point])
  #expect(charge.style == .stacked && charge.value == "4:10" && charge.charging)
  settings.batteryMenu.charging = .init(format: .time, style: .batteryPlain)
  let gauge = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(gauge.style == .batteryPlain && gauge.label == "BAT" && gauge.progress == 72)
  snapshot.batteries = []
  settings.styles["battery"] = .batteryPlain
  let absent = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(absent.style == .batteryPlain && absent.progress == nil && absent.value == "AC")
}

@Test @MainActor
func batteryFormatEditorPreviewsExamplesWithoutSavingFakeReadingsOrEnablingReadouts() throws {
  var settings = Settings()
  settings.theme = .dark
  var snapshot = Snapshot()
  snapshot.batteries = [menuBattery()]
  let editor = BatteryMenuController(settings: settings, snapshot: snapshot, history: [])
  defer { editor.close() }
  editor.updateMenuBarContext(appearance: NSAppearance(named: .aqua), height: 22, paused: true)
  editor.showWindow(nil)
  let root = try #require(editor.window?.contentView)
  let preview = try #require(batteryViews(root).compactMap { $0 as? MenuBarPreviewView }.first)
  #expect(editor.window?.appearance?.name == .darkAqua && preview.appearance?.name == .aqua)
  var saved: [BatteryMenuSettings] = []
  editor.onChange = { saved.append($0) }
  let format = try batteryPopup(root, "Default battery menu bar format")
  format.selectItem(withTitle: BatteryMenuFormat.time.title)
  try batteryAction(format)
  #expect(saved.last?.format == .time)
  #expect(preview.renderers.first?.readouts.first?.value == "4:10")
  let source = try batteryPopup(root, "Battery preview source")
  source.selectItem(at: 2)
  try batteryAction(source)
  #expect(saved.count == 1)
  #expect(preview.renderers.first?.readouts.first?.value == "1:05")
  #expect(preview.renderers.first?.paused == false)
  #expect(
    batteryViews(root).compactMap { $0 as? NSTextField }.contains {
      $0.stringValue.contains("Example · Charging") && $0.stringValue.contains("Preview only")
    })
  source.selectItem(at: 0)
  try batteryAction(source)
  #expect(preview.renderers.first?.readouts.first?.value == "4:10")
  #expect(preview.renderers.first?.paused == true)
  #expect(saved.count == 1 && settings.readouts == [.cpu, .memory, .network])
}

@Test @MainActor func batteryEditorStateChangesReachTheParentPreviewAndPreserveUnrelatedSettings()
  throws
{
  var settings = Settings()
  settings.readouts = [.battery]
  settings.worldClockNames = ["UTC": "Build server"]
  var snapshot = Snapshot()
  snapshot.batteries = [menuBattery()]
  let parent = PreferencesController(
    settings: settings, interfaces: [], snapshot: snapshot, history: [], initialPage: .menuBar)
  defer { parent.close() }
  let root = try #require(parent.window?.contentView)
  let button = try #require(
    batteryViews(root).compactMap { $0 as? NSButton }.first {
      $0.accessibilityLabel() == "Battery menu bar formats"
    })
  var saved: Settings?
  parent.onChange = { saved = $0 }
  try batteryAction(button)
  let window = try #require(
    NSApp.windows.first { $0.title == "Battery Menu Bar Format" && $0.isVisible })
  let editorRoot = try #require(window.contentView)
  let customize = try #require(
    batteryViews(editorRoot).compactMap { $0 as? SystemSettingSwitch }.first {
      $0.title == "Use different displays for each power state"
    })
  customize.state = .on
  try batteryAction(customize)
  let chargedFormat = try batteryPopup(editorRoot, "Charged battery format")
  #expect(!chargedFormat.isEnabled)
  let chargedStyle = try batteryStyle(editorRoot, "Charged battery style")
  chargedStyle.selectItem(withTitle: MenuBarStyle.stacked.title)
  try batteryAction(chargedStyle)
  #expect(chargedFormat.isEnabled)
  let format = try batteryPopup(editorRoot, "On battery battery format")
  format.selectItem(withTitle: BatteryMenuFormat.time.title)
  try batteryAction(format)
  let style = try batteryStyle(editorRoot, "On battery battery style")
  style.selectItem(withTitle: MenuBarStyle.stacked.title)
  try batteryAction(style)
  #expect(saved?.batteryMenu.draining == .init(format: .time, style: .stacked))
  #expect(saved?.worldClockNames["UTC"] == "Build server" && saved?.readouts == [.battery])
  #expect(!((saved?.alerts) ?? true) && !((saved?.calendarEvents) ?? true))
  let renderer = try #require(
    batteryViews(root).compactMap { $0 as? MenuBarPreviewView }.first?.renderers.first)
  #expect(renderer.readouts.first?.style == .stacked && renderer.readouts.first?.value == "4:10")
  #expect(try !batteryStyle(root, "Power menu bar style").isEnabled)
  customize.state = .off
  try batteryAction(customize)
  #expect(try batteryStyle(root, "Power menu bar style").isEnabled)
  #expect(renderer.readouts.first?.style == .battery && renderer.readouts.first?.value == "72%")
  parent.close()
  #expect(!window.isVisible)
}
