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

    /// Lanza `gs` con los argumentos dados, fuera del hilo principal,
    /// y devuelve la salida estándar y de error juntas.
    func ejecutar(_ argumentos: [String]) async throws -> String {
        let ruta = self.ruta
        return try await Task.detached {
            let proceso = Process()
            proceso.executableURL = ruta
            proceso.arguments = argumentos
            let tuberia = Pipe()
            proceso.standardOutput = tuberia
            proceso.standardError = tuberia
            try proceso.run()
            let datos = tuberia.fileHandleForReading.readDataToEndOfFile()
            proceso.waitUntilExit()
            let salida = String(decoding: datos, as: UTF8.self)
            guard proceso.terminationStatus == 0 else {
                throw ErrorGhostscript.fallo(codigo: proceso.terminationStatus, salida: salida)
            }
            return salida
        }.value
    }
}
