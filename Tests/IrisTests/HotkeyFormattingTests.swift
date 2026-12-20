import Carbon
import Cocoa
import Testing
@testable import Iris

@Suite("HotkeyFormatting")
struct HotkeyFormattingTests {

    @Test(
        "keyString maps known and unknown key codes",
        arguments: [
            (UInt16(0), "A"),
            (UInt16(34), "I"),
            (UInt16(49), "Space"),
            (UInt16(122), "F1"),
            (UInt16(126), "↑"),
            (UInt16(999), "Key999"),
        ]
    )
    func keyStringMapping(keyCode: UInt16, expected: String) {
        #expect(HotkeyManager.shared.keyString(keyCode) == expected)
    }

    @Test("modifierString orders symbols as ⌃⌥⇧⌘")
    func modifierStringOrdering() {
        let all: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        #expect(HotkeyManager.shared.modifierString(all) == "⌃⌥⇧⌘")
        #expect(HotkeyManager.shared.modifierString([.option, .shift]) == "⌥⇧")
        #expect(HotkeyManager.shared.modifierString([]) == "")
    }

    @Test(
        "carbonModifierFlags converts NSEvent flags to Carbon masks",
        arguments: [
            (NSEvent.ModifierFlags.command.rawValue, UInt32(cmdKey)),
            (NSEvent.ModifierFlags.option.rawValue, UInt32(optionKey)),
            (NSEvent.ModifierFlags.control.rawValue, UInt32(controlKey)),
            (NSEvent.ModifierFlags.shift.rawValue, UInt32(shiftKey)),
            (
                NSEvent.ModifierFlags.option.rawValue | NSEvent.ModifierFlags.shift.rawValue,
                UInt32(optionKey | shiftKey)
            ),
            (UInt(0), UInt32(0)),
        ]
    )
    func carbonModifierFlagsConversion(nsFlags: UInt, expected: UInt32) {
        #expect(HotkeyManager.carbonModifierFlags(from: nsFlags) == expected)
    }

    @Test(
        "hasRequiredModifier rejects empty or Shift-only combinations",
        arguments: [
            (NSEvent.ModifierFlags([]), false),
            (NSEvent.ModifierFlags.shift, false),
            (NSEvent.ModifierFlags.command, true),
            (NSEvent.ModifierFlags.option, true),
            (NSEvent.ModifierFlags.control, true),
            (NSEvent.ModifierFlags([.shift, .option]), true),
        ]
    )
    func requiredModifierCheck(flags: NSEvent.ModifierFlags, expected: Bool) {
        #expect(HotkeyRecorderView.hasRequiredModifier(flags) == expected)
    }
}
