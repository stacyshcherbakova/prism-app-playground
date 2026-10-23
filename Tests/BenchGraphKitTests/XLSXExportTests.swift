import Testing
import Foundation
@testable import BenchGraphKit

/// XLSX export: a valid ZIP that `XLSXImporter` reads back, deterministic
/// output, and a Results sheet carrying the whole analysis envelope.
@Suite struct XLSXExportTests {

    private let result = AnalysisResult(
        analysis: "Unpaired t test (Welch)", formula: "t = (m1 - m2) / SE",
        values: [ResultValue("t", -3.25), ResultValue("p (two-tailed)", 0.0042), ResultValue("df", .nan)],
        assumptions: ["Independent samples."], warnings: ["Small n."], excludedCount: 2)

    @Test func crcMatchesTheStandardCheckValue() {
        #expect(ZipWriter.crc32(Array("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func importerReadsTheDataSheetBack() throws {
        let rows = [["1", "2.5", "ctrl"], ["", "-4", "a, \"b\""], ["1000000", "0.001", "<&>"]]
        let data = XLSXExporter.workbook(header: ["Dose", "Response", "Note"], rows: rows, result: result)
        let back = try XLSXImporter().rows(from: data)
        #expect(back == [["Dose", "Response", "Note"]] + rows)
    }

    @Test func numbersAreNumbersAndTextIsText() {
        let sheet = XLSXExporter.dataSheet(header: nil, rows: [["3", " 4 ", "x", "NaN", ""]])
        #expect(sheet.rows == [[.number(3), .number(4), .text("x"), .text("NaN"), nil]])
    }

    @Test func outputIsDeterministic() {
        let a = XLSXExporter.workbook(header: ["A"], rows: [["1"]], result: result)
        let b = XLSXExporter.workbook(header: ["A"], rows: [["1"]], result: result)
        #expect(a == b)
        #expect(Array(a.prefix(4)) == [0x50, 0x4B, 0x03, 0x04])  // "PK\3\4"
    }

    @Test func resultsSheetCarriesTheEnvelope() {
        let xml = XLSXExporter.worksheet(XLSXExporter.resultsSheet(result))
        for text in ["Unpaired t test (Welch)", "t = (m1 - m2) / SE", "p (two-tailed)",
                     "Independent samples.", "Small n.", "BenchGraph \(BenchGraph.version)"] {
            #expect(xml.contains(text), "missing \(text)")
        }
        #expect(xml.contains("<v>0.0042</v>"))
        #expect(xml.contains(">nan<"))          // non-finite written as text, not dropped
    }

    @Test func noResultMeansOneSheet() throws {
        let data = XLSXExporter.workbook(header: nil, rows: [["1"]], result: nil)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("sheet1.xml"))
        #expect(!text.contains("sheet2.xml"))
    }

    @Test func columnLettersAndSheetNames() {
        #expect(XLSXExporter.columnLetters(0) == "A")
        #expect(XLSXExporter.columnLetters(25) == "Z")
        #expect(XLSXExporter.columnLetters(26) == "AA")
        #expect(XLSXExporter.columnLetters(701) == "ZZ")
        #expect(XLSXExporter.columnLetters(702) == "AAA")
        #expect(XLSXExporter.sheetName("a/b:c") == "a_b_c")
        #expect(XLSXExporter.sheetName(String(repeating: "x", count: 40)).count == 31)
    }

    @Test func controlCharactersAreDropped() {
        #expect(XLSXExporter.escape("a\u{0001}b\tc") == "ab\tc")
    }

    @Test func columnsFitTheirContent() {
        let sheet = XLSXExporter.Sheet(name: "S", rows: [[.text("ab"), .text(String(repeating: "x", count: 30))],
                                                          [nil, .text(String(repeating: "y", count: 200))]])
        #expect(XLSXExporter.columnWidths(sheet) == [8, 60])
    }
}
