import Testing
import Foundation
import CoreGraphics
import ImageIO
@testable import BenchGraphKit

/// Journal-size presets: the exported figure measures the journal's width in
/// every format, and the warnings catch figures the journal would reject.
@Suite struct FigureSizeTests {

    private func panels(_ n: Int) -> [FigureLayout.Panel] {
        let labels = FigureLayout.defaultLabels(count: n)
        return labels.map {
            FigureLayout.Panel(
                request: .bars(title: "Panel \($0)", yLabel: "v",
                               groups: [.init(label: "Ctrl", value: 3, error: 0.5)], brackets: []),
                label: $0)
        }
    }

    private let nature = FigureSize.named("nature-double")!

    @Test func presetIDsAreUniqueAndResolve() {
        let ids = FigureSize.presets.map(\.id)
        #expect(Set(ids).count == ids.count)
        for id in ids { #expect(FigureSize.named(id)?.id == id) }
        #expect(FigureSize.named("science-single") == nil)
    }

    @Test func smallestTextLandsAtTheJournalMinimum() {
        for size in FigureSize.presets {
            let printed = FigureSize.smallestDesignTextPt * size.outputScale
            #expect(abs(printed - size.smallestTextPt) < 1e-9)
        }
    }

    @Test func layoutFillsTheJournalWidth() {
        for size in FigureSize.presets {
            for cols in 1...4 {
                for n in 1...6 {
                    let w = size.spec(columns: cols, panelCount: n).outputSize(panelCount: n).w
                    #expect(abs(FigureSize.mm(fromPoints: w) - size.widthMM) < 0.01,
                            "\(size.id) \(cols) cols \(n) panels")
                }
            }
        }
    }

    @Test func pdfPageIsThePrintSize() throws {
        let spec = nature.spec(columns: 2, panelCount: 4)
        let data = try #require(FigureLayout.data(panels(4), pathExtension: "pdf", layout: spec))
        let doc = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        let box = try #require(doc.page(at: 1)).getBoxRect(.mediaBox)
        #expect(abs(FigureSize.mm(fromPoints: box.width) - 183) < 0.01)
        let expectedH = spec.outputSize(panelCount: 4).h
        #expect(abs(box.height - expectedH) < 0.01)
    }

    @Test func rasterIs600DPIAtPrintSize() throws {
        let spec = FigureSize.named("cell-single")!.spec(columns: 1, panelCount: 1)
        let data = try #require(FigureLayout.data(panels(1), pathExtension: "png", layout: spec))
        let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        let px = try #require(props[kCGImagePropertyPixelWidth] as? Int)
        #expect(abs(Double(px) - 85 / 25.4 * 600) <= 1)
        #expect(props[kCGImagePropertyDPIWidth] as? Double == 600)
    }

    @Test func tiffIsCompressed() throws {
        let spec = nature.spec(columns: 2, panelCount: 2)
        let data = try #require(FigureLayout.data(panels(2), pathExtension: "tiff", layout: spec))
        let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        let tiff = try #require(props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(tiff[kCGImagePropertyTIFFCompression] as? Int == 5)
    }

    @Test func svgStatesItsPrintSizeInPoints() throws {
        let spec = nature.spec(columns: 2, panelCount: 2)
        let data = try #require(FigureLayout.data(panels(2), pathExtension: "svg", layout: spec))
        let svg = String(decoding: data, as: UTF8.self)
        let w = String(format: "%.2f", FigureSize.points(fromMM: 183))
        #expect(svg.contains("width=\"\(w)pt\""))
    }

    @Test func screenSizeOutputIsUnchanged() throws {
        // A plain Spec keeps the unitless SVG size and @2x raster.
        let svg = String(decoding: FigureLayout.data(panels(1), pathExtension: "svg")!, as: UTF8.self)
        #expect(svg.contains("width=\"512.00\" height=\"416.00\""))
        let png = FigureLayout.data(panels(1), pathExtension: "png")!
        let src = CGImageSourceCreateWithData(png as CFData, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 1024)
    }

    @Test func noWarningsForATypicalFigure() {
        #expect(nature.warnings(columns: 2, panelCount: 4).isEmpty)
    }

    @Test func warnsWhenPanelsAreTooNarrow() {
        let single = FigureSize.named("nature-single")!
        #expect(single.warnings(columns: 1, panelCount: 1).isEmpty)
        #expect(single.warnings(columns: 2, panelCount: 2).contains { $0.contains("too narrow") })
    }

    @Test func warnsWhenTallerThanTheJournalAllows() {
        // Four double-column panels stacked in one column run well past 170 mm.
        #expect(nature.warnings(columns: 1, panelCount: 4).contains { $0.contains("170 mm limit") })
        // Cell states no height limit, so it never warns on height.
        #expect(FigureSize.named("cell-full")!.warnings(columns: 1, panelCount: 4).isEmpty)
    }

    @Test func manifestRecordsThePrintSize() throws {
        let entry = nature.manifestEntry(columns: 2, panelCount: 4)
        #expect(entry.id == "nature-double")
        #expect(abs(entry.widthMM - 183) < 0.01)
        let m = LayoutManifest(theme: "Nature", panels: [], size: entry, exportedAt: "x")
        let back = try JSONDecoder().decode(LayoutManifest.self, from: m.encoded())
        #expect(back.size == entry)
        // A screen-sized export omits the key entirely.
        let plain = String(decoding: try LayoutManifest(theme: "Default", panels: []).encoded(), as: UTF8.self)
        #expect(!plain.contains("\"size\""))
    }

    @Test func singleChartFillsTheJournalWidthWithoutALabel() throws {
        let size = FigureSize.named("nature-single")!
        let req = panels(1)[0].request
        let data = try #require(FigureExport.data(req, pathExtension: "pdf", size: size))
        let doc = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        let box = try #require(doc.page(at: 1)).getBoxRect(.mediaBox)
        #expect(abs(FigureSize.mm(fromPoints: box.width) - 89) < 0.01)
        #expect(abs(size.figureManifestEntry.widthMM - 89) < 0.01)
        let svg = String(decoding: FigureExport.data(req, pathExtension: "svg", size: size)!, as: UTF8.self)
        #expect(!svg.contains("font-weight=\"bold\" text-anchor=\"start\""))  // no panel label
    }

    @Test func natureLabelsPrintAt8pt() throws {
        let spec = nature.spec(columns: 2, panelCount: 2)
        #expect(abs(spec.labelFontSize! * spec.outputScale - 8) < 1e-9)
        let svg = String(decoding: FigureLayout.data(panels(2), pathExtension: "svg", layout: spec)!, as: UTF8.self)
        #expect(svg.contains("font-size=\"16.00\" font-weight=\"bold\""))
    }

    @Test func chartManifestRecordsTheSize() throws {
        let entry = FigureSize.named("plos-full")!.figureManifestEntry
        let m = ExportManifest(analysis: "a", analysisKey: "k", tableKind: "column", hasHeader: true,
                               rowCount: 1, columnNames: ["A"], theme: "Default", size: entry)
        let back = try JSONDecoder().decode(ExportManifest.self, from: m.encoded())
        #expect(back.size == entry)
    }
}
