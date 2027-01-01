import UIKit
import UniformTypeIdentifiers

final class ShareController: UIViewController {
    private let message = UILabel()
    private let save = UIButton(type:.system)
    private var draft: SharedCapture?
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let header = UILabel()
        header.font = .preferredFont(forTextStyle:.title2)
        header.text = "分享给叠应助手"
        message.numberOfLines = 6
        message.text = "正在读取…"
        let hint = UILabel()
        hint.font = .preferredFont(forTextStyle:.footnote)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        hint.text = "只保存到此设备。打开叠应助手，在分享收件箱核对后再发送。"
        save.configuration = .filled()
        save.setTitle("存到分享收件箱",for:.normal)
        save.isEnabled = false
        save.addTarget(self,action:#selector(commit),for:.touchUpInside)
        let cancel = UIButton(type:.system)
        cancel.setTitle("取消",for:.normal)
        cancel.addTarget(self,action:#selector(close),for:.touchUpInside)
        let stack = UIStackView(arrangedSubviews:[header,message,hint,save,cancel])
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo:view.layoutMarginsGuide.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo:view.safeAreaLayoutGuide.centerYAnchor)
        ])
        guard let items = extensionContext?.inputItems as? [NSExtensionItem],
              !items.isEmpty else { fail(); return }
        let providers = items.flatMap { $0.attachments ?? [] }
        guard providers.count == 1, let provider = providers.first else {
            message.text = "系统分享仅支持一件，请在助手输入栏一次选择多件原件。本次未导入。"
            return
        }
        for type in [UTType.pdf,.image,.url,.plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            if type == .image || type == .pdf {
                provider.loadFileRepresentation(forTypeIdentifier:type.identifier) { [weak self] url,_ in
                    let result: SharedCapture?
                    if let url, let info = try? url.resourceValues(forKeys:[.fileSizeKey]),
                       (info.fileSize ?? .max) <= 10_000_000, let bytes = try? Data(contentsOf:url) {
                        result = try? SharedCapture(kind:type == .pdf ? .pdf : .photo,content:bytes)
                    } else { result = nil }
                    DispatchQueue.main.async { self?.display(result) }
                }
            } else {
                provider.loadItem(forTypeIdentifier:type.identifier,options:nil) { [weak self] item,_ in
                    let text = (item as? URL)?.absoluteString ?? (item as? String) ?? ""
                    let result = try? SharedCapture(kind:type == .url ? .link : .text,content:Data(text.utf8))
                    DispatchQueue.main.async { self?.display(result) }
                }
            }
            return
        }
        fail()
    }
    private func fail() { message.text = SharedCapture.Invalid.content.localizedDescription }
    private func display(_ capture: SharedCapture?) {
        guard let capture else { fail(); return }
        draft = capture
        switch capture.kind {
        case .text,.link: message.text = String(String(decoding:capture.content,as:UTF8.self).prefix(240))
        case .photo,.pdf: message.text = (capture.kind == .pdf ? "PDF" : "图片") + " · \(capture.content.count / 1024) KB"
        }
        save.isEnabled = true
    }
    @objc private func commit() {
        guard let draft else { return }
        save.isEnabled = false
        do {
            try ShareInbox.shared().put(draft)
            extensionContext?.completeRequest(returningItems:nil,completionHandler:nil)
        } catch { message.text = error.localizedDescription; save.isEnabled = true }
    }
    @objc private func close() { extensionContext?.cancelRequest(withError:CocoaError(.userCancelled)) }
}
