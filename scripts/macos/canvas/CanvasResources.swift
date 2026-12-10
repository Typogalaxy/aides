import Foundation

// Xcode copies the same resources into the Canvas host app's bundle.
extension Bundle {
    static var module: Bundle { .main }
}
