import CoreGraphics
import Foundation
import Testing
import KFCore
@testable import KFCapture

// MARK: - Modifier mapping

@Test func modifierFlagMapping() {
    #expect(InputCapture.modifierFlag(forKeyCode: 56) == .maskShift)
    #expect(InputCapture.modifierFlag(forKeyCode: 60) == .maskShift)
    #expect(InputCapture.modifierFlag(forKeyCode: 59) == .maskControl)
    #expect(InputCapture.modifierFlag(forKeyCode: 62) == .maskControl)
    #expect(InputCapture.modifierFlag(forKeyCode: 58) == .maskAlternate)
    #expect(InputCapture.modifierFlag(forKeyCode: 61) == .maskAlternate)
    #expect(InputCapture.modifierFlag(forKeyCode: 55) == .maskCommand)
    #expect(InputCapture.modifierFlag(forKeyCode: 54) == .maskCommand)
    #expect(InputCapture.modifierFlag(forKeyCode: 57) == .maskAlphaShift)
    #expect(InputCapture.modifierFlag(forKeyCode: 63) == .maskSecondaryFn)
    #expect(InputCapture.modifierFlag(forKeyCode: 0) == nil)   // 'a'
    #expect(InputCapture.modifierFlag(forKeyCode: 49) == nil)  // space
}

@Test func modifierPhaseFollowsFlag() {
    #expect(InputCapture.modifierPhase(keyCode: 56, flags: [.maskShift]) == .down)
    #expect(InputCapture.modifierPhase(keyCode: 56, flags: []) == .up)
    // Another modifier still held does not make shift "down".
    #expect(InputCapture.modifierPhase(keyCode: 56, flags: [.maskCommand]) == .up)
    #expect(InputCapture.modifierPhase(keyCode: 55, flags: [.maskCommand, .maskShift]) == .down)
    #expect(InputCapture.modifierPhase(keyCode: 12, flags: [.maskShift]) == nil)
}

@Test func buttonUpdates() {
    #expect(InputCapture.buttonUpdate(for: .leftMouseDown) == .init(bit: 1, press: true, isDrag: false))
    #expect(InputCapture.buttonUpdate(for: .rightMouseUp) == .init(bit: 2, press: false, isDrag: false))
    #expect(InputCapture.buttonUpdate(for: .otherMouseDragged)?.isDrag == true)
    #expect(InputCapture.buttonUpdate(for: .mouseMoved) == .init(bit: nil, press: false, isDrag: false))
    #expect(InputCapture.buttonUpdate(for: .keyDown) == nil)
}

@Test func eventMaskCoversKeysAndPointer() {
    let mask = InputCapture.eventMask
    for type in [CGEventType.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .otherMouseUp] {
        #expect(mask & (CGEventMask(1) << CGEventMask(type.rawValue)) != 0)
    }
    #expect(mask & (CGEventMask(1) << CGEventMask(CGEventType.scrollWheel.rawValue)) == 0)
}

@Test func keyboardIdentifiers() {
    #expect(KeyboardDeviceTracker.identifier(builtIn: true, transport: "USB", vendorID: 0x05ac, productID: 0x0342) == "built-in")
    #expect(KeyboardDeviceTracker.identifier(builtIn: false, transport: "SPI", vendorID: nil, productID: nil) == "built-in")
    #expect(KeyboardDeviceTracker.identifier(builtIn: false, transport: "Bluetooth", vendorID: 0x05ac, productID: 0x024f) == "ext-05ac-024f")
    #expect(KeyboardDeviceTracker.identifier(builtIn: false, transport: "USB", vendorID: nil, productID: 7) == "ext-unknown")
}
