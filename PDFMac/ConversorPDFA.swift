import Foundation
import PDFKit

enum ErrorPDFA: LocalizedError, Equatable {
    case faltaGhostscript
    case fallo(String)
    case noCumple(String)
    case paginasDistintas(esperadas: Int, obtenidas: Int)

    var errorDescription: String? {
        switch self {
        case .faltaGhostscript: "No se encuentra Ghostscript. Instálalo con «brew install ghostscript»."
        case let .fallo(nombre): "No se pudo convertir «\(nombre)» a PDF/A."
        case let .noCumple(nombre):
            "«\(nombre)» no se ha podido convertir en un PDF/A válido: veraPDF lo rechaza. No se ha guardado nada."
        case let .paginasDistintas(esperadas, obtenidas):
            "El resultado tendría \(obtenidas) páginas en vez de \(esperadas). No se ha guardado nada."
        }
    }
}

/// Acceso a veraPDF, el validador de referencia de PDF/A (necesita Java).
struct MotorVeraPDF: Sendable {
    let ruta: URL

    static let rutasCandidatas = [
        "/opt/homebrew/bin/verapdf",
        "/usr/local/bin/verapdf",
    ]

    static func localizar() -> MotorVeraPDF? {
        for ruta in rutasCandidatas where FileManager.default.isExecutableFile(atPath: ruta) {
            return MotorVeraPDF(ruta: URL(fileURLWithPath: ruta))
        }
        return nil
    }

    /// Valida contra PDF/A-2b, sea cual sea el nivel que el archivo dice cumplir.
    /// veraPDF termina con 0 aunque el archivo no cumpla: se lee la primera
    /// palabra de su informe, PASS o FAIL.
    func cumple(_ url: URL) async throws -> Bool {
        let (_, salida) = try await ProgramaExterno.ejecutar(
            ruta, argumentos: ["--flavour", "2b", "--format", "text", url.path])
        return salida.split(separator: "\n").contains { $0.hasPrefix("PASS ") }
    }
}

struct ResultadoPDFA: Sendable, Equatable {
    let destino: URL
    /// false si no está veraPDF: solo se han hecho comprobaciones básicas.
    let validado: Bool
    /// Si hubo que pasar los colores a RGB (por ejemplo, CMYK de imprenta).
    let coloresConvertidos: Bool
    let caracteresOriginal: Int
    let caracteresPerdidos: Int
    let tamanoOriginal: Int64
    let tamanoNuevo: Int64
}

/// Texto del PDF tal como lo extrae PDFKit (el mismo que se busca en Vista Previa).
enum TextoPDF {
    static func extraer(_ url: URL) -> String {
        PDFDocument(url: url)?.string ?? ""
    }

    /// Sin espacios y con las ligaduras («ﬁ») separadas, para comparar. Tampoco
    /// cuenta el U+FFFC, que PDFKit pone en el sitio de una imagen y no es texto.
    static func normalizado(_ texto: String) -> String {
        texto.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace && $0 != "\u{FFFC}" }
    }

    /// Caracteres del original que faltan en el resultado, contando cuántas
    /// veces aparece cada uno (sin tener en cuenta el orden).
    static func perdidos(original: String, resultado: String) -> Int {
        var cuenta: [Character: Int] = [:]
        for c in normalizado(original) { cuenta[c, default: 0] += 1 }
        for c in normalizado(resultado) { cuenta[c, default: 0] -= 1 }
        return cuenta.values.reduce(0) { $0 + max(0, $1) }
    }
}

/// Arregla antes de convertir dos cosas que Ghostscript pierde en modo PDF/A.
///
/// Los enlaces sin la marca «se imprime»: PDF/A la exige y Ghostscript, en vez
/// de ponerla, quita el enlace. Muchos programas (LibreOffice, por ejemplo) no
/// la ponen.
///
/// Y las fuentes simples sin tabla ToUnicode, a las que se les añade.
/// Ghostscript convierte las fuentes TrueType en fuentes CID y
/// solo conserva la correspondencia con el texto si el original traía
/// ToUnicode. Los PDF que crea macOS (Quartz) no la traen, así que sin esto
/// el resultado se ve igual pero ya no se puede buscar ni copiar el texto.
enum ReparadorTexto {

    /// Escribe en `destino` una copia arreglada y devuelve cuántas fuentes y
    /// objetos con enlaces ha cambiado. Si no hay nada que arreglar o algo
    /// falla, devuelve 0 y no escribe nada. Sin `fuentes`, solo los enlaces.
    static func arreglar(_ origen: URL, en destino: URL, fuentes: Bool = true, carpeta: URL, motor: MotorQpdf) async throws -> Int {
        let objetosJSON = carpeta.appendingPathComponent("objetos.json")
        let (lectura, _) = try await motor.ejecutar(argumentos: [
            origen.path, "--json-output", "--json-stream-data=none", objetosJSON.path,
        ])
        guard lectura == 0 || lectura == 3,
              let raiz = try? JSONSerialization.jsonObject(with: Data(contentsOf: objetosJSON)) as? [String: Any],
              let partes = raiz["qpdf"] as? [Any], partes.count == 2,
              let cabecera = partes[0] as? [String: Any], var siguiente = cabecera["maxobjectid"] as? Int,
              let objetos = partes[1] as? [String: Any]
        else { return 0 }

        var cambios: [String: Any] = [:]
        var arregladas = 0
        for (clave, objeto) in objetos {
            guard let contenido = (objeto as? [String: Any])?["value"] else { continue }
            if let conEnlaces = imprimirEnlaces(contenido) {
                cambios[clave] = ["value": conEnlaces]
                arregladas += 1
                continue
            }
            guard fuentes, let valor = contenido as? [String: Any],
                  valor["/Type"] as? String == "/Font", valor["/ToUnicode"] == nil,
                  let tipo = valor["/Subtype"] as? String,
                  let codificacion = codificacion(tipo: tipo, encoding: valor["/Encoding"])
            else { continue }
            siguiente += 1
            let referencia = "\(siguiente) 0 R"
            cambios["obj:\(referencia)"] = ["stream": ["dict": [String: Any](), "data": cmap(codificacion).base64EncodedString()]]
            var nuevo = valor
            nuevo["/ToUnicode"] = referencia
            cambios[clave] = ["value": nuevo]
            arregladas += 1
        }
        guard arregladas > 0 else { return 0 }

        let actualizacion: [String: Any] = ["qpdf": [
            ["jsonversion": 2, "pushedinheritedpageresources": false, "calledgetallpages": false, "maxobjectid": siguiente],
            cambios,
        ]]
        let cambiosJSON = carpeta.appendingPathComponent("cambios.json")
        try JSONSerialization.data(withJSONObject: actualizacion, options: .withoutEscapingSlashes).write(to: cambiosJSON)
        let (escritura, _) = try await motor.ejecutar(argumentos: [
            origen.path, "--update-from-json=\(cambiosJSON.path)", destino.path,
        ])
        guard escritura == 0 || escritura == 3, FileManager.default.fileExists(atPath: destino.path) else { return 0 }
        return arregladas
    }

    /// El mismo valor con sus enlaces marcados para imprimir, o `nil` si no hay
    /// ninguno que cambiar. Los que están ocultos a propósito se dejan.
    static func imprimirEnlaces(_ valor: Any) -> Any? {
        if let lista = valor as? [Any] {
            let nuevos = lista.map(imprimirEnlaces)
            guard nuevos.contains(where: { $0 != nil }) else { return nil }
            return zip(lista, nuevos).map { $1 ?? $0 }
        }
        guard var dic = valor as? [String: Any] else { return nil }
        if dic["/Subtype"] as? String == "/Link", dic["/Rect"] != nil {
            let marcas = dic["/F"] as? Int ?? 0
            // Invisible (1), oculto (2), sin ver en pantalla (32) y alternar (256).
            guard marcas & 4 == 0, marcas & (1 | 2 | 32 | 256) == 0 else { return nil }
            dic["/F"] = marcas | 4
            return dic
        }
        var cambia = false
        for (clave, dentro) in dic {
            if let nuevo = imprimirEnlaces(dentro) { dic[clave] = nuevo; cambia = true }
        }
        return cambia ? dic : nil
    }

    /// Solo codificaciones conocidas. Una TrueType sin /Encoding (como las de
    /// Quartz) usa la de Mac. El resto se deja como está.
    static func codificacion(tipo: String, encoding: Any?) -> String.Encoding? {
        guard tipo == "/TrueType" || tipo == "/Type1" else { return nil }
        switch encoding {
        case let nombre as String where nombre == "/MacRomanEncoding": return .macOSRoman
        case let nombre as String where nombre == "/WinAnsiEncoding": return .windowsCP1252
        case nil where tipo == "/TrueType": return .macOSRoman
        default: return nil
        }
    }

    /// CMap de un byte. Cada código va a un solo carácter: Ghostscript descarta
    /// las entradas de varios (por eso «ﬁ» queda como ligadura y no «fi»).
    static func cmap(_ codificacion: String.Encoding) -> Data {
        var pares: [String] = []
        for codigo in 0x20...0xFF {
            guard let texto = String(data: Data([UInt8(codigo)]), encoding: codificacion),
                  texto.unicodeScalars.count == 1, let escalar = texto.unicodeScalars.first,
                  escalar.value >= 0x20, !(0x7F...0x9F).contains(escalar.value), escalar.value != 0xFFFD,
                  escalar.value <= 0xFFFF
            else { continue }
            pares.append(String(format: "<%02X> <%04X>", codigo, escalar.value))
        }
        var lineas = [
            "/CIDInit /ProcSet findresource begin", "12 dict begin", "begincmap",
            "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def",
            "/CMapName /Adobe-Identity-UCS def", "/CMapType 2 def",
            "1 begincodespacerange", "<00> <FF>", "endcodespacerange",
        ]
        for inicio in stride(from: 0, to: pares.count, by: 100) {
            let bloque = pares[inicio..<min(inicio + 100, pares.count)]
            lineas.append("\(bloque.count) beginbfchar")
            lineas += bloque
            lineas.append("endbfchar")
        }
        lineas += ["endcmap", "CMapName currentdict /CMap defineresource pop", "end", "end"]
        return Data(lineas.joined(separator: "\n").utf8)
    }
}

enum ConversorPDFA {

    enum Paso: Sendable {
        case preparando, convirtiendo, validando, comprobando
    }

    /// Convierte a PDF/A-2b.
    ///
    /// 1. Marca los enlaces para imprimir y añade ToUnicode a las fuentes que no
    ///    lo tienen, si con eso el texto sigue saliendo igual (si no, solo lo
    ///    primero; y si tampoco, se usa el original).
    /// 2. Ghostscript sin tocar los colores, para conservar las fotos JPEG tal
    ///    cual. Si veraPDF lo rechaza (colores de dispositivo que no casan con
    ///    el perfil sRGB), se repite pasando los colores a RGB. Sin veraPDF se
    ///    pasa directamente a RGB, que es lo que Ghostscript garantiza.
    /// 3. Comprueba páginas y texto antes de colocar el archivo.
    ///
    /// Las imágenes que no eran JPEG se guardan sin pérdida (Flate): en un
    /// formato de archivo no se vuelve a comprimir con pérdida.
    static func convertir(
        _ origen: URL, en destino: URL,
        ghostscript: MotorGhostscript? = MotorGhostscript.localizar(),
        qpdf: MotorQpdf? = MotorQpdf.localizar(),
        veraPDF: MotorVeraPDF? = MotorVeraPDF.localizar(),
        paso: @Sendable (Paso) -> Void = { _ in }
    ) async throws -> ResultadoPDFA {
        guard let ghostscript, let icc = perfilSRGB(de: ghostscript) else { throw ErrorPDFA.faltaGhostscript }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let paginas = try OperacionesPDF.numeroDePaginas(origen)
        let textoOriginal = TextoPDF.extraer(origen)

        let carpeta = try Compresor.carpetaTemporal(junto: destino)
        defer { try? FileManager.default.removeItem(at: carpeta) }

        paso(.preparando)
        var entrada = origen
        if let qpdf {
            for fuentes in [true, false] where entrada == origen {
                let reparado = carpeta.appendingPathComponent("reparado-\(fuentes).pdf")
                if try await ReparadorTexto.arreglar(origen, en: reparado, fuentes: fuentes, carpeta: carpeta, motor: qpdf) > 0,
                   TextoPDF.normalizado(TextoPDF.extraer(reparado)) == TextoPDF.normalizado(textoOriginal) {
                    entrada = reparado
                }
            }
        }
        let definicion = carpeta.appendingPathComponent("pdfa.ps")
        try Data(definicionPDFA(icc: icc).utf8).write(to: definicion)

        let salida = carpeta.appendingPathComponent("pdfa.pdf")
        var validado = false
        var convertidos = veraPDF == nil
        while true {
            paso(.convirtiendo)
            try? FileManager.default.removeItem(at: salida)
            do {
                _ = try await ghostscript.ejecutar(argumentos(
                    entrada: entrada, salida: salida, definicion: definicion, icc: icc, convertirColores: convertidos))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ErrorPDFA.fallo(origen.lastPathComponent)
            }
            guard let veraPDF else { break }
            paso(.validando)
            if try await veraPDF.cumple(salida) {
                validado = true
                break
            }
            guard !convertidos else { throw ErrorPDFA.noCumple(origen.lastPathComponent) }
            convertidos = true
        }

        paso(.comprobando)
        guard let documento = PDFDocument(url: salida) else { throw ErrorPDFA.fallo(origen.lastPathComponent) }
        guard documento.pageCount == paginas else {
            throw ErrorPDFA.paginasDistintas(esperadas: paginas, obtenidas: documento.pageCount)
        }
        if !validado {
            // Sin veraPDF, al menos que declare ser PDF/A-2 y tenga perfil de color.
            let datos = try Data(contentsOf: salida)
            let parte = ["pdfaid:part='2'", "pdfaid:part=\"2\"", "<pdfaid:part>2</pdfaid:part>"]
            guard datos.starts(with: Data("%PDF-1.7".utf8)),
                  parte.contains(where: { datos.range(of: Data($0.utf8)) != nil }),
                  datos.range(of: Data("/OutputIntents".utf8)) != nil
            else { throw ErrorPDFA.fallo(origen.lastPathComponent) }
        }
        let perdidos = TextoPDF.perdidos(original: textoOriginal, resultado: documento.string ?? "")

        try Task.checkCancellation()
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: salida)
            } else {
                try FileManager.default.moveItem(at: salida, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return ResultadoPDFA(
            destino: destino, validado: validado, coloresConvertidos: convertidos,
            caracteresOriginal: TextoPDF.normalizado(textoOriginal).count, caracteresPerdidos: perdidos,
            tamanoOriginal: try Compresor.tamano(origen), tamanoNuevo: try Compresor.tamano(destino))
    }

    static func argumentos(entrada: URL, salida: URL, definicion: URL, icc: URL, convertirColores: Bool) -> [String] {
        [
            "-q", "-dNOPAUSE", "-dBATCH", "-dSAFER", "--permit-file-read=\(icc.path)",
            "-sDEVICE=pdfwrite", "-dPDFA=2", "-dPDFACompatibilityPolicy=1",
            "-sColorConversionStrategy=\(convertirColores ? "RGB" : "LeaveColorUnchanged")",
            "-dAutoRotatePages=/None",
            "-dAutoFilterColorImages=false", "-dColorImageFilter=/FlateEncode",
            "-dAutoFilterGrayImages=false", "-dGrayImageFilter=/FlateEncode",
            "-sOutputFile=\(salida.path)",
            definicion.path, entrada.path,
        ]
    }

    /// El perfil sRGB que trae Ghostscript, junto a su ejecutable.
    static func perfilSRGB(de motor: MotorGhostscript) -> URL? {
        let prefijo = motor.ruta.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let perfil = prefijo.appendingPathComponent("share/ghostscript/iccprofiles/srgb.icc")
        return FileManager.default.fileExists(atPath: perfil.path) ? perfil : nil
    }

    /// Versión propia de PDFA_def.ps: el perfil sRGB como OutputIntent. A
    /// diferencia de la de Ghostscript, no cambia el título del documento.
    static func definicionPDFA(icc: URL) -> String {
        let ruta = icc.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
        return """
        /ICCProfile (\(ruta)) def
        [/_objdef {icc_PDFA} /type /stream /OBJ pdfmark
        [{icc_PDFA} << /N 3 >> /PUT pdfmark
        [{icc_PDFA} ICCProfile (r) file /PUT pdfmark
        [/_objdef {OutputIntent_PDFA} /type /dict /OBJ pdfmark
        [{OutputIntent_PDFA} <<
          /Type /OutputIntent
          /S /GTS_PDFA1
          /DestOutputProfile {icc_PDFA}
          /OutputConditionIdentifier (sRGB)
        >> /PUT pdfmark
        [{Catalog} << /OutputIntents [ {OutputIntent_PDFA} ] >> /PUT pdfmark

        """
    }
}
