import XCTest
@testable import VitaplateNative

final class LabelRuleTests: XCTestCase {
    func testReadsADutchLabel() {
        let values = LabelRule.values(from: [
            "Voedingswaarden per 100 g",
            "Energie 1890 kJ / 452 kcal",
            "Vetten 20 g",
            "waarvan verzadigde vetzuren 3,1 g",
            "Koolhydraten 54 g",
            "waarvan suikers 12 g",
            "Vezels 7,5 g",
            "Eiwitten 11 g",
            "Zout 0,05 g",
        ])
        XCTAssertEqual(values, LabelValues(kcal: 452, protein: 11, carbs: 54, fat: 20, saturatedFat: 3.1, fibre: 7.5, salt: 0.05))
    }

    func testReadsAnEnglishLabelWithAPortionColumn() {
        let values = LabelRule.values(from: [
            "Typical values per 100g per 30g serving",
            "Energy 1590kJ 477kJ",
            "380kcal 114kcal",
            "Fat 6.5g 2.0g",
            "of which saturates 1.2g 0.4g",
            "Carbohydrate 60g 18g",
            "of which sugars 4.5g 1.4g",
            "Fibre 9.0g 2.7g",
            "Protein 14g 4.2g",
            "Salt <0.01g <0.01g",
        ])
        XCTAssertEqual(values, LabelValues(kcal: 380, protein: 14, carbs: 60, fat: 6.5, saturatedFat: 1.2, fibre: 9, salt: 0.01))
    }

    func testEnergyInKilojoulesOnlyBecomesKcal() {
        XCTAssertEqual(LabelRule.values(from: ["Energie 1046 kJ"]).kcal, 250)
    }

    func testUnsaturatedFatAndPercentagesAreLeftOut() {
        let values = LabelRule.values(from: ["Vet 12 % 9,4 g", "waarvan onverzadigd 6 g", "Eiwit 21"])
        XCTAssertEqual(values.fat, 9.4)
        XCTAssertNil(values.saturatedFat)
        XCTAssertEqual(values.protein, 21)
    }

    func testImpossibleNumbersAreLeftOut() {
        let values = LabelRule.values(from: ["Protein 250 g", "1200 kcal"])
        XCTAssertNil(values.protein)
        XCTAssertNil(values.kcal)
        XCTAssertFalse(values.isUsable)
    }

    func testPiecesAtTheSameHeightBecomeOneLine() {
        let lines = LabelRule.lines([
            LabelPiece(text: "20 g", x: 0.7, y: 0.305, height: 0.03),
            LabelPiece(text: "Eiwitten", x: 0.1, y: 0.4, height: 0.03),
            LabelPiece(text: "Vetten", x: 0.1, y: 0.3, height: 0.03),
            LabelPiece(text: "11 g", x: 0.7, y: 0.398, height: 0.03),
        ])
        XCTAssertEqual(lines, ["Vetten 20 g", "Eiwitten 11 g"])
        XCTAssertEqual(LabelRule.values(from: lines).fat, 20)
    }
}

/// The whole way from a picture to values, with text recognition on the device.
final class LabelReaderTests: XCTestCase {
    func testReadsAPictureOfALabel() async {
        let rows = [("Voedingswaarden", "per 100 g"), ("Energie", "1890 kJ / 452 kcal"), ("Vetten", "20 g"),
                    ("waarvan verzadigd", "3,1 g"), ("Koolhydraten", "54 g"), ("waarvan suikers", "12 g"),
                    ("Eiwitten", "11 g"), ("Zout", "0,05 g")]
        let size = CGSize(width: 900, height: 80 + rows.count * 70)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let font = [NSAttributedString.Key.font: UIFont.systemFont(ofSize: 36), .foregroundColor: UIColor.black]
            for (index, row) in rows.enumerated() {
                let y = CGFloat(40 + index * 70)
                (row.0 as NSString).draw(at: CGPoint(x: 40, y: y), withAttributes: font)
                (row.1 as NSString).draw(at: CGPoint(x: 520, y: y), withAttributes: font)
            }
        }
        let values = await LabelReader.read(image)
        XCTAssertEqual(values, LabelValues(kcal: 452, protein: 11, carbs: 54, fat: 20, saturatedFat: 3.1, salt: 0.05))
    }
}
