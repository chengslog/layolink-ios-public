import SwiftUI

struct ReaderView: View {
    @Environment(AppStore.self) private var app
    let recordKey: String
    @State private var confirm = false
    @State private var positions: [String: Int] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var direction = 1
    @Environment(\.cxPageMargin) private var pageMargin
    var key: String { app.activeRecord ?? recordKey }
    var keys: [String] {
        app.visibleReaderKeys(current: key)
    }
    var body: some View {
        if let entry = app.workspace.record(key: key) {
            let pages = keys
            let position = pages.firstIndex(of: key) ?? 0
            let title = entry.section.rawValue + "详情"
            ZStack {
                ArticleBody(
                    row: entry, page: position + 1, pageCount: pages.count,
                    showDelete: {
                        confirm = true
                        app.activePanel = true
                    }, initial: positions[key], remember: { id, p in positions[id] = p }
                )
                .id(key)
                .transition(
                    reduced
                        ? .opacity
                        : .asymmetric(
                            insertion: .move(edge: direction > 0 ? .trailing : .leading), removal: .opacity))
                .accessibilityHidden(confirm)
                .contentShape(Rectangle()).swipePage(
                    !confirm && app.editor == nil && app.path.last == .record(recordKey)
                ) { step in turn(step) }
                if confirm {
                    Floating("删除这条" + entry.section.rawValue, icon: "trash13", dismiss: close) {
                        Text(app.visibleHeadline(entry)).cx(15).lineLimit(3).padding(.vertical, 12)
                        if entry.isTrade { Text("删除后会重新计算持仓和现金。").cx(13).foregroundStyle(Color.muted) }
                    } footer: {
                        HStack(spacing: 8) {
                            PanelButton("取消", primary: false, action: close)
                            PanelButton("删除", danger: true) {
                                if app.perform(
                                    "记录已移入最近删除",
                                    { w in
                                        try w.removeRecord(entry.key)
                                        w.local.workInProgress?["entry-" + entry.key] = nil
                                    })
                                {
                                    close()
                                    app.back()
                                }
                            }.cxID("reader.remove")
                        }
                    }
                }
            }.onChange(of: app.closeRequest) { _, _ in if confirm { close() } }
            .secondaryNavigation(title) {
                // A page counter between the two actions pushed the system title
                // off center and hid it at 320pt with larger text.
                if pages.count > 1 {
                    Button { turn(-1) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(position == 0)
                    .accessibilityLabel("上一篇")
                    .cxID("reader.previous")
                    Button { turn(1) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(position + 1 >= pages.count)
                    .accessibilityLabel("下一篇")
                    .cxID("reader.next")
                }
            }
            .toolbar {
                // At 320pt the automatic 20pt AX headline moves to the leading
                // edge beside Back. Keep the two standard paging actions intact.
                if pages.count > 1 && pageMargin < PageSpacing.standardMargin {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.headline).dynamicTypeSize(...DynamicTypeSize.large)
                            .foregroundStyle(Color.ink).lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        } else {
            NoRows(title: "这条记录已被移除", icon: "journal").pageMessage
                .frame(maxHeight: .infinity).onAppear { app.repairRoutes() }
        }
    }
    private func close() {
        confirm = false
        app.activePanel = false
    }
    private func turn(_ step: Int) {
        let pages = keys
        guard let position = pages.firstIndex(of: key) else { return }
        let next = position + step
        guard pages.indices.contains(next) else { return }
        direction = step
        withAnimation(reduced ? LayoMotion.reducedFade : LayoMotion.containerLayout) { app.activeRecord = pages[next] }
    }
}

private struct ArticleBody: View {
    @Environment(AppStore.self) var app
    let row: Record
    let page: Int
    let pageCount: Int
    var showDelete: () -> Void
    var initial: Int?
    var remember: (String, Int) -> Void
    @State private var anchor: Int?
    @State private var parsedSource: String?
    @State private var parsedBlocks = [JournalBlock]()
    var stock: Company? { row.stockId.flatMap { app.workspace.company($0) } }
    var body: some View {
        let masked = row.hasPrivateFigures && app.isLocked
        let source = masked ? nil : row.body
        let chunks = parsedSource == source ? parsedBlocks : []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text([stock?.visibleName, row.section.rawValue, row.displayDate].compactMap { $0 }.joined(separator: "   ·   "))
                            .cx(12).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text("\(page) / \(pageCount)")
                            .cx(12.5, .medium, capped: true).foregroundStyle(Color.inkSecondary)
                            .monospacedDigit().fixedSize()
                            .accessibilityLabel("第 \(page) 篇，共 \(pageCount) 篇")
                            .cxID("reader.position")
                    }.frame(minHeight: 19)
                    Text(app.visibleHeadline(row)).cx(19, .bold).lineSpacing(3).padding(.top, 5).frame(minHeight: 32)
                        .textSelection(.enabled)
                    if !masked, let note = row.note?.nonempty, note != row.body?.nonempty {
                        let notes = JournalBlock.parse(note)
                        ForEach(notes.indices, id: \.self) { i in
                            JournalReading(
                                block: notes[i],
                                articleID: row.section == .articles ? row.id : nil,
                                size: 14
                            ).padding(.top, 6)
                        }
                    }
                    HStack(spacing: 15) {
                        Button {
                            app.editor = .entry(row.key)
                        } label: {
                            HStack(spacing: 5) {
                                Mark("pencil22", 14, .action)
                                Text(row.journalEditTitle).cx(13, .medium).foregroundStyle(Color.action)
                            }.hitArea()
                        }.disabled(masked && row.isReportReview).cxID("reader.edit")
                        Spacer(minLength: 0)
                        Button(action: showDelete) {
                            HStack(spacing: 5) {
                                Mark("trash13", 14, .danger)
                                Text("删除").cx(13, .medium).foregroundStyle(Color.danger)
                            }.hitArea()
                        }.cxID("reader.delete")
                    }.frame(minHeight: 44).thinLine()
                    if row.section == .articles { articleMeta }
                    if masked {
                        HStack(spacing: 10) {
                            Mark("lock", 16, .muted)
                            Text(row.isReportReview ? "报告内容已隐藏" : "交易金额已隐藏").cx(13, .medium).foregroundStyle(Color.muted)
                            Spacer(minLength: 4)
                            Button {
                                app.revealFigures()
                            } label: {
                                Text(row.isReportReview ? "临时显示" : "显示交易金额").cx(13, .semibold).foregroundStyle(Color.action)
                                    .padding(.horizontal, 12).frame(minHeight: 34)
                                    .background(Color.surfaceTint, in: Capsule())
                            }.cxID("reader.reveal")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(
                            Color.surfaceSoft,
                            in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                                .stroke(Color.hair, lineWidth: 0.7)
                        }
                        .padding(.top, 10)
                    }
                    if row.isTrade { tradeMeta(masked: masked) }
                }.padding(.bottom, 12).id(-1)
                ForEach(chunks.indices, id: \.self) { index in
                    JournalReading(block: chunks[index], articleID: row.section == .articles ? row.id : nil)
                        .contextMenu {
                            if !masked && !app.chatRequiresUnlock {
                                Button("引用此段问助手") {
                                    let text: String
                                    switch chunks[index] {
                                    case .paragraph(let s), .heading(let s), .code(let s): text = s
                                    case .table(let rows,_): text = rows.map { $0.joined(separator:" · ") }.joined(separator:"\n")
                                    case .picture(let caption,_): text = caption
                                    }
                                    guard app.studio.material.isEmpty else {
                                        app.notice("请先移除助手中的旧材料")
                                        return
                                    }
                                    app.studio.consumed = nil
                                    app.studio.material = String(text.prefix(12000))
                                    app.studio.source = row.url ?? ""
                                    app.assistantOpen = true
                                    app.voicePhase = .typing
                                }
                            }
                        }
                        .padding(.top, index == 0 ? 3 : 0).padding(.bottom, index == chunks.count - 1 ? 3 : 16).id(
                            index)
                }
            }.scrollTargetLayout().padding(16).plate(CXRadius.card)
                .pageMargins().padding(.top, PageSpacing.detailCard).scrollTail(22)
        }.scrollPosition(id: $anchor, anchor: .top)
            .softScrollEdge(bottomSoft: true)
            .task(id: source) {
                guard source != parsedSource else { return }
                let blocks = await Task.detached(priority: .userInitiated) {
                    JournalBlock.parse(source ?? "")
                }.value
                guard !Task.isCancelled else { return }
                parsedSource = source
                parsedBlocks = blocks
                if let initial, initial >= 0, initial < blocks.count { anchor = initial }
            }
            .onChange(of: anchor) { _, value in if let value { remember(row.key, value) } }
            .accessibilityElement(children: .contain).cxID("reader." + row.key)
    }
    @ViewBuilder private var articleMeta: some View {
        let details = [row.source?.nonempty, row.author?.nonempty].compactMap { $0 }.joined(separator: " · ")
        if !details.isEmpty { Text(details).cx(14, .medium).foregroundStyle(Color.deep).padding(.top, 10) }
        Text("收藏于 " + String(row.createdAt.prefix(10))).cx(12).foregroundStyle(Color.muted).padding(.vertical, 9)
        if let raw = row.url?.nonempty, let url = URL(string: raw),
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.user == nil,
            url.password == nil, url.host != nil
        {
            Link(destination: url) {
                HStack(spacing: 10) {
                    Mark("bookmark", 15, .action)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.body?.nonempty == nil ? "仅收藏链接，打开原文" : "查看原文")
                            .cx(14, .semibold).foregroundStyle(Color.action)
                        if let host = url.host {
                            Text(host).cx(11).foregroundStyle(Color.muted).lineLimit(1)
                        }
                    }.flexStart()
                    Mark("ArrowUpRight", 15, .action)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.surfaceTint, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
            }.padding(.bottom, 6)
        }
    }
    private func tradeMeta(masked: Bool) -> some View {
        let currency = stock?.currency ?? row.priceCurrency ?? "CNY"
        let unit = stock?.isETF == true ? " 份" : " 股"
        let amounts = try? row.amounts(currency: currency)
        let isBuy = row.type == "buy"
        return VStack(spacing: 0) {
            if !masked {
                if let stock { item("市场与代码", stock.market + " " + stock.code) }
                item("账户", row.tradingAccount)
                item("成交编号", row.layoFillID?.nonempty ?? "未填写")
                if let data = app.workspace.local.receipts?[app.workspace.local.receiptKeys?[row.id] ?? row.id], let image = UIImage(data:data) {
                    Image(uiImage:image).resizable().scaledToFit().accessibilityLabel("本机成交凭证")
                }
                VStack(alignment: .leading, spacing: 8) {
                    let direction = StatusTag(
                        text: row.direction,
                        tint: isBuy ? .rise : .fall,
                        background: isBuy ? .surfaceRise : .surfaceFall,
                        icon: isBuy ? "buyArrow" : "sellArrow")
                    let channel = Text(row.channelName).cx(12).foregroundStyle(Color.muted)
                    let settlement = StatusTag(
                        text: row.isPending ? "待补交割" : "已确认",
                        tint: row.isPending ? .warn : .success,
                        background: row.isPending ? .surfaceWarn : .surfaceSuccess)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            direction.fixedSize()
                            channel.fixedSize()
                            Spacer(minLength: 4)
                            settlement.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { direction; Spacer(minLength: 4); settlement }
                            channel.fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    CurrencyText(Figures.cash(amounts?.gross, currency), size: 26, weight: .light)
                        .foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    Text(Figures.units(row.quantity) + unit + " × " + Figures.unitPrice(row.price, currency, etf: stock?.isETF == true))
                        .cx(13).monospacedDigit().foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .flexStart().padding(.top, 12).padding(.bottom, 10).thinLine()
            }
            item("方向", row.direction + " · " + row.channelName)
            item("数量", app.figure(Figures.units(row.quantity) + unit))
            item("单价", app.figure(Figures.unitPrice(row.price, currency, etf: stock?.isETF == true)))
            item("成交金额", app.figure(Figures.cash(amounts?.gross, currency)))
            item("费用", row.pendingFees ? "待补" : app.figure(Figures.cash(row.fees, row.feesCurrency ?? currency)))
            if currency != "CNY" {
                item("汇率", app.figure(amounts?.rate.map { Figures.digits($0, 6) } ?? "待补"))
                item("折算成交金额", app.figure(Figures.cash(amounts?.grossCNY)))
            }
            item(row.type == "buy" ? "实际支出" : "实际收入", app.figure(Figures.cash(amounts?.netCNY)), emphasis: true)
            if let date = row.settlementDate { item("交收日", date) }
            item("结算", row.isPending ? "待补交割" : "已确认")
        }
    }
    private func item(_ name: String, _ value: String, emphasis: Bool = false) -> some View {
        HStack {
            Text(name).cx(13, emphasis ? .semibold : .regular).foregroundStyle(emphasis ? Color.deep : Color.muted)
            Spacer()
            CurrencyText(value, size: emphasis ? 15 : 14, weight: emphasis ? .semibold : .medium)
                .foregroundStyle(Color.ink)
        }
        .frame(minHeight: 40).thinLine()
    }
}
