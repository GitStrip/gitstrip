import Foundation

/// Localisation for the text GitStrip shows people.
///
/// Every user-facing string in GitStripCore goes through `loc("…")`, so the build's
/// `-emit-localized-strings` step lists it and `Scripts/update-strings.sh` adds it to
/// `Localization/Localizable.xcstrings`. Keep interpolation inside the literal
/// (`loc("\(count) files")`, never `"\(count) " + loc("files")`) so translators can reorder words.
///
/// Translations come from the app bundle (`Bundle.main`), which is GitStrip.app when running inside it.
/// Under `swift run`, in tests and on Linux there are none, so the English text is returned unchanged.
public enum Localisation {
    /// Off in gitstrip-scan, whose output (including `--json` and the rule tables) stays in English.
    nonisolated(unsafe) public static var isEnabled = true
}

#if canImport(Darwin)
public func loc(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: Localisation.isEnabled ? .main : Localisation.english)
}

extension Localisation {
    /// The app's English strings only (its en.lproj), whatever language the Mac uses. Outside the app
    /// there is no en.lproj; the main bundle has no translations there anyway.
    static let english: Bundle = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
}
#else
public func loc(_ value: String) -> String { value }
#endif
