import Foundation

enum Format {
    private static func number(_ v: Double, _ digits: Int) -> String {
        v.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
    }
    private static func digits(_ v: Double) -> Int { v != 0 && abs(v) < 1 ? 4 : 2 }

    static func price(_ v: Double?) -> String {
        guard let v else { return "—" }
        return number(v, digits(v))
    }
    static func money(_ v: Double?, _ currency: String? = "USD") -> String {
        guard let v else { return "—" }
        let sign = v < 0 ? "−" : ""
        return sign + symbol(currency) + number(abs(v), digits(v))
    }
    /// Money that is a total rather than a unit price: always two places.
    static func total(_ v: Double?) -> String {
        guard let v else { return "—" }
        return (rounded(v) < 0 ? "−$" : "$") + number(abs(rounded(v)), 2)
    }
    static func signedTotal(_ v: Double?) -> String {
        guard let v else { return "—" }
        return sign(rounded(v)) + "$" + number(abs(rounded(v)), 2)
    }
    /// `like` is the price the change belongs to, so both show the same number of places.
    static func change(_ v: Double?, like price: Double?) -> String {
        guard let v else { return "—" }
        return sign(v) + number(abs(v), digits(price ?? 1))
    }
    static func percent(_ v: Double?, signed: Bool = true) -> String {
        guard let v, v.isFinite else { return "—" }
        let r = rounded(v)
        return (signed ? sign(r) : r < 0 ? "−" : "") + number(abs(r), 2) + "%"
    }
    static func compact(_ v: Double?) -> String {
        guard let v else { return "—" }
        for (size, unit) in [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")] where abs(v) >= size {
            return number(v / size, 2) + unit
        }
        return number(v, 0)
    }
    static func shares(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...6)).locale(Locale(identifier: "en_US")))
    }
    static func symbol(_ currency: String?) -> String {
        switch currency {
        case "USD", nil: "$"
        case "EUR": "€"
        case "GBP": "£"
        case "JPY": "¥"
        case let c?: c + " "
        }
    }
    private static func rounded(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    private static func sign(_ v: Double) -> String { v > 0 ? "+" : v < 0 ? "−" : "" }
}
