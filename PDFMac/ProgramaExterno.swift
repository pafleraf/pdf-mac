import Foundation

/// Lanza programas de línea de órdenes (Ghostscript, qpdf).
enum ProgramaExterno {
    /// Devuelve el código de salida y la salida estándar y de error juntas.
    /// `entrada` se le pasa por la entrada estándar: así lo que no debe verse
    /// en la lista de procesos (contraseñas) no va en los argumentos.
    /// Si la tarea se cancela, termina el proceso y lanza `CancellationError`.
    ///
    /// La salida va a un archivo temporal y no a una tubería: con una tubería,
    /// si el programa escribe más de lo que cabe en ella se quedaría bloqueado.
    static func ejecutar(_ ruta: URL, argumentos: [String], entrada: String? = nil) async throws -> (codigo: Int32, salida: String) {
        let registro = FileManager.default.temporaryDirectory
            .appendingPathComponent("programa-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: registro.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: registro) }
        let salida = try FileHandle(forWritingTo: registro)
        defer { try? salida.close() }

        let proceso = ProcesoCompartido()
        proceso.valor.executableURL = ruta
        proceso.valor.arguments = argumentos
        proceso.valor.standardOutput = salida
        proceso.valor.standardError = salida
        if let entrada {
            // Se escribe antes de lanzar el proceso y se cierra: son pocos bytes y
            // caben en la tubería. Escribir después podría hacerlo en una tubería
            // ya cerrada si el programa termina antes (SIGPIPE).
            let tuberia = Pipe()
            try tuberia.fileHandleForWriting.write(contentsOf: Data(entrada.utf8))
            try tuberia.fileHandleForWriting.close()
            proceso.valor.standardInput = tuberia
        } else {
            proceso.valor.standardInput = FileHandle.nullDevice
        }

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
        return (codigo, texto)
    }
}

/// `Process` no es `Sendable`, pero hay que poder terminarlo desde el
/// manejador de cancelación, que corre en otro hilo. `terminate()` es seguro
/// entre hilos; el resto solo se toca antes de lanzar el proceso.
private final class ProcesoCompartido: @unchecked Sendable {
    let valor = Process()

    /// Pide al programa que termine y, si a los dos segundos sigue, lo corta.
    /// LibreOffice se queda bloqueado para siempre si la petición le llega
    /// mientras arranca, y sin esto la app esperaría con él.
    func terminar() {
        guard valor.isRunning else { return }
        valor.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
            if valor.isRunning { kill(valor.processIdentifier, SIGKILL) }
        }
    }
}
