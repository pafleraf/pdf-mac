import Foundation
import PDFKit

/// Errores de Office a PDF, con el texto que ve el usuario. Nunca se muestra
/// lo que escribe LibreOffice.
enum ErrorOffice: LocalizedError, Equatable {
    case faltaLibreOffice
    case formatoNoAdmitido(String)
    case noPareceDocumento(String)
    case protegido(String)
    case noSeConvierte(String)
    case tardaDemasiado(String)

    var errorDescription: String? {
        switch self {
        case .faltaLibreOffice:
            "Hace falta LibreOffice. Instálalo con «brew install --cask libreoffice»."
        case let .formatoNoAdmitido(nombre):
            "«\(nombre)» no es un documento de Word, Excel, PowerPoint u OpenDocument."
        case let .noPareceDocumento(nombre):
            "«\(nombre)» está dañado o no es lo que dice su extensión."
        case let .protegido(nombre):
            "«\(nombre)» tiene contraseña. Quítasela en el programa con que se creó y vuelve a intentarlo."
        case let .noSeConvierte(nombre):
            "LibreOffice no ha podido convertir «\(nombre)»."
        case let .tardaDemasiado(nombre):
            "«\(nombre)» tardaba demasiado y se ha cancelado."
        }
    }
}

/// Acceso a `soffice`, el ejecutable de LibreOffice.
struct MotorLibreOffice: Sendable {
    let ruta: URL

    static let rutasCandidatas = [
        "/Applications/LibreOffice.app/Contents/MacOS/soffice",
        NSString(string: "~/Applications/LibreOffice.app/Contents/MacOS/soffice").expandingTildeInPath,
    ]

    static func localizar() -> MotorLibreOffice? {
        for ruta in rutasCandidatas where FileManager.default.isExecutableFile(atPath: ruta) {
            return MotorLibreOffice(ruta: URL(fileURLWithPath: ruta))
        }
        return nil
    }
}

/// Resultado de convertir un archivo: el PDF creado o el motivo del fallo.
struct ResultadoOffice: Sendable, Equatable {
    let origen: URL
    let destino: URL?
    let error: String?
}

/// Word, Excel y PowerPoint (y sus equivalentes de OpenDocument) a PDF con
/// LibreOffice sin ventanas.
///
/// - Cada tanda usa un perfil de LibreOffice propio y temporal: si el usuario
///   tiene LibreOffice abierto, no se le pasa el trabajo a esa copia, y no
///   queda nada guardado (tarda medio segundo más).
/// - Cada archivo sale a una carpeta temporal y luego se mueve junto al
///   original con un nombre libre: LibreOffice sobrescribe sin avisar.
/// - El código de salida no sirve (es 0 aunque no pueda abrir el archivo): lo
///   que cuenta es que aparezca un PDF que PDFKit abra con alguna página.
enum ConversorOffice {
    enum Clase: Sendable { case zip, ole, rtf, texto }

    /// Extensiones admitidas y cómo empieza un archivo de verdad de ese tipo.
    static let extensiones: [String: Clase] = [
        "docx": .zip, "docm": .zip, "odt": .zip, "doc": .ole, "rtf": .rtf,
        "xlsx": .zip, "xlsm": .zip, "ods": .zip, "xls": .ole, "csv": .texto,
        "pptx": .zip, "pptm": .zip, "odp": .zip, "ppt": .ole,
    ]

    /// Tiempo máximo por archivo. Lo normal es 1 o 2 segundos; la primera vez
    /// tras instalar LibreOffice, unos 8.
    static let limitePorArchivo: Duration = .seconds(120)

    static func admitido(_ url: URL) -> Bool {
        extensiones[url.pathExtension.lowercased()] != nil
    }

    /// Mira los primeros bytes. Sin esto, LibreOffice «convierte» un archivo
    /// dañado como si fuera texto y sale un PDF lleno de basura.
    static func comprobar(_ url: URL) throws(ErrorOffice) {
        let nombre = url.lastPathComponent
        guard let clase = extensiones[url.pathExtension.lowercased()] else { throw .formatoNoAdmitido(nombre) }
        guard let manejador = try? FileHandle(forReadingFrom: url),
              let inicio = try? manejador.read(upToCount: 4096) else { throw .noPareceDocumento(nombre) }
        try? manejador.close()
        let bytes = [UInt8](inicio)
        let ole: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        let esZip = bytes.starts(with: [0x50, 0x4B, 0x03, 0x04])
        let esOle = bytes.starts(with: ole)
        switch clase {
        case .zip:
            // Un .docx, .xlsx o .pptx con contraseña va cifrado dentro de un
            // contenedor OLE, como los formatos antiguos.
            if esOle { throw .protegido(nombre) }
            guard esZip else { throw .noPareceDocumento(nombre) }
        case .ole:
            guard esOle else { throw .noPareceDocumento(nombre) }
        case .rtf:
            guard bytes.starts(with: Array("{\\rtf".utf8)) else { throw .noPareceDocumento(nombre) }
        case .texto:
            // Texto: sin bytes nulos, que solo aparecen en archivos binarios.
            guard !bytes.isEmpty, !bytes.contains(0) else { throw .noPareceDocumento(nombre) }
        }
    }

    /// Convierte uno a uno. Un archivo que falla no detiene los demás.
    /// `progreso` recibe cuántos van terminados.
    static func convertir(_ origenes: [URL], motor: MotorLibreOffice? = MotorLibreOffice.localizar(),
                          limite: Duration = limitePorArchivo,
                          progreso: @Sendable (Int) -> Void = { _ in }) async throws -> [ResultadoOffice] {
        guard let motor else { throw ErrorOffice.faltaLibreOffice }
        let temporal = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-office-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporal, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporal) }
        let perfil = temporal.appendingPathComponent("perfil")

        var resultados: [ResultadoOffice] = []
        for (n, origen) in origenes.enumerated() {
            try Task.checkCancellation()
            do {
                let destino = try await convertir(origen, motor: motor, perfil: perfil,
                                                  salida: temporal.appendingPathComponent("\(n)"), limite: limite)
                resultados.append(ResultadoOffice(origen: origen, destino: destino, error: nil))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                resultados.append(ResultadoOffice(origen: origen, destino: nil, error: error.localizedDescription))
            }
            progreso(n + 1)
        }
        return resultados
    }

    private static func convertir(_ origen: URL, motor: MotorLibreOffice, perfil: URL, salida: URL,
                                  limite: Duration) async throws -> URL {
        let nombre = origen.lastPathComponent
        try comprobar(origen)
        try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)
        let argumentos = [
            "--headless", "--norestore", "--nolockcheck", "--nologo", "--nodefault",
            "-env:UserInstallation=\(perfil.absoluteString)",
            "--convert-to", "pdf", "--outdir", salida.path, origen.path,
        ]
        try await conLimite(limite, nombre: nombre) {
            _ = try await ProgramaExterno.ejecutar(motor.ruta, argumentos: argumentos)
        }
        let creado = salida.appendingPathComponent(origen.deletingPathExtension().lastPathComponent + ".pdf")
        guard let documento = PDFDocument(url: creado), !documento.isLocked, documento.pageCount > 0 else {
            throw ErrorOffice.noSeConvierte(nombre)
        }
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: origen.nombreSinExtension)
        do {
            try FileManager.default.moveItem(at: creado, to: destino)
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return destino
    }

    /// Corta el trabajo si pasa del límite (la cancelación termina el proceso).
    private static func conLimite(_ limite: Duration, nombre: String,
                                  _ trabajo: @escaping @Sendable () async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Bool.self) { grupo in
            grupo.addTask { try await trabajo(); return true }
            grupo.addTask { try await Task.sleep(for: limite); return false }
            let terminado = try await grupo.next() ?? false
            grupo.cancelAll()
            if !terminado { throw ErrorOffice.tardaDemasiado(nombre) }
        }
    }
}
