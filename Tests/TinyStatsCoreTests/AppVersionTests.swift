import Foundation
import Testing

@testable import TinyStatsCore

@Test func versionDisplayNamesVersionBuildAndDegradesWhenFieldsAreMissing() {
  #expect(AppVersion.display(version: "0.37.8", build: "80") == "TinyStats 0.37.8 (80)")
  #expect(AppVersion.display(version: " 0.37.8 ", build: " 80 ") == "TinyStats 0.37.8 (80)")
  #expect(AppVersion.display(version: "0.37.8", build: nil) == "TinyStats 0.37.8")
  #expect(AppVersion.display(version: nil, build: "80") == "TinyStats (80)")
  #expect(AppVersion.display(version: nil, build: nil) == "TinyStats")
  #expect(AppVersion.display(version: "", build: "80") == "TinyStats (80)")
  #expect(AppVersion.display(version: "0.37.8", build: " ") == "TinyStats 0.37.8")
  #expect(AppVersion.display(version: "", build: "") == "TinyStats")
}

@Test func versionDisplayReadsVersionAndBuildFromABundle() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    "AppVersionFixture-\(UUID().uuidString).bundle")
  let contents = root.appendingPathComponent("Contents")
  try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let plist: [String: Any] = [
    "CFBundleIdentifier": "app.tinystats.tests.version-fixture",
    "CFBundlePackageType": "BNDL",
    "CFBundleShortVersionString": "0.37.9",
    "CFBundleVersion": "81",
  ]
  let data = try PropertyListSerialization.data(
    fromPropertyList: plist, format: .xml, options: 0)
  try data.write(to: contents.appendingPathComponent("Info.plist"))
  let bundle = try #require(Bundle(url: root))
  #expect(AppVersion.display(bundle: bundle) == "TinyStats 0.37.9 (81)")
}
