import AVFoundation

@main struct DesktopAccessTests {
    static func main() {
        typealias Permission = PermissionState.Permission
        precondition(Permission.allCases == [.microphone, .screen, .control])
        let fresh = PermissionState(desktop: .init(screen: false, accessibility: false, input: false),
                                    microphone: .notDetermined)
        precondition(fresh.summary == "Mic Not requested    Screen Off    Control Off")
        precondition(fresh.desktop.summary(microphone: "optional").hasPrefix("Mic optional"))
        precondition(fresh.next(after: []) == .microphone)
        precondition(fresh.next(after: [.microphone]) == .screen)
        precondition(fresh.next(after: [.screen]) == .control)
        precondition(fresh.next(after: [.microphone, .screen]) == .control)
        precondition(Local.commands("Show a note saying Take a break") == [Step("say", "Take a break")])
        let micStates: [AVAuthorizationStatus] = [.notDetermined, .authorized, .denied, .restricted]
        for screen in [false, true] {
            for ax in [false, true] {
                for post in [false, true] {
                    for mic in micStates {
                        let access = PermissionState(desktop: DesktopAccess(screen: screen, accessibility: ax, input: post), microphone: mic)
                        let next = access.next(after: [])
                        if screen { precondition(next == (ax && post ? nil : .control)) }
                        if !screen && ax && post { precondition(next == .screen) }
                        if mic != .notDetermined { precondition(next != .microphone) }
                        precondition(access.ready == (screen && ax && post))
                        precondition(access.completed == [screen, ax && post].filter { $0 }.count)
                        precondition((access.status(.screen) == .enabled) == screen)
                        precondition((access.status(.control) == .enabled) == (ax && post))
                        precondition((access.status(.control) == .partial) == (ax && !post))
                        precondition((access.status(.microphone) == .enabled) == (mic == .authorized))
                        precondition(access.action(.microphone, attempted: false) ==
                            (mic == .restricted ? .none : mic == .notDetermined ? .request : .settings))
                        precondition(access.action(.screen, attempted: false) == (screen ? .settings : .request))
                        precondition(access.action(.control, attempted: false) == (ax ? .settings : .request))
                        for item in [PermissionState.Permission.screen, .control] {
                            precondition(access.action(item, attempted: true) == .settings)
                        }
                    }
                }
            }
        }
        print("Passed 32 desktop access combinations")
        webDocuments()
    }

    private static func webDocuments() {
        let address = "https://example.invalid/board?seed=43#play"
        let digest = WebDocument.location(address as CFString)
        let url = CFURLCreateWithString(nil, address as CFString, nil)
        precondition(digest != nil && digest == WebDocument.location(url))
        for different in ["https://example.invalid/board?seed=44#play", "https://example.invalid/board?seed=43#menu",
                          "http://example.invalid/board?seed=43#play", "https://other.invalid/board?seed=43#play"] {
            precondition(WebDocument.location(different as CFString) != digest)
        }
        for invalid in ["", "about:blank", "file:///example.board", "javascript:undefined", "https://",
                        "https://example.invalid/bad path", "https://example.invalid/a\u{202E}b",
                        "https://example.invalid/%", "https://%20", "https://%00", "https://%0A", "https://a%2fb",
                        "https://example.invalid/" + String(repeating: "x", count: 16_384)] {
            precondition(WebDocument.location(invalid as CFString) == nil)
        }
        var userInfo = URLComponents(string: "https://example.invalid/board")!
        userInfo.user = "test"
        precondition(WebDocument.location(userInfo.string! as CFString) == nil)
        userInfo.password = "x"
        precondition(WebDocument.location(userInfo.string! as CFString) == nil)
        precondition(WebDocument.location(nil) == nil && WebDocument.location(17 as NSNumber) == nil)

        typealias Link = (role: String, parent: Int)
        let tree: [Int: Link] = [1: ("AXTextArea", 2), 2: ("AXWebArea", 3), 3: ("AXGroup", 4),
                                 4: ("AXWebArea", 5), 5: ("AXGroup", 10), 6: ("AXList", 10)]
        func pages(_ tree: [Int: Link], from field: Int = 1, to window: Int = 10) -> [Int]? {
            WebDocument.areas(from: field, to: window, same: ==) { tree[$0] }
        }
        precondition(pages(tree) == [2, 4])
        precondition(pages(tree, from: 4) == [4] && pages(tree, from: 6) == [])
        precondition(pages(tree, to: 11) == nil)
        for invalid in [1, 2, 3, 4, 5] {
            var broken = tree
            broken.removeValue(forKey: invalid)
            precondition(pages(broken) == nil)
        }
        var cycle = tree
        cycle[5] = ("AXGroup", 2)
        precondition(pages(cycle) == nil)
        let deep = Dictionary(uniqueKeysWithValues: (0..<25).map { ($0, (role: "AXGroup", parent: $0 + 1)) })
        precondition(pages(deep, from: 0, to: 25) == nil)
        print("Browser document URL, exact window ancestry, nested frames and bounded failures passed")
    }
}
