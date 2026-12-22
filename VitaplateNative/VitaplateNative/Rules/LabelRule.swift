import Foundation

/// What a nutrition label says per 100 g or ml, as far as it could be read.
struct LabelValues: Equatable {
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var saturatedFat: Double?
    var fibre: Double?
    var salt: Double?

    /// Enough to be worth filling in: the energy or one of the three macros.
    var isUsable: Bool { kcal != nil || protein != nil || carbs != nil || fat != nil }
}

/// A piece of text the camera read, with its place on the label. `x` runs right and `y` runs down, from 0 to 1.
struct LabelPiece: Equatable {
    let text: String
    let x: Double
    let y: Double
    let height: Double
}

/// Reads the values per 100 from the text of a nutrition label. Dutch, English, German and French labels.
enum LabelRule {
    /// Puts pieces that stand at the same height on one line, left to right.
    /// A label is a table: the name and its number are often read as separate pieces.
    static func lines(_ pieces: [LabelPiece]) -> [String] {
        var rows: [[LabelPiece]] = []
        for piece in pieces.sorted(by: { $0.y < $1.y }) {
            if let last = rows.last, let anchor = last.first,
               abs(piece.y - anchor.y) < 0.6 * min(piece.height, anchor.height) {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }
    }

    static func values(from lines: [String]) -> LabelValues {
        var values = LabelValues()
        var kilojoules: Double?
        for line in lines.map({ $0.lowercased() }) {
            if values.kcal == nil, let kcal = number(in: line, before: "kcal"), kcal <= 900 { values.kcal = kcal }
            if kilojoules == nil, let kj = number(in: line, before: "kj"), kj <= 3800 { kilojoules = kj }

            // The order matters: 'of which saturates' also holds the word fat on some labels.
            if after(["onverzadigd", "unsaturat", "ungesättigt", "insatur"], in: line) != nil { continue }
            if after(["suiker", "sugar", "zucker", "sucre", "polyol", "zetmeel", "starch"], in: line) != nil { continue }
            if let rest = after(["verzadigd", "saturat", "gesättigt", "saturés"], in: line) {
                set(&values.saturatedFat, grams(in: rest))
            } else if let rest = after(["vet", "fat", "fett", "matières", "lipides", "graisses"], in: line, exact: ["fat", "fats"]) {
                set(&values.fat, grams(in: rest))
            } else if let rest = after(["koolhydra", "carbohydr", "kohlenhydr", "glucides"], in: line) {
                set(&values.carbs, grams(in: rest))
            } else if let rest = after(["eiwit", "protein", "protéin", "eiweiß", "eiweiss"], in: line) {
                set(&values.protein, grams(in: rest))
            } else if let rest = after(["vezel", "fibre", "fiber", "ballaststoff"], in: line) {
                set(&values.fibre, grams(in: rest))
            } else if let rest = after(["zout", "salt", "salz"], in: line, exact: ["sel"]) {
                set(&values.salt, grams(in: rest))
            }
        }
        if values.kcal == nil, let kilojoules { values.kcal = (kilojoules / 4.184).rounded() }
        return values
    }

    /// The first value on a label is the one per 100; a second table, per portion, does not replace it.
    private static func set(_ value: inout Double?, _ found: Double?) {
        if value == nil, let found, found <= 100 { value = found }
    }

    /// The text after the first word that starts with one of `starts`, or is one of `exact`.
    private static func after(_ starts: [String], in line: String, exact: [String] = []) -> Substring? {
        var index = line.startIndex
        while index < line.endIndex {
            guard line[index].isLetter else { index = line.index(after: index); continue }
            let end = line[index...].firstIndex { !$0.isLetter } ?? line.endIndex
            let word = line[index..<end]
            let isExact = !exact.isEmpty && exact.contains(String(word))
            if isExact || starts.contains(where: { word.hasPrefix($0) && !exact.contains($0) }) { return line[end...] }
            index = end
        }
        return nil
    }

    /// The first amount in grams, or the first number if the label leaves the unit out.
    private static func grams(in text: Substring) -> Double? {
        let text = String(text)
        return first(#"(\d+(?:[.,]\d+)?)\s*g(?![a-z])"#, in: text) ?? first(#"(\d+(?:[.,]\d+)?)(?!\s*(?:%|mg|kj|kcal|\d))"#, in: text)
    }

    private static func number(in line: String, before unit: String) -> Double? {
        first(#"(\d+(?:[.,]\d+)?)\s*"# + unit, in: line)
    }

    private static func first(_ pattern: String, in text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return Double(text[range].replacingOccurrences(of: ",", with: "."))
    }
}
