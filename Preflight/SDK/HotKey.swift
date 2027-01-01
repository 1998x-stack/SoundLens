import AppKit
import Carbon.HIToolbox

private let signature: OSType = 0x534c5052

@MainActor private var received = false

@MainActor private func finish(_ success: Bool) {
    received = success
    NSApp.stop(nil)
    // Wake the application loop even when the timeout fires between events.
    if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero,
                                     modifierFlags: [], timestamp: 0, windowNumber: 0,
                                     context: nil, subtype: 0, data1: 0, data2: 0) {
        NSApp.postEvent(wake, atStart: true)
    }
}

private func onPress(_ next: EventHandlerCallRef?, _ event: EventRef?,
                     _ context: UnsafeMutableRawPointer?) -> OSStatus {
    var key = EventHotKeyID()
    guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                            EventParamType(typeEventHotKeyID), nil,
                            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
          key.signature == signature, key.id == 1 else { return OSStatus(eventNotHandledErr) }
    Task { @MainActor in finish(true) }
    return noErr
}

// Exercise only this process's Carbon event target. No hardware key is generated.
@MainActor private func sendFixture(_ value: UInt32) -> OSStatus {
    var event: EventRef?
    let status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                GetCurrentEventTime(), 0, &event)
    guard status == noErr, let event else { return status }
    defer { ReleaseEvent(event) }
    var key = EventHotKeyID(signature: signature, id: value)
    let result = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID),
                                   MemoryLayout<EventHotKeyID>.size, &key)
    guard result == noErr else { return result }
    return SendEventToEventTarget(event, GetApplicationEventTarget())
}

@main
enum HotKey {
    @MainActor static func main() {
        setbuf(stdout, nil)
        alarm(60)
        let listen = CommandLine.arguments.dropFirst().elementsEqual(["--listen"])
        let fixture = CommandLine.arguments.dropFirst().elementsEqual(["--self-test"])
        guard listen || fixture || CommandLine.arguments.count == 1 else { exit(64) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let target = GetApplicationEventTarget()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        let installed = InstallEventHandler(target, onPress, 1, &spec, nil, &handler)
        guard installed == noErr, let handler else {
            print("handler failed", installed)
            exit(1)
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_9), UInt32(controlKey | optionKey | shiftKey),
                                         id, target, 0, &ref)
        guard status == noErr, let ref else {
            RemoveEventHandler(handler)
            print("registration failed", status)
            exit(1)
        }
        print("registered Control-Option-Shift-9")
        if fixture {
            guard sendFixture(2) == OSStatus(eventNotHandledErr), sendFixture(1) == noErr else {
                print("fixture routing failed")
                exit(1)
            }
            app.run()
            print("in-process fixture accepted=\(received), different ID rejected")
        } else if listen {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 94),
                                styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
            panel.title = "SoundLens · 快捷键测试"
            panel.level = .floating
            panel.hidesOnDeactivate = false
            let text = NSTextField(labelWithString: "请按一次 Control + Option + Shift + 9")
            text.font = .systemFont(ofSize: 19, weight: .medium)
            text.alignment = .center
            text.frame = NSRect(x: 0, y: 35, width: 440, height: 26)
            panel.contentView?.addSubview(text)
            panel.center()
            panel.orderFrontRegardless()
            let timeout = Task { @MainActor in
                try await Task.sleep(for: .seconds(45))
                finish(false)
            }
            app.run()
            timeout.cancel()
            panel.orderOut(nil)
            print("matching press received=\(received)")
        }
        let removed = UnregisterEventHotKey(ref)
        let detached = RemoveEventHandler(handler)
        guard removed == noErr, detached == noErr else { print("cleanup failed"); exit(1) }
        print("shortcut and handler removed")
        if (listen || fixture) && !received { exit(1) }
    }
}
