import Foundation

/// Settings that belong to your build of the app. They come from `Config.xcconfig` and your own `Local.xcconfig`.
enum Config {
    /// The iOS client ID from Google Cloud. It is not a secret. Empty means a build without Google Drive.
    static let googleClientID = Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String ?? ""
}
