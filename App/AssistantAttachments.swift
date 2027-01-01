import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
import QuickLook

/// The document picker imports a byte-for-byte copy instead of opening a
/// provider's editable original. Only a regular file in our own temporary
/// directory is ever protected and removed here. Retain it through retries.
final class AssistantDocumentCopy {
    let url: URL
    private let temporary: Bool
    init(_ url: URL) {
        self.url = url
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let properties = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        temporary = url.isFileURL && url.resolvingSymlinksInPath().path.hasPrefix(root + "/") &&
            properties?.isRegularFile == true && properties?.isSymbolicLink != true
        if temporary {
            try? FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:url.path)
        }
    }
    deinit { if temporary { try? FileManager.default.removeItem(at:url) } }
}

/// Both pickers report once, including cancellation. The delegate URL order
/// and PHPicker's explicit numbered order survive asynchronous transfers.
struct AssistantDocumentPicker: UIViewControllerRepresentable {
    let multiple: Bool
    let finish: ([AssistantDocumentCopy]) -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var completion: (([AssistantDocumentCopy]) -> Void)?
        init(_ completion: @escaping ([AssistantDocumentCopy]) -> Void) { self.completion = completion }
        private func deliver(_ urls: [URL]) {
            let callback = completion
            completion = nil
            callback?(urls.map(AssistantDocumentCopy.init))
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            deliver(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { deliver([]) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

struct AssistantPhotoPicker: UIViewControllerRepresentable {
    var multiple = true
    let finish: ([NSItemProvider]) -> Void
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private var completion: (([NSItemProvider]) -> Void)?
        init(_ completion: @escaping ([NSItemProvider]) -> Void) { self.completion = completion }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let callback = completion
            completion = nil
            callback?(results.map(\.itemProvider))
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.preferredAssetRepresentationMode = .current
        config.selectionLimit = multiple ? 0 : 1
        if multiple { config.selection = .ordered }
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
}

typealias AssistantAttachmentReader = StudioAttachmentReader<AssistantAttachmentSource>

enum AssistantAttachmentSource: StudioAttachmentInput {
    case photo(NSItemProvider), capture(Data), file(AssistantDocumentCopy), link(String)
    func placeholder(_ ordinal: Int) -> StudioAttachment {
        switch self {
        case .photo(let provider):
            return StudioAttachment(kind: .photo, name: provider.suggestedName?.nonempty ?? "照片 \(ordinal)")
        case .capture(let data):
            return StudioAttachment(kind: .photo, name: "拍摄照片 \(ordinal)", size: data.count)
        case .file(let copy):
            return StudioAttachment(kind: .file, name: copy.url.lastPathComponent)
        case .link(let link):
            return StudioAttachment(kind: .link, name: URL(string: link)?.host ?? "链接", source: link)
        }
    }

    private static func bytes(_ url: URL) throws -> (Data, UTType) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentTypeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 10_000_000 else {
            throw ChaoXiError.invalid("每件附件限 10 MB。")
        }
        return (try Data(contentsOf: url), values.contentType ?? .data)
    }
    private static func photoBytes(_ provider: NSItemProvider) async throws -> Data {
        // The provider's URL expires on return. Copy inside the callback, but
        // never keep a detached read waiting for a cancelled iCloud transfer.
        let transfer = AsyncThrowingStream<Data, Error> { continuation in
            let source = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to:.image) == true }
            let progress = provider.loadFileRepresentation(forTypeIdentifier: source ?? UTType.image.identifier) { url, error in
                do {
                    if let error { throw error }
                    guard let url else { throw URLError(.cannotDecodeContentData) }
                    continuation.yield(try bytes(url).0)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { progress.cancel() }
            }
        }
        for try await data in transfer { return data }
        throw CancellationError()
    }
    private static func thumbnail(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 264]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: thumb).jpegData(compressionQuality: 0.78)
    }
    static func restore(_ item: StudioAttachment) -> Self? {
        item.kind == .link ? .link(item.source) : nil
    }
    func extract(progress: @escaping @MainActor (Int) -> Void) async throws -> StudioAttachmentOutput {
        let data: Data
        let type: UTType
        try Task.checkCancellation()
        switch self {
        case .link(let address):
            return StudioAttachmentOutput(text:"", size:address.utf8.count)
        case .capture(let image): (data, type) = (image, .image)
        case .file(let copy): (data, type) = try Self.bytes(copy.url)
        case .photo(let provider): (data, type) = (try await Self.photoBytes(provider), .image)
        }
        try Task.checkCancellation()
        await progress(data.count)
        try Task.checkCancellation()
        let image = type.conforms(to:.image)
        return StudioAttachmentOutput(text:"", size:data.count, image:image ? data : nil,
                                      thumbnail:image ? Self.thumbnail(data) : nil,
                                      file:image ? nil : data, mime:type.preferredMIMEType)
    }
}

private struct AttachmentPresentation: Identifiable {
    enum Kind { case photos, camera, file, link, preview(UUID) }
    let id = UUID()
    let kind: Kind
    let replacing: UUID?
    let conversation: UUID
    let generation: UUID
    let profile: String?
}

/// Keep the same ordered UIKit commands on all OS versions. The iOS 26
/// pull-down morph covers the source even with a custom attachment point.
/// Present those actions in a native upward popover there so UIKit can
/// enforce the source exclusion rect and handle outside taps and dismissal.
private struct ComposerAttachmentMenu: UIViewRepresentable {
    typealias Kind = AttachmentPresentation.Kind
    let generation: UUID
    let select: (Kind) -> Void
    let restoreFocus: () -> Void

    final class Trigger: UIButton {
        var generation: UUID?
        var choose: ((Kind) -> Void)?
        var restoreFocus: (() -> Void)?

        override func menuAttachmentPoint(for configuration: UIContextMenuConfiguration) -> CGPoint {
            CGPoint(x: bounds.midX, y: bounds.minY - 8)
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willEndFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            let ticket = generation
            let restore: () -> Void = { [weak self] in
                guard let self, let ticket, self.generation == ticket, self.window != nil else { return }
                self.restoreFocus?()
            }
            if let animator { animator.addCompletion(restore) } else { restore() }
        }
    }

    @MainActor final class Host: NSObject, UIPopoverPresentationControllerDelegate {
        let button = Trigger(frame: .zero)
        var commands: UIMenu?
        private var active: UIViewController?

        private var presenter: UIViewController? {
            var responder: UIResponder? = button
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }

        func invalidate() {
            button.generation = nil
            button.contextMenuInteraction?.dismissMenu()
            button.menu = nil
            commands = nil
            let previous = active
            active = nil
            previous?.dismiss(animated: false)
            button.accessibilityValue = "已收起"
        }

        @objc func showCommands() {
            guard let commands, active == nil, button.generation != nil,
                  button.isEnabled, button.window != nil, let presenter,
                  presenter.presentedViewController == nil else { return }
            let panel = UIViewController()
            panel.modalPresentationStyle = .popover
            guard let popover = panel.popoverPresentationController else { return }
            popover.delegate = self
            popover.sourceView = button
            popover.sourceRect = button.bounds
            popover.permittedArrowDirections = .down
            popover.canOverlapSourceViewRect = false

            let list = UIStackView()
            list.axis = .vertical
            list.distribution = .fillEqually
            let row = max(50, ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight + 20))
            for case let action as UIAction in commands.children {
                var style = UIButton.Configuration.plain()
                style.baseForegroundColor = .label
                style.imagePadding = 14
                style.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18)
                let item = UIButton(configuration: style, primaryAction: action)
                item.contentHorizontalAlignment = .leading
                item.accessibilityIdentifier = action.accessibilityIdentifier
                item.accessibilityLabel = action.title
                item.accessibilityHint = action.subtitle
                list.addArrangedSubview(item)
            }
            let height = row * CGFloat(list.arrangedSubviews.count)
            // Permit scrolling if the software keyboard or large text leaves
            // insufficient vertical space. Do not compress tap targets.
            let scroll = UIScrollView()
            panel.view = scroll
            scroll.addSubview(list)
            list.translatesAutoresizingMaskIntoConstraints = false
            let content = scroll.contentLayoutGuide
            NSLayoutConstraint.activate([
                list.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
                list.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
                list.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
                list.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
                list.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -16),
                list.heightAnchor.constraint(equalToConstant: height)
            ])
            panel.preferredContentSize = CGSize(width: 224, height: height + 16)
            active = panel
            button.accessibilityValue = "已展开"
            presenter.present(panel, animated: true) { [weak self, weak panel] in
                guard let self, let panel, active === panel else { return }
                UIAccessibility.post(notification: .screenChanged, argument: list.arrangedSubviews.first)
            }
        }

        func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle { .none }
        func adaptivePresentationStyle(for controller: UIPresentationController,
                                       traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            guard active === presentationController.presentedViewController else { return }
            active = nil
            button.accessibilityValue = "已收起"
            if button.window != nil { button.restoreFocus?() }
        }

        func perform(_ kind: Kind, ticket: UUID) {
            guard button.generation == ticket, button.isEnabled, button.window != nil else { return }
            guard let panel = active else {
                if commands == nil { button.choose?(kind) }
                return
            }
            guard panel.view.isUserInteractionEnabled, !panel.isBeingDismissed else { return }
            panel.view.isUserInteractionEnabled = false
            // The picker must be presented only after the popover is gone.
            panel.dismiss(animated: true) { [weak self, weak panel] in
                guard let self, let panel, active === panel else { return }
                active = nil
                button.accessibilityValue = "已收起"
                guard button.generation == ticket, button.isEnabled, button.window != nil else { return }
                button.choose?(kind)
            }
        }
    }

    func makeCoordinator() -> Host { Host() }

    func makeUIView(context: Context) -> Trigger {
        let host = context.coordinator
        let button = host.button
        if #available(iOS 26.0, *) {
            button.addTarget(host, action: #selector(Host.showCommands), for: .primaryActionTriggered)
        } else {
            button.showsMenuAsPrimaryAction = true
            button.preferredMenuElementOrder = .fixed
        }
        let symbol = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        button.setImage(UIImage(systemName: "plus", withConfiguration: symbol), for: .normal)
        button.accessibilityLabel = "添加附件"
        button.accessibilityIdentifier = "assistant.attach"
        return button
    }

    func updateUIView(_ button: Trigger, context: Context) {
        let host = context.coordinator
        button.isEnabled = context.environment.isEnabled
        button.tintColor = UIColor(Color.ink)
        button.choose = select
        button.restoreFocus = restoreFocus
        guard button.generation != generation else { return }
        if button.generation != nil { host.invalidate() }
        button.generation = generation
        let ticket = generation
        func command(_ title: String, _ hint: String, _ symbol: String, _ id: String, _ kind: Kind) -> UIAction {
            let action = UIAction(title: title, subtitle: hint, image: UIImage(systemName: symbol)) { [weak host] _ in
                host?.perform(kind, ticket: ticket)
            }
            action.accessibilityLabel = title
            action.accessibilityHint = hint
            action.accessibilityIdentifier = id
            return action
        }
        let menu = UIMenu(children: [
            command("照片", "从相册多选", "photo", "assistant.photo", .photos),
            command("拍照", "拍好后确认使用", "camera", "assistant.camera", .camera),
            command("文件", "可多选文档和图片", "doc", "assistant.document", .file),
            command("链接", "发送原始网址", "link", "assistant.link", .link)
        ])
        if #available(iOS 26.0, *) { host.commands = menu }
        else { button.menu = menu }
    }

    static func dismantleUIView(_ button: Trigger, coordinator host: Host) {
        host.invalidate()
        button.choose = nil
        button.restoreFocus = nil
    }
}

struct AssistantComposer<Content: View>: View {
    @Environment(AppStore.self) private var app
    let reader: AssistantAttachmentReader
    let recording: Bool
    @Binding var include: Bool
    @Binding var presented: Bool
    let focusInput: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var sheet: AttachmentPresentation?
    // Files dismisses its sheet independently of the delegate callback. Keep
    // a single-use route until it reports, a different presentation or a reset.
    @State private var documentRequest: UUID?
    @State private var camera: AttachmentPresentation?
    @State private var address = ""
    @State private var returnFocus: Target = .add
    @State private var focusGeneration: UUID?
    private enum Target: Hashable { case add, item(UUID) }
    @AccessibilityFocusState private var focus: Target?

    private var plan: StudioMaterialPlan {
        app.studio.materialPlan(selection: include ? app.assistantContext.selection : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !plan.parts.isEmpty {
                attachmentStrip.disabled(recording || app.assistantBusy)
            }
            HStack(spacing: 0) {
                if !recording { addButton.disabled(app.assistantBusy) }
                content()
            }
        }
        .padding(.horizontal, 5).padding(.vertical, 2)
        .sheet(item: $sheet, onDismiss: refocus) { route in
            switch route.kind {
            case .photos:
                AssistantPhotoPicker(multiple: route.replacing == nil) { providers in
                    receive(providers.map(AssistantAttachmentSource.photo), for: route)
                }.ignoresSafeArea()
            case .file:
                AssistantDocumentPicker(multiple: route.replacing == nil) { urls in
                    receive(urls.map(AssistantAttachmentSource.file), for: route)
                }.ignoresSafeArea()
            case .link:
                linkEditor(route)
            case .preview(let id):
                if let part = plan.parts.first(where: { $0.id == id }) {
                    AssistantAttachmentPreview(part: part, generation: route.generation) { sheet = nil }
                }
            case .camera: EmptyView()
            }
        }
        .fullScreenCover(item: $camera, onDismiss: refocus) { route in
            AssistantCamera(single: route.replacing != nil) { sources in receive(sources, for: route) }
        }
        .onChange(of: app.studioGeneration) { _, _ in
            sheet = nil
            camera = nil
            documentRequest = nil
            focusGeneration = nil
            presented = false
        }
    }

    private var addButton: some View {
        ComposerAttachmentMenu(generation: app.studioGeneration, select: { open($0) }) {
            guard !presented, app.assistantOpen, !app.chatRequiresUnlock, app.spokenConversation == nil else { return }
            focus = .add
        }
        .frame(width: 44, height: 44).accessibilityFocused($focus, equals: .add)
    }
    private func open(_ kind: AttachmentPresentation.Kind, replacing id: UUID? = nil) {
        guard !presented, !app.assistantBusy, app.assistantOpen, !app.chatRequiresUnlock else { return }
        let route = AttachmentPresentation(kind: kind, replacing: id, conversation: app.assistantID,
                                           generation: app.studioGeneration, profile: app.workspace.local.pairedID)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        returnFocus = .add
        focusGeneration = route.generation
        presented = true
        documentRequest = nil
        switch kind {
        case .file:
            documentRequest = route.id
            sheet = route
        case .camera: camera = route
        case .link:
            address = app.assistantInput.trimmed.hasPrefix("https://") ? app.assistantInput.trimmed : ""
            sheet = route
        case .preview(let id):
            returnFocus = .item(id)
            sheet = route
        default: sheet = route
        }
    }
    private func receive(_ sources: [AssistantAttachmentSource], for route: AttachmentPresentation) {
        let deliveredAfterDismissal = sheet == nil && camera == nil && documentRequest == route.id
        guard sheet?.id == route.id || camera?.id == route.id || deliveredAfterDismissal else { return }
        documentRequest = nil
        sheet = nil
        camera = nil
        guard !sources.isEmpty, app.assistantOpen, app.spokenConversation == nil, route.conversation == app.assistantID,
              route.generation == app.studioGeneration, route.profile == app.workspace.local.pairedID else { return }
        reader.add(sources, to: app, replacing: route.replacing)
    }
    private func refocus() {
        guard focusGeneration == app.studioGeneration, sheet == nil, camera == nil else { return }
        focusGeneration = nil
        presented = false
        guard app.assistantOpen, !app.chatRequiresUnlock, app.spokenConversation == nil else { return }
        focus = returnFocus
    }
    private func linkEditor(_ route: AttachmentPresentation) -> some View {
        NavigationStack {
            Form {
                TextField(inputHint: "https://", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().cxID("link.url")
                Text("发送原始网址，发送给助手前可核对。")
            }.navigationTitle("添加链接").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { receive([], for: route) }.cxID("link.cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") { receive([.link(address.trimmed)], for: route) }
                            .disabled(address.trimmed.isEmpty).cxID("link.read")
                    }
                }
        }.presentationDetents([.medium, .large])
    }
    private var attachmentStrip: some View {
        let review = plan
        return VStack(alignment: .leading, spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(review.parts) { part in
                            attachment(part).id(part.id)
                        }
                    }.padding(.horizontal, 4).padding(.vertical, 6)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: focus) { _, value in
                    if case .item(let id) = value { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: review.parts.map(\.id)) { old, next in
                    if next.count > old.count, let last = next.last { proxy.scrollTo(last, anchor: .trailing) }
                }
            }.cxID("assistant.attachments")
        }
    }

    private func attachment(_ part: StudioMaterialPlan.Part) -> some View {
        let item = part.item
        let remove = (item.phase.processing ? "取消处理" : "移除") + item.name
        return HStack(alignment:.top,spacing:0) {
            Button { open(.preview(item.id)) } label: {
                HStack(spacing:6) {
                    thumbnail(item)
                    if item.image == nil || item.issue(for:app.studioOptions.provider) != nil {
                        VStack(alignment:.leading,spacing:2) {
                            Text(item.name).cx(13,.medium).lineLimit(1)
                            status(part)
                        }.frame(maxWidth:142,alignment:.leading)
                    }
                }.padding(5).frame(minHeight:64).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("预览 " + item.name)
                .accessibilityFocused($focus, equals:.item(item.id))
                .contextMenu { orderCommands(item) }.accessibilityActions { orderCommands(item) }
                .cxID("assistant.attachment.preview")
            VStack(spacing:0) {
                Button { removeItem(item.id) } label: {
                    Image(systemName:"xmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(Color.ink,Color.surfaceCardSolid).frame(width:44,height:44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(remove).cxID("assistant.attachment.remove")
                if case .failed = item.phase {
                    Button {
                        if !reader.retry(item,in:app) { open(item.kind == .file ? .file : .photos,replacing:item.id) }
                    } label: { Image(systemName:"arrow.clockwise").frame(width:44,height:44) }
                    .accessibilityLabel("重试" + item.name).cxID("assistant.attachment.retry")
                }
            }
        }.background(Color.surfaceSoft,in:RoundedRectangle(cornerRadius:16))
    }
    @ViewBuilder private func orderCommands(_ item: StudioAttachment) -> some View {
        let files = app.studio.pendingAttachments
        if files.count > 1, let index = files.firstIndex(where: { $0.id == item.id }) {
            if index > 0 {
                Button("前移") { move(item, by: -1) }.accessibilityLabel("前移" + item.name)
                    .cxID("assistant.attachment.earlier")
            }
            if index + 1 < files.count {
                Button("后移") { move(item, by: 1) }.accessibilityLabel("后移" + item.name)
                    .cxID("assistant.attachment.later")
            }
        }
    }
    private func move(_ item: StudioAttachment, by step: Int) {
        guard app.moveAttachment(item.id, by: step),
              let index = app.studio.pendingAttachments.firstIndex(where: { $0.id == item.id }) else { return }
        focus = .item(item.id)
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: item.name + "，第 \(index + 1) 项")
        }
    }
    private func removeItem(_ id: UUID) {
        let ids = plan.parts.map(\.id)
        let index = ids.firstIndex(of: id) ?? 0
        if id == StudioAttachment.selectionID {
            include = false
        } else {
            reader.cancel(id, in: app)
        }
        let remaining = ids.filter { $0 != id }
        if remaining.isEmpty { focusInput() }
        else { focus = .item(remaining[min(index, remaining.count - 1)]) }
    }
    private func detail(_ item: StudioAttachment) -> String? {
        switch item.kind {
        case .photo: return nil
        case .link: return URL(string: item.source)?.host
        case .file: return item.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        case .quotation: return String(item.text.prefix(36))
        }
    }
    @ViewBuilder private func thumbnail(_ item: StudioAttachment) -> some View {
        if let bytes = item.thumbnail ?? item.image, let image = UIImage(data: bytes) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
        } else {
            let symbol = switch item.kind {
            case .photo: "photo"
            case .link: "link"
            case .file: item.name.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "doc.text"
            case .quotation: "text.quote"
            }
            Image(systemName: symbol).font(.system(size: 22)).frame(width: 32).accessibilityHidden(true)
        }
    }
    @ViewBuilder private func status(_ part: StudioMaterialPlan.Part) -> some View {
        let item = part.item
        switch item.phase {
        case .waiting, .reading, .extracting:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(item.phase == .waiting ? "等待中" : item.phase == .reading ? "读取中" : "准备中")
                    .cx(12)
            }
        case .failed(let error): Text(error).cx(12).foregroundStyle(Color.warn).lineLimit(2)
        case .ready:
            if let issue = item.issue(for:app.studioOptions.provider) {
                Text(issue).cx(12).foregroundStyle(Color.warn).lineLimit(3)
            } else if let bytes = item.size {
                Text(ByteCountFormatter.string(fromByteCount:Int64(bytes), countStyle:.file)).cx(12)
            }
        }
    }
}

private struct AssistantAttachmentPreview: View {
    @Environment(AppStore.self) private var app
    let part: StudioMaterialPlan.Part
    @State private var previewURL: URL?
    @State private var preparedURL: URL?
    @State private var failure: String?
    private func releasePreview() {
        if let url = preparedURL { try? FileManager.default.removeItem(at:url) }
        preparedURL = nil
    }
    private func showFile(_ item:StudioAttachment) {
        guard app.studioGeneration == generation, !app.chatRequiresUnlock,
              let bytes = item.file, item.payloadType != nil else { return }
        let ext = (item.name as NSString).pathExtension.lowercased()
        guard StudioAttachment.types[ext] != nil else { return }
        releasePreview()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        do {
            try bytes.write(to:file,options:[.atomic,.completeFileProtection])
            preparedURL = file
            previewURL = file
            failure = nil
        } catch { failure = "无法打开预览，原件仍在草稿中。" }
    }
    let generation: UUID
    let close: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                let item = part.item
                VStack(alignment:.leading,spacing:12) {
                    if let bytes = item.image, let photo = UIImage(data:bytes) {
                        Image(uiImage:photo).resizable().scaledToFit().accessibilityLabel(item.name)
                    } else if item.kind == .quotation { Text(item.text).textSelection(.enabled) }
                    else if item.kind == .link { Text(verbatim:item.source).textSelection(.enabled) }
                    else {
                        Image(systemName:"doc").font(.largeTitle)
                        Text(item.name)
                        if item.file != nil && item.payloadType != nil {
                            Button("预览原文件") { showFile(item) }.hitArea(96,44).cxID("assistant.file.preview")
                        }
                        if let failure { Text(failure).foregroundStyle(Color.warn) }
                    }
                    if let size = item.size { Text("\(size) 字节").foregroundStyle(Color.muted) }
                    if let issue = item.issue(for:app.studioOptions.provider) { Text(issue).foregroundStyle(Color.warn) }
                    else { Text("点击发送后才会提交此附件。").foregroundStyle(Color.muted) }
                }.padding()
            }.navigationTitle(part.item.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("关闭",action:close) }
        }.quickLookPreview($previewURL)
            .onChange(of:previewURL) { _,next in if next == nil { releasePreview() } }
            .onChange(of:app.studioGeneration) { _,next in if generation != next { previewURL = nil; releasePreview(); close() } }
            .onChange(of:app.chatRequiresUnlock) { _,locked in if locked { previewURL = nil; releasePreview(); close() } }
            .onDisappear { if previewURL == nil { releasePreview() } }

    }
}
