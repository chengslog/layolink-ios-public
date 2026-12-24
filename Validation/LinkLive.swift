import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct Live {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath: args[1], isDirectory: true)
        let action = args[2]
        let token = try String(contentsOf: dir.appendingPathComponent("phone"), encoding: .utf8)
        let port = try String(contentsOf: dir.appendingPathComponent("port"), encoding: .utf8)
        guard let n = Int(port), (1...65535).contains(n) else { fatalError() }
        let disk = LocalArchive(file: dir.appendingPathComponent("private.json"))
        let app = try AppStore(sample: .empty(at: Date()), archive: disk, now: Date())
        var pulls = 0, pushes = 0
        let firstActions = ["wait", "new", "seed", "lostSeed", "race", "two", "tagOnly", "rich"]
        let reference = dir.appendingPathComponent("backup-before-sync")
        if action == "wait" && app.workspace.local.link == nil {
            app.update { $0.local.tasks.append(TodoItem(id: "before-reset", title: "切换前的本机资料", status: "todo", order: 1)) }
            var blank = app.workspace
            try blank.resetToEmpty(now: Date())
            try app.replaceData(blank, backUp: true)
            precondition(app.workspace.allTasks.isEmpty && app.disk.hasBackup && app.pairingBlocker == nil)
            precondition(app.alreadyBlankWithBackup)
            try Data(contentsOf: disk.fallback.file).write(to: reference)
        }
        let api = LinkAPI { method, data in
            if method == "push" || method == "pull" {
                precondition(app.homeSyncStatus() == .syncing)
            }
            if method == "pull" { pulls += 1 }
            if method == "watch" && action == "wake" {
                try Data().write(to: dir.appendingPathComponent("watching"))
            }
            if method == "push", ["lose", "multiple"].contains(action) {
                let request = try LinkAPI.object(data)
                precondition(request["tradeRev"] as? Int == app.workspace.local.link?.rev)
            }
            if action == "offline" { throw URLError(.notConnectedToInternet) }
            if method == "push" {
                pushes += 1
                if action == "race", pushes == 1 {
                    let marker = dir.appendingPathComponent("seed-ready")
                    try Data().write(to: marker)
                    for _ in 0..<500 where FileManager.default.fileExists(atPath: marker.path) {
                        try await Task.sleep(nanoseconds: 20_000_000)
                    }
                    precondition(!FileManager.default.fileExists(atPath: marker.path))
                }
            }
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(n)/v1/\(method)")!)
            req.httpMethod = "POST"
            req.httpBody = data
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (payload, response) = try await URLSession.shared.data(for: req)
            if method == "push" && action == "lostSeed" {
                precondition(app.workspace.local.link?.pending == data)
                app.update { $0.local.tasks.append(TodoItem(id: "later", title: "发送中编辑", status: "todo", order: 7)) }
                throw URLError(.networkConnectionLost)
            }
            if method == "push" && action == "lose" {
                app.update { $0.local.tasks.append(TodoItem(id: "later", title: "发送中编辑", status: "todo", order: 7)) }
                throw URLError(.networkConnectionLost)
            }
            return HTTPResult(data: payload, status: (response as! HTTPURLResponse).statusCode)
        }
        if app.workspace.local.link == nil {
            var state = try await api.connect("test")
            if firstActions.contains(action) {
                precondition(state.waitingForFirst && state.connectionSummary.contains("NAS 暂无资料"))
            }
            try LinkAPI.checkPairing(state, previous: nil, profile: nil)
            state.enabled = true
            app.update { w in
                w.local.link = state
                if !firstActions.contains(action) && action != "confirmFirst" {
                    w.local.tasks.append(TodoItem(id: "phone", title: "手机原有", status: "todo", order: 1))
                }
            }
        }
        app.update { w in
            switch action {
            case "new", "seed", "race", "lostSeed", "two", "confirmFirst":
                var item = TodoItem(id: "mobile", title: "手机先建", status: "todo", order: 1)
                item.startDate = try DayBoundary(iso: "2026-12-23").start
                item.reminder = item.startDate
                w.local.tasks.append(item)
                if action == "two" {
                    w.local.tasks.append(TodoItem(id: "mobile2", title: "第二条手机资料", status: "todo", order: 2))
                }
                w.sample.feeds.funds = .init(currency: "CNY", cash: 1200, reserve: 1)
            case "rich":
                w.local.areas = [GroupItem(id: "mobileArea", name: "手机区域", order: 1)]
                w.local.projects = [GroupItem(id: "mobileProject", name: "手机项目", order: 1, areaId: "mobileArea")]
                w.local.tags = [GroupItem(id: "mobileTag", name: "手机标签", order: 1)]
                w.local.tasks = [TodoItem(id: "mobile", title: "手机待办", status: "todo", projectId: "mobileProject",
                                           tags: ["mobileTag"], order: 1)]
                try w.saveCompany(Company(id: "mobileStock", name: "手机标的", code: "000002", market: "A股", currency: "CNY",
                                          status: "holding", createdAt: "2026-01-02T00:00:00Z"))
                try w.savePlan(CompanyPlan(id: "mobilePlan", stockId: "mobileStock", buyReason: "投资逻辑"))
                try w.saveRecord(Record(id: "mobileEntry", stockId: "mobileStock", type: "buy", title: "一笔虚构交易",
                    date: "2026-01-02", createdAt: "2026-01-02T00:00:00Z", price: 10, quantity: 100, fees: 1, priceCurrency: "CNY"))
                try w.saveRecord(Record(id: "mobileArticle", stockId: "mobileStock", title: "手机文章", body: "投资正文",
                                         createdAt: "2026-01-02T00:00:00Z"))
            case "tagOnly":
                w.local.tags = [GroupItem(id: "mobileTag", name: "只有手机标签", order: 1)]
            case "complete":
                let item = w.allTasks.first { $0.repeatRule != nil && !$0.done }!
                w.toggle(item.id, now: Date())
            case "lose":
                try w.saveRecord(Record(id: "trade", stockId: "stock", type: "buy", title: "虚构", date: "2026-01-01",
                    createdAt: "2026-01-01T00:00:00Z", price: 10, quantity: 100, fees: 1, priceCurrency: "CNY"))
            case "delete": w.eraseTasks(["later"])
            case "partial":
                for id in ["phone", "daily"] {
                    var row = w.task(id)!
                    row.title = "本机-" + id
                    w.put(row)
                }
                w.local.tasks.append(TodoItem(id: "free", title: "不相关", status: "todo", order: 5))
            case "fields":
                var row = w.task("phone")!
                row.notes = "来自手机"
                w.put(row)
            case "review", "multiple":
                try w.saveRecord(Record(id: action, stockId: "stock", type: "buy", title: "待核对", date: "2026-01-01",
                    createdAt: "2026-01-01T00:00:01Z", price: 10, quantity: 100, fees: 1, priceCurrency: "CNY"))
            case "offline", "conflict":
                var item = w.task("phone")!
                item.title = action
                w.put(item)
            default: break
            }
        }
        if action == "undo" {
            let previous = app.workspace.task("phone")!
            app.perform("修改") { w in
                var row = previous
                row.title = "撤销前"
                w.put(row)
            }
            app.restoreLast()
            precondition(app.workspace.task("phone") == previous)
        }
        if ["watch", "legacy", "wake"].contains(action) {
            let prior = app.workspace.local.link!
            do {
                let head = try await api.watch(prior)
                precondition(action != "legacy" && head > prior.rev && app.workspace.local.link == prior)
            } catch LinkExtensionError.legacy { precondition(action == "legacy") }
        }
        if ["partial", "one", "second", "review", "multiple"].contains(action) {
            do { try await app.runLink(api); fatalError("accepted unresolved data") }
            catch { precondition(!app.linkConflicts.isEmpty && app.workspace.local.link?.unresolved == true) }
            if action == "partial" || action == "one" {
                precondition(app.linkConflicts.count == 2)
                precondition(app.workspace.task("free") != nil && app.workspace.task("fromPC") != nil)
                precondition(app.workspace.task("phone")?.title == "本机-phone")
                if action == "one" {
                    do { try await app.runLink(api, answers: ["待办|daily": .remote]); fatalError("still pending") }
                    catch { precondition(app.linkConflicts.map(\.id) == ["待办|phone"]) }
                }
            } else if action == "second" {
                precondition(app.linkConflicts.map(\.id) == ["待办|phone"])
                try await app.runLink(api, answers: ["待办|phone": .local])
            } else {
                precondition(app.linkConflicts.count == 1 && app.linkConflicts[0].containsTrade)
                let result: Reconcile.Choice = action == "review" ? .remote : .local
                try await app.runLink(api, answers: [app.linkConflicts[0].id: result])
            }
            precondition(app.workspace.local.link!.dirty == !app.linkConflicts.isEmpty)
            try await app.readProgress(api, confirm: true)
            let report = app.linkProgress!
            let verified = report.devices.first(where: { $0.id == "phone" })!.verified
            precondition((verified == report.rev) == app.linkConflicts.isEmpty)
            try disk.verify(app.workspace.local)
            try JSONEncoder().encode(app.workspace.mobileSnapshot()).write(to: dir.appendingPathComponent("result"))
            print("PASS review", action, "pending", app.linkConflicts.count)
            return
        }
        do {
            try await app.runLink(api)
            precondition(!["offline", "lose", "lostSeed", "conflict", "confirmFirst", "revoked"].contains(action))
        } catch {
            app.reportLink("测试失败回执", issue: true)
            precondition(app.homeSyncStatus() == (app.linkConflicts.isEmpty ? .problem : .conflict))
            switch action {
            case "lostSeed":
                precondition(app.workspace.local.link?.waitingForFirst == true && app.workspace.local.link?.pending != nil)
                precondition(app.workspace.task("later") != nil)
            case "confirmFirst":
                precondition(app.linkConflicts.count == 1 && pushes == 0)
                precondition(app.workspace.task("mobile")?.title == "手机先建")
                try await app.runLink(api, answers: [app.linkConflicts[0].id: .local])
                precondition(app.workspace.task("daily") != nil && app.workspace.task("mobile")?.title == "手机先建")
            case "lose": precondition(app.workspace.local.link?.pending != nil)
            case "offline": precondition(app.workspace.task("phone")?.title == "offline")
            case "conflict":
                precondition(app.linkConflicts.count == 1)
                try await app.runLink(api, answers: [app.linkConflicts[0].id: .remote])
            case "revoked": precondition(error.localizedDescription.contains("授权"))
            default: throw error
            }
        }
        if action == "wait" {
            let paired = app.workspace.local.link!
            precondition(paired.enabled && paired.waitingForFirst && !paired.dirty && paired.pending == nil && pushes == 0)
            precondition(app.homeSyncStatus() == .waiting)
            precondition(app.linkMessage.contains("等待第一条资料"))
        }
        if let last = app.workspace.local.link?.success, !app.linkIssue {
            precondition(app.homeSyncStatus() == .synced(last))
        }
        if ["new", "seed", "race", "two", "resend"].contains(action) {
            precondition(app.workspace.task("mobile")?.reminder != nil && app.workspace.materialized().feeds.funds?.cash == 1200)
            precondition(app.workspace.local.link?.success != nil && app.workspace.local.link?.pending == nil)
        }
        if FileManager.default.fileExists(atPath: reference.path) {
            let saved = try Data(contentsOf: disk.fallback.file)
            let expected = try Data(contentsOf: reference)
            let previous = try disk.fallback.open(sample: .empty(at: Date()), day: app.day)
            precondition(saved == expected && previous.task("before-reset") != nil && app.workspace.task("before-reset") == nil)
        }
        if action == "readback" {
            let saved = try Data(contentsOf: disk.file)
            var mismatch = app.workspace.local
            mismatch.link?.rev += 1
            try disk.save(mismatch)
            do { try await app.readProgress(api, confirm: true); fatalError("bad disk accepted") }
            catch { precondition(app.linkProgress == nil) }
            try saved.write(to: disk.file, options: .atomic)
        }
        if ["watch", "legacy", "receipt", "wake"].contains(action) {
            do {
                try await app.readProgress(api, confirm: true)
                precondition(action != "legacy" && app.linkProgress?.rev == app.workspace.local.link?.verified)
            } catch LinkExtensionError.legacy { precondition(action == "legacy") }
        }
        let reopened = try disk.open(sample: .empty(at: Date()), day: app.day)
        precondition(reopened.mobileSnapshot().things == app.workspace.mobileSnapshot().things)
        precondition(reopened.mobileSnapshot().journal == app.workspace.mobileSnapshot().journal)
        if action == "pages" { precondition(pulls >= 3) }
        try JSONEncoder().encode(app.workspace.mobileSnapshot()).write(to: dir.appendingPathComponent("result"))
        print("PASS Swift", action, "pulls", pulls)
    }
}
