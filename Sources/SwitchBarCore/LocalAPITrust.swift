import Darwin
import Foundation
import Security

/// Quién puede hacer cambios por la API local: cambiar de cuenta, deshacer y
/// encender o apagar el cambio automático.
///
/// Ver lo que enseña el panel lo puede cualquier programa del usuario, que de
/// todos modos puede leer la carpeta de datos. Para cambiar algo, el programa
/// del otro lado del socket tiene que tener una firma válida que cumpla el
/// requisito. Se le reconoce por su audit token, que sigue apuntando a ese
/// proceso aunque su pid pase a otro.
public struct LocalAPITrust: Sendable, Equatable {
    /// Cetro, la app del Mac, firmada por su equipo. La de depurar no: con
    /// `get-task-allow`, otro programa del usuario podría meterse en ella y
    /// cambiar de cuenta en su nombre.
    public static let cetro = LocalAPITrust(
        requirement: #"anchor apple generic and certificate leaf[subject.OU] = "3UJLJZR99P" "#
            + #"and identifier "com.mlopara.cetro.mac" "#
            + #"and !(entitlement["com.apple.security.get-task-allow"] exists)"#
    )

    /// En el lenguaje de requisitos de `codesign`.
    public let requirement: String

    public init(requirement: String) {
        self.requirement = requirement
    }

    /// Si el proceso del audit token cumple el requisito. Ante cualquier duda,
    /// no: sin token, sin firma o con una firma que ya no vale.
    func allows(_ token: audit_token_t?) -> Bool {
        guard var token else { return false }
        let audit = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        var code: SecCode?
        var requirement: SecRequirement?
        let attributes = [kSecGuestAttributeAudit as String: audit] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(self.requirement as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// El audit token del proceso que abrió la conexión.
    static func peer(of descriptor: Int32) -> audit_token_t? {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return nil }
        return token
    }
}
