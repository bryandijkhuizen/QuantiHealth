import Foundation

/// Product barcodes: EAN-13, EAN-8 and UPC.
enum Barcode {
    /// The code as digits, in the form used to store and compare it.
    /// A 12-digit UPC gets a leading zero, so it equals the same code read as EAN-13.
    /// `nil` when the text is not a product barcode.
    static func normalised(_ text: String) -> String? {
        let digits = text.filter { !$0.isWhitespace }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        switch digits.count {
        case 8, 13, 14: return digits
        case 12: return "0" + digits
        default: return nil
        }
    }

    /// Whether the last digit fits the others. Catches most typing mistakes.
    static func hasValidCheckDigit(_ code: String) -> Bool {
        let digits = code.compactMap(\.wholeNumberValue)
        guard digits.count == code.count, digits.count >= 8, let check = digits.last else { return false }
        let sum = digits.dropLast().reversed().enumerated().reduce(0) { total, item in
            total + item.element * (item.offset.isMultiple(of: 2) ? 3 : 1)
        }
        return (10 - sum % 10) % 10 == check
    }

    static func same(_ first: String, _ second: String) -> Bool {
        guard let a = normalised(first), let b = normalised(second) else { return false }
        return a == b
    }
}
