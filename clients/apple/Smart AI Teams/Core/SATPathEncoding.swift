import Foundation

enum SATPathEncoding {
    static func encodePathComponent(_ value: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
