import SwiftUI
import CryptoKit

enum KeyStatus: String {
    case missing = "Add an API key"
    case found = "Key found"
    case checking = "Checking…"
    case verified = "Key verified"
    case invalid = "Key rejected"
    case exhausted = "Spending limit reached"
    case unavailable = "Couldn’t verify key"

    struct Limit: Equatable {
        let remaining, limit: Double
        var description: String {
            String(format: "$%.4f left of $%.4f", remaining, limit)
        }
    }
    static func inspect(code: Int, data: Data) -> (status: Self, budget: Limit?) {
        if code == 401 || code == 403 { return (.invalid, nil) }
        if code == 402 { return (.exhausted, nil) }
        struct Response: Decodable {
            struct Details: Decodable {
                let label: String
                let limit, limit_remaining: Double?
            }
            let data: Details
        }
        guard code == 200, let result = try? JSONDecoder().decode(Response.self, from: data)
        else { return (.unavailable, nil) }
        let key = result.data
        let status: Self = key.limit_remaining.map { $0 <= 0 ? .exhausted : .verified } ?? .verified
        guard let max = key.limit, let left = key.limit_remaining, left >= 0, left <= max,
              max.isFinite, left.isFinite else { return (status, nil) }
        return (status, Limit(remaining: left, limit: max))
    }
}

/// The only outbound request here is an explicit key check. No model call or content.
@MainActor final class Connection: ObservableObject {
    @Published private(set) var status = KeyStatus.missing
    @Published var sharing = SavedPreferences.Sharing.disconnected
    @Published private(set) var checkedLimit: KeyStatus.Limit?
    private var fingerprint: SHA256.Digest?
    private var check: Task<Void, Never>?

    func refresh() { refresh(Router.credential()) }

    private func refresh(_ key: String?) {
        let next = key.map { SHA256.hash(data: Data($0.utf8)) }
        guard next != fingerprint else { return }
        check?.cancel()
        checkedLimit = nil
        fingerprint = next
        status = next == nil ? .missing : .found
    }

    func verify() {
        let key = Router.credential()
        refresh(key)
        guard let key, status != .checking else { return }
        checkedLimit = nil
        status = .checking
        check = Task { [weak self] in
            var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!)
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 10
            let result: (status: KeyStatus, budget: KeyStatus.Limit?)
            do {
                let (data, response) = try await Router.transport.data(for: request)
                result = KeyStatus.inspect(code: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
            } catch { result = (.unavailable, nil) }
            self?.refresh()
            guard !Task.isCancelled else { return }
            self?.checkedLimit = result.budget
            self?.status = result.status
        }
    }

    // zsh's hidden prompt keeps the actual key out of the command and shell history.
    static let install = #"""
    (
      emulate -L zsh
      set +x +a
      umask 077
      file=~/.env
      bytes=0
      if [[ -e "$file" || -L "$file" ]]; then
        if [[ -L "$file" || ! -f "$file" || ! -O "$file" || ! -w "$file" ]] ||
           [[ $(stat -f %l "$file") != 1 ]] || ! bytes=$(stat -f %z "$file") ||
           (( bytes > 1048576 )) || ! iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1; then
          echo 'No key saved. Check that ~/.env is your own unlinked UTF-8 file up to 1 MiB.'
          exit 1
        fi
        LC_ALL=C grep -Eq $'^(\xef\xbb\xbf)?[ \t]*(export[ \t]+)?OPENROUTER_API_KEY[ \t]*=' "$file"
        case $? in
          0) echo 'Key already listed. Edit it with nano ~/.env'; exit 0 ;;
          1) ;;
          *) echo 'Could not check ~/.env. No key saved.'; exit 1 ;;
        esac
      fi
      if read -rs 'key?Paste OpenRouter API key here and press Return: ' &&
         [[ "$key" =~ ^sk-or-[a-zA-Z0-9_-]+$ ]] && (( ${#key} <= 4096 )); then
        line=$'\nOPENROUTER_API_KEY='"$key"$'\n'
        if (( bytes + ${#line} > 1048576 )); then echo 'No key saved. ~/.env would exceed 1 MiB.'; exit 1; fi
        touch "$file" && chmod 600 "$file" && printf '%s' "$line" >> "$file" && echo 'Saved. Choose Check key in FRIDAY.'
      else
        echo 'No key saved.'
      fi
    )
    """#
}

struct KeyRow: View {
    @ObservedObject var connection: Connection
    let setConnected: (Bool) -> Void
    @State private var help = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            key
            if connection.sharing != .disconnected {
                HStack {
                    Label(connection.sharing == .connected ? "Sharing with DeepSeek is authorized."
                          : "Previous consent covers up to two images per request.", systemImage: "cloud")
                    Spacer()
                    Button("Disconnect") { setConnected(false) }.buttonStyle(.link)
                        .help("Stop sharing immediately, even if you close Settings without saving")
                }
            }
            if connection.sharing != .connected {
                if connection.status == .verified {
                    Text("DeepSeek via OpenRouter can receive requests, recent text, speech transcripts, instructions, app activity and up to four screen images per request. Audio stays on this Mac. Charges may apply. Access lasts until you disconnect.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Connect FRIDAY") { setConnected(true) }
                        .buttonStyle(.glassProminent).foregroundStyle(.white)
                } else {
                    Text("Check your key to connect FRIDAY. Verification contacts OpenRouter without sending screen images or commands.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(.callout)
    }

    private var key: some View {
        HStack(spacing: 10) {
            Image(systemName: connection.status == .verified ? "checkmark.circle.fill" : "key.fill")
                .foregroundStyle(connection.status == .verified ? Color.green : .secondary)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("OpenRouter").fontWeight(.semibold)
                Text(connection.status.rawValue).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if connection.status != .missing {
                Button("Check key") { connection.verify() }
                    .buttonStyle(.glass).disabled(connection.status == .checking)
                    .help("Verify with OpenRouter without sending screen images or starting a model request")
            }
            Button { help = true } label: {
                if connection.status == .missing { Text("Set up key") }
                else { Image(systemName: "info.circle").accessibilityLabel("API key help") }
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $help) { instructions }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            connection.refresh()
        }
        .task {
            while !Task.isCancelled {
                connection.refresh()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect OpenRouter").font(.headline)
            Link("Get an API key ↗", destination: URL(string: "https://openrouter.ai/settings/keys")!)
            Text("Paste the command in Terminal (zsh). At the hidden prompt, paste your API key and press Return. This adds the key to ~/.env and limits file access to your account.")
            Button(copied ? "Command copied" : "Copy Terminal command", systemImage: copied ? "checkmark" : "terminal") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(Connection.install, forType: .string)
            }.buttonStyle(.glass)
            DisclosureGroup("Show command") {
                ScrollView {
                    Text(Connection.install).font(.caption.monospaced()).textSelection(.enabled)
                }.frame(height: 180)
            }
            Text("Already listed? Edit the entry with nano ~/.env. An environment variable takes priority.").textSelection(.enabled)
            Text("Choose Check key to verify with OpenRouter. No images or instructions are sent. Choose Connect FRIDAY to authorize visual assistance.")
                .foregroundStyle(.secondary)
        }.frame(width: 340).fixedSize(horizontal: false, vertical: true).padding(20)
        .onDisappear { copied = false }
    }
}
