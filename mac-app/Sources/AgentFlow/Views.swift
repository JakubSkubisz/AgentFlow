import SwiftUI

// MARK: - Menu-bar panel

struct MenuPanel: View {
    @ObservedObject var helper: Helper

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Header(helper: helper)
            Divider()
            if helper.isReady {
                TaskCard(helper: helper)
                Divider()
                FolderList(helper: helper)
                Divider()
                Settings(helper: helper)
            } else {
                SetupStep(helper: helper)
            }
            if let m = helper.message {
                Text(m).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Log") { helper.openLog() }
                Button("Remove…") { helper.uninstall() }
                Spacer()
                Button("Quit") { helper.stopBridge(); NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 320)
    }
}

struct Header: View {
    @ObservedObject var helper: Helper

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "applewatch.radiowaves.left.and.right")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("AgentFlow").font(.headline)
                HStack(spacing: 5) {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var dotColor: Color {
        switch helper.phase {
        case .running: return helper.status?.server == "unreachable" ? .orange : .green
        case .paused: return .gray
        case .starting, .settingUp, .pairing: return .yellow
        default: return .red
        }
    }

    private var subtitle: String {
        switch helper.phase {
        case .running:
            if helper.status?.server == "unreachable" { return "Can't reach the AgentFlow server" }
            if let plan = helper.status?.claude?.plan, helper.status?.claude?.loggedIn == true {
                return "Connected · Claude Code (\(plan))"
            }
            if helper.status?.claude?.loggedIn == false { return "Claude Code isn't signed in" }
            return "Connected"
        case .paused: return "Paused: the watch can't use this Mac"
        case .starting: return "Starting…"
        case .settingUp: return "Setting up…"
        case .needClaude: return "Claude Code needed"
        case .needSignIn: return "Sign in to Claude Code"
        case .needFolders: return "Pick folders"
        case .pairing, .pairingExpired: return "Pair this Mac"
        case .problem: return "Needs attention"
        }
    }
}

struct TaskCard: View {
    @ObservedObject var helper: Helper

    var body: some View {
        if helper.phase == .paused {
            Label("Paused. Resume to take requests from your watch.", systemImage: "pause.circle")
                .font(.callout).foregroundStyle(.secondary)
        } else if let t = helper.status?.task {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(t.agent ?? "Task").font(.callout.weight(.semibold))
                    if let p = t.project { Text("· \(p)").font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    if let s = t.started_at {
                        Text(Date(timeIntervalSince1970: s), style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if let a = t.approval {
                    Label("Waiting for you on the watch: \(a)", systemImage: "applewatch")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text(t.step ?? "Working").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ready. Ask from your watch.").font(.callout)
                if let l = helper.status?.last_task, let at = l.at {
                    HStack(spacing: 4) {
                        Image(systemName: l.ok == true ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(l.ok == true ? .green : .orange)
                        Text("\(l.agent ?? "Last task"): \(l.summary ?? "")").lineLimit(1)
                        Spacer()
                        Text(Date(timeIntervalSince1970: at), style: .relative).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
        }
    }
}

struct FolderList: View {
    @ObservedObject var helper: Helper

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Folders Claude Code can use").font(.caption).foregroundStyle(.secondary)
            ForEach(helper.folders) { f in
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(f.name).font(.callout)
                        Text(f.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button { helper.removeFolder(f) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Stop letting Claude Code use this folder")
                }
            }
            Button { helper.addFolders() } label: { Label("Add folder…", systemImage: "plus") }
                .buttonStyle(.borderless)
        }
    }
}

struct Settings: View {
    @ObservedObject var helper: Helper

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Type on Mac", isOn: Binding(
                get: { helper.status?.dictation ?? true },
                set: { helper.setDictation($0) }))
            if (helper.status?.dictation ?? true) && !helper.typingAllowed {
                Button("Allow typing (Accessibility)…") { helper.askForTyping() }
                    .buttonStyle(.link).font(.caption)
            }
            Toggle("Start at login", isOn: Binding(
                get: { helper.loginItemOn },
                set: { helper.setLoginItem($0) }))
            Button(helper.phase == .paused ? "Resume" : "Pause") { helper.setPaused(helper.phase != .paused) }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

// MARK: - Setup steps (shown in the panel and in the first-run window)

struct SetupStep: View {
    @ObservedObject var helper: Helper

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch helper.phase {
            case .starting:
                ProgressView().controlSize(.small)
            case .settingUp:
                HStack { ProgressView().controlSize(.small); Text("Setting up. About a minute the first time.") }
            case .needClaude:
                Text("AgentFlow uses your own Claude Code, so usage counts against your Claude plan or key, never AgentFlow.")
                Text("Install Claude Code with Anthropic's instructions, then click Check again.").foregroundStyle(.secondary)
                HStack { Button("Open instructions") { helper.openInstallPage() }; check }
            case .needSignIn:
                Text("Sign in to Claude Code with your Claude account.")
                Text("A Terminal window opens with Anthropic's own sign-in. AgentFlow never sees it. When you're signed in, close it and click Check again.")
                    .foregroundStyle(.secondary)
                HStack { Button("Sign in…") { helper.openSignIn() }; check }
            case .needFolders:
                Text("Pick the project folders Claude Code may work in. It can't touch anything else.")
                Button("Choose folders…") { helper.addFolders() }.keyboardShortcut(.defaultAction)
            case .pairing(let code):
                Text("On your iPhone open AgentFlow → Setup → Devices → Add a watch or Mac, and enter:")
                if let code {
                    Text("\(code.prefix(3)) \(code.suffix(3))")
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                    Text("This updates by itself when it's done.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            case .pairingExpired:
                Text("The code expired before it was entered.")
                Button("Get a new code") { helper.startPairing() }.keyboardShortcut(.defaultAction)
            case .problem(let text):
                Text(text)
                Button("Try again") { Task { await helper.boot() } }
            case .running, .paused:
                EmptyView()
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var check: some View {
        Button("Check again") { Task { await helper.boot() } }.keyboardShortcut(.defaultAction)
    }
}

struct SetupWindowView: View {
    @ObservedObject var helper: Helper

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "applewatch.radiowaves.left.and.right").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Set up AgentFlow").font(.title2.weight(.semibold))
                    Text("Use Claude Code on this Mac from your watch.").foregroundStyle(.secondary)
                }
            }
            if helper.isReady {
                Label("All set. AgentFlow lives in the menu bar at the top of the screen.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                SetupStep(helper: helper)
            }
            if let m = helper.message { Text(m).foregroundStyle(.orange) }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(minHeight: 300, alignment: .top)
    }
}
