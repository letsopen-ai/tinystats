import Foundation
import Testing

@testable import TinyStatsCore

@Test func versionDisplayNamesVersionBuildAndDegradesWhenFieldsAreMissing() {
  #expect(AppVersion.display(version: "0.37.8", build: "80") == "TinyStats 0.37.8 (80)")
  #expect(AppVersion.display(version: "0.37.8", build: nil) == "TinyStats 0.37.8")
  #expect(AppVersion.display(version: nil, build: "80") == "TinyStats (80)")
  #expect(AppVersion.display(version: nil, build: nil) == "TinyStats")
}
