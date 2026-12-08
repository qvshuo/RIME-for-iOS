import Foundation
import RimeEngineC

public let XK_BackSpace: Int32 = 0xff08
public let XK_Return: Int32 = 0xff0d
public let XK_space: Int32 = 0x0020

public func rimeKeyCode(forCharacter character: String) -> Int32? {
    guard let value = character.unicodeScalars.first?.value else { return nil }
    return value < 0x80 ? Int32(value) : Int32(bitPattern: 0x01000000 | value)
}

public protocol DataSizeable {
    var data_size: Int32 { get set }
}

public func rimeStructInit<T: DataSizeable>(_ value: inout T) {
    _ = withUnsafeMutableBytes(of: &value) { $0.initializeMemory(as: UInt8.self, repeating: 0) }
    value.data_size = Int32(MemoryLayout<T>.size - MemoryLayout<Int32>.size)
}

public func stringOrNil(_ pointer: UnsafePointer<CChar>?) -> String? {
    pointer.map { String(cString: $0) }
}

extension RimeTraits: DataSizeable {}
extension RimeCommit: DataSizeable {}
extension RimeContext_stdbool: DataSizeable {}
