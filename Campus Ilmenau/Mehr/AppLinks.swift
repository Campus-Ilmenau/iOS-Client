import Foundation

/// Externe Seiten, die „Mehr“ verlinkt.
///
/// Ist eine Adresse `nil`, zeigt „Mehr“ die Zeile nicht an.
enum AppLinks {
    static let datenschutz: URL? = URL(string: "https://campus-ilmenau.de/datenschutz/")
    static let impressum: URL? = URL(string: "https://campus-ilmenau.de/impressum/")
}
