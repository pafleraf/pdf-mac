import Foundation

enum ErrorGhostscript: Error, CustomStringConvertible {
    case fallo(codigo: Int32, salida: String)

    var description: String {
        switch self {
        case let .fallo(codigo, salida): "Ghostscript terminó con código \(codigo): \(salida)"
        }
    }
}

/// Acceso al ejecutable `gs`. De momento usa el de Homebrew; más adelante
/// buscará primero una copia incluida dentro de la propia app.
struct MotorGhostscript: Sendable {
    let ruta: URL

    static let rutasCandidatas = [
        "/opt/homebrew/bin/gs",
        "/usr/local/bin/gs",
    ]

    static func localizar() -> MotorGhostscript? {
        for ruta in rutasCandidatas where FileManager.default.isExecutableFile(atPath: ruta) {
            return MotorGhostscript(ruta: URL(fileURLWithPath: ruta))
        }
        return nil
    }

    func version() async throws -> String {
        try await ejecutar(["--version"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lanza `gs` con los argumentos dados y devuelve la salida estándar y de
    /// error juntas. Si la tarea se cancela, termina el proceso y lanza
    /// `CancellationError`.
    func ejecutar(_ argumentos: [String]) async throws -> String {
        let (codigo, texto) = try await ProgramaExterno.ejecutar(ruta, argumentos: argumentos)
        guard codigo == 0 else { throw ErrorGhostscript.fallo(codigo: codigo, salida: texto) }
        return texto
    }
}
