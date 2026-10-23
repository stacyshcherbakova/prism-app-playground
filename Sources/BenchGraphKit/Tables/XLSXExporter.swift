import Foundation

/// Writes an `.xlsx` workbook with **zero external dependencies**, the
/// counterpart of `XLSXImporter`: the parts are generated as XML text and
/// packed into a ZIP with stored (uncompressed) entries.
///
/// The standard export is two sheets: **Data**, the table as entered, and
/// **Results**, the analysis envelope (values, formula, assumptions, warnings,
/// excluded count, engine version). Data comes first so `XLSXImporter`, which
/// reads the first sheet, re-imports the table.
///
/// Output is byte-for-byte deterministic: entries are written in a fixed order
/// with a fixed timestamp, so the same table and result give the same file.
public enum XLSXExporter {

    public enum Cell: Equatable, Sendable {
        case number(Double)
        case text(String)
    }

    public struct Sheet: Equatable, Sendable {
        public let name: String
        /// Rows of cells; nil leaves a cell empty.
        public let rows: [[Cell?]]
        public init(name: String, rows: [[Cell?]]) {
            self.name = name
            self.rows = rows
        }
    }

    /// The standard export: a Data sheet, plus a Results sheet when there is
    /// a result. `header` is written as text above the rows.
    public static func workbook(header: [String]?, rows: [[String]], result: AnalysisResult?) -> Data {
        var sheets = [dataSheet(header: header, rows: rows)]
        if let result { sheets.append(resultsSheet(result)) }
        return workbook(sheets)
    }

    /// Cells that parse as finite numbers are written as numbers, so they sum
    /// and chart in Excel; everything else is text.
    static func dataSheet(header: [String]?, rows: [[String]]) -> Sheet {
        func cell(_ raw: String) -> Cell? {
            let s = raw.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { return nil }
            if let v = Double(s), v.isFinite { return .number(v) }
            return .text(raw)
        }
        let head: [[Cell?]] = header.map { [$0.map { Cell.text($0) }] } ?? []
        return Sheet(name: "Data", rows: head + rows.map { $0.map(cell) })
    }

    static func resultsSheet(_ r: AnalysisResult) -> Sheet {
        var rows: [[Cell?]] = [
            [.text("Analysis"), .text(r.analysis)],
            [.text("Formula"), .text(r.formula)],
            [.text("Excluded values"), .number(Double(r.excludedCount))],
            [.text("Engine"), .text("BenchGraph \(r.engineVersion)")],
            [],
            [.text("Result"), .text("Value")],
        ]
        for v in r.values {
            // Excel has no NaN or infinity; say so in words rather than drop the row.
            rows.append([.text(v.label), v.value.isFinite ? .number(v.value) : .text(String(v.value))])
        }
        rows.append([])
        rows.append([.text("Assumptions")])
        rows += (r.assumptions.isEmpty ? ["None stated"] : r.assumptions).map { [.text($0)] }
        rows.append([])
        rows.append([.text("Warnings")])
        rows += (r.warnings.isEmpty ? ["None"] : r.warnings).map { [.text($0)] }
        return Sheet(name: "Results", rows: rows)
    }

    // MARK: - Workbook parts

    /// Pack sheets into an `.xlsx`.
    public static func workbook(_ sheets: [Sheet]) -> Data {
        let n = sheets.count
        let ids = 1...n
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        \(ids.map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined())\
        </Types>
        """
        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
        </Relationships>
        """
        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>\
        \(zip(ids, sheets).map { "<sheet name=\"\(escape(sheetName($1.name)))\" sheetId=\"\($0)\" r:id=\"rId\($0)\"/>" }.joined())\
        </sheets></workbook>
        """
        let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        \(ids.map { "<Relationship Id=\"rId\($0)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined())\
        </Relationships>
        """
        var entries: [(String, String)] = [
            ("[Content_Types].xml", contentTypes),
            ("_rels/.rels", rootRels),
            ("xl/workbook.xml", workbook),
            ("xl/_rels/workbook.xml.rels", workbookRels),
        ]
        for (i, sheet) in zip(ids, sheets) {
            entries.append(("xl/worksheets/sheet\(i).xml", worksheet(sheet)))
        }
        return ZipWriter.archive(entries.map { ($0.0, Data($0.1.utf8)) })
    }

    static func worksheet(_ sheet: Sheet) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        """
        let widths = columnWidths(sheet)
        if !widths.isEmpty {
            xml += "<cols>"
            for (i, w) in widths.enumerated() {
                xml += "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(w)\" customWidth=\"1\"/>"
            }
            xml += "</cols>"
        }
        xml += "<sheetData>"
        for (r, row) in sheet.rows.enumerated() where row.contains(where: { $0 != nil }) {
            xml += "<row r=\"\(r + 1)\">"
            for (c, cell) in row.enumerated() {
                guard let cell else { continue }
                let ref = columnLetters(c) + String(r + 1)
                switch cell {
                case .number(let v):
                    xml += "<c r=\"\(ref)\"><v>\(number(v))</v></c>"
                case .text(let s):
                    xml += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(s))</t></is></c>"
                }
            }
            xml += "</row>"
        }
        return xml + "</sheetData></worksheet>"
    }

    /// Column widths in characters, fitted to the longest cell and clamped
    /// to 8–60 so one long warning doesn't make a column page-wide.
    static func columnWidths(_ sheet: Sheet) -> [Int] {
        var widths: [Int] = []
        for row in sheet.rows {
            for (c, cell) in row.enumerated() {
                let len: Int
                switch cell {
                case .number(let v)?: len = number(v).count
                case .text(let t)?: len = t.count
                case nil: len = 0
                }
                if c >= widths.count { widths += Array(repeating: 0, count: c - widths.count + 1) }
                widths[c] = max(widths[c], len)
            }
        }
        return widths.map { min(60, max(8, $0 + 2)) }
    }

    /// 0 → A, 25 → Z, 26 → AA.
    static func columnLetters(_ index: Int) -> String {
        var n = index, s = ""
        repeat {
            s = String(UnicodeScalar(UInt8(65 + n % 26))) + s
            n = n / 26 - 1
        } while n >= 0
        return s
    }

    /// Shortest round-tripping form; whole numbers without a trailing ".0".
    static func number(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        return String(v)
    }

    /// Excel limits sheet names to 31 characters and bans `[]:*?/\`.
    static func sheetName(_ raw: String) -> String {
        let cleaned = raw.map { "[]:*?/\\".contains($0) ? "_" : $0 }
        return String(String(cleaned).prefix(31))
    }

    /// Escape XML specials and drop control characters XML 1.0 cannot carry.
    static func escape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
            default:
                if scalar.value >= 0x20 { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }
}

// MARK: - Minimal ZIP writer

/// Just enough of the ZIP format to pack an `.xlsx`: stored entries (method
/// 0) with CRC-32, local headers, a central directory, and the end record.
enum ZipWriter {

    static func archive(_ entries: [(name: String, data: Data)]) -> Data {
        var out = [UInt8]()
        var central = [UInt8]()
        // 1980-01-01 00:00, the earliest DOS date, so output is deterministic.
        let dosTime: UInt16 = 0, dosDate: UInt16 = (0 << 9) | (1 << 5) | 1

        for (name, data) in entries {
            let nameBytes = Array(name.utf8)
            let bytes = [UInt8](data)
            let crc = crc32(bytes)
            let offset = UInt32(out.count)

            out += u32(0x0403_4b50)                      // local file header
            out += u16(20) + u16(0) + u16(0)             // version, flags, stored
            out += u16(dosTime) + u16(dosDate)
            out += u32(crc) + u32(UInt32(bytes.count)) + u32(UInt32(bytes.count))
            out += u16(UInt16(nameBytes.count)) + u16(0)
            out += nameBytes + bytes

            central += u32(0x0201_4b50)                  // central directory entry
            central += u16(20) + u16(20) + u16(0) + u16(0)
            central += u16(dosTime) + u16(dosDate)
            central += u32(crc) + u32(UInt32(bytes.count)) + u32(UInt32(bytes.count))
            central += u16(UInt16(nameBytes.count)) + u16(0) + u16(0)  // name, extra, comment
            central += u16(0) + u16(0) + u32(0)          // disk, internal, external attrs
            central += u32(offset) + nameBytes
        }

        let centralOffset = UInt32(out.count)
        out += central
        out += u32(0x0605_4b50)                          // end of central directory
        out += u16(0) + u16(0)
        out += u16(UInt16(entries.count)) + u16(UInt16(entries.count))
        out += u32(UInt32(central.count)) + u32(centralOffset) + u16(0)
        return Data(out)
    }

    private static func u16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8)] }
    private static func u32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8(v >> 24)]
    }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = crcTable[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}
