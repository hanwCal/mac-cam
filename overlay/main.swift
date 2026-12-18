// mac-cam overlay: while the camera is on, draws a red frame around every
// screen and a "CAMERA LIVE" banner at the top, above all other apps.
// It is click-through, so it never blocks work. It asks MediaMTX's local
// status API once a second whether the camera path is online.
//
// It also closes viewer sessions that have gone quiet. MediaMTX keeps a
// session for about 30 s after the viewer's page is closed, which keeps the
// camera on; closing it here lets the camera stop within a few seconds.

import AppKit

let pathName = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "cam"
let api = "http://127.0.0.1:9997/v3"
let statusURL = URL(string: "\(api)/paths/get/\(pathName)")!

final class BorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 4, dy: 4))
        path.lineWidth = 8
        path.stroke()
    }
}

final class Overlay: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var labels: [NSTextField] = []
    var live = false
    var text = ""
    var quietPolls = 0
    let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        return URLSession(configuration: c)
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuild),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
        poll()
    }

    func poll() {
        session.dataTask(with: statusURL) { [weak self] data, _, _ in
            var online = false
            var readers = 0
            if let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                online = (obj["online"] as? Bool) ?? (obj["ready"] as? Bool) ?? false
                readers = (obj["readerCount"] as? Int) ?? (obj["readers"] as? [Any])?.count ?? 0
            }
            DispatchQueue.main.async {
                self?.update(online: online, readers: readers)
                if online && readers > 0 { self?.checkQuiet() } else { self?.quietPolls = 0 }
            }
        }.resume()
    }

    // Camera is on and sessions exist, but nobody has fetched video for a
    // while (MediaMTX has already closed the HLS muxer): close the sessions.
    func checkQuiet() {
        getItems("\(api)/hlsmuxers/list") { [weak self] muxers in
            guard let self = self else { return }
            if muxers.contains(where: { ($0["path"] as? String) == pathName }) {
                self.quietPolls = 0
                return
            }
            self.quietPolls += 1
            if self.quietPolls < 3 { return }
            self.quietPolls = 0
            self.getItems("\(api)/hlssessions/list") { sessions in
                for s in sessions where (s["path"] as? String) == pathName {
                    guard let id = s["id"] as? String,
                          let url = URL(string: "\(api)/hlssessions/kick/\(id)") else { continue }
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    self.session.dataTask(with: req).resume()
                }
            }
        }
    }

    func getItems(_ url: String, _ done: @escaping ([[String: Any]]) -> Void) {
        session.dataTask(with: URL(string: url)!) { data, _, _ in
            var items: [[String: Any]] = []
            if let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                items = (obj["items"] as? [[String: Any]]) ?? []
            }
            DispatchQueue.main.async { done(items) }
        }.resume()
    }

    func update(online: Bool, readers: Int) {
        let newText: String
        if readers == 1 {
            newText = "●  CAMERA LIVE  ·  1 person is watching"
        } else if readers > 1 {
            newText = "●  CAMERA LIVE  ·  \(readers) people are watching"
        } else {
            newText = "●  CAMERA LIVE  ·  camera is still on"
        }
        if online == live && newText == text { return }
        live = online
        text = newText
        if live {
            if windows.isEmpty { build() }
            labels.forEach { $0.stringValue = text }
            windows.forEach { $0.orderFrontRegardless() }
        } else {
            teardown()
        }
    }

    @objc func rebuild() {
        teardown()
        if live {
            build()
            labels.forEach { $0.stringValue = text }
            windows.forEach { $0.orderFrontRegardless() }
        }
    }

    func teardown() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        labels.removeAll()
    }

    func build() {
        for screen in NSScreen.screens {
            let frame = screen.frame
            let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.setFrame(frame, display: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let root = BorderView(frame: NSRect(origin: .zero, size: frame.size))
            w.contentView = root

            let pillW: CGFloat = 460, pillH: CGFloat = 36
            // Sit just under the menu bar (and the notch).
            let top = screen.visibleFrame.maxY - frame.minY
            let pill = NSView(frame: NSRect(x: (frame.width - pillW) / 2, y: top - pillH - 10,
                                            width: pillW, height: pillH))
            pill.wantsLayer = true
            pill.layer?.backgroundColor = NSColor.systemRed.cgColor
            pill.layer?.cornerRadius = pillH / 2

            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 16, weight: .bold)
            label.textColor = .white
            label.alignment = .center
            label.frame = NSRect(x: 0, y: (pillH - 21) / 2, width: pillW, height: 21)
            pill.addSubview(label)
            root.addSubview(pill)

            windows.append(w)
            labels.append(label)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Overlay()
app.delegate = delegate
app.run()
