import Foundation

/// A journal's printed figure width, so a multi-panel figure exports at the
/// physical size it will be printed at rather than at screen size.
///
/// A preset does not shrink a finished figure. It picks a print scale that puts
/// the smallest text at the journal's minimum type size, then reflows the panel
/// grid to fill the journal's width at that scale. Narrow sizes therefore get
/// narrower panels, not smaller type.
///
/// Widths and type sizes are from each publisher's figure guidelines:
/// - Nature: 89 / 120 / 183 mm, at most 170 mm tall with the legend, text 5–7 pt,
///   panel labels 8 pt bold.
/// - Cell Press: 85 / 114 / 174 mm, tick labels 6–8 pt, axis labels 8–12 pt.
/// - PLOS: 5.2 in to align with the text column, 7.5 in full width, at most
///   8.75 in tall, text 8–12 pt.
public struct FigureSize: Sendable, Equatable, Identifiable {
    /// Stable key, saved in project files (e.g. "nature-double").
    public let id: String
    public let journal: String
    /// Column name within the journal (e.g. "Double column").
    public let name: String
    public let widthMM: Double
    /// Tallest figure the journal accepts, if it states one.
    public let maxHeightMM: Double?
    /// Printed size of the smallest text in the figure (tick labels).
    public let smallestTextPt: Double
    /// Printed size of the A/B/C panel labels, if the journal sets one.
    public let panelLabelPt: Double?

    public init(id: String, journal: String, name: String, widthMM: Double,
                maxHeightMM: Double?, smallestTextPt: Double, panelLabelPt: Double? = nil) {
        self.id = id
        self.journal = journal
        self.name = name
        self.widthMM = widthMM
        self.maxHeightMM = maxHeightMM
        self.smallestTextPt = smallestTextPt
        self.panelLabelPt = panelLabelPt
    }

    /// Smallest type size either renderer draws, in layout points: the
    /// CoreGraphics tick labels. The SVG renderer's smallest is 11.
    static let smallestDesignTextPt = 10.0
    /// Narrowest panel, in layout points, that still leaves a usable plot area
    /// inside the renderers' fixed 100pt of left and right margin.
    static let minimumPanelWidth = 250.0
    /// PNG/TIFF resolution for sized figures. Charts are line art, which
    /// journals ask for at 600 dpi or more.
    public static let rasterDPI = 600.0

    /// Print points per layout point.
    public var outputScale: Double { smallestTextPt / FigureSize.smallestDesignTextPt }
    public var widthPt: Double { FigureSize.points(fromMM: widthMM) }

    /// E.g. "Nature · Double column (183 mm)".
    public var label: String { "\(journal) · \(name) (\(FigureSize.format(widthMM)) mm)" }

    /// The grid for `panelCount` panels in `columns` columns, filling this width.
    public func spec(columns: Int, panelCount: Int) -> FigureLayout.Spec {
        let base = FigureLayout.Spec()
        var spec = FigureLayout.Spec(columns: columns, gap: 20, padding: 6,
                                     labelFontSize: panelLabelPt.map { $0 / outputScale },
                                     outputScale: outputScale, rasterDPI: FigureSize.rasterDPI)
        let cols = Double(min(spec.columns, max(panelCount, 1)))
        let layoutWidth = widthPt / outputScale
        spec.panelWidth = (layoutWidth - spec.padding * 2 - (cols - 1) * spec.gap) / cols
        spec.panelHeight = spec.panelWidth * base.panelHeight / base.panelWidth
        return spec
    }

    /// A single chart filling this width, with no panel label. Keeps the
    /// standalone chart's 520×380 proportions.
    public var figureSpec: FigureLayout.Spec {
        let w = widthPt / outputScale
        return FigureLayout.Spec(columns: 1, panelWidth: w, panelHeight: w * 380 / 520,
                                 gap: 0, padding: 0, labelBand: 0,
                                 outputScale: outputScale, rasterDPI: FigureSize.rasterDPI)
    }

    /// Ways the figure breaks this journal's limits, as sentences for the UI.
    public func warnings(columns: Int, panelCount: Int) -> [String] {
        guard panelCount > 0 else { return [] }
        let spec = spec(columns: columns, panelCount: panelCount)
        var out: [String] = []
        if spec.panelWidth < FigureSize.minimumPanelWidth {
            out.append("Panels are too narrow for \(FigureSize.format(widthMM)) mm. Use fewer columns or a wider size.")
        }
        if let maxH = maxHeightMM {
            let h = FigureSize.mm(fromPoints: spec.outputSize(panelCount: panelCount).h)
            if h > maxH {
                out.append("\(FigureSize.format(h)) mm tall, over \(journal)'s \(FigureSize.format(maxH)) mm limit. Use more columns.")
            }
        }
        return out
    }

    /// What the export manifest records about this size.
    public func manifestEntry(columns: Int, panelCount: Int) -> LayoutManifest.SizeEntry {
        manifestEntry(spec(columns: columns, panelCount: panelCount), panelCount: panelCount)
    }

    /// What the export manifest records for a single chart at this size.
    public var figureManifestEntry: LayoutManifest.SizeEntry { manifestEntry(figureSpec, panelCount: 1) }

    private func manifestEntry(_ spec: FigureLayout.Spec, panelCount: Int) -> LayoutManifest.SizeEntry {
        let out = spec.outputSize(panelCount: panelCount)
        return LayoutManifest.SizeEntry(id: id, name: "\(journal) · \(name)",
                                        widthMM: FigureSize.mm(fromPoints: out.w),
                                        heightMM: FigureSize.mm(fromPoints: out.h))
    }

    // MARK: - Presets

    public static let presets: [FigureSize] = [
        FigureSize(id: "nature-single", journal: "Nature", name: "Single column",
                   widthMM: 89, maxHeightMM: 170, smallestTextPt: 5, panelLabelPt: 8),
        FigureSize(id: "nature-1.5", journal: "Nature", name: "1.5 column",
                   widthMM: 120, maxHeightMM: 170, smallestTextPt: 5, panelLabelPt: 8),
        FigureSize(id: "nature-double", journal: "Nature", name: "Double column",
                   widthMM: 183, maxHeightMM: 170, smallestTextPt: 5, panelLabelPt: 8),
        FigureSize(id: "cell-single", journal: "Cell", name: "Single column",
                   widthMM: 85, maxHeightMM: nil, smallestTextPt: 7),
        FigureSize(id: "cell-1.5", journal: "Cell", name: "1.5 column",
                   widthMM: 114, maxHeightMM: nil, smallestTextPt: 7),
        FigureSize(id: "cell-full", journal: "Cell", name: "Full width",
                   widthMM: 174, maxHeightMM: nil, smallestTextPt: 7),
        FigureSize(id: "plos-column", journal: "PLOS", name: "Text column",
                   widthMM: 132.08, maxHeightMM: 222.25, smallestTextPt: 8, panelLabelPt: 12),
        FigureSize(id: "plos-full", journal: "PLOS", name: "Full width",
                   widthMM: 190.5, maxHeightMM: 222.25, smallestTextPt: 8, panelLabelPt: 12),
    ]

    /// Journals with presets, in menu order.
    public static var journals: [String] {
        presets.map(\.journal).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Look a preset up by its `id`.
    public static func named(_ id: String) -> FigureSize? {
        presets.first { $0.id == id }
    }

    // MARK: - Units

    public static func points(fromMM mm: Double) -> Double { mm / 25.4 * 72 }
    public static func mm(fromPoints pt: Double) -> Double { pt / 72 * 25.4 }

    /// "183" or "132.1": whole millimetres without a decimal.
    static func format(_ mm: Double) -> String {
        let r = (mm * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }
}
