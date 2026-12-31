import Accelerate
import Foundation

/// A named array of floats with a shape (row-major).
public struct Tensor: Equatable, Sendable {
    public var shape: [Int]
    public var values: [Float]
    public init(shape: [Int], values: [Float]) { self.shape = shape; self.values = values }
}

/// The one file format of the app: "KFM1", a JSON header, then the raw arrays. Written by scripts/export_models.py
/// for the general models and by the app itself for the owner's data (always encrypted before it reaches the disk).
public struct TensorFile {
    public enum Kind: String, Codable { case f32, f16, u16, f64 }
    struct Entry: Codable { var type: Kind; var shape: [Int]; var offset: Int }
    struct Header: Codable { var tensors: [String: Entry]; var meta: String? }

    public private(set) var floats: [String: Tensor] = [:]
    public private(set) var doubles: [String: [Double]] = [:]
    /// Free text next to the arrays (JSON written by the caller).
    public var meta: Data?
    private var kinds: [String: Kind] = [:]

    public init() {}

    public enum Problem: Error { case notATensorFile, truncated(String), missing(String) }

    public init(data: Data) throws {
        guard data.count >= 8, data.prefix(4) == Data("KFM1".utf8) else { throw Problem.notATensorFile }
        let bytes = [UInt8](data)
        let headerLength = Int(bytes[4]) | Int(bytes[5]) << 8 | Int(bytes[6]) << 16 | Int(bytes[7]) << 24
        guard 8 + headerLength <= bytes.count else { throw Problem.truncated("header") }
        let header = try JSONDecoder().decode(Header.self, from: Data(bytes[8..<(8 + headerLength)]))
        meta = header.meta.map { Data($0.utf8) }
        let base = 8 + headerLength
        for (name, e) in header.tensors {
            let n = e.shape.reduce(1, *), size = n * (e.type == .f64 ? 8 : e.type == .f32 ? 4 : 2)
            guard e.shape.allSatisfy({ $0 >= 0 }), e.offset >= 0, base + e.offset + size <= bytes.count else {
                throw Problem.truncated(name)
            }
            kinds[name] = e.type
            bytes.withUnsafeBytes { raw in
                let part = UnsafeRawBufferPointer(rebasing: raw[(base + e.offset)..<(base + e.offset + size)])
                switch e.type {
                case .f64:
                    var out = [Double](repeating: 0, count: n)
                    out.withUnsafeMutableBytes { $0.copyMemory(from: part) }
                    doubles[name] = out
                case .f32:
                    var out = [Float](repeating: 0, count: n)
                    out.withUnsafeMutableBytes { $0.copyMemory(from: part) }
                    floats[name] = Tensor(shape: e.shape, values: out)
                case .f16, .u16:
                    var half = [UInt16](repeating: 0, count: n)
                    half.withUnsafeMutableBytes { $0.copyMemory(from: part) }
                    floats[name] = Tensor(shape: e.shape, values: e.type == .u16 ? half.map(Float.init) : Half.toFloat(half))
                }
            }
        }
    }

    public mutating func set(_ name: String, _ values: [Float], shape: [Int], as kind: Kind = .f32) {
        floats[name] = Tensor(shape: shape, values: values); kinds[name] = kind
    }
    public mutating func set(_ name: String, _ values: [Double]) { doubles[name] = values; kinds[name] = .f64 }

    public func tensor(_ name: String) throws -> Tensor {
        guard let t = floats[name] else { throw Problem.missing(name) }
        return t
    }
    public func values(_ name: String) throws -> [Float] { try tensor(name).values }

    public func encoded() throws -> Data {
        var entries: [String: Entry] = [:], blob = Data()
        for name in kinds.keys.sorted() {
            let kind = kinds[name]!
            let shape = floats[name]?.shape ?? [doubles[name]!.count]
            while blob.count % 8 != 0 { blob.append(0) }
            entries[name] = Entry(type: kind, shape: shape, offset: blob.count)
            switch kind {
            case .f64: doubles[name]!.withUnsafeBytes { blob.append(contentsOf: $0) }
            case .f32: floats[name]!.values.withUnsafeBytes { blob.append(contentsOf: $0) }
            case .f16: Half.fromFloat(floats[name]!.values).withUnsafeBytes { blob.append(contentsOf: $0) }
            case .u16: floats[name]!.values.map { UInt16(max(0, min(65535, $0))) }.withUnsafeBytes { blob.append(contentsOf: $0) }
            }
        }
        let header = try JSONEncoder().encode(Header(tensors: entries, meta: meta.map { String(decoding: $0, as: UTF8.self) }))
        var out = Data("KFM1".utf8)
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { out.append(contentsOf: $0) }
        out.append(header); out.append(blob)
        return out
    }
}

/// 16-bit floats through vImage (Swift's own Float16 does not exist on Intel Macs).
enum Half {
    static func toFloat(_ v: [UInt16]) -> [Float] {
        guard !v.isEmpty else { return [] }
        var src = v, out = [Float](repeating: 0, count: v.count)
        src.withUnsafeMutableBytes { s in out.withUnsafeMutableBytes { d in
            var a = vImage_Buffer(data: s.baseAddress, height: 1, width: UInt(v.count), rowBytes: v.count * 2)
            var b = vImage_Buffer(data: d.baseAddress, height: 1, width: UInt(v.count), rowBytes: v.count * 4)
            vImageConvert_Planar16FtoPlanarF(&a, &b, 0)
        } }
        return out
    }
    static func fromFloat(_ v: [Float]) -> [UInt16] {
        guard !v.isEmpty else { return [] }
        var src = v, out = [UInt16](repeating: 0, count: v.count)
        src.withUnsafeMutableBytes { s in out.withUnsafeMutableBytes { d in
            var a = vImage_Buffer(data: s.baseAddress, height: 1, width: UInt(v.count), rowBytes: v.count * 4)
            var b = vImage_Buffer(data: d.baseAddress, height: 1, width: UInt(v.count), rowBytes: v.count * 2)
            vImageConvert_PlanarFtoPlanar16F(&a, &b, 0)
        } }
        return out
    }
}
