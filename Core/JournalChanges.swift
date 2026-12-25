import Foundation

extension Workspace {
    mutating func saveCompany(_ company: Company) throws {
        var row = company
        row.name = try row.name.required("标的名称", limit: 80)
        row.code = try row.code.required("证券代码", limit: 40).uppercased()
        row.market = try row.market.required("市场", limit: 40)
        row.currency = row.currency.uppercased()
        guard !row.id.isEmpty, ["holding", "closed"].contains(row.status),
            row.currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        else { throw ChaoXiError.invalid("请检查币种和跟踪状态。") }
        let symbol = PublicMarket.symbol(row)
        let old = self.company(row.id)
        let sameIdentity = old?.code == row.code && old?.market == row.market && old?.currency == row.currency
        guard sameIdentity || !allCompanies.contains(where: {
                guard $0.id != row.id else { return false }
                if let symbol { return PublicMarket.symbol($0) == symbol }
                return $0.code.uppercased() == row.code && $0.market == row.market && $0.currency == row.currency
            })
        else {
            throw ChaoXiError.invalid("该市场已有相同代码。")
        }
        if let old, old.currency != row.currency || old.market != row.market || old.code != row.code {
            if allRecords.contains(where: { $0.stockId == row.id && $0.isTrade }) {
                throw ChaoXiError.invalid("已有成交，无法直接更换标的或币种。")
            }
            sample.feeds.market[row.id] = nil
        }
        row.createdAt = row.createdAt ?? ISO8601DateFormatter().string(from: Date())
        if row.status == "closed" {
            row.endedAt = row.endedAt ?? DayBoundary.iso(Date())
        } else {
            row.endedAt = nil
        }
        if let i = sample.journal.stocks.firstIndex(where: { $0.id == row.id }) {
            sample.journal.stocks[i] = row
        } else if let i = local.companies.firstIndex(where: { $0.id == row.id }) {
            local.companies[i] = row
        } else {
            local.companies.append(row)
            local.companyOrder.removeAll { $0 == row.id }
            local.companyOrder.insert(row.id, at: 0)
        }
    }
    fileprivate mutating func restoreVisibility(of expected: Company) throws {
        guard let row = company(expected.id), row.hidden == true, row == expected else {
            throw ChaoXiError.invalid("标的资料已变化，请重新选择。")
        }
        // A legacy hidden archive may already have a visible replacement with the same trades.
        let symbol = PublicMarket.symbol(row)
        guard !allCompanies.contains(where: { other in
            guard other.hidden != true else { return false }
            if let symbol, PublicMarket.symbol(other) == symbol { return true }
            return other.market == row.market && other.code.uppercased() == row.code.uppercased()
                && other.currency.uppercased() == row.currency.uppercased()
        }) else {
            throw ChaoXiError.invalid("列表中已有相同标的。请先核对资料，避免重复计算持仓。")
        }
        // Do not run saveCompany: it can normalize legacy fields and assign missing dates.
        if let index = local.companies.firstIndex(where: { $0.id == row.id }) {
            local.companies[index].hidden = nil
        } else if let index = sample.journal.stocks.firstIndex(where: { $0.id == row.id }) {
            sample.journal.stocks[index].hidden = nil
        }
    }
    func companyHasLinks(_ id: String) -> Bool {
        allRecords.contains { $0.stockId == id } || plan(id) != nil
            || local.metrics?.contains { $0.stockId == id } == true
            || local.recycle?.contains { $0.records.contains { $0.stockId == id } } == true
    }
    mutating func removeCompany(_ id: String) throws {
        guard company(id) != nil else { return }
        if local.link?.anchor?.journal.stocks.contains(where: { $0.id == id }) == true ||
            local.link?.sent?.journal.stocks.contains(where: { $0.id == id }) == true {
            throw ChaoXiError.invalid("已同步标的请在思源核对历史账务后删除，或在本机结束跟踪。")
        }
        guard !companyHasLinks(id) else {
            throw ChaoXiError.invalid("还有关联的记录、计划、指标或回收站内容，无法删除。可结束跟踪并保留历史。")
        }
        sample.journal.stocks.removeAll { $0.id == id }
        local.companies.removeAll { $0.id == id }
        sample.feeds.market[id] = nil
        local.companyOrder.removeAll { $0 == id }
        local.workInProgress?["edit-stock-" + id] = nil
    }
    func plan(_ stock: String) -> CompanyPlan? { sample.journal.plans.first { $0.stockId == stock } }
    mutating func savePlan(_ plan: CompanyPlan) throws {
        guard company(plan.stockId) != nil, !plan.id.isEmpty,
            !sample.journal.plans.contains(where: { $0.id == plan.id && $0.stockId != plan.stockId }),
            [plan.buyReason, plan.valuation, plan.positionLimit, plan.invalidation, plan.exit].allSatisfy({
                ($0?.count ?? 0) <= 12000
            })
        else { throw ChaoXiError.invalid("请核对投资计划的归属和长度。") }
        if let d = plan.reviewDate, !d.isEmpty, DayBoundary.stamp(d) == nil { throw ChaoXiError.invalid("复盘日期无效。") }
        sample.journal.plans.removeAll { $0.stockId == plan.stockId }
        sample.journal.plans.append(plan)
    }
    mutating func saveRecord(_ input: Record) throws {
        var row = input
        guard !row.id.isEmpty, row.stockId.map({ company($0) != nil }) != false else {
            throw ChaoXiError.invalid("关联的标的已不存在。")
        }
        if let t = row.type, !["buy", "sell", "review", "thought"].contains(t) {
            throw ChaoXiError.invalid("不支持的记录类型。")
        }
        guard DayBoundary.stamp(row.displayDate) != nil else { throw ChaoXiError.invalid("请核对日期。") }
        if row.isTrade {
            guard let id = row.stockId, let stock = company(id) else { throw ChaoXiError.invalid("请选择交易标的。") }
            row.layoAccount = try LedgerAccount.checked(row.layoAccount)
            row.layoFillID = row.layoFillID?.nonempty
            if (row.layoFillID?.count ?? 0) > 128 { throw ChaoXiError.invalid("成交编号过长。") }
            if allRecords.contains(where:{ other in
                other.id != row.id && other.sameExecution(as:row) &&
                    (other.layoAssistant == true || row.layoAssistant == true || (row.layoFillID != nil && other.layoFillID != nil))
            }) { throw ChaoXiError.invalid("账户内可能已有这笔成交，请核对成交编号。") }
            row.priceCurrency = row.priceCurrency ?? stock.currency
            if row.pendingFees && (stock.currency != "HKD" || row.connectChannel == nil) {
                throw ChaoXiError.invalid("普通交易请填写实际费用，没有费用可填 0。")
            }
            if row.fees == nil && !row.pendingFees { throw ChaoXiError.invalid("请填写交易费用。") }
            let amounts = try row.amounts(currency: stock.currency)
            if amounts.fee == nil && !row.isPending { throw ChaoXiError.invalid("费用折算需要成交日汇率或实际交割金额。") }
            // Keep untitled trades untitled. Record.headline derives the current side without copying company metadata.
        } else {
            if row.section == .articles {
                if let raw = row.url?.nonempty {
                    guard let u = URL(string: raw), ["https", "http"].contains(u.scheme?.lowercased() ?? ""),
                        u.host != nil, u.user == nil, u.password == nil
                    else { throw ChaoXiError.invalid("请输入有效的文章链接。") }
                }
                if row.title.trimmed.isEmpty {
                    row.title = row.url?.nonempty ?? String((row.body ?? "").prefix(36))
                }
                row.status = row.body?.nonempty == nil ? "link" : "full"
            }
            row.title = try row.title.required("标题")
            guard (row.body?.count ?? 0) <= (row.section == .articles ? 800000 : 40000) else {
                throw ChaoXiError.invalid("内容过长，请分篇保存。")
            }
        }
        row.updatedAt = ISO8601DateFormatter().string(from: Date())
        var copy = self
        let before = record(key: row.key)
        if row.isTrade || before?.isTrade == true { copy.captureOpeningBalance() }
        if let i = copy.local.records.firstIndex(where: { $0.key == row.key }) {
            copy.local.records[i] = row
        } else if row.type == nil, let i = copy.sample.journal.articles.firstIndex(where: { $0.id == row.id }) {
            copy.sample.journal.articles[i] = row
        } else if row.type != nil, let i = copy.sample.journal.entries.firstIndex(where: { $0.id == row.id }) {
            copy.sample.journal.entries[i] = row
        } else {
            copy.local.records.insert(row, at: 0)
        }
        if row.isTrade || before?.isTrade == true {
            for owner in Set([row.stockId, before?.stockId].compactMap({ $0 })) { _ = try copy.position(owner) }
        }
        self = copy
    }
    mutating func removeRecord(_ key: String) throws {
        guard let row = record(key: key) else { return }
        var copy = self
        if row.isTrade { copy.captureOpeningBalance() }
        copy.local.records.removeAll { $0.key == key }
        if row.type == nil {
            copy.sample.journal.articles.removeAll { $0.key == key }
        } else {
            copy.sample.journal.entries.removeAll { $0.key == key }
        }
        if row.isTrade, let id = row.stockId {
            _ = try copy.position(id)
        }
        copy.local.recycle = [TrashBatch(tasks: [], records: [row])] + (copy.local.recycle ?? [])
        self = copy
    }

    mutating func setFunds(cash: Double, reserve: Double) throws {
        guard cash.isFinite, reserve.isFinite, reserve >= 0, abs(cash) <= 9e15, reserve <= 9e15 else {
            throw ChaoXiError.invalid("请核对现金和预留金额。")
        }
        sample.feeds.funds = .init(currency: "CNY", cash: cash, reserve: reserve)
        local.cashBaseline = makeBaseline(cash)
    }
    mutating func addFlow(_ movement: CashFlow) throws {
        guard try LedgerAccount.checked(movement.account) == movement.account,
            movement.amount.isFinite, movement.amount != 0, abs(movement.amount) < 9e15,
            DayBoundary.stamp(movement.date) != nil,
            !(local.fundsLog ?? []).contains(where: { $0.id == movement.id })
        else { throw ChaoXiError.invalid("请核对流水金额和日期。") }
        if sample.feeds.funds == nil { sample.feeds.funds = .init(currency: "CNY", cash: 0, reserve: 0) }
        captureOpeningBalance()
        local.fundsLog = [movement] + (local.fundsLog ?? [])
    }
    mutating func updateRates(_ values: [String: Double], date: String) throws {
        guard DayBoundary.stamp(date) != nil,
            values.allSatisfy({ key, value in
                key.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil && value > 0 && value <= 1000
                    && (key != "CNY" || value == 1)
            })
        else { throw ChaoXiError.invalid("汇率或日期无效。") }
        sample.feeds.rates = values
        local.optionsValue.rateDate = date
    }
}

extension AppStore {
    var canManageHiddenCompanies: Bool {
        path.last == .tracking && (!prefs.useBiometrics || accessGranted)
    }

    func hiddenCompanies(matching query: String) -> [Company] {
        guard canManageHiddenCompanies else { return [] }
        let term = query.trimmed
        return workspace.allCompanies.filter {
            $0.hidden == true && (term.isEmpty || ($0.name + $0.code).localizedCaseInsensitiveContains(term))
        }
    }

    func restoreHiddenCompany(_ company: Company) {
        guard canManageHiddenCompanies, editor == nil else { return }
        if perform("已恢复显示", { try $0.restoreVisibility(of: company) }) { repairRoutes() }
    }
}

extension Company {
    var visibleName: String? { hidden == true ? nil : name }

    static let marketOptions = ["A股", "港股", "美股", "ETF", "其他"]

    mutating func selectMarket(_ next: String, preserveCurrency: Bool) {
        guard next != market, Self.marketOptions.contains(next) else { return }
        let defaults = ["A股": "CNY", "港股": "HKD", "美股": "USD"]
        // ETF and custom markets can be denominated in several currencies.
        if !preserveCurrency, let code = defaults[next] { currency = code }
        market = next
    }
}

extension Record {
    var journalEditTitle: String { isTrade && isPending ? "编辑并补交割" : "编辑" }

    static func new(_ section: JournalSection, company: String?, date: Date = Date()) -> Record {
        let type: String?
        switch section {
        case .trades: type = "buy"
        case .reviews: type = "review"
        case .ideas: type = "thought"
        default: type = nil
        }
        let day = DayBoundary.iso(date)
        return Record(
            id: UUID().uuidString, stockId: company, type: type, title: "", body: "", date: type == nil ? nil : day,
            createdAt: ISO8601DateFormatter().string(from: date), publishedAt: type == nil ? day : nil)
    }
}
