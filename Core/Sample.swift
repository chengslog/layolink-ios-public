import Foundation

// Explicitly validate each envelope before committing it to disk.
enum ChaoXiError: LocalizedError {
    case sample(String)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .sample(let reason): return "无法打开样例。\(reason)"
        case .invalid(let reason): return reason
        }
    }
}

struct DayBoundary: Equatable {
    let start: Int64
    let next: Int64
    let tomorrowEnd: Int64

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    init(_ date: Date) {
        let calendar = Self.calendar
        let day = calendar.startOfDay(for: date)
        start = Self.timestamp(day)
        next = Self.timestamp(calendar.date(byAdding: .day, value: 1, to: day)!)
        tomorrowEnd = Self.timestamp(calendar.date(byAdding: .day, value: 2, to: day)!)
    }

    init(iso: String) throws {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
            let date = Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
            Self.iso(date) == iso
        else { throw ChaoXiError.sample("日期不合法。") }
        self.init(date)
    }

    func contains(_ time: Int64?) -> Bool {
        guard let time else { return false }
        return time >= start && time < next
    }

    static func timestamp(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    static func date(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    static func iso(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

struct TodoItem: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var notes: String?
    var status: String
    var parentId: String?
    var projectId: String?
    var areaId: String?
    var headingId: String?
    var tags: [String]?
    var startDate: Int64?
    var deadline: Int64?
    var someday: Bool?
    var order: Int
    var completedDate: Int64?
    var priority: String?
    var repeatRule: String?
    var reminder: Int64?
    var blockId: String?
    var created: Int64?
    var updated: Int64?
    var goalStageId: String?
    var recurrenceSourceId: String?
    var recurrenceGeneratedAt: Int64?
    var layoAssistant: Bool?
    var done: Bool { status == "done" }
}

struct GroupItem: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var order: Int
    var parentId: String?
    var areaId: String?
    var assistantGlyph: String?
    var notes: String?
    var color: String?
    var status: String?
    var headings: [Heading]?

    var goal: Goal?
    var deadline: Int64?
    var groupOrder: [String]?
    var collapsedGroups: [String: Bool]?
    var created: Int64?
    var updated: Int64?
    struct Goal: Codable, Equatable {
        var title: String
        var stages: [Stage]
    }
    struct Stage: Codable, Equatable, Identifiable {
        let id: String
        var headingId: String?
        var archived: Bool?
        var standalone: Bool?
        var name: String
        var condition: String
        var result: String?
    }
    struct Heading: Codable, Identifiable, Equatable {
        let id: String
        var title: String
        var order: Int
        var collapsed: Bool?
    }
}

struct Company: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var code: String
    var market: String
    var currency: String
    var status: String
    var isETF: Bool { market.uppercased() == "ETF" || name.uppercased().contains("ETF") }
    var assistantGroup: String?
    var assistantMemo: String?
    var hidden: Bool?
    var createdAt: String?
    var endedAt: String?
    var group: HoldingGroup { status == "closed" ? .closed : .holding }
}

enum HoldingGroup: String, CaseIterable, Identifiable {
    case holding = "跟踪中"
    case closed = "已结束"
    var id: String { rawValue }
}

struct CompanyPlan: Codable, Equatable, Identifiable {
    let id: String
    var stockId: String
    var buyReason: String?
    var valuation: String?
    var positionLimit: String?
    var invalidation: String?
    var exit: String?
    var reviewDate: String?
}

struct Quote: Codable, Equatable {
    var stockId: String
    var asOf: String
    var code: String
    var last: Double
    var change: Double
    var curve: [Double]
    var currency: String?
    var market: String?
    var index: IndexQuote?
    struct IndexQuote: Codable, Equatable {
        var name: String
        var value: Double
        var change: Double
        var measures: [Metric]
        var curve: [Double]?
        var window: String?
        var weighting: String?
        struct Metric: Codable, Equatable {
            var name: String
            var value: Double
            var percentile: Double
        }
    }

    var percent: Double? {
        let reference = last - change
        return reference > 0 ? 100 * change / reference : nil
    }
}

enum JournalSection: String, CaseIterable, Identifiable {
    case overview = "概览"
    case trades = "交易"
    case reviews = "复盘"
    case ideas = "想法"
    case articles = "文章"
    case index = "指数观察"
    var id: String { rawValue }

    static func options(for company: Company) -> [Self] {
        company.isETF
            ? [.overview, .trades, .reviews, .ideas, .articles, .index]
            : [.overview, .trades, .reviews, .ideas, .articles]
    }
}

struct Record: Codable, Identifiable, Equatable {
    static let reportSource = "assistantReport"
    var isReportReview: Bool { section == .reviews && source == Self.reportSource }
    var hasPrivateFigures: Bool { isTrade || isReportReview }
    let id: String
    var stockId: String?
    var type: String?
    var title: String
    var body: String?
    var date: String?
    var createdAt: String
    var price: Double?
    var quantity: Double?
    var fees: Double?
    var priceCurrency: String?
    var settlementStatus: String?
    var publishedAt: String?
    var source: String?
    var author: String?
    var note: String?
    var url: String?
    var status: String?
    var feesCurrency: String?
    var exchangeRate: Double?
    var connectChannel: String?
    var settlementDate: String?
    var actualTurnoverCny: Double?
    var actualAmountCny: Double?
    var feeSource: String?
    var tradeFx: TradeFx?
    var openingBalance: Bool?
    var layoAccount: String?
    var layoFillID: String?
    var layoFollowUpID: String?
    var layoAssistant: Bool?
    struct TradeFx: Codable, Equatable {
        var currency: String
        var date: String
        var requestedDate: String
        var rateToCny: Double
        var source: String
        var kind: String?
        var channel: String?
        var side: String?
        var rateSide: String?
    }
    var updatedAt: String?

    var displayDate: String { date ?? publishedAt ?? String(createdAt.prefix(10)) }
    var section: JournalSection {
        switch type {
        case "buy", "sell": return .trades
        case "review": return .reviews
        case "thought": return .ideas
        default: return .articles
        }
    }
    // Entry IDs and article IDs are independent domains.
    var key: String { (type == nil ? "article:" : "entry:") + id }
}

struct Snapshot: Codable, Equatable {
    var schema: Int
    var complete: Bool
    var source: String
    var zone: String
    var day: String
    var seq: Int
    var things: Things
    var journal: Journal
    var feeds: Feeds

    struct Things: Codable, Equatable {
        var tasks: [TodoItem]
        var projects: [GroupItem]
        var areas: [GroupItem]
        var tags: [GroupItem]
    }

    struct Journal: Codable, Equatable {
        var stocks: [Company]
        var plans: [CompanyPlan]
        var entries: [Record]
        var articles: [Record]
    }

    struct Feeds: Codable, Equatable {
        var periodDay: String?
        var periods: [String]?
        var market: [String: Quote]
        var funds: Funds?
        var rates: [String: Double]?
        var curves: [[Double]]?
        var valuations: [String: [MeasurementPoint]]?
        var historical: [String: [MeasurementPoint]]?
        var asOf: String?
        struct Funds: Codable, Equatable {
            var currency: String
            var cash: Double
            var reserve: Double
        }
    }

    static func load(_ bytes: Data, allowedSource: String = "preview-only") throws -> Self {
        let packet = try JSONDecoder().decode(Snapshot.self, from: bytes)
        guard packet.schema == 1, packet.complete, packet.source == allowedSource,
            packet.zone == "Asia/Shanghai", packet.seq > 0
        else {
            throw ChaoXiError.sample("数据来源、版本或批次不完整。")
        }
        _ = try DayBoundary(iso: packet.day)
        func ids<T: Identifiable>(_ list: [T]) throws -> Set<String> where T.ID == String {
            let result = Set(list.map(\.id))
            guard result.count == list.count, !result.contains("") else {
                throw ChaoXiError.sample("同一集合中存在空标识或重复标识。")
            }
            return result
        }
        let business = packet.journal
        let org = packet.things
        let companies = try ids(business.stocks)
        _ = try ids(business.entries)
        _ = try ids(business.articles)
        _ = try ids(business.plans)
        let tasks = try ids(org.tasks)
        let projects = try ids(org.projects)
        let tags = try ids(org.tags)
        let areas = try ids(org.areas)
        func valid(_ key: String?, _ available: Set<String>) -> Bool {
            key.map(available.contains) ?? true
        }
        // Parent links may be valid in isolation yet form a cycle together.
        func acyclic(_ links: [(String, String?)]) -> Bool {
            var parents: [String: String] = [:]
            for (id, parent) in links { parents[id] = parent }
            var verified: Set<String> = []
            for (start, _) in links {
                var seen: Set<String> = []
                var current = start
                while let parent = parents[current], !verified.contains(current) {
                    guard seen.insert(current).inserted else { return false }
                    current = parent
                }
                verified.formUnion(seen)
            }
            return true
        }
        var headings: [String: Set<String>] = [:]
        for project in org.projects { headings[project.id] = try ids(project.headings ?? []) }
        guard acyclic(org.tasks.map { ($0.id, $0.parentId) }),
            acyclic(org.tags.map { ($0.id, $0.parentId) }),
            org.tasks.allSatisfy({ row in
                valid(row.parentId, tasks) && valid(row.projectId, projects) && valid(row.areaId, areas)
                    && valid(row.headingId, headings[row.projectId ?? ""] ?? [])
                    && ["todo", "done", "canceled"].contains(row.status)
                    && [row.startDate, row.deadline, row.completedDate, row.reminder].compactMap { $0 }.allSatisfy {
                        (-10_000_000_000_000...10_000_000_000_000).contains($0)
                    }
                    && row.parentId != row.id && Set(row.tags ?? []).isSubset(of: tags)
            }), org.tags.allSatisfy({ valid($0.parentId, tags) && $0.parentId != $0.id }),
            org.projects.allSatisfy({ valid($0.areaId, areas) })
        else {
            throw ChaoXiError.sample("有待办、项目或标签找不到关联对象。")
        }
        guard business.stocks.allSatisfy({ ["holding", "closed"].contains($0.status) }),
            business.entries.allSatisfy({ ["buy", "sell", "review", "thought"].contains($0.type ?? "") }),
            business.articles.allSatisfy({ $0.type == nil }),
            (business.entries + business.articles).allSatisfy({ valid($0.stockId, companies) }),
            business.plans.allSatisfy({ companies.contains($0.stockId) })
        else {
            throw ChaoXiError.sample("公司与投资记录关联不完整。")
        }
        return packet
    }
}
