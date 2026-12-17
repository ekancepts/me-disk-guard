import AppKit
import DiskCore
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { AppModel.shared.start() }

    func applicationWillTerminate(_ notification: Notification) { Shell.stopAll() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        AppModel.shared.showWindow()
        return false
    }
}

@main
struct DiskGuardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            Text("\(model.usage.used.size) used of \(model.usage.total.size)")
            Text(model.isOver
                 ? "Clear \(model.usage.bytesOver(limit: model.limit).size) to get under \(Int(model.limit))%"
                 : "Alert at \(Int(model.limit))%")
            Divider()
            Button("See what to clear…") { model.showWindow() }
            Divider()
            Button("Quit mE - Disk Guard") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: model.isOver ? "exclamationmark.triangle.fill" : "internaldrive")
            Text("\(Int(model.usage.percent))%")
        }
    }
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section { header }
            Section("Alert") { limitControls }
            if let message = model.message {
                Section {
                    HStack(alignment: .top) {
                        Text(message).textSelection(.enabled)
                        Spacer()
                        Button("OK") { model.message = nil }
                    }
                }
            }
            Section {
                if model.scanning {
                    Text("Still measuring: \(model.measuring.joined(separator: ", "))")
                        .foregroundStyle(.secondary)
                } else if model.items.isEmpty {
                    Text("Nothing over 100 MB to clear.").foregroundStyle(.secondary)
                }
                ForEach(model.items.filter { !$0.isGuide }) { ItemRow(model: model, item: $0) }
            } header: {
                HStack {
                    Text("Safe to clear here")
                    Spacer()
                    if model.scanning { ProgressView().controlSize(.small) }
                    Button("Scan again") { model.scan() }.disabled(model.scanning)
                }
            } footer: {
                Text("Files that apps make or download again. Each one asks before it deletes.")
            }
            let guides = model.items.filter(\.isGuide)
            if !guides.isEmpty {
                Section {
                    ForEach(guides) { ItemRow(model: model, item: $0) }
                } header: {
                    Text("Check these yourself")
                } footer: {
                    Text("These can hold things you need, so mE - Disk Guard never deletes them.")
                }
            }
            Section("Your biggest folders") { biggest }
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, minHeight: 480)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(model.usage.percent))% used").font(.largeTitle.bold())
                Spacer()
                Text("\(model.usage.free.size) free of \(model.usage.total.size)").foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(model.isOver ? Color.red : Color.accentColor)
                        .frame(width: g.size.width * model.usage.percent / 100)
                    Rectangle().fill(.primary).frame(width: 2, height: 18)
                        .offset(x: g.size.width * model.limit / 100)
                }
            }
            .frame(height: 12)
            .accessibilityHidden(true)
            Text(model.isOver
                 ? "Over your limit. Clear \(model.usage.bytesOver(limit: model.limit).size) to get back under \(Int(model.limit))%."
                 : "Under your limit of \(Int(model.limit))%.")
            if model.usage.purgeable > 1_000_000_000 {
                Text("macOS can free another \(model.usage.purgeable.size) by itself when it needs to.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var limitControls: some View {
        Slider(value: $model.limit, in: 50...95, step: 1) {
            Text("Alert me at \(Int(model.limit))% (\((Int64(Double(model.usage.total) * model.limit / 100)).size) used)")
                .monospacedDigit()
        } onEditingChanged: { editing in
            if !editing { model.limitChanged() }
        }
        Toggle("Start at login", isOn: $atLogin)
            .onChange(of: atLogin) { _, on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch { model.message = "Could not change the login setting: \(error.localizedDescription)" }
                atLogin = SMAppService.mainApp.status == .enabled
            }
    }

    @ViewBuilder private var biggest: some View {
        if model.findingFolders {
            HStack {
                ProgressView().controlSize(.small)
                Text("Walking your home folder. This can take several minutes; you can close this window.")
            }
        } else {
            HStack {
                Text(model.folders == nil ? "Finds folders over 3 GB anywhere in your home folder. macOS may ask for access to some folders." : "Folders over 3 GB. Nothing here is deleted for you.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button(model.folders == nil ? "Find them" : "Find again") { model.findFolders() }
            }
        }
        ForEach(model.folders ?? []) { folder in
            HStack {
                Text((folder.path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1).truncationMode(.middle).help(folder.path)
                Spacer()
                Text(folder.bytes.size).monospacedDigit().foregroundStyle(.secondary)
                Button("Show") { reveal(URL(fileURLWithPath: folder.path)) }
            }
        }
    }
}

private func reveal(_ url: URL) { NSWorkspace.shared.open(url) }

struct ItemRow: View {
    @ObservedObject var model: AppModel
    let item: CleanItem
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).fontWeight(.medium)
                Text(item.about).font(.callout).foregroundStyle(.secondary)
                if item.isGuide { Text("How: \(item.how)").font(.callout) }
                if case .guide(let command?) = item.action {
                    HStack {
                        Text(command).font(.callout.monospaced()).textSelection(.enabled)
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                            copied = true
                        }
                        .controlSize(.small)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text(item.bytes?.size ?? "Size hidden").monospacedDigit()
                HStack {
                    if let url = item.reveal { Button("Show") { reveal(url) } }
                    if !item.isGuide {
                        if model.clearing == item.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Clear…") { model.clear(item) }.disabled(model.clearing != nil)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
