import AppKit
import ApplicationServices
import SQLite3
import SwiftUI

// Ada: Claude Code ve Gemini Antigravity (AGY) çalışırken ekranın tepesinde, çentiğin altında duran küçük siyah ada.
// Aynı ikili iki iş görür: "Ada hook" Claude Code, "Ada agy <Olay>" Antigravity kancasından gelen olayı yayınlar,
// argümansız açılınca da olayları dinleyip adayı çizer.

enum Ada {
    static let bundleID = "com.serbest.ada"
    static let event = Notification.Name("com.serbest.ada.event")
    static let flashAfter: TimeInterval = 20     // bundan kısa turlarda ekran yanmaz, yalnız çan çalar
    static let claude = "com.anthropic.claudefordesktop"
    static let gemini = "com.google.GeminiMacOS"
    static let announceFor: TimeInterval = 4      // biten oturum adanın en üstünde bu kadar duyurulur
    /// Etiket dili: ADA_LANG ya da sistem dili; Türkçe dışında İngilizce.
    static var turkish = (ProcessInfo.processInfo.environment["ADA_LANG"] ?? Locale.preferredLanguages.first ?? "en").hasPrefix("tr")
    static let staleAfter: TimeInterval = 600    // shortcut: Esc ile kesilen turda Stop gelmez, ada 10 dk sonra son "Bitti"ye döner
}

func T(_ tr: String, _ en: String) -> String { Ada.turkish ? tr : en }

switch CommandLine.arguments.dropFirst().first {
case "hook": Hook.run(); exit(0)
case "agy": Hook.runAgy(CommandLine.arguments.dropFirst(2).first ?? ""); exit(0)
case "selftest": Hook.selftest(); exit(0)
case "title":
    let id = CommandLine.arguments[2]
    print(String(describing: Desktop.info(id) ?? Desktop.agyInfo(id))); exit(0)
case "record": MainActor.assumeIsolated { Media.record(CommandLine.arguments[2], CommandLine.arguments[3]) }; exit(0)
case "snapshot": MainActor.assumeIsolated { Snapshot.write(CommandLine.arguments[2]) }; exit(0)
default: break
}

// MARK: - Kanca modu

enum Hook {
    static func ensureRunning() {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Ada.bundleID).isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-g", Bundle.main.bundlePath]
        try? p.run(); p.waitUntilExit()
        usleep(800_000)                          // ada dinlemeye başlamadan yayınlanan olay kaybolmasın
    }

    /// Claude Code alt ajan kancalarını ayırır (ana sohbetin dışındaki alt ajanlar adaya düşmez).
    static func isClaudeSubagent(_ j: [String: Any]) -> Bool {
        if let aid = j["agent_id"] as? String, !aid.isEmpty { return true }
        if let pid = j["parent_tool_use_id"] as? String, !pid.isEmpty { return true }
        if let tp = j["transcript_path"] as? String, tp.contains("/subagents/") { return true }
        return false
    }

    /// AGY kanca girdisinde alt ajan bilgisi varsa yakalar (veritabanı sorgusuna ek ilk savunma).
    static func isAgySubagentPayload(_ j: [String: Any]) -> Bool {
        if let pid = j["parentConversationId"] as? String, !pid.isEmpty { return true }
        if let depth = j["nestingDepth"] as? Int, depth > 0 { return true }
        if (j["isSubagent"] as? Bool) == true { return true }
        return false
    }

    static func run() {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let event = j["hook_event_name"] as? String,
              let session = j["session_id"] as? String,
              !isClaudeSubagent(j) else { return }
        ensureRunning()
        let project = URL(fileURLWithPath: j["cwd"] as? String ?? "").lastPathComponent
        var info: [String: Any] = ["event": event, "session": session, "label": label(event, j), "project": project, "source": "claude"]
        if event == "Stop", let path = j["transcript_path"] as? String,
           let raw = lastClaudeReply(at: path), let preview = firstSentence(from: raw) {
            info["preview"] = preview
        }
        DistributedNotificationCenter.default().postNotificationName(
            Ada.event, object: nil, userInfo: info, deliverImmediately: true)
    }

    static func runAgy(_ event: String) {
        // AGY kancaları stdout'ta her zaman geçerli JSON bekler; erken dönüşte bile oturumu bloklamasın.
        defer {
            print(event == "PreToolUse" ? #"{"decision":"allow"}"# : "{}")
            fflush(stdout)
        }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard !event.isEmpty,
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let session = j["conversationId"] as? String, !session.isEmpty,
              !isAgySubagentPayload(j),
              !Desktop.isAgySubagent(session) else { return }
        ensureRunning()
        let workspaces = j["workspacePaths"] as? [String] ?? []
        let project = workspaces.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let mappedEvent: String
        if event == "Stop", (j["terminationReason"] as? String) == "USER_CANCELED" {
            mappedEvent = "Cancel"
        } else {
            mappedEvent = event
        }
        var info: [String: Any] = ["event": mappedEvent, "session": session, "label": agyLabel(event, j), "project": project, "source": "agy"]
        if mappedEvent == "Stop", let path = j["transcriptPath"] as? String,
           let raw = lastAgyReply(at: path), let preview = firstSentence(from: raw) {
            info["preview"] = preview
        }
        DistributedNotificationCenter.default().postNotificationName(
            Ada.event, object: nil, userInfo: info, deliverImmediately: true)
    }

    /// Büyük transkript dosyalarının yalnız son 64 KB'lık kısmını satır satır okur.
    private static func tailLines(at path: String, maxBytes: UInt64 = 65_536) -> [String] {
        guard let fh = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? fh.close() }
        let end = fh.seekToEndOfFile()
        let offset = end > maxBytes ? end - maxBytes : 0
        fh.seek(toFileOffset: offset)
        guard let s = String(data: fh.readDataToEndOfFile(), encoding: .utf8) else { return [] }
        var lines = s.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if offset > 0 && !lines.isEmpty { lines.removeFirst() }    // ortadan kesilmiş ilk satırı at
        return lines
    }

    static func lastClaudeReply(at path: String) -> String? {
        for line in tailLines(at: path).reversed() {
            guard let d = line.data(using: .utf8),
                  let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  (j["type"] as? String) == "assistant",
                  let msg = j["message"] as? [String: Any],
                  let blocks = msg["content"] as? [[String: Any]] else { continue }
            let text = blocks.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return nil
    }

    static func lastAgyReply(at path: String) -> String? {
        for line in tailLines(at: path).reversed() {
            guard let d = line.data(using: .utf8),
                  let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  (j["type"] as? String) == "PLANNER_RESPONSE",
                  let text = (j["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            return text
        }
        return nil
    }

    /// Yanıtın markdown işaretlerinden arındırılmış ilk cümlesini döndürür (en fazla ~115 karakter).
    static func firstSentence(from raw: String) -> String? {
        // İlk anlamlı paragrafı al; kod bloklarını atla.
        var inFence = false
        var para: [String] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence { continue }
            if line.isEmpty {
                if !para.isEmpty { break }
                continue
            }
            if !para.isEmpty && (line.hasPrefix("#") || line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix(">")) {
                break
            }
            para.append(line)
        }
        var s = para.joined(separator: " ")
        guard !s.isEmpty else { return nil }
        func sub(_ pattern: String, _ template: String) {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        sub(#"^#{1,6}\s+"#, "")                                   // başlık #
        sub(#"^[-*•>]\s+"#, "")                                   // madde veya alıntı öneki
        sub(#"\[([^\]]+)\]\([^\)]+\)"#, "$1")                     // [metin](url) -> metin
        sub(#"\[\[[^\]|]+\|([^\]]+)\]\]"#, "$1")                  // [[Hedef|Görünen]] -> Görünen
        sub(#"\[\[([^\]]+)\]\]"#, "$1")                           // [[Hedef]] -> Hedef
        sub(#"https?://\S+|file://\S+"#, "")                      // çıplak bağlantılar
        sub(#"(\*\*|__|~~|`)"#, "")                               // kalın, üstü çizili, ters tırnak
        sub(#"\s+"#, " ")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        // İlk cümleyi ayır: sayı ondalığı (1.5) veya dosya adı (main.swift) bölünmesin.
        let chars = Array(s)
        var endIdx: Int? = nil
        for i in 0..<chars.count {
            let c = chars[i]
            guard c == "." || c == "!" || c == "?" else { continue }
            let atEnd = (i == chars.count - 1)
            let nextIsSpace = !atEnd && chars[i + 1] == " "
            guard atEnd || nextIsSpace else { continue }
            if c == "." {
                if i > 0 && chars[i - 1].isNumber { continue }    // 1. veya 2.3 gibi sayılar
                if i > 0 && chars[i - 1] == "." { continue }      // ... üç nokta
                if !atEnd && i + 2 < chars.count && chars[i + 2].isLowercase { continue }
            }
            endIdx = i
            break
        }
        if let end = endIdx { s = String(chars[0...end]) }
        let limit = 115
        if s.count > limit {
            let cut = String(s.prefix(limit))
            if let sp = cut.lastIndex(of: " ") {
                s = String(cut[..<sp]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-")) + "…"
            } else {
                s = cut + "…"
            }
        }
        return s.isEmpty ? nil : s
    }

    static func label(_ event: String, _ j: [String: Any]) -> String {
        switch event {
        case "PreToolUse": break
        case "Notification": return T("Onayını bekliyor", "Waiting for your approval")
        default: return T("Düşünüyor", "Thinking")
        }
        let input = j["tool_input"] as? [String: Any] ?? [:]
        let file = (input["file_path"] ?? input["notebook_path"]) as? String
        let name = file.map { URL(fileURLWithPath: $0).lastPathComponent }
        let desc = input["description"] as? String
        switch j["tool_name"] as? String ?? "" {
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return join(T("Düzenliyor", "Editing"), name)
        case "Read": return join(T("Okuyor", "Reading"), name)
        case "Bash": return join(T("Çalıştırıyor", "Running"), desc)
        case "Grep", "Glob": return T("Arıyor", "Searching")
        case "WebFetch", "WebSearch": return T("Web'de arıyor", "Browsing the web")
        case "Agent", "Task": return join(T("Ajan çalışıyor", "Running an agent"), desc)
        case "AskUserQuestion": return T("Sana soruyor", "Asking you")
        case "Skill": return join("Skill", input["skill"] as? String)
        default: return T("Çalışıyor", "Working")
        }
    }

    static func agyLabel(_ event: String, _ j: [String: Any]) -> String {
        guard event == "PreToolUse" else { return T("Düşünüyor", "Thinking") }
        let call = j["toolCall"] as? [String: Any] ?? [:]
        let args = call["args"] as? [String: Any] ?? [:]
        let tool = (call["name"] as? String ?? "").lowercased()
        let file = (args["Path"] ?? args["AbsolutePath"] ?? args["TargetFile"] ?? args["File"] ?? args["file_path"]) as? String
        let name = file.map { URL(fileURLWithPath: $0).lastPathComponent }
        switch tool {
        case "edit_file", "write_file", "replace_file_content", "multi_replace_file_content", "write_to_file":
            return join(T("Düzenliyor", "Editing"), name)
        case "read_file", "view_file", "view_file_outline", "view_code_item":
            return join(T("Okuyor", "Reading"), name)
        case "run_command", "command_status", "send_command_input", "read_terminal":
            return join(T("Çalıştırıyor", "Running"), args["toolSummary"] as? String)
        case "grep_search", "find_by_name", "list_dir", "list_resources":
            return T("Arıyor", "Searching")
        case "search_web", "read_url_content", "browser_subagent":
            return T("Web'de arıyor", "Browsing the web")
        case let t where t.hasPrefix("browser_"):
            return T("Web'de arıyor", "Browsing the web")
        case "invoke_subagent", "define_subagent", "manage_subagents", "send_message":
            return join(T("Ajan çalışıyor", "Running an agent"), args["Role"] as? String)
        case "ask_question":
            return T("Sana soruyor", "Asking you")
        case "generate_image":
            return T("Görsel üretiyor", "Generating image")
        default:
            return T("Çalışıyor", "Working")
        }
    }

    static func join(_ verb: String, _ detail: String?) -> String {
        guard let d = detail, !d.isEmpty else { return verb }
        return "\(verb) · \(d)"
    }

    static func selftest() {
        Ada.turkish = true
        func pre(_ tool: String, _ input: [String: Any]) -> String { label("PreToolUse", ["tool_name": tool, "tool_input": input]) }
        precondition(pre("Edit", ["file_path": "/a/b/main.swift"]) == "Düzenliyor · main.swift")
        precondition(pre("Bash", ["command": "ls", "description": "List files"]) == "Çalıştırıyor · List files")
        precondition(pre("Bash", ["command": "ls"]) == "Çalıştırıyor")
        precondition(pre("mcp__x__y", [:]) == "Çalışıyor")
        precondition(label("PostToolUse", [:]) == "Düşünüyor")
        precondition(label("Notification", [:]) == "Onayını bekliyor")

        func agyPre(_ tool: String, _ args: [String: Any]) -> String {
            agyLabel("PreToolUse", ["toolCall": ["name": tool, "args": args]])
        }
        precondition(agyPre("edit_file", ["Path": "/a/b/main.swift"]) == "Düzenliyor · main.swift")
        precondition(agyPre("read_file", ["Path": "/a/b/Ada.md"]) == "Okuyor · Ada.md")
        precondition(agyPre("run_command", ["CommandLine": "ls", "toolSummary": "List files"]) == "Çalıştırıyor · List files")
        precondition(agyPre("run_command", ["CommandLine": "ls"]) == "Çalıştırıyor")
        precondition(agyPre("search_web", ["query": "swift"]) == "Web'de arıyor")
        precondition(agyPre("browser_click", [:]) == "Web'de arıyor")
        precondition(agyPre("invoke_subagent", ["Role": "Codebase Researcher"]) == "Ajan çalışıyor · Codebase Researcher")
        precondition(agyPre("ask_question", [:]) == "Sana soruyor")
        precondition(agyPre("generate_image", [:]) == "Görsel üretiyor")
        precondition(agyPre("unknown_tool", [:]) == "Çalışıyor")
        precondition(agyLabel("PreInvocation", [:]) == "Düşünüyor")
        precondition(agyLabel("PostToolUse", [:]) == "Düşünüyor")

        precondition(firstSentence(from: "Serbest, [main.swift](file:///a/main.swift) güncellendi. İkinci cümle.") == "Serbest, main.swift güncellendi.")
        precondition(firstSentence(from: "**Hepsini** [[Yapı Kredi Hesabı|hesaba]] işledim!\n\n- Madde 1") == "Hepsini hesaba işledim!")
        precondition(firstSentence(from: "Sürüm 1.5 yayında. Ayrıntılar aşağıda.") == "Sürüm 1.5 yayında.")
        precondition(firstSentence(from: "```\ncode\n```\nTamamlandı?") == "Tamamlandı?")
        precondition(isClaudeSubagent(["agent_id": "a123"]))
        precondition(isClaudeSubagent(["transcript_path": "/a/b/subagents/agent-1.jsonl"]))
        precondition(!isClaudeSubagent(["session_id": "main", "transcript_path": "/a/b/main.jsonl"]))
        precondition(isAgySubagentPayload(["parentConversationId": "parent-1"]))
        precondition(isAgySubagentPayload(["nestingDepth": 1]))
        precondition(!isAgySubagentPayload(["conversationId": "main", "nestingDepth": 0]))
        print("selftest ok")
    }
}

// MARK: - Durum

final class Model: ObservableObject {
    enum Source: String, Codable { case claude, agy }

    struct Session: Codable {
        var label: String; var project: String; var start: Date; var updated: Date; var done: Date?
        var id = "", title: String? = nil, localID: String? = nil, source: Source = .claude
        /// Masaüstündeki sohbetin adı; terminal oturumunda klasörün adı.
        var name: String { title ?? (project.isEmpty ? (source == .agy ? "Gemini" : "Claude") : project) }
    }

    static let previewDelay: TimeInterval = 0.12         // bant açılırken kısa nefes
    static let previewFadeIn: TimeInterval = 0.45        // yumuşak fade-in süresi
    static let previewHold: TimeInterval = 4.5           // okuma beklemesi
    static let previewFadeOut: TimeInterval = 0.35       // kapanmadan önce yumuşak fade-out

    @Published var sessions: [String: Session] = [:]
    @Published var now = Date()
    @Published var topInset: CGFloat = 0
    @Published var expanded = false
    @Published var floating = false                  // tepeden koparılmış kapsül: üstü düz, altı az yuvarlak
    @Published var upward = false                    // kapsül ekranın altındaysa liste yukarı açılır
    @Published var snapping = false                  // sürüklenen kapsül tepedeki yapışma alanında
    @Published var hoveredID: String? = nil          // farenin üstünde durduğu satır (vurgulanır; bitenlerde × gösterilir)
    @Published var selectedID: String? = nil         // en son tıklanıp seçilen oturum
    var dragging = false, draggedAt = Date.distantPast
    var onDrag: ((Bool) -> Void)?                    // true: sürükleniyor, false: bırakıldı
    var onDismiss: (() -> Void)?                     // satır kapatılınca pencereyi tazele
    var recording = false                           // README kaydı: yıldız gerçek saatle değil, kaydın saatiyle döner

    var announced: String?                           // az önce biten oturum
    var announcedAt = Date.distantPast

    var previewID: String?                           // bitiş sonrası ilk cümle önizlemesi gösterilen oturum
    var previewFull = ""
    var previewAt = Date.distantPast

    enum Headline { case session(Session), count(Int), none }

    /// Önizleme toplam süresi: kısa bekleme + fade-in + okuma beklemesi + fade-out.
    var previewDuration: TimeInterval {
        previewFull.isEmpty ? 0 : Self.previewDelay + Self.previewFadeIn + Self.previewHold + Self.previewFadeOut
    }

    /// Biten sohbetin üst satırda kalma süresi: önizleme varsa önizleme bitene dek sürer.
    var announceDuration: TimeInterval {
        previewID == announced && !previewFull.isEmpty ? max(Ada.announceFor, previewDuration) : Ada.announceFor
    }

    /// Üst satırın altında ilk cümle önizleme bandı açık mı?
    var showingPreview: Bool {
        if expanded && !extra.isEmpty { return false }
        guard let pid = previewID, !previewFull.isEmpty,
              now.timeIntervalSince(previewAt) < previewDuration,
              case .session(let s) = headline, s.id == pid, s.done != nil else { return false }
        return true
    }

    /// Önizleme metninin o andaki fade-in / fade-out opaklığı (0...1).
    func previewOpacity(at date: Date) -> Double {
        guard !previewFull.isEmpty else { return 0 }
        let dt = date.timeIntervalSince(previewAt)
        let fadeInEnd = Self.previewDelay + Self.previewFadeIn
        let holdEnd = fadeInEnd + Self.previewHold
        let total = holdEnd + Self.previewFadeOut
        if dt <= Self.previewDelay || dt >= total { return 0 }
        if dt < fadeInEnd {
            let x = (dt - Self.previewDelay) / Self.previewFadeIn
            return x * x * (3 - 2 * x)
        }
        if dt <= holdEnd { return 1 }
        let x = (total - dt) / Self.previewFadeOut
        return x * x * (3 - 2 * x)
    }

    /// Tam cümleye göre önizleme bandının sabit yüksekliği (kelime aktıkça pencere zıplamasın).
    var previewHeight: CGFloat {
        guard showingPreview else { return 0 }
        let font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        let rect = (previewFull as NSString).boundingRect(
            with: NSSize(width: 304, height: 100),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        let lines = min(2, max(1, Int(ceil(rect.height / 16.0))))
        return 5 + CGFloat(lines) * 17 + 10
    }

    /// Çalışan oturumlar, turlarının başladığı sırayla.
    var live: [Session] {
        sessions.values.filter { $0.done == nil && now.timeIntervalSince($0.updated) < Ada.staleAfter }.sorted { $0.start < $1.start }
    }

    /// Adanın tek satırı: az önce biten oturum; tek oturum çalışıyorsa o; birden fazlaysa yalnız sayısı;
    /// hiçbiri çalışmıyorsa en son biten, yeniden başlayana kadar "Bitti" olarak kalır.
    var headline: Headline {
        if let id = announced, now.timeIntervalSince(announcedAt) < announceDuration, let s = sessions[id], s.done != nil { return .session(s) }
        let running = live
        if running.count == 1 { return .session(running[0]) }
        if running.count > 1 { return .count(running.count) }
        if let last = sessions.values.filter({ $0.done != nil }).max(by: { $0.done! < $1.done! }) { return .session(last) }
        return .none
    }

    /// Üzerine gelince açılan liste: tek satırda görünmeyen çalışan oturumlar, sonra kullanıcı kapatana kadar bekleyen tüm bitenler, en yeni üstte.
    var extra: [Session] {
        var shownID: String?
        if case .session(let s) = headline { shownID = s.id }
        let done = sessions.values.filter { $0.done != nil && $0.id != shownID }
        return live.filter { $0.id != shownID } + done.sorted { $0.done! > $1.done! }
    }

    private static let savedKey = "savedSessions"

    func loadSaved() {
        guard let data = UserDefaults.standard.data(forKey: Self.savedKey),
              let decoded = try? JSONDecoder().decode([String: Session].self, from: data) else { return }
        let filtered = decoded.filter { id, s in !(s.source == .agy && Desktop.isAgySubagent(id)) }
        sessions = filtered
        if filtered.count != decoded.count { save() }
    }

    func save() {
        guard !recording, let data = try? JSONEncoder().encode(sessions) else { return }
        UserDefaults.standard.set(data, forKey: Self.savedKey)
    }

    func dismiss(_ id: String) {
        sessions[id] = nil
        if announced == id { announced = nil; announcedAt = .distantPast }
        if previewID == id { previewID = nil; previewFull = ""; previewAt = .distantPast }
        if hoveredID == id { hoveredID = nil }
        if selectedID == id { selectedID = nil }
        save()
        now = Date()
    }

    static let rowHeight: CGFloat = 28

    /// Panelin üst kenarından aşağı y pikseldeki oturumu döndürür (aktif olmayan pencerede fare ve sağ tık için).
    func sessionAt(yFromTop y: CGFloat, height: CGFloat) -> Session? {
        let items = expanded ? extra : []
        if !upward {
            if y >= topInset && y < topInset + 32 {
                if case .session(let s) = headline { return s }
                return nil
            }
            if !items.isEmpty {
                let listTop = topInset + 37
                let idx = Int((y - listTop) / Self.rowHeight)
                if y >= listTop && idx >= 0 && idx < items.count { return items[idx] }
            }
            return nil
        } else {
            if y >= height - 32 && y <= height {
                if case .session(let s) = headline { return s }
                return nil
            }
            if !items.isEmpty {
                let listTop = height - 37 - CGFloat(items.count) * Self.rowHeight
                let idx = Int((y - listTop) / Self.rowHeight)
                if y >= listTop && idx >= 0 && idx < items.count { return items[idx] }
            }
            return nil
        }
    }

    func handle(_ info: [AnyHashable: Any]) {
        guard let event = info["event"] as? String, let id = info["session"] as? String else { return }
        let label = info["label"] as? String ?? "", project = info["project"] as? String ?? ""
        let source = Source(rawValue: info["source"] as? String ?? "") ?? sessions[id]?.source ?? .claude
        // Alt ajan ilk olayda veritabanına yazılmadan önce sızdıysa sonraki olayda sessizce temizlenir.
        if source == .agy && Desktop.isAgySubagent(id) {
            if sessions[id] != nil { dismiss(id) }
            return
        }
        let t = Date()
        switch event {
        case "Stop":
            guard var s = sessions[id], s.done == nil else { return }
            s.done = t; s.updated = t; s.label = T("Bitti", "Done")
            sessions[id] = s
            announced = id; announcedAt = t
            if let text = (info["preview"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                previewID = id
                previewFull = text
                previewAt = t
            } else {
                previewID = nil; previewFull = ""; previewAt = .distantPast
            }
            fill(id)                                 // sohbetin adı ilk turdan sonra konur
            Chime.play()
            if t.timeIntervalSince(s.start) >= Ada.flashAfter { ScreenPulse.flash() }
        case "Cancel":
            guard var s = sessions[id], s.done == nil else { return }
            s.done = t; s.updated = t; s.label = T("Durduruldu", "Stopped")
            sessions[id] = s
            if previewID == id { previewID = nil; previewFull = ""; previewAt = .distantPast }
            fill(id)
        case "SessionEnd":
            // Kullanıcı elle kapatmadıkça biten oturum listeden silinmez; yalnız hala çalışıyorsa bitmiş sayılır.
            if var s = sessions[id], s.done == nil {
                s.done = t; s.updated = t; s.label = T("Bitti", "Done")
                sessions[id] = s
            }
        default:
            if previewID == id { previewID = nil; previewFull = ""; previewAt = .distantPast }
            if event == "UserPromptSubmit" || sessions[id]?.done != nil || sessions[id] == nil {
                let old = sessions[id]
                sessions[id] = Session(label: label, project: project, start: t, updated: t, done: nil,
                                       id: id, title: old?.title, localID: old?.localID, source: source)
            } else {
                sessions[id]!.label = label; sessions[id]!.updated = t; sessions[id]!.source = source
                if sessions[id]!.project.isEmpty && !project.isEmpty { sessions[id]!.project = project }
            }
            if sessions[id]?.title == nil { fill(id) }
        }
        save()
        now = t
    }

    /// Genişlik her durumda sabit kalır; liste veya önizleme açıldığında ada yalnızca dikey genişler.
    func islandSize(notch: CGFloat, inset: CGFloat) -> CGSize {
        let w = max(340, notch + 60)
        let more = expanded ? CGFloat(extra.count) : 0
        if more > 0 {
            return CGSize(width: w, height: inset + 32 + 5 + more * Self.rowHeight + 6)
        }
        if showingPreview {
            return CGSize(width: w, height: inset + 32 + previewHeight)
        }
        return CGSize(width: w, height: inset + 32)
    }

    func fill(_ id: String) {
        guard let source = sessions[id]?.source else { return }
        let i = source == .agy ? Desktop.agyInfo(id) : Desktop.info(id)
        guard let i else { return }
        var changed = false
        if let title = i.title, !title.isEmpty, sessions[id]?.title != title { sessions[id]?.title = title; changed = true }
        if sessions[id]?.localID != i.localID { sessions[id]?.localID = i.localID; changed = true }
        if changed { save() }
    }
}

/// Claude ve Gemini masaüstü uygulamalarının oturum kayıtları: sohbetin adı ve onu açan bağlantı.
enum Desktop {
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    static let agyDBs = ["antigravity", "antigravity-cli", "antigravity-ide"].map {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/\($0)/conversation_summaries.db").path
    }
    private static var paths: [String: URL] = [:]
    private static var missedAt: [String: Date] = [:] // kaydı bulunamayan oturum en çok 30 sn'de bir yeniden aranır
    private static var agyMissedAt: [String: Date] = [:]
    private static var agySubagents: Set<String> = []

    /// Verilen AGY oturumunun bir alt ajan olup olmadığını conversation_summaries.db içinden kontrol eder.
    static func isAgySubagent(_ id: String) -> Bool {
        if agySubagents.contains(id) { return true }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for path in agyDBs where FileManager.default.fileExists(atPath: path) {
            var db: OpaquePointer?
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 100)
            var stmt: OpaquePointer?
            let sql = "SELECT nesting_depth, parent_conversation_id FROM conversation_summaries WHERE conversation_id = ? LIMIT 1"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }
            _ = id.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                let depth = sqlite3_column_int(stmt, 0)
                let parent = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                if depth > 0 || !parent.isEmpty {
                    agySubagents.insert(id)
                    return true
                }
                return false
            }
        }
        return false
    }

    static func info(_ cli: String) -> (title: String?, localID: String)? {
        // Yeni açılan sohbetin kaydına oturum kimliği biraz sonra yazılır; terminal oturumlarının hiç kaydı yoktur.
        if paths[cli] == nil && Date().timeIntervalSince(missedAt[cli] ?? .distantPast) > 30 {
            // shortcut: yeni oturumda bütün kayıtlar bir kez taranır (~30 MB); klasör çok büyürse dosya tarihine göre daraltılmalı
            let key = Data("\"cliSessionId\":\"\(cli)\"".utf8)
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" } ?? []
            paths[cli] = files.first { (try? Data(contentsOf: $0, options: .alwaysMapped))?.range(of: key) != nil }
            if paths[cli] == nil { missedAt[cli] = Date() }
        }
        guard let url = paths[cli], let d = try? Data(contentsOf: url),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let local = j["sessionId"] as? String else { return nil }
        return (j["title"] as? String, local)
    }

    /// AGY sohbet başlığını conversation_summaries.db içinden salt okunur olarak çeker.
    static func agyInfo(_ id: String) -> (title: String?, localID: String)? {
        guard Date().timeIntervalSince(agyMissedAt[id] ?? .distantPast) > 30 else { return nil }
        for path in agyDBs where FileManager.default.fileExists(atPath: path) {
            var db: OpaquePointer?
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 100)
            var stmt: OpaquePointer?
            let sql = "SELECT title FROM conversation_summaries WHERE conversation_id = ? LIMIT 1"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            _ = id.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
            if sqlite3_step(stmt) == SQLITE_ROW, let cstr = sqlite3_column_text(stmt, 0) {
                let title = String(cString: cstr).trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { return (title, id) }
            }
        }
        agyMissedAt[id] = Date()
        return nil
    }

    private static var axPrompted = false

    /// Gemini masaüstü uygulamasının kenar çubuğundaki sohbet bağlantısını Accessibility (AXLink) üzerinden tıklar.
    private static func selectGeminiChat(title: String, pid: pid_t) {
        if !AXIsProcessTrusted() {
            if !axPrompted {
                axPrompted = true
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let axApp = AXUIElementCreateApplication(pid)
            func findLink(_ el: AXUIElement, _ depth: Int) -> AXUIElement? {
                if depth > 12 { return nil }
                var roleRef: AnyObject?; AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
                if (roleRef as? String) == "AXLink" {
                    var titleRef: AnyObject?; AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &titleRef)
                    var descRef: AnyObject?; AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &descRef)
                    if (titleRef as? String) == title || (descRef as? String) == title { return el }
                }
                var childrenRef: AnyObject?
                if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let children = childrenRef as? [AXUIElement] {
                    for c in children { if let hit = findLink(c, depth + 1) { return hit } }
                }
                return nil
            }
            if let link = findLink(axApp, 0) {
                AXUIElementPerformAction(link, kAXPressAction as CFString)
            }
        }
    }

    /// Masaüstü sohbetini açar; AGY'de Gemini'yi öne getirip ilgili sohbete geçer.
    static func open(_ s: Model.Session?) {
        if s?.source == .agy {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Ada.gemini).first
            running?.activate()
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Ada.gemini) {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
            if let title = s?.title, !title.isEmpty, let pid = running?.processIdentifier {
                selectGeminiChat(title: title, pid: pid)
            }
            return
        }
        if let id = s?.localID, let url = URL(string: "claude://code/continue?session=\(id)") {
            NSWorkspace.shared.open(url)
        } else {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: Ada.claude).first {
                running.activate()
            }
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Ada.claude) {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}

// MARK: - Görünüm

struct IslandView: View {
    @ObservedObject var model: Model
    private let spinner = ["·", "✢", "✳", "✶", "✻", "✽", "✻", "✶", "✳", "✢"]
    private let orange = Color(red: 0.85, green: 0.47, blue: 0.34)
    private let geminiBlue = Color(red: 0.26, green: 0.52, blue: 0.96)

    var body: some View {
        VStack(spacing: 0) {
            if model.upward {
                Spacer(minLength: 0); secondary; headline
            } else {
                headline; secondary; Spacer(minLength: 0)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 10)
        .padding(.top, model.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(shape.fill(.black))
        .simultaneousGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in model.onDrag?(true) }
            .onEnded { _ in model.onDrag?(false) })
    }

    /// Tepedeki adanın yalnız altı 16 yuvarlak; yerinden koparılan kapsülün dört köşesi 10.
    private var shape: UnevenRoundedRectangle {
        model.floating ? UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 10)
                       : UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
    }

    @ViewBuilder private var headline: some View {
        switch model.headline {
        case .session(let s):
            let announcing = s.id == model.announced && s.done != nil && model.now.timeIntervalSince(model.announcedAt) < model.announceDuration
            line(s, highlight: announcing, inList: false)
                .frame(height: 32)
        case .count(let n):
            let live = model.live
            let hasClaude = live.contains { $0.source == .claude }
            let hasAgy = live.contains { $0.source == .agy }
            HStack(spacing: 10) {
                if hasClaude && hasAgy {
                    HStack(spacing: 2) { spinnerView(.claude, width: 12); spinnerView(.agy, width: 12) }
                } else {
                    spinnerView(hasAgy ? .agy : .claude)
                }
                Text(T("\(n) sohbet çalışıyor", "\(n) chats running")).foregroundColor(.white).lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8)
            .frame(height: 32).contentShape(Rectangle()).onTapGesture { open(live.max { $0.updated < $1.updated }) }
        case .none: EmptyView()
        }
    }

    @ViewBuilder private var secondary: some View {
        let extra = model.expanded ? model.extra : []
        if !extra.isEmpty {
            let divider = Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 8)
            if !model.upward { divider.padding(.bottom, 4) }
            ForEach(Array(extra.enumerated()), id: \.offset) { _, s in
                line(s, inList: true).frame(height: Model.rowHeight)
            }
            if model.upward { divider.padding(.top, 4) }
        } else if model.showingPreview, case .session(let s) = model.headline {
            previewBand(for: s)
        }
    }

    /// Bitiş sonrası cevabın ilk cümlesi: ayrı bir alt (veya kapsül alttaysa üst) satırda yumuşak fade-in ile belirip kapanır.
    private func previewBand(for s: Model.Session) -> some View {
        let divider = Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 8)
        return VStack(alignment: .leading, spacing: 0) {
            if !model.upward { divider.padding(.bottom, 5) }
            TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { ctx in
                let opacity = model.previewOpacity(at: model.recording ? model.now : ctx.date)
                Text(model.previewFull)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(.white.opacity(0.80))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(opacity)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, model.upward ? 5 : 8)
            .padding(.top, model.upward ? 6 : 0)
            if model.upward { divider.padding(.bottom, 4) }
        }
        .contentShape(Rectangle())
        .onTapGesture { open(s) }
    }

    /// Sürüklemenin sonundaki bırakış sohbeti açmasın; tıklanan sohbeti seçili olarak işaretler.
    private func open(_ s: Model.Session?) {
        guard !model.dragging, Date().timeIntervalSince(model.draggedAt) > 0.3 else { return }
        if let s {
            model.selectedID = s.id
            if s.source == .agy || s.localID == nil || s.title == nil { model.fill(s.id) }
            Desktop.open(model.sessions[s.id] ?? s)
        } else {
            Desktop.open(nil)
        }
    }

    /// Bir oturumun satırı: yıldız ya da onay, sohbetin adı, gri olarak o anki iş, süre (biten satırda fare üstündeyken ×).
    /// Yalnız çoklu listede sade, kenarlıksız vurgu uygulanır; üst satır saf siyah kalır.
    private func line(_ s: Model.Session, highlight: Bool = false, inList: Bool = false) -> some View {
        let hovered = model.hoveredID == s.id
        let selected = inList && model.selectedID == s.id
        let showHoverBg = inList && hovered
        let bg: Color = showHoverBg ? .white.opacity(0.14) : (selected ? .white.opacity(0.06) : .clear)
        let titleColor: Color = (!inList || hovered || selected) ? .white : .white.opacity(0.84)
        let labelColor: Color = highlight ? .green : .white.opacity(showHoverBg ? 0.78 : 0.52)

        return HStack(spacing: 10) {
            if s.done != nil {
                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            } else {
                spinnerView(s.source)
            }
            Text(s.name).foregroundColor(titleColor).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            Text(s.label).foregroundColor(labelColor).lineLimit(1).truncationMode(.tail)
                .fixedSize(horizontal: s.done != nil, vertical: false)   // "Bitti" kesilmesin; uzun ad kısalır
            Spacer(minLength: 8)
            if s.done != nil && hovered {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.70))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .highPriorityGesture(TapGesture().onEnded {
                        model.dismiss(s.id)
                        model.onDismiss?()
                    })
                    .layoutPriority(2)
            } else {
                Text(elapsed(s)).foregroundColor(.white.opacity(showHoverBg ? 0.80 : 0.52)).monospacedDigit().lineLimit(1).fixedSize()
                    .layoutPriority(2)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(bg).padding(.vertical, 1.5))
        .contentShape(Rectangle())
        .onTapGesture { open(s) }
        .animation(.easeOut(duration: 0.10), value: showHoverBg)
    }

    private func spinnerView(_ source: Model.Source, width: CGFloat = 16) -> some View {
        TimelineView(.periodic(from: .now, by: 0.12)) { ctx in
            let t = (model.recording ? model.now : ctx.date).timeIntervalSinceReferenceDate
            Text(spinner[Int(t / 0.12) % spinner.count])
                .foregroundColor(source == .agy ? geminiBlue : orange)
                .frame(width: width)
        }
    }

    private func elapsed(_ s: Model.Session) -> String {
        let sec = Int((s.done ?? model.now).timeIntervalSince(s.start))
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }
}

// MARK: - Pencere

/// Ada hiç öne gelmediği için ilk tıklama ve sağ tık da satıra ulaşsın.
final class FirstClickHost<V: View>: NSHostingView<V> {
    var onRightClick: ((NSPoint) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick {
            onRightClick(event.locationInWindow)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}

/// Sürüklerken tepede beliren kesik çizgili yapışma alanı; kapsül içine girince belirginleşir.
struct GuideView: View {
    @ObservedObject var model: Model
    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
            .strokeBorder(.white.opacity(model.snapping ? 0.9 : 0.4), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16).fill(.black.opacity(model.snapping ? 0.35 : 0.15)))
    }
}

final class Island: NSObject, NSMenuDelegate {
    let model = Model()
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let guide = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var dragOrigin: (mouse: NSPoint, frame: NSRect)?
    private let defaults = UserDefaults.standard

    /// Gizliyken ada çizilmez; çan ve ekran nabzı sürer.
    private var hidden: Bool {
        get { defaults.bool(forKey: "hidden") }
        set { defaults.set(newValue, forKey: "hidden"); status.button?.appearsDisabled = newValue; refresh() }
    }
    /// Kapsülün üst kenarının ortası; adanın tepeye göre değil, ekrana göre yeri.
    private var floatAt: NSPoint? {
        get { defaults.string(forKey: "floatAt").map(NSPointFromString) }
        set { defaults.set(newValue.map(NSStringFromPoint), forKey: "floatAt") }
    }

    override init() {
        super.init()
        for p in [panel, guide] {
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        }
        guide.ignoresMouseEvents = true
        guide.contentView = NSHostingView(rootView: GuideView(model: model))
        let host = FirstClickHost(rootView: IslandView(model: model))
        host.onRightClick = { [weak self] pt in
            guard let self else { return }
            let y = self.panel.frame.height - pt.y
            if let s = self.model.sessionAt(yFromTop: y, height: self.panel.frame.height), s.done != nil {
                self.model.dismiss(s.id)
                self.refresh()
            }
        }
        panel.contentView = host
        model.loadSaved()
        model.floating = defaults.bool(forKey: "floating") && floatAt != nil
        model.onDrag = { [weak self] moving in self?.drag(moving) }
        model.onDismiss = { [weak self] in self?.refresh() }
        refresh()

        status.button?.image = Self.glyph()
        status.button?.appearsDisabled = hidden
        status.menu = NSMenu()
        status.menu?.delegate = self

        DistributedNotificationCenter.default().addObserver(forName: Ada.event, object: nil, queue: .main) { [weak self] n in
            self?.model.handle(n.userInfo ?? [:]); self?.refresh()
        }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.model.now = Date(); self?.refresh()
        }
        // Fare adanın üstündeyse liste açılır ve biten satırda × görünür; ayrılınca kapanır. Sürüklerken açılmaz.
        Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            guard let self, self.dragOrigin == nil else { return }
            let mouse = NSEvent.mouseLocation
            let over = self.panel.isVisible && NSMouseInRect(mouse, self.panel.frame, false)
            let hovered = over ? self.model.sessionAt(yFromTop: self.panel.frame.maxY - mouse.y, height: self.panel.frame.height)?.id : nil
            if hovered != self.model.hoveredID { self.model.hoveredID = hovered }
            guard over != self.model.expanded else { return }
            if over { self.model.sessions.keys.forEach { self.model.fill($0) } }
            self.model.expanded = over; self.refresh()
        }
    }

    func refresh() {
        guard dragOrigin == nil else { return }       // sürüklerken pencereyi fare taşır
        if case .none = model.headline { panel.orderOut(nil); return }
        if hidden { panel.orderOut(nil); return }
        guard let frame = model.floating ? floatingFrame() : islandFrame() else { return }
        if panel.frame != frame { panel.setFrame(frame, display: true, animate: panel.isVisible) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func screen(at p: NSPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } }

    private func notch(_ screen: NSScreen) -> CGFloat {
        guard let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea else { return 0 }
        return screen.frame.width - l.width - r.width
    }

    /// Fare hangi ekrandaysa ada onun tepesine geçer; çentikli ekranda çentiğin altına uzar.
    private func islandFrame() -> NSRect? {
        guard let screen = screen(at: NSEvent.mouseLocation) ?? NSScreen.main else { return nil }
        let inset = screen.safeAreaInsets.top
        let size = model.islandSize(notch: notch(screen), inset: inset)
        if model.topInset != inset { model.topInset = inset }
        if model.upward { model.upward = false }
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Kapsül bırakıldığı yerde kalır; altında yer yoksa liste yukarı açılır, sayı satırı yerinden oynamaz.
    private func floatingFrame() -> NSRect? {
        guard let top = floatAt, let screen = screen(at: NSPoint(x: top.x, y: top.y - 16)) else {
            model.floating = false; return islandFrame()   // kaydedilen yer artık hiçbir ekranda değil (monitör çıkarıldı)
        }
        if model.topInset != 0 { model.topInset = 0 }
        let size = model.islandSize(notch: 0, inset: 0)
        let up = (model.expanded || model.showingPreview) && top.y - size.height < screen.visibleFrame.minY
        if model.upward != up { model.upward = up }
        return NSRect(x: top.x - size.width / 2, y: up ? top.y - 32 : top.y - size.height, width: size.width, height: size.height)
    }

    // MARK: Sürükleme

    /// Tepenin ortasında, adanın kendi yeri; kapsülün üst kenarı buraya bırakılırsa ada yeniden menü çubuğuna yapışır.
    private func snapZone(_ screen: NSScreen) -> NSRect {
        let size = model.islandSize(notch: notch(screen), inset: screen.safeAreaInsets.top)
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    private func drag(_ moving: Bool) {
        let m = NSEvent.mouseLocation
        if moving {
            if dragOrigin == nil {
                dragOrigin = (m, panel.frame)
                model.dragging = true; model.expanded = false; model.upward = false
                model.floating = true; model.topInset = 0
            }
            guard let o = dragOrigin else { return }
            let size = model.islandSize(notch: 0, inset: 0)
            let top = NSPoint(x: o.frame.midX + m.x - o.mouse.x, y: o.frame.maxY + m.y - o.mouse.y)
            panel.setFrame(NSRect(x: top.x - size.width / 2, y: top.y - size.height, width: size.width, height: size.height), display: true)
            if let s = screen(at: m) {
                let zone = snapZone(s)
                model.snapping = zone.insetBy(dx: -30, dy: -40).contains(top)
                if guide.frame != zone { guide.setFrame(zone, display: true) }
                if !guide.isVisible { guide.orderFrontRegardless(); panel.orderFrontRegardless() }   // kapsül alanın üstünde kalsın
            }
        } else {
            guard dragOrigin != nil else { return }
            dragOrigin = nil
            model.dragging = false; model.draggedAt = Date()
            guide.orderOut(nil)
            if model.snapping { model.floating = false } else { floatAt = NSPoint(x: panel.frame.midX, y: panel.frame.maxY) }
            model.snapping = false
            defaults.set(model.floating, forKey: "floating")
            refresh()
        }
    }

    // MARK: Menü çubuğu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector, on: Bool = false) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off
            menu.addItem(i)
        }
        item(hidden ? T("Adayı göster", "Show island") : T("Adayı gizle", "Hide island"), #selector(toggleHidden))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: T("Konum", "Position")))
        item(T("Menü çubuğunda", "In the menu bar"), #selector(dock), on: !model.floating)
        item(T("Serbest konum", "Free position"), #selector(undock), on: model.floating)
    }

    @objc private func toggleHidden() { hidden.toggle() }

    @objc private func dock() {
        model.floating = false; defaults.set(false, forKey: "floating"); refresh()
    }

    /// Kapsülün daha önce bırakıldığı yer yoksa ana ekranda menü çubuğunun biraz altına iner.
    @objc private func undock() {
        if floatAt == nil, let s = NSScreen.main { floatAt = NSPoint(x: s.frame.midX, y: s.visibleFrame.maxY - 40) }
        model.floating = true; defaults.set(true, forKey: "floating"); refresh()
    }

    /// Menü çubuğu simgesi: tepesinden ada sarkan kare; sistem rengine uysun diye şablon görsel.
    static func glyph() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { r in
            let box = r.insetBy(dx: 1, dy: 1)
            NSColor.black.set()
            let frame = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            frame.lineWidth = 1.2; frame.stroke()
            NSBezierPath(roundedRect: NSRect(x: box.midX - 4.5, y: box.maxY - 4.5, width: 9, height: 4.5), xRadius: 2, yRadius: 2).fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

// MARK: - Bitiş: Houra'nın ekran nabzı ve çanı

/// Bütün ekranlar üç kez beyaz yanıp söner; tıklamaları engellemez.
enum ScreenPulse {
    static func flash() {
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.level = .screenSaver
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
            v.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
            v.layer?.borderWidth = 8
            v.layer?.opacity = 0
            w.contentView = v
            w.orderFrontRegardless()
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0; a.toValue = 1; a.duration = 0.3; a.autoreverses = true; a.repeatCount = 3
            v.layer?.add(a, forKey: "pulse")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { w.orderOut(nil) }
        }
    }
}

/// Dosyasız ses: açılışta sentezlenen kısa WAV. Houra'dan ayırt edilsin diye notalar farklı (Sol ve Do).
enum Chime {
    private static let rate = 44_100.0
    private static let length = 2.5
    private static let attack = 0.02
    private static let decay = 0.5
    private static let tones: [(freq: Double, amp: Double, delay: Double)] = [(784, 0.14, 0), (1047, 0.11, 0.18)]
    private static var sound: NSSound?

    static func play() {
        sound = NSSound(data: wav())
        sound?.volume = 0.5
        sound?.play()
    }

    static func wav() -> Data {
        let n = Int(length * rate)
        var pcm = Data(capacity: n * 2)
        for i in 0..<n {
            let t = Double(i) / rate
            var v = 0.0
            for tone in tones where t >= tone.delay {
                let u = t - tone.delay
                v += tone.amp * min(1, u / attack) * exp(-u / decay) * sin(2 * .pi * tone.freq * u)
            }
            v *= min(1, (length - t) / 0.3)
            var s = Int16(max(-1, min(1, v)) * 32_767).littleEndian
            withUnsafeBytes(of: &s) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func put<T: FixedWidthInteger>(_ x: T) { var le = x.littleEndian; withUnsafeBytes(of: &le) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + pcm.count)); d.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(UInt32(pcm.count))
        return d + pcm
    }
}

/// Önizleme: çalışan, biten ve çentikli ekrandaki hali tek PNG'de.
@MainActor enum Snapshot {
    static func write(_ path: String) {
        let t = Date()
        func model(_ label: String, done: Bool, inset: CGFloat, source: Model.Source = .claude) -> Model {
            let m = Model()
            m.sessions = ["a": .init(label: label, project: "Ada", start: t - 83, updated: t, done: done ? t : nil, id: "a", source: source)]
            m.now = t; m.topInset = inset
            return m
        }
        let view = VStack(spacing: 24) {
            IslandView(model: model("Düzenliyor · main.swift", done: false, inset: 0)).frame(width: 340, height: 32)
            IslandView(model: model("Çalıştırıyor · Build the app", done: false, inset: 0, source: .agy)).frame(width: 340, height: 32)
            IslandView(model: {
                let m = model("Bitti", done: true, inset: 0, source: .agy)
                m.sessions["a"]!.title = "Oyun Güncellemesi"
                m.announced = "a"; m.announcedAt = t - 2
                m.previewID = "a"; m.previewAt = t - 2; m.recording = true
                m.previewFull = "Hepsini kuruşu kuruşuna işledim ve yeni notu da açtım."
                return m
            }()).frame(width: 340, height: 32 + 49)
            IslandView(model: {
                let m = model("Bitti", done: true, inset: 0)
                m.hoveredID = "a"
                return m
            }()).frame(width: 340, height: 32)
            IslandView(model: model("Çalıştırıyor · Build the app", done: false, inset: 32)).frame(width: 340, height: 64)
            IslandView(model: {
                let m = model("Düzenliyor · main.swift", done: false, inset: 0)
                m.sessions["a"]!.title = "Houra break screen ve session editing"
                m.sessions["b"] = .init(label: "Web'de arıyor", project: "Sebo Mind Base", start: t - 120, updated: t, done: nil,
                                        id: "b", title: "Gemini API ADA Entegrasyonu", source: .agy)
                m.expanded = true; m.selectedID = "b"; m.hoveredID = "a"
                return m
            }()).frame(width: 340, height: 32 + 5 + 2 * Model.rowHeight + 6)
            // Kapsül: tek sohbet, fareyle aşağı açılan ve ekranın altında yukarı açılan liste.
            ForEach([false, true], id: \.self) { up in
                IslandView(model: {
                    let m = model("Düzenliyor · main.swift", done: false, inset: 0)
                    m.sessions["b"] = .init(label: "Çalıştırıyor · Render", project: "psyleri", start: t - 400, updated: t, id: "b", title: "psyleri önizleme")
                    m.sessions["c"] = .init(label: "Bitti", project: "Houra", start: t - 900, updated: t - 60, done: t - 60, id: "c", title: "Houra esneme")
                    m.floating = true; m.expanded = true; m.upward = up; m.selectedID = "b"; m.hoveredID = "c"
                    return m
                }()).frame(width: 340, height: 32 + 5 + 3 * Model.rowHeight + 6)
            }
            IslandView(model: { let m = model("Bitti", done: true, inset: 0); m.floating = true; return m }()).frame(width: 340, height: 32)
        }.padding(24).background(Color(red: 0.02, green: 0.05, blue: 0.3))
        let r = ImageRenderer(content: view); r.scale = 2
        let rep = NSBitmapImageRep(cgImage: r.cgImage!)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - Açılış

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let island = Island()
app.run()
