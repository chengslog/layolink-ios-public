import SwiftUI

struct CatalogView: View {
    @Environment(AppStore.self) private var app
    @State private var editing = false
    @State private var statusID: String?
    private var kind: Directory { app.catalog }
    private var contents: [GroupItem] { app.workspace.groups(kind) }
    private var selected: Binding<Int> {
        Binding(
            get: { Directory.allCases.firstIndex(of: app.catalog) ?? 0 },
            set: { index in
                app.catalog = Directory.allCases[index]
                editing = false
            })
    }
    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Back()
                    SwitchBar(
                        titles: Directory.allCases.map(\.rawValue), index: selected, compact: true, key: "directory"
                    )
                    Button(editing ? "完成" : "编辑") { editing.toggle() }.cx(14, .medium).foregroundStyle(Color.sky)
                        .hitArea().cxID("catalog.edit")
                }.padding(.leading, 4).padding(.trailing, 10).frame(minHeight: 54)
                let empty = contents.isEmpty ? NoRows(
                    title: "暂无" + kind.rawValue, caption: "轻点加号新建",
                    icon: kind == .projects ? "project13" : kind == .areas ? "area13" : "tag13") : nil
                ResultScroll(empty: empty, tail: 22) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if kind == .projects {
                            let first = GroupItem.statuses.first { status in
                                contents.contains { ($0.status ?? "active") == status }
                            }
                            ForEach(GroupItem.statuses, id: \.self) { status in
                                let list = contents.filter { ($0.status ?? "active") == status }
                                if !list.isEmpty {
                                    HStack(spacing: 6) {
                                        Text(GroupItem.statusText(status)).cx(13, .semibold)
                                        Text("\(list.count)").cx(12).monospacedDigit()
                                    }.foregroundStyle(Color.muted).frame(minHeight: 28).padding(
                                        .top, status == first ? 0 : 20)
                                    ForEach(list) { p in
                                        row(p).overlay(alignment: .bottom) {
                                            if p.id != list.last?.id {
                                                Rectangle().fill(Color.hair).frame(height: 0.5)
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            ForEach(contents) { item in row(item).thinLine() }
                        }
                    }
                }
                    .background {
                        TouchReader(
                            active: app.path.last == .catalog && app.editor == nil && !app.activePanel
                                && !app.assistantOpen && app.folderReveal == nil && app.drag == nil,
                            onRelease: { dx in
                                guard abs(dx) >= 48 else { return }
                                let value = selected.wrappedValue + (dx < 0 ? 1 : -1)
                                if Directory.allCases.indices.contains(value) { selected.wrappedValue = value }
                            },
                            acceptsSlide: { point in
                                !app.hotspots.contains { $0.key.hasPrefix("swipe:") && $0.value.contains(point) }
                            })
                    }
            }.accessibilityHidden(statusID != nil)
            if let id = statusID, let item = app.workspace.group(.projects, id: id) {
                Floating("项目状态", icon: "project13", sub: item.name, dismiss: close) {
                    ForEach(GroupItem.statuses, id: \.self) { status in
                        Choice(GroupItem.statusText(status), checked: item.status == status) {
                            var next = item
                            next.status = status
                            if app.perform("已更新项目状态", { try $0.saveGroup(.projects, next) }) { close() }
                        }.cxID("status." + status)
                    }
                }
            }
        }.onChange(of: app.closeRequest) { _, _ in if statusID != nil { close() } }
    }
    private func close() {
        statusID = nil
        app.activePanel = false
    }
    @ViewBuilder private func row(_ item: GroupItem) -> some View {
        let scope = TaskScope.directory(kind, item.id)
        let progress = app.workspace.progress(scope, day: app.day)
        let archived = kind == .projects && (item.status == "completed" || item.status == "canceled")
        HStack(spacing: 9) {
            Button {
                if editing { app.editor = .editGroup(kind, item.id) } else { app.go(.tasks(scope)) }
            } label: {
                HStack(spacing: 11) {
                    if kind == .projects {
                        Ring(ratio: progress.ratio, size: 32)
                    } else {
                        FolderBadge(kind: kind, item: item)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.workspace.directoryLabel(kind, item)).cx(15, .semibold).lineLimit(1)
                            .opacity(archived ? 0.68 : 1)
                        if kind == .projects {
                            let overdue = (item.deadline ?? Int64.max) < app.day.next && (item.status ?? "active") == "active"
                            ProjectHintLine(
                                area: app.workspace.projectArea(item),
                                deadline: app.workspace.projectDeadline(item, day: app.day),
                                overdue: overdue)
                        } else if let note = item.notes?.nonempty {
                            Text(note).cx(12).foregroundStyle(Color.muted).lineLimit(1)
                        }
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if editing {
                        Mark("edit18", 15, .action)
                            .frame(width: 30, height: 30)
                            .background(Color.surfaceTint, in: Circle())
                            .hitArea().accessibilityHidden(true)
                    } else {
                        if kind == .projects {
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("\(Int((progress.ratio*100).rounded()))%").cx(14, .semibold).monospacedDigit()
                                    .foregroundStyle(Color.deep)
                                Text("\(progress.done) / \(progress.total)").cx(11).monospacedDigit()
                                    .foregroundStyle(Color.muted)
                            }
                        } else {
                            Text("\(progress.total-progress.done)").cx(13).monospacedDigit().foregroundStyle(Color.fog)
                        }
                    }
                }.frame(minHeight: 64).contentShape(Rectangle())
            }.accessibilityHint(editing ? "编辑" : "打开待办").cxID("manage." + scope.key)
            if !editing && kind == .projects {
                Button {
                    statusID = item.id
                    app.activePanel = true
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(item.statusTint).frame(width: 6, height: 6)
                        Text(item.statusName).cx(11, .medium)
                        Mark("ChevronDown", 10, item.statusTint)
                    }.foregroundStyle(item.statusTint)
                        .padding(.horizontal, 7).frame(height: 28).background(
                            item.statusTint.opacity(0.08), in: Capsule()
                        ).hitArea()
                }.cxID("status." + item.id)
            }
        }.folderSwipe(kind, item, active: app.path.last == .catalog, mode: editing ? .editing : .catalog)
            .lifted(.folder(kind, item.id), item.name, enabled: app.path.last == .catalog)
    }
}

extension View {
    func folderSwipe(
        _ kind: Directory, _ item: GroupItem, active: Bool, panel: Bool = false, mode: DirectoryRowMode = .standard
    ) -> some View {
        modifier(FolderSwipe(kind: kind, id: item.id, active: active, panel: panel, mode: mode))
    }
}

struct FolderSwipe: ViewModifier {
    @Environment(AppStore.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    let kind: Directory?
    let id: String
    let active: Bool
    let panel: Bool
    var mode: DirectoryRowMode = .standard
    @State private var dx: CGFloat = 0

    private func reveal(_ right: Bool) -> FolderReveal {
        FolderReveal(kind: kind, id: id, right: right, panel: panel, mode: mode)
    }
    func body(content: Content) -> some View {
        let current = reveal(true)
        let front = active && app.activePanel == panel && app.editor == nil && !app.showMenu && !app.assistantOpen
        let enabled = front && app.drag == nil && app.folderReveal == nil
        let open = front && app.folderReveal?.key == current.key
        content
            .offset(x: open ? (app.folderReveal?.offset ?? 0) : dx)
            .clipped()
            .targetFrame(front ? current.key : "unused")
            .background {
                TouchReader(active: enabled, onSlide: { delta in
                    dx = max(reveal(false).offset, min(current.width, delta * 0.8))
                }, onRelease: { delta in
                    withAnimation(reduced ? nil : .easeOut(duration: 0.16)) {
                        dx = 0
                        if enabled, let right = FolderAction.side(delta) {
                            let tray = reveal(right)
                            if !tray.actions.isEmpty { app.folderReveal = tray }
                        }
                    }
                })
            }
            .onChange(of: enabled) { _, value in if !value { dx = 0 } }
            .accessibilityElement(children: .contain)
            .accessibilityActions {
                if enabled {
                    if !current.actions.isEmpty {
                        Button(current.rightLabel) { app.folderReveal = current }
                    }
                    Button(reveal(false).actions.contains(.more) ? "更多操作与删除" : "删除选项") {
                        app.folderReveal = reveal(false)
                    }
                }
            }
    }
}

// The shield and the actions share a window-level layer so a tap outside never reaches a row or the dock.
struct FolderTray: View {
    @Environment(AppStore.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduced
    let reveal: FolderReveal
    private var id: String { reveal.id }
    var body: some View {
        GeometryReader { proxy in
            let box = proxy.frame(in: .global)
            Color.clear.contentShape(Rectangle())
                .onTapGesture { close() }
                .gesture(DragGesture(minimumDistance: 8).onEnded { _ in close() })
                .accessibilityHidden(true)
            if let rect = app.hotspots[reveal.key] {
                HStack(spacing: 0) {
                    ForEach(reveal.actions, id: \.self) { action in
                        if let kind = reveal.kind, let item = app.workspace.group(kind, id: id) {
                            DirectoryControl(kind: kind, reveal: reveal, item: item, action: action, close: close)
                        } else if reveal.kind == nil, let stock = app.workspace.company(id) {
                            StockControl(stock: stock, action: action, close: close)
                        }
                    }
                }.padding(.horizontal, 4).glassBar()
                    .position(x: (reveal.right ? rect.minX + reveal.width / 2 : rect.maxX - reveal.width / 2) - box.minX,
                              y: max(23, min(box.height - 23, rect.midY - box.minY)))
            }
        }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }
    private func close() {
        withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { app.folderReveal = nil }
    }
}

struct SwipeLabel: View {
    let name: String
    let icon: String
    let danger: Bool
    init(_ name: String, _ icon: String, danger: Bool = false) {
        self.name = name
        self.icon = icon
        self.danger = danger
    }
    var body: some View {
        VStack(spacing: 2) {
            Mark(icon, 17, danger ? .danger : .action)
            Text(name).cx(11, .medium).foregroundStyle(danger ? Color.danger : Color.action)
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(width: 52, height: 44).contentShape(Rectangle())
    }
}

private struct DirectoryControl: View {
    @Environment(AppStore.self) private var app
    let kind: Directory
    let reveal: FolderReveal
    let item: GroupItem
    let action: FolderAction
    let close: () -> Void
    private var id: String { reveal.id }
    private var scope: TaskScope { .directory(kind, id) }
    var body: some View {
        switch action {
        case .status:
            Menu {
                ForEach(GroupItem.statuses, id: \.self) { value in
                    Button(GroupItem.statusText(value)) {
                        close()
                        var updated = item
                        updated.status = value
                        app.perform("已更新项目状态") { try $0.saveGroup(.projects, updated) }
                    }
                }
            } label: { SwipeLabel("状态", "project13") }.cxID("swipe.status")
        case .more:
            Menu {
                ForEach(FolderAction.menu(kind, panel: reveal.panel), id: \.self) { option in
                    secondary(option, item)
                }
            } label: { SwipeLabel("更多", "more") }.cxID("swipe.more")
        case .edit:
            Button { close(); app.editor = .editGroup(kind, id) } label: { SwipeLabel("编辑", "edit18") }
                .cxID("swipe.edit")
        case .delete:
            Button { close(); app.editor = .folderAction(kind, id, .delete) } label: {
                SwipeLabel("删除", "trash13", danger: true)
            }.cxID("swipe.delete")
        default: EmptyView()
        }
    }
    @ViewBuilder private func secondary(_ action: FolderAction, _ item: GroupItem) -> some View {
        switch action {
        case .area:
            Menu("所属区域") {
                Button("未分配") { assign(item, nil) }
                ForEach(app.workspace.groups(.areas)) { area in
                    Button(area.name) { assign(item, area.id) }
                }
            }
        case .deadline:
            Button("截止日期") { close(); app.editor = .folderAction(kind, id, action) }
        case .heading:
            Button("添加分组") {
                close()
                app.folderShortcut = FolderShortcut(scope: scope, action: action)
                app.go(.tasks(scope))
            }
        default: EmptyView()
        }
    }
    private func assign(_ item: GroupItem, _ area: String?) {
        close()
        var updated = item
        updated.areaId = area
        app.perform("已更新所属区域") { try $0.saveGroup(.projects, updated) }
    }
}
