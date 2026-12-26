import SwiftUI
import UniformTypeIdentifiers

struct StudiesView: View {
    @Environment(AppStore.self) var app
    @State private var choice: String?
    @State private var showList = false
    @State private var remove = false
    @State private var output: LocalDocument?
    @State private var saveAs = false
    var all: [Study] {
        let saved = app.workspace.local.metrics ?? []
        return saved
            + app.workspace.valuations.filter {
                $0.id.hasPrefix("valuation:") && !Set(saved.map(\.id)).contains($0.id)
            }
    }
    var selected: Study? { all.first { $0.id == choice } ?? all.first }
    var body: some View {
        let data = all
        SettingsShell("投资工具") {
            Button("自定义观测指标") {
                app.metricTemplate = nil
                app.editor = .study(nil)
            }.buttonStyle(CapsuleActionStyle()).cxID("study.compose")
            if let row = selected {
                OptionGroup("观测指标") {
                    Menu {
                        ForEach(data) { study in
                            Button(name(study)) {
                                choice = study.id
                                showList = false
                            }
                        }
                    } label: {
                        SettingRow("chart", .optionViolet, name(row), row.category + " · \(row.values.count) 条观测") {
                            Mark("ChevronDown", 14, .sky)
                        }
                    }.cxID("tools.choose")
                }
                if let note = row.notes?.nonempty {
                    Text(note).cx(14).lineSpacing(4).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true).flexStart()
                }
                StudyPlot(study: row).id(row.id)
                OptionGroup {
                    SettingLink(
                        "plus", .optionBlue, row.fromDesktop ? "复制到本机编辑" : "补充数据",
                        row.fromDesktop ? "保留电脑指标，单独添加手机观测" : "手动记录，或从 CSV 和 JSON 导入"
                    ) {
                        app.editor = .study(row.id)
                    }.thinLine()
                    SettingLink("date", .optionViolet, "框选与排除", period(row)) { app.editor = .dates(row.id) }
                        .thinLine()
                    SettingLink("rows22", .optionSlate, "观测明细", showList ? "点击收起" : "查看原始值，按日期排除与恢复") {
                        showList.toggle()
                    }
                    if showList { details(row) }
                    SettingLink("share19", .optionBlue, "导出 CSV") {
                        let csv =
                            "date,value\n"
                            + row.ordered.map { $0.date + "," + String($0.value) }.joined(separator: "\n")
                        output = LocalDocument(Data(csv.utf8))
                        saveAs = true
                    }.thinLine(true)
                }
                if let source = row.source?.nonempty { Footnote("来源 · " + source) }
                if !row.fromDesktop && (app.workspace.local.metrics ?? []).contains(where: { $0.id == row.id }) {
                    PanelButton("移除本机指标", primary: false, danger: true) { remove = true }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Mark("chart", 24, .sky)
                        .frame(width: 52, height: 52)
                        .background(
                            LinearGradient(
                                colors: [Color.surfaceTint, Color.sky.opacity(0.18)],
                                startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Circle())
                        .overlay { Circle().stroke(Color.borderHighlight, lineWidth: 1) }
                    Text("添加第一组观测").cx(18, .semibold)
                    Text("可自定义观测指标，或在下方选择模板。录入后可查看走势、历史分位和区间对比。")
                        .cx(14).lineSpacing(3).foregroundStyle(Color.muted)
                }.padding(18).plate()
            }
            OptionGroup("模板库") {
                ForEach(Study.templates.indices, id: \.self) { n in
                    let template = Study.templates[n]
                    if n > 0 { Rectangle().fill(Color.hair).frame(height: 0.5) }
                    Menu {
                        ForEach(template.1, id: \.self) { title in
                            Button(title) {
                                var form = MetricForm(existing: nil, date: app.now)
                                form.choose(template.0, title)
                                app.metricTemplate = form
                                app.editor = .study(nil)
                            }
                        }
                    } label: {
                        SettingRow(
                            "tool", n % 2 == 0 ? .optionBlue : .optionViolet, template.0,
                            template.1.prefix(3).joined(separator: "、")
                        ) {
                            Mark("ChevronDown", 13, .fog)
                        }
                    }
                }
            }
        }.onChange(of: app.workspace.local.metrics?.map(\.id)) { old, new in
            if let created = new?.last, old?.contains(created) != true { choice = created }
        }
        .alert("移除当前指标与全部观测？", isPresented: $remove) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                if let row = selected {
                    app.perform("已移除指标") { w in w.local.metrics?.removeAll { $0.id == row.id } }
                    choice = nil
                }
            }
        }.fileExporter(
            isPresented: $saveAs, document: output, contentType: .commaSeparatedText, defaultFilename: "叠应-观测记录"
        ) { result in
            if case .failure(let error) = result { app.message = error.localizedDescription }
            output = nil
        }
    }
    func name(_ row: Study) -> String {
        guard let id = row.stockId, let stock = app.workspace.company(id), let name = stock.visibleName else {
            return row.name
        }
        return name + " " + stock.code + " · " + row.name
    }
    func period(_ row: Study) -> String {
        (row.rangeStart ?? "起始") + " 至 " + (row.rangeEnd ?? "最新") + " · 已排除 \(row.excluded.count) 条"
    }
    @ViewBuilder func details(_ study: Study) -> some View {
        let rows = study.ordered.reversed()
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { item in
                    let skip = study.excluded.contains(item.date)
                    HStack(spacing: 8) {
                        Text(item.date).cx(13).monospacedDigit().foregroundStyle(Color.muted)
                        Spacer(minLength: 4)
                        if skip {
                            StatusTag(text: "已排除", tint: .muted, background: .surfaceControl)
                        }
                        Text(Figures.digits(item.value, 3) + study.unit).cx(13, .medium).monospacedDigit()
                            .strikethrough(skip).foregroundStyle(skip ? Color.fog : Color.ink)
                            .lineLimit(1).minimumScaleFactor(0.65)
                        Button(skip ? "恢复" : "排除") {
                            var copy = study
                            if skip { copy.excluded.remove(item.date) } else { copy.excluded.insert(item.date) }
                            app.perform(skip ? "已恢复观测" : "已排除观测") { try $0.saveStudy(copy) }
                        }.cx(12, .medium).hitArea(40).foregroundStyle(Color.action)
                        if !study.fromDesktop {
                            IconTap("trash13", "删除观测", size: 16, color: .danger, width: 38) {
                                var copy = study
                                copy.removeValue(item.date)
                                app.perform("已移除观测") { try $0.saveStudy(copy) }
                            }
                        }
                    }.opacity(skip ? 0.72 : 1).frame(minHeight: 46).thinLine(true)
                }
            }
        }.frame(height: min(380, CGFloat(rows.count) * 47))
    }
}

struct StudyPlot: View {
    @Environment(AppStore.self) var app
    @Environment(\.dynamicTypeSize) private var dynamicSize
    let study: Study
    @State private var start: Int?
    @State private var end: Int?
    @State private var brushing = false
    @State private var years = 0
    @State private var showBands = true
    var body: some View {
        let report = window
        let points = report.points
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                StatNumber("最新值", Figures.digits(report.current) + study.unit)
                StatNumber("区间变动", Figures.percent(report.change), tint: .market(report.change), align: .center)
                StatNumber("历史分位", report.percentile.map { Figures.digits($0, 1) + "%" } ?? "—", align: .trailing)
            }
            if points.count >= 2 {
                if brushing {
                    HStack(spacing: 6) {
                        Mark("info18", 13, .action)
                        Text("在走势图上左右拖动以框选对比区间").cx(12, .medium).foregroundStyle(Color.action)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.surfaceTint, in: Capsule())
                }
                TrendPlot(
                    values: points.map(\.value), tint: .sky, ticks: ticks(points), dashed: false,
                    bands: showBands ? report.bands : [], highlight: end
                )
                .frame(height: 172).overlay { if brushing { selection(points) } }.cxID("tools.plot")
                SwitchBar(titles: ["全部", "一年", "三年", "五年"], index: $years, compact: true, key: "years")
                if let start, let end, points.indices.contains(start), points.indices.contains(end) {
                    let a = points[min(start, end)]
                    let b = points[max(start, end)]
                    Text(a.date + " — " + b.date).cx(12, .semibold).foregroundStyle(Color.action)
                    HStack {
                        StatNumber("区间起点", Figures.digits(a.value))
                        StatNumber("区间终点", Figures.digits(b.value))
                        StatNumber(
                            "差值", Figures.digits(b.value - a.value, signed: true), tint: .market(b.value - a.value),
                            align: .trailing)
                    }
                    HStack {
                        PanelButton("查看区间") { focus(a, b, excluding: false) }
                        PanelButton("排除此段", primary: false) { focus(a, b, excluding: true) }
                    }
                }
                HStack {
                    Button(brushing ? "结束框选" : "在图上框选") {
                        brushing.toggle()
                        start = nil
                        end = nil
                    }
                    .foregroundStyle(Color.action).hitArea()
                    Spacer()
                    Button(showBands ? "隐藏分位线" : "显示分位线") { showBands.toggle() }
                        .foregroundStyle(Color.action).hitArea()
                }.cx(13, .medium).thinLine()
                if showBands {
                    let items = Array(zip([10, 25, 50, 75, 90], report.bands))
                    let wrap = dynamicSize >= .xLarge || app.prefs.largerText
                    let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: wrap ? 3 : 5)
                    LazyVGrid(columns: cols, spacing: 6) {
                        ForEach(items, id: \.0) { label, number in
                            let mid = label == 50
                            VStack(spacing: 3) {
                                Text("\(label)%").cx(11, mid ? .semibold : .regular).monospacedDigit()
                                    .foregroundStyle(mid ? Color.action : Color.muted)
                                Text(Figures.digits(number, 2)).cx(13, .semibold).monospacedDigit()
                                    .foregroundStyle(mid ? Color.sky : Color.ink)
                                    .lineLimit(1).minimumScaleFactor(0.65)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 7).padding(.horizontal, 4)
                            .background(
                                mid ? Color.surfaceTint : Color.surfaceCardTop.opacity(0.72),
                                in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                        }
                    }
                    .padding(6)
                    .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                }
            } else {
                NoRows(title: points.isEmpty ? "区间内还没有数据" : "再添一个日期即可查看走势", caption: "可在下方补充数据或调整日期。")
            }
            HStack {
                StatNumber("最低", Figures.digits(report.min))
                StatNumber("均值", Figures.digits(report.average), align: .center)
                StatNumber("最高", Figures.digits(report.max), align: .trailing)
            }.padding(.top, 10).thinLine(true)
            if !study.excluded.isEmpty || study.rangeStart != nil || study.rangeEnd != nil {
                PanelButton("恢复完整区间", primary: false) {
                    var data = study
                    data.clearCuts()
                    if app.perform("已恢复完整区间", { try $0.saveStudy(data) }) {
                        years = 0
                        reset()
                    }
                }
            }
        }.padding(16).plate()
            .onChange(of: study) { _, _ in reset() }.onChange(of: years) { _, _ in reset() }
    }
    func reset() {
        start = nil
        end = nil
        brushing = false
    }
    var window: StudyReport {
        let full = study.report()
        guard years > 0, let item = full.points.last, let stamp = DayBoundary.stamp(item.date),
            let date = DayBoundary.calendar.date(
                byAdding: .year, value: -[0, 1, 3, 5][years], to: DayBoundary.date(stamp))
        else { return full }
        return StudyReport(full.points.filter { $0.date >= DayBoundary.iso(date) })
    }
    func ticks(_ data: [MeasurementPoint]) -> [String] {
        guard let first = data.first, let last = data.last else { return [] }
        if data.count < 4 { return [first.date, last.date] }
        return [0, data.count / 3, data.count * 2 / 3, data.count - 1].map { i in
            let date = data[i].date
            return first.date.prefix(4) == last.date.prefix(4) ? Figures.date(date) : String(date.prefix(7))
        }
    }
    func focus(_ a: MeasurementPoint, _ b: MeasurementPoint, excluding: Bool) {
        var row = study
        if app.perform(
            excluding ? "已排除选定区间" : "已切换区间",
            { w in
                try row.focus(from: a.date, through: b.date, excluding: excluding)
                try w.saveStudy(row)
            })
        {
            years = 0
            reset()
        }
    }
    @ViewBuilder func selection(_ rows: [MeasurementPoint]) -> some View {
        GeometryReader { g in
            let factor = g.size.width / CGFloat(max(1, rows.count - 1))
            ZStack(alignment: .leading) {
                Color.clear
                if let start, let end {
                    Rectangle().fill(Color.sky.opacity(0.16))
                        .frame(width: max(2, factor * CGFloat(abs(start - end))))
                        .offset(x: factor * CGFloat(min(start, end)))
                }
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { event in
                    guard factor > 0 else { return }
                    start = min(rows.count - 1, max(0, Int((event.startLocation.x / factor).rounded())))
                    end = min(rows.count - 1, max(0, Int((event.location.x / factor).rounded())))
                })
        }
    }
}

extension Workspace {
    func metric(_ id: String) -> Study? { local.metrics?.first { $0.id == id } ?? valuations.first { $0.id == id } }
}
struct MetricEditor: View {
    @Environment(AppStore.self) var app
    let studyID: String?
    @State private var importing = false
    var body: some View {
        let data = studyID.flatMap(app.workspace.metric)
        let start = app.metricTemplate ?? MetricForm(existing: data?.editableCopy, date: app.now)
        let name = studyID ?? (app.metricTemplate.map { "new:" + $0.study.category + ":" + $0.study.name } ?? "new")
        EditDraft(
            data == nil ? "新建指标" : "补充观测", icon: "chart", hint: "同一天录入的新数值会更新当天的观测。", key: "metric:" + name,
            value: start, valid: { $0.study.name.nonempty != nil },
            save: { draft in
                app.perform("已保存指标") { w in
                    let row = try draft.final(using: w.local.metrics ?? [])
                    try w.saveStudy(row)
                }
            }
        ) { form in
            FieldCaption("基础信息")
            template(form)
            EntryText("名称", form.study.name, "例　资本开支", key: "tool.name")
            EntryText("单位", form.study.unit, "例　亿元、倍、%", key: "tool.unit")
            FieldCaption("关联标的")
            BasketPicker(selection: form.study.stockId, allowGeneral: true)

            Rectangle().fill(Color.hair).frame(height: 0.5).padding(.vertical, 4)
            FieldCaption("录入或导入数据")
            DatePicker("观测日期", selection: form.date, displayedComponents: .date).cx(14)
            EntryText("观测值", form.amount, "可选", key: "tool.value").keyboardType(.numbersAndPunctuation)
                .monospacedDigit()
            PanelButton("从文件导入", primary: false) { importing = true }
                .fileImporter(
                    isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .json, .plainText]
                ) { result in
                    do {
                        let bytes = try LocalDocument.read(try result.get(), limit: 5_000_000)
                        var prepared = form.wrappedValue.study
                        try prepared.importValues(bytes)
                        form.wrappedValue.study = prepared
                        app.notice("已合并到草稿，保存后生效")
                    } catch { app.message = error.localizedDescription }
                }
            Text("当前 \(form.wrappedValue.study.values.count) 个观测值。支持 UTF-8 的 CSV 与 JSON。").cx(12)
                .monospacedDigit().foregroundStyle(Color.muted)
            EntryText("也可粘贴日期与数值", form.pasted, "2026-01-01,12.6", lines: true, key: "tool.csv")
                .autocorrectionDisabled().textInputAutocapitalization(.never)

            Rectangle().fill(Color.hair).frame(height: 0.5).padding(.vertical, 4)
            FieldCaption("来源、备注与比值")
            EntryText("数据来源", form.study.source.plain, "可选")
            EntryText("备注", form.study.notes.plain, "可选", lines: true)
            if studyID != nil, let others = app.workspace.local.metrics,
                others.contains(where: { $0.id != studyID })
            {
                HStack {
                    Text("生成比值").cx(14, .medium)
                    Spacer()
                    InlineSelect(others.first(where: { $0.id == form.wrappedValue.compare })?.name ?? "不计算") {
                        Button("不计算") { form.wrappedValue.compare = nil }
                        ForEach(others.filter { $0.id != studyID }) { other in
                            Button("除以 " + other.name) { form.wrappedValue.compare = other.id }
                        }
                    }
                }
                if form.wrappedValue.compare != nil {
                    Toggle("以百分比显示", isOn: form.percentage).cx(14)
                    Footnote("按草稿数值计算，生成独立指标。原指标保持不变。")
                }
            }
        }.onDisappear { app.metricTemplate = nil }
    }
    func template(_ form: Binding<MetricForm>) -> some View {
        HStack(spacing: 5) {
            Text("模板").cx(14, .medium)
            Spacer()
            Menu {
                ForEach(Study.templates.indices, id: \.self) { i in
                    let group = Study.templates[i]
                    Section(group.0) {
                        ForEach(group.1, id: \.self) { item in
                            Button(item) { form.wrappedValue.choose(group.0, item) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(form.wrappedValue.study.category).cx(14, .medium).foregroundStyle(Color.action)
                    Mark("ChevronDown", 13)
                }.hitArea()
            }
        }
    }
}
struct PeriodEditor: View {
    @Environment(AppStore.self) var app
    let studyID: String
    var body: some View {
        if let study = app.workspace.metric(studyID) {
            EditDraft(
                "框选与排除", icon: "date", hint: study.name, key: "range:" + studyID,
                value: DateWindow(study, now: app.now),
                save: { value in
                    app.perform("区间已更新") { w in
                        var data = study
                        try value.apply(to: &data)
                        try w.saveStudy(data)
                    }
                },
                fields: { value in
                    SwitchBar(titles: ["查看区间", "排除此段", "全部恢复"], index: value.mode, key: "cuts")
                    if value.wrappedValue.mode != 2 {
                        VStack(spacing: 4) {
                            DatePicker("开始日期", selection: value.start, displayedComponents: .date)
                                .cx(14).frame(minHeight: 44).thinLine()
                            DatePicker("结束日期", selection: value.end, displayedComponents: .date)
                                .cx(14).frame(minHeight: 44)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                    }
                    Footnote("已排除 \(study.excluded.count) 条。排除仅影响展示和计算，原始值会保留。")
                })
        } else {
            Color.clear.onAppear { app.editor = nil }
        }
    }
}
