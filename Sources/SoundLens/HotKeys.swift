import AppKit
import Carbon.HIToolbox
import Core

private let signature: OSType = 0x534C454E

private func routeHotKey(_ next: EventHandlerCallRef?, _ event: EventRef?,
                         _ context: UnsafeMutableRawPointer?) -> OSStatus {
    var key = EventHotKeyID()
    guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
          key.signature == signature, let context else { return OSStatus(eventNotHandledErr) }
    let id = key.id
    let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    // Installed only on the main application event target.
    let owner = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated { owner.accept(id, down: down) }
    return noErr
}

@MainActor final class HotKeys {
    static let names = ["Recorder", "New segment", "Thought", "Pause", "Stop…", "Bookmark"]
    static let keys = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
    static let codes: [UInt32] = [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
    var handler: EventHandlerRef?
    var registrations = [EventHotKeyRef]()
    var latch = KeyLatch()
    weak var model: Model?

    func accept(_ id: UInt32, down: Bool) {
        guard latch.handle(id, down: down), let model else { return }
        switch id {
        case 1: model.show()
        case 2: model.mark()
        case 3: model.thought()
        case 4: model.pause()
        case 5: if model.live.phase != .idle { model.confirmStop() }
        case 6: model.mark(true)
        default: break
        }
    }

    func unregister() {
        for item in registrations { UnregisterEventHotKey(item) }
        registrations.removeAll()
        latch = KeyLatch()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func install(_ bindings: [String], shifted: Bool) -> Bool {
        unregister()
        guard bindings.count == Self.names.count, Set(bindings).count == bindings.count else { return false }
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        guard InstallEventHandler(target, routeHotKey, 2, &events, Unmanaged.passUnretained(self).toOpaque(),
                                  &handler) == noErr else { return false }
        let flags = UInt32(controlKey | optionKey | (shifted ? shiftKey : 0))
        for (i, key) in bindings.enumerated() {
            var ref: EventHotKeyRef?
            let keyID = EventHotKeyID(signature: signature, id: UInt32(i+1))
            guard let index = Self.keys.firstIndex(of: key),
                  RegisterEventHotKey(Self.codes[index], flags, keyID, target, 0, &ref) == noErr,
                  let ref else { unregister(); return false }
            registrations.append(ref)
        }
        return true
    }
}

extension Model {
    func installKeys() {
        hotkeys.model = self
        guard shortcutsOn else { hotkeys.unregister(); return }
        guard hotkeys.install(bindings, shifted: shifted) else {
            message = "Shortcut conflict. Choose distinct, unused keys in Settings. All shortcuts inactive."
            shortcutsOn = false
            return
        }
        UserDefaults.standard.set(bindings, forKey: "bindings")
        UserDefaults.standard.set(shifted, forKey: "shifted")
        message = "Shortcuts active"
    }
}
