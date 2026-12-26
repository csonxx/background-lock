import Carbon.HIToolbox
import Foundation

/// Only three explicit chords are registered. No general keyboard listener.
@MainActor
final class EyeShortcuts {
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var action: ((UInt32) -> Void)?

    func start(allowSkip: Bool, _ action: @escaping (UInt32) -> Void) -> Bool {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == 0x424C4559 else { return OSStatus(eventNotHandledErr) }
            let object = Unmanaged<EyeShortcuts>.fromOpaque(context).takeUnretainedValue()
            let command = key.id
            DispatchQueue.main.async { [weak object] in object?.action?(command) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        for (index, code) in [kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_P].enumerated() {
            if index == 1 && !allowSkip { continue }
            let key = EventHotKeyID(signature: 0x424C4559, id: UInt32(index + 1))
            var ref: EventHotKeyRef?
            guard RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey | cmdKey), key,
                                      GetApplicationEventTarget(), 0, &ref) == noErr, let ref else {
                stop()
                return false
            }
            keys.append(ref)
        }
        return true
    }

    func stop() {
        action = nil
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
