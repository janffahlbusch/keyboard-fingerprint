import Foundation
import KFCore
import Security

/// What the app may ask the guard: a small service that runs as root from the moment the Mac starts.
@objc public protocol GuardProtocol {
    func loadVault(reply: @escaping (Data?, String?) -> Void)
    func saveVault(_ data: Data, reply: @escaping (String?) -> Void)
    func deleteVault(reply: @escaping (String?) -> Void)
    /// Sent every few seconds. If it stops while `keepRunning` is true, the guard starts the app again.
    func alive(keepRunning: Bool, reply: @escaping () -> Void)
}

public enum Signature {
    /// The team that signed this very program, nil for local unsigned builds.
    public static func ownTeam() -> String? {
        var me: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
    /// Only a program with this name, signed by the same team as this one.
    public static func requirement(identifier: String) -> String? {
        ownTeam().map { "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\($0)\"" }
    }
}

/// The app's side of the connection.
public final class GuardClient: VaultStore {
    private let connection: NSXPCConnection
    public struct Failure: Error, CustomStringConvertible { public let description: String }

    /// nil if this build is not signed by a team: then the two sides could not check each other.
    public init?() {
        guard let rule = Signature.requirement(identifier: AppInfo.guardLabel) else { return nil }
        connection = NSXPCConnection(machServiceName: AppInfo.guardLabel, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: GuardProtocol.self)
        connection.setCodeSigningRequirement(rule)
        connection.resume()
    }
    deinit { connection.invalidate() }

    private func call<T>(_ body: (GuardProtocol, @escaping (Result<T, Error>) -> Void) -> Void) throws -> T {
        var out: Result<T, Error> = .failure(Failure(description: "the guard did not answer"))
        let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler { out = .failure($0) }
        guard let g = proxy as? GuardProtocol else { throw Failure(description: "no connection to the guard") }
        body(g) { out = $0 }
        return try out.get()
    }
    private static func result(_ problem: String?) -> Result<Void, Error> { problem.map { .failure(Failure(description: $0)) } ?? .success(()) }

    public func load() throws -> Data? { try call { g, done in g.loadVault { d, e in done(e.map { .failure(Failure(description: $0)) } ?? .success(d)) } } }
    public func save(_ data: Data) throws { try call { g, done in g.saveVault(data) { done(Self.result($0)) } } }
    public func delete() throws { try call { g, done in g.deleteVault { done(Self.result($0)) } } }
    /// true if the guard answered.
    @discardableResult public func alive(keepRunning: Bool) -> Bool { (try? call { g, done in g.alive(keepRunning: keepRunning) { done(.success(true)) } }) ?? false }
}
