import Foundation

/// One affine scale for plot strokes, highlights, range overlays and drag hit-testing.
struct TrendAxis {
    let width: CGFloat
    let count: Int
    var mini = false
    var inset: CGFloat { mini ? 0 : width * 4 / 340 }
    var usable: CGFloat { max(0, width - inset * 2) }
    func x(_ index: Int) -> CGFloat {
        inset + usable * CGFloat(index) / CGFloat(max(1, count - 1))
    }
    func index(at x: CGFloat) -> Int {
        guard count > 1, usable > 0, x.isFinite else { return 0 }
        let fraction = min(1, max(0, (x - inset) / usable))
        return Int((fraction * CGFloat(count - 1)).rounded())
    }
}

struct StudyReport {
    let points: [MeasurementPoint]
    let current: Double?
    let percentile: Double?
    let average: Double?
    let bands: [Double]
    let change: Double?
    let delta: Double?
    var min: Double? { points.map(\.value).min() }
    var max: Double? { points.map(\.value).max() }

    init(_ points: [MeasurementPoint]) {
        self.points = points
        let values = points.map(\.value).sorted()
        current = points.last?.value
        guard let last = points.last?.value, let first = points.first?.value else {
            percentile = nil
            average = nil
            bands = []
            delta = nil
            change = nil
            return
        }
        let total = Double(values.count)
        average = values.reduce(0, +) / total
        delta = last - first
        change = first == 0 ? nil : (last - first) / abs(first) * 100
        let lower = Double(values.filter { $0 < last }.count)
        let equal = Double(values.filter { $0 == last }.count)
        percentile = (lower + equal / 2) * 100 / total
        bands = [0.1, 0.25, 0.5, 0.75, 0.9].map { f in
            let p = f * Double(values.count - 1)
            let low = Int(floor(p))
            let high = Int(ceil(p))
            return values[low] + (values[high] - values[low]) * (p - Double(low))
        }
    }
}

extension Study {
    var fromDesktop: Bool { id.hasPrefix("desktop:") }
    var editableCopy: Study {
        guard fromDesktop else { return self }
        var result = self
        result.id = UUID().uuidString
        result.name += " · 副本"
        return result
    }
    static let templates: [(String, [String])] = [
        ("手动指标", ["自定义指标"]),
        ("重资产周期", ["营业收入", "经营现金流", "资本开支", "固定资产", "产能利用率", "库存周转天数", "销售量", "市销率"]),
        ("指数观察", ["指数点位", "PE", "PB", "PS", "PCF", "股息率"]),
        ("南航周期复盘", ["可用座公里", "旅客周转量", "客座率", "单位客公里收益", "航油价格", "人民币汇率", "单位成本", "投入运力"]),
        ("财务跟踪", ["净利润", "毛利率", "资产负债率", "自由现金流", "净资产收益率"]),
    ]
    static func unit(_ name: String) -> String {
        if name.contains("率") && name != "人民币汇率" && name != "市销率" { return "%" }
        if ["PE", "PB", "PS", "PCF", "市销率"].contains(name) { return "倍" }
        if name == "库存周转天数" { return "天" }
        if name == "指数点位" { return "点" }
        if ["投入运力", "可用座公里", "旅客周转量"].contains(name) { return "百万公里" }
        return ["营业收入", "资本开支", "固定资产", "净利润", "经营现金流", "自由现金流"].contains(name) ? "亿元" : ""
    }
    static func validate(_ rows: [Study]) throws {
        guard Set(rows.map(\.id)).count == rows.count,
            rows.allSatisfy({ study in
                !study.id.isEmpty && study.name.nonempty != nil && study.values.count <= 50000
                    && Set(study.values.map(\.date)).count == study.values.count
                    && study.values.allSatisfy {
                        $0.value.isFinite && abs($0.value) < 1e20 && DayBoundary.stamp($0.date) != nil
                    }
            })
        else { throw ChaoXiError.invalid("指标名称、日期或数值不完整，同一指标每天仅保留一个值。") }
    }
    var ordered: [MeasurementPoint] { values.sorted { $0.date < $1.date } }
    func report(from: String? = nil, through: String? = nil) -> StudyReport {
        let start = from ?? rangeStart ?? ""
        let end = through ?? rangeEnd ?? "9999-12-31"
        return StudyReport(ordered.filter { $0.date >= start && $0.date <= end && !excluded.contains($0.date) })
    }
    mutating func setValue(_ value: Double, date: String) throws {
        guard DayBoundary.stamp(date) != nil && value.isFinite && abs(value) < 1e20 else {
            throw ChaoXiError.invalid("请输入有效的日期和数值。")
        }
        values.removeAll { $0.date == date }
        values.append(.init(date: date, value: value))
        values = ordered
    }
    mutating func importValues(_ data: Data) throws {
        guard data.count <= 5_000_000, let text = String(data: data, encoding: .utf8) else {
            throw ChaoXiError.invalid("请选择 5 MB 内的 UTF-8 CSV 或 JSON。")
        }
        var imported: [MeasurementPoint] = []
        if text.trimmed.hasPrefix("[") {
            imported = try JSONDecoder().decode([MeasurementPoint].self, from: data)
        } else {
            for (n, row) in text.split(whereSeparator: { $0.isNewline }).enumerated() {
                let parts = row.split(
                    omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == "\t" || $0 == "，" }
                ).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"\u{feff}")) }
                if n == 0 && ["date", "日期", "时间"].contains(parts.first?.lowercased() ?? "") { continue }
                guard parts.count == 2, let number = Double(parts[1]), DayBoundary.stamp(parts[0]) != nil else {
                    throw ChaoXiError.invalid("第 \(n+1) 行应为日期和数值，如 2026-12-01,12.6。")
                }
                imported.append(.init(date: parts[0], value: number))
            }
        }
        guard !imported.isEmpty, Set(imported.map(\.date)).count == imported.count else {
            throw ChaoXiError.invalid("没有数据或存在重复日期。")
        }
        var union = Dictionary(uniqueKeysWithValues: values.map { ($0.date, $0) })
        for item in imported { union[item.date] = item }
        var copy = self
        copy.values = union.values.sorted { $0.date < $1.date }
        try Self.validate([copy])
        self = copy
    }
    static func computed(name: String, left: Study, right: Study, multiply: Double = 100) -> Study {
        let denom = Dictionary(uniqueKeysWithValues: right.values.map { ($0.date, $0.value) })
        var ratio = Study(
            name: name, category: left.category, unit: multiply == 100 ? "%" : "倍", stockId: left.stockId)
        ratio.values = left.ordered.compactMap { p in
            guard let b = denom[p.date], b != 0, !left.excluded.contains(p.date), !right.excluded.contains(p.date)
            else { return nil }
            let result = multiply * p.value / b
            return result.isFinite ? MeasurementPoint(date: p.date, value: result) : nil
        }
        return ratio
    }
}
extension Workspace {
    mutating func saveStudy(_ study: Study) throws {
        guard study.stockId.map({ company($0) != nil }) != false else { throw ChaoXiError.invalid("请选择现有的投资标的。") }
        var collection = local.metrics ?? []
        if let index = collection.firstIndex(where: { $0.id == study.id }) {
            if study.fromDesktop {
                var allowed = collection[index]
                allowed.excluded = study.excluded
                allowed.rangeStart = study.rangeStart
                allowed.rangeEnd = study.rangeEnd
                guard allowed == study else { throw ChaoXiError.invalid("该指标来自电脑，修改前请保留为本机副本。") }
            }
            collection[index] = study
        } else {
            collection.append(study)
        }
        try Study.validate(collection)
        local.metrics = collection
    }
    var valuations: [Study] {
        var result = (local.metrics ?? []).filter { $0.category == "指数观察" }
        for stock in allCompanies where stock.isETF {
            for m in quote(stock.id)?.index?.measures ?? [] {
                guard !result.contains(where: { $0.stockId == stock.id && $0.name == m.name }) else { continue }
                let series = sample.feeds.valuations?[stock.id + "|" + m.name] ?? []
                if !series.isEmpty {
                    result.append(
                        Study(
                            id: "valuation:" + stock.id + "-" + m.name, name: m.name, category: "指数观察", unit: "倍",
                            stockId: stock.id, values: series))
                }
            }
        }
        return result
    }
}

extension Study {
    mutating func focus(from: String, through: String, excluding: Bool = false) throws {
        guard DayBoundary.stamp(from) != nil, DayBoundary.stamp(through) != nil, from <= through else {
            throw ChaoXiError.invalid("开始日期应早于或等于结束日期。")
        }
        let dates = Set(values.lazy.filter { $0.date >= from && $0.date <= through }.map(\.date))
        guard !dates.isEmpty else { throw ChaoXiError.invalid("所选日期内没有数据。") }
        if excluding {
            excluded.formUnion(dates)
        } else {
            rangeStart = from
            rangeEnd = through
        }
    }
    mutating func clearCuts() {
        rangeStart = nil
        rangeEnd = nil
        excluded = []
    }
    mutating func removeValue(_ date: String) {
        values.removeAll { $0.date == date }
        excluded.remove(date)
    }
}
struct MetricForm: Codable, Equatable {
    var study: Study
    var date: Date
    var amount = ""
    var compare: String?
    var percentage = true
    var pasted = ""
    init(existing: Study?, date: Date) {
        study = existing ?? Study(name: "", category: "手动指标", unit: "")
        self.date = date
    }
    mutating func choose(_ group: String, _ name: String) {
        study.category = group
        study.name = name == "自定义指标" ? "" : name
        study.unit = Study.unit(name)
    }
    func final(using source: [Study]) throws -> Study {
        var row = study
        row.name = try study.name.required("指标名称", limit: 80)
        row.unit = study.unit.trimmed
        row.source = study.source?.nonempty
        row.notes = study.notes?.nonempty
        if let value = try TransactionForm.amount(amount, label: "观测值") {
            try row.setValue(value, date: DayBoundary.iso(date))
        }
        if let text = pasted.nonempty { try row.importValues(Data(text.utf8)) }
        if let compare = compare?.nonempty {
            guard compare != row.id, let denominator = source.first(where: { $0.id == compare }) else {
                throw ChaoXiError.invalid("请选择另一个指标作为分母。")
            }
            let name = String((row.name + " / " + denominator.name).prefix(80))
            var result = Study.computed(name: name, left: row, right: denominator, multiply: percentage ? 100 : 1)
            guard !result.values.isEmpty else { throw ChaoXiError.invalid("两组数据没有可计算的同日观测值。") }
            result.notes = "按相同日期计算，已跳过分母为零和排除的日期。"
            result.source = "本机计算"
            return result
        }
        try Study.validate([row])
        return row
    }
}
struct DateWindow: Codable, Equatable {
    var start: Date
    var end: Date
    var mode = 0
    init(_ study: Study, now: Date) {
        start =
            (study.rangeStart ?? study.ordered.first?.date).flatMap(DayBoundary.stamp).map(DayBoundary.date) ?? now
        end = (study.rangeEnd ?? study.ordered.last?.date).flatMap(DayBoundary.stamp).map(DayBoundary.date) ?? now
    }
    func apply(to row: inout Study) throws {
        if mode == 2 {
            row.clearCuts()
        } else {
            try row.focus(from: DayBoundary.iso(start), through: DayBoundary.iso(end), excluding: mode == 1)
        }
    }
}
