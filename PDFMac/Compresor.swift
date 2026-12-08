import Foundation
import PDFKit

/// Lo que el compresor necesita de un perfil: opciones de línea de órdenes
/// y parámetros que solo se fijan con PostScript.
protocol AjustesGhostscript: Sendable {
    var argumentos: [String] { get }
    var parametrosDistiller: String { get }
    /// Los argumentos para un archivo concreto. Por defecto, los de siempre.
    func argumentos(para origen: URL) -> [String]
}

extension AjustesGhostscript {
    func argumentos(para origen: URL) -> [String] { argumentos }
}

/// Perfiles de compresión. Los parámetros salen de medir el corpus
/// (ver README, «Fase 2»): no son los ajustes predefinidos de Ghostscript.
/// Una prueba fija sus argumentos: si se cambian, hay que volver a medir.
enum PerfilCompresion: String, CaseIterable, Identifiable, AjustesGhostscript {
    case pantalla
    case impresion
    case sinPerdida

    var id: Self { self }

    var nombre: String {
        switch self {
        case .pantalla: "Pantalla"
        case .impresion: "Impresión"
        case .sinPerdida: "Sin pérdida"
        }
    }

    var descripcion: String {
        switch self {
        case .pantalla: "Lo más pequeño posible para ver en el ordenador o el móvil y enviar por correo. Imágenes a 150 ppp; los colores de imprenta (CMYK) se pasan a RGB."
        case .impresion: "Para imprimir con buena calidad. Imágenes a 300 ppp y colores sin convertir."
        case .sinPerdida: "No toca las imágenes: solo reorganiza y comprime mejor el archivo. Ahorra poco."
        }
    }

    /// Opciones de Ghostscript propias de cada perfil. En Pantalla, las de un
    /// PDF sin imágenes CMYK (ver `argumentos(para:)`).
    var argumentos: [String] {
        switch self {
        case .pantalla:
            Self.remuestreo(color: 150, mono: 300) + ["-dColorConversionStrategy=/LeaveColorUnchanged"]
        case .impresion:
            Self.remuestreo(color: 300, mono: 600) + ["-dColorConversionStrategy=/LeaveColorUnchanged"]
        case .sinPerdida:
            [
                "-dDownsampleColorImages=false", "-dDownsampleGrayImages=false", "-dDownsampleMonoImages=false",
                // Sin filtro automático: Ghostscript elegiría JPEG, que pierde calidad.
                "-dAutoFilterColorImages=false", "-dAutoFilterGrayImages=false",
                "-dColorImageFilter=/FlateEncode", "-dGrayImageFilter=/FlateEncode",
                "-dPassThroughJPEGImages=true",
                "-dColorConversionStrategy=/LeaveColorUnchanged",
            ]
        }
    }

    /// Pantalla pasa los colores a sRGB solo si hay imágenes CMYK (o de otros
    /// espacios de imprenta): ahí el archivo queda en la mitad. Con fotos con
    /// perfil de color no gana nada y Ghostscript tarda mucho, porque convierte
    /// píxel a píxel antes de reducir (12,9 s frente a 1,1 en 02-fotos-movil).
    func argumentos(para origen: URL) -> [String] {
        guard self == .pantalla, Self.tieneImagenesDeImprenta(origen) else { return argumentos }
        return Self.remuestreo(color: 150, mono: 300) + ["-dColorConversionStrategy=/sRGB"]
    }

    /// Si el analizador no puede leerlo, se convierte, como antes.
    static func tieneImagenesDeImprenta(_ url: URL) -> Bool {
        guard let analisis = try? Analizador.analizar(url) else { return true }
        return analisis.imagenes.contains { $0.color == .cmyk || $0.color == .otro }
    }

    /// Parámetros que solo se pueden fijar con PostScript (`-c ... setdistillerparams`).
    var parametrosDistiller: String {
        // `NeverEmbed []`: incrustar también las 14 fuentes estándar, que
        // /screen y /ebook dejan fuera. Así el PDF se ve igual en cualquier sitio.
        switch self {
        case .pantalla:
            "<< /NeverEmbed [ ] \(Self.jpeg(calidad: 0.76, muestreo: "[2 1 1 2]")) >> setdistillerparams"
        case .impresion:
            "<< /NeverEmbed [ ] \(Self.jpeg(calidad: 0.15, muestreo: "[1 1 1 1]")) >> setdistillerparams"
        case .sinPerdida:
            "<< /NeverEmbed [ ] >> setdistillerparams"
        }
    }

    private static func remuestreo(color: Int, mono: Int) -> [String] {
        [
            "-dDownsampleColorImages=true", "-dDownsampleGrayImages=true", "-dDownsampleMonoImages=true",
            // Bicúbico: el promedio (el de /screen y /ebook) emborrona más el texto escaneado.
            "-dColorImageDownsampleType=/Bicubic", "-dGrayImageDownsampleType=/Bicubic",
            "-dMonoImageDownsampleType=/Subsample",
            "-dColorImageResolution=\(color)", "-dGrayImageResolution=\(color)", "-dMonoImageResolution=\(mono)",
        ]
    }

    /// `QFactor`: más alto, más compresión. 0,76 es el de /ebook; 0,15 el de /prepress.
    private static func jpeg(calidad: Double, muestreo: String) -> String {
        let dic = "<< /QFactor \(calidad) /Blend 1 /ColorTransform 1 /HSamples \(muestreo) /VSamples \(muestreo) >>"
        return "/ColorACSImageDict \(dic) /GrayACSImageDict \(dic)"
    }
}

enum ErrorCompresion: LocalizedError, Equatable {
    case faltaGhostscript
    case fallo(String)
    case resultadoIncorrecto(String)

    var errorDescription: String? {
        switch self {
        case .faltaGhostscript: "No se encuentra Ghostscript. Instálalo con «brew install ghostscript»."
        case let .fallo(nombre): "No se pudo comprimir «\(nombre)»."
        case let .resultadoIncorrecto(motivo): "El archivo comprimido no es correcto (\(motivo)). No se ha guardado."
        }
    }
}

struct ResultadoCompresion: Equatable, Sendable {
    let original: Int64
    /// Tamaño que salió al comprimir, se haya guardado o no.
    let comprimido: Int64
    /// `nil` si no se ganó nada y por tanto no se guardó.
    let destino: URL?

    var reduccion: Double { original > 0 ? 1 - Double(comprimido) / Double(original) : 0 }
    var guardado: Bool { destino != nil }
}

/// Lo que daría un perfil, medido de verdad sobre el archivo.
struct MedidaPerfil: Equatable, Sendable {
    let nombre: String
    let original: Int64
    let comprimido: Int64
    /// Si se habría guardado (baja al menos un 1 %).
    let mereceLaPena: Bool
    let error: String?

    var reduccion: Double { original > 0 ? 1 - Double(comprimido) / Double(original) : 0 }
}

enum Compresor {
    /// Por debajo de este ahorro (1 %) no merece la pena otro archivo.
    static let reduccionMinima = 0.01

    /// Opciones comunes a todos los perfiles.
    static let argumentosComunes = [
        "-q", "-dNOPAUSE", "-dBATCH", "-dSAFER",
        "-sDEVICE=pdfwrite", "-dCompatibilityLevel=1.7",
        // Nunca girar páginas por su cuenta (/screen y /ebook lo hacen).
        "-dAutoRotatePages=/None",
        "-dEmbedAllFonts=true", "-dSubsetFonts=true",
        "-dDetectDuplicateImages=true",
        // Sin -dPDFSTOPONERROR: rechaza PDF algo dañados que Ghostscript
        // repara bien. El control lo hace PDFKit antes y después.
    ]

    /// Comprime `origen` y guarda en `destino` solo si el resultado es correcto
    /// y al menos un 1 % más pequeño. Si no se gana nada, no escribe nada y lo indica en el resultado.
    @discardableResult
    static func comprimir(
        _ origen: URL, perfil: PerfilCompresion, en destino: URL, motor: MotorGhostscript? = MotorGhostscript.localizar()
    ) async throws -> ResultadoCompresion {
        try await comprimir(origen, ajustes: perfil, en: destino, motor: motor)
    }

    /// Igual, con cualquier conjunto de ajustes (por ejemplo, los personalizados).
    @discardableResult
    static func comprimir(
        _ origen: URL, ajustes perfil: some AjustesGhostscript, en destino: URL, motor: MotorGhostscript? = MotorGhostscript.localizar()
    ) async throws -> ResultadoCompresion {
        guard let motor else { throw ErrorCompresion.faltaGhostscript }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let paginas = try OperacionesPDF.numeroDePaginas(origen)
        let original = try tamano(origen)

        // Ghostscript interpreta «%» en la ruta de salida como plantilla de
        // número de página, así que escribe en una ruta temporal sin rarezas.
        let carpetaTemporal = try carpetaTemporal(junto: destino)
        defer { try? FileManager.default.removeItem(at: carpetaTemporal) }
        let temporal = carpetaTemporal.appendingPathComponent("\(UUID().uuidString).pdf")

        let argumentos = argumentosComunes + perfil.argumentos(para: origen) + [
            "-sOutputFile=\(temporal.path)",
            "-c", perfil.parametrosDistiller,
            "-f", origen.path,
        ]
        do {
            _ = try await motor.ejecutar(argumentos)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ErrorCompresion.fallo(origen.lastPathComponent)
        }

        try verificar(temporal, paginasEsperadas: paginas)
        let comprimido = try tamano(temporal)
        guard Double(comprimido) <= Double(original) * (1 - reduccionMinima) else {
            return ResultadoCompresion(original: original, comprimido: comprimido, destino: nil)
        }
        try Task.checkCancellation()
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return ResultadoCompresion(original: original, comprimido: comprimido, destino: destino)
    }

    /// Prueba varios perfiles sin dejar nada en las carpetas del usuario: cada
    /// resultado pasa las mismas comprobaciones y se borra al terminar.
    static func probar(
        _ origen: URL, perfiles: [(String, any AjustesGhostscript)], motor: MotorGhostscript? = MotorGhostscript.localizar()
    ) async throws -> [MedidaPerfil] {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-prueba-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        var medidas: [MedidaPerfil] = []
        for (indice, (nombre, ajustes)) in perfiles.enumerated() {
            try Task.checkCancellation()
            let destino = carpeta.appendingPathComponent("\(indice).pdf")
            do {
                let r = try await comprimir(origen, ajustes: ajustes, en: destino, motor: motor)
                medidas.append(MedidaPerfil(nombre: nombre, original: r.original, comprimido: r.comprimido,
                                            mereceLaPena: r.guardado, error: nil))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                medidas.append(MedidaPerfil(nombre: nombre, original: 0, comprimido: 0,
                                            mereceLaPena: false, error: error.localizedDescription))
            }
        }
        return medidas
    }

    /// Que se abra, tenga las mismas páginas y sea PDF 1.7.
    static func verificar(_ url: URL, paginasEsperadas: Int) throws {
        guard let documento = PDFDocument(url: url) else {
            throw ErrorCompresion.resultadoIncorrecto("no se puede abrir")
        }
        guard documento.pageCount == paginasEsperadas else {
            throw ErrorCompresion.resultadoIncorrecto("tiene \(documento.pageCount) páginas en vez de \(paginasEsperadas)")
        }
        let cabecera = try FileHandle(forReadingFrom: url).read(upToCount: 8) ?? Data()
        guard cabecera == Data("%PDF-1.7".utf8) else {
            throw ErrorCompresion.resultadoIncorrecto("no es PDF 1.7")
        }
    }

    static func tamano(_ url: URL) throws -> Int64 {
        let valores = try url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(valores.fileSize ?? 0)
    }

    /// Carpeta temporal en el mismo disco que el destino (para poder mover sin
    /// copiar) y sin «%» en la ruta. Si no, la temporal del sistema.
    static func carpetaTemporal(junto destino: URL) throws -> URL {
        let gestor = FileManager.default
        if let cerca = try? gestor.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                       appropriateFor: destino, create: true),
           !cerca.path.contains("%") {
            return cerca
        }
        let general = gestor.temporaryDirectory.appendingPathComponent("pdfmac-\(UUID().uuidString)")
        try gestor.createDirectory(at: general, withIntermediateDirectories: true)
        return general
    }
}
