// Claude 세션 상태를 메뉴바에 보여 준다: 실행 중 / 안 본 답변 / 안 본 질문.
// 항목은 hooks/inbox.sh 가 ~/.claude/hooks/state/inbox/<iTerm 세션 id>.run|.json 으로 만들고 지운다. 이 앱은 그 폴더를 보여 주기만 한다.
//   실행 중: 파란 점 세 개 말풍선 + 개수 / 답변 완료: 초록 체크 말풍선 + 개수 / 질문·승인 대기: 주황 물음표 말풍선 + 개수 / 없음: 빈 말풍선
// 항목을 누르면 그 iTerm 탭으로 간다. 빌드·설치는 menubar/build.sh
import AppKit

let inbox = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/hooks/state/inbox")

struct Item {
    let id: String
    let kind: String   // running | done | question
    var order: Int { kind == "question" ? 0 : kind == "done" ? 1 : 2 }
    var label: String { kind == "question" ? "질문 대기" : kind == "done" ? "답변 완료" : "실행 중" }
    var symbol: String { kind == "question" ? "questionmark.bubble.fill" : kind == "done" ? "checkmark.bubble.fill" : "ellipsis.bubble.fill" }
    var color: NSColor { kind == "question" ? .systemOrange : kind == "done" ? .systemGreen : .systemBlue }
    let project: String
    let ts: Double
}

final class App: NSObject, NSApplicationDelegate {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var source: DispatchSourceFileSystemObject?
    var items: [Item] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        watch()
        reload()
        // 경과 시간 표시 갱신 + 폴더 감시가 끊겼을 때 대비
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            if self?.source == nil { self?.watch() }
            self?.reload()
        }
    }

    func watch() {
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let fd = open(inbox.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        s.setEventHandler { [weak self] in
            guard let self = self else { return }
            if !s.data.intersection([.delete, .rename]).isEmpty {
                s.cancel()
                self.source = nil
                self.watch()
            }
            self.reload()
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? []
        items = files.filter { ["json", "run"].contains($0.pathExtension) }.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return Item(id: url.deletingPathExtension().lastPathComponent,
                        kind: (obj["kind"] as? String) ?? "done",
                        project: (obj["project"] as? String) ?? "",
                        ts: (obj["ts"] as? Double) ?? 0)
        }.sorted { ($0.order, -$0.ts) < ($1.order, -$1.ts) }
        render()
    }

    func symbol(_ name: String, _ color: NSColor?) -> NSImage? {
        var cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        if let color = color { cfg = cfg.applying(.init(paletteColors: [color])) }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }

    func render() {
        guard let button = status.button else { return }
        if items.isEmpty {
            let img = symbol("bubble.left", nil)
            img?.isTemplate = true
            button.image = img
            button.attributedTitle = NSAttributedString()
        } else {
            button.image = nil
            let title = NSMutableAttributedString()
            func part(_ name: String, _ count: Int, _ color: NSColor) {
                if title.length > 0 { title.append(NSAttributedString(string: "  ")) }
                let att = NSTextAttachment()
                att.image = symbol(name, color)
                title.append(NSAttributedString(attachment: att))
                title.append(NSAttributedString(string: " \(count)", attributes: [
                    .foregroundColor: color,
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                ]))
            }
            // 실행 중 / 답변 완료 / 질문 대기 순서. 0 인 것은 빼고 보여 준다
            for kind in ["running", "done", "question"] {
                let group = items.filter { $0.kind == kind }
                if let first = group.first { part(first.symbol, group.count, first.color) }
            }
            button.attributedTitle = title
        }

        let menu = NSMenu()
        if items.isEmpty {
            menu.addItem(NSMenuItem(title: "실행 중인 세션·새 답변·질문 없음", action: nil, keyEquivalent: ""))
        }
        for item in items {
            let mi = NSMenuItem(title: "\(item.label) · \(item.project) · \(ago(item.ts))",
                                action: #selector(jump(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = item.id
            mi.image = symbol(item.symbol, item.color)
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        if items.contains(where: { $0.kind != "running" }) {
            let clear = NSMenuItem(title: "모두 확인한 것으로", action: #selector(clearAll), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        status.menu = menu
    }

    func ago(_ ts: Double) -> String {
        let sec = Int(Date().timeIntervalSince1970 - ts)
        if sec < 60 { return "방금" }
        if sec < 3600 { return "\(sec / 60)분 전" }
        return "\(sec / 3600)시간 전"
    }

    @objc func jump(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              id.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { return }
        let script = """
        tell application "iTerm2"
            activate
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if id of s is "\(id)" then
                            select w
                            select t
                            select s
                            return
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if error != nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") {
            // 자동화 권한이 없으면 iTerm 만 앞으로
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        try? FileManager.default.removeItem(at: inbox.appendingPathComponent("\(id).json"))
    }

    @objc func clearAll() {
        for item in items where item.kind != "running" {
            try? FileManager.default.removeItem(at: inbox.appendingPathComponent("\(item.id).json"))
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
