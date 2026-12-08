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
    ///
    /// La salida va a un archivo temporal y no a una tubería: con una tubería,
    /// si Ghostscript escribe más de lo que cabe en ella se quedaría bloqueado.
    func ejecutar(_ argumentos: [String]) async throws -> String {
        let registro = FileManager.default.temporaryDirectory
            .appendingPathComponent("gs-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: registro.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: registro) }
        let salida = try FileHandle(forWritingTo: registro)
        defer { try? salida.close() }

        let proceso = ProcesoCompartido()
        proceso.valor.executableURL = ruta
        proceso.valor.arguments = argumentos
        proceso.valor.standardOutput = salida
        proceso.valor.standardError = salida

        let codigo: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuacion in
                // Si se canceló antes de arrancar, ni se lanza.
                if Task.isCancelled {
                    continuacion.resume(throwing: CancellationError())
                    return
                }
                proceso.valor.terminationHandler = { terminado in
                    continuacion.resume(returning: terminado.terminationStatus)
                }
                do {
                    try proceso.valor.run()
                } catch {
                    proceso.valor.terminationHandler = nil
                    continuacion.resume(throwing: error)
                }
            }
        } onCancel: {
            proceso.terminar()
        }
        try Task.checkCancellation()
        let texto = (try? String(contentsOf: registro, encoding: .utf8)) ?? ""
        guard codigo == 0 else { throw ErrorGhostscript.fallo(codigo: codigo, salida: texto) }
        return texto
    }
}

/// `Process` no es `Sendable`, pero hay que poder terminarlo desde el
/// manejador de cancelación, que corre en otro hilo. `terminate()` es seguro
/// entre hilos; el resto solo se toca antes de lanzar el proceso.
private final class ProcesoCompartido: @unchecked Sendable {
    let valor = Process()

    func terminar() {
        if valor.isRunning { valor.terminate() }
    }
}
