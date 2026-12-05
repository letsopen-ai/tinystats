import Foundation

/// User-facing app version, shown where a menu-bar app can be inspected quickly:
/// the status-item menu header and the top of the Settings window.
public enum AppVersion {
  public static func display(version: String?, build: String?) -> String {
    switch (version, build) {
    case (let version?, let build?): return "TinyStats \(version) (\(build))"
    case (let version?, nil): return "TinyStats \(version)"
    case (nil, let build?): return "TinyStats (\(build))"
    case (nil, nil): return "TinyStats"
    }
  }

  public static func display(bundle: Bundle = .main) -> String {
    display(
      version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
  }
}
