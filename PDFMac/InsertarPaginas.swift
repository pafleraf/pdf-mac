import CoreGraphics
import Foundation
import PDFKit

/// Errores de «Insertar páginas», con el texto que ve el usuario.
enum ErrorInsertar: LocalizedError, Equatable {
    case sinQpdf
    case qpdfFallo(String)
    case noCoincide(Int)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Falta qpdf, el programa que junta las páginas. Instálalo desde la Terminal con: brew install qpdf"
        case let .qpdfFallo(detalle): "qpdf no ha podido juntar las páginas: \(detalle)"
        case let .noCoincide(pagina): "Al comprobar el archivo guardado, la página \(pagina) no es la que tocaba. No se ha guardado."
        }
    }
}

/// Una página del resultado.
enum Hoja: Hashable, Sendable {
    /// Una página (desde 1) de un PDF.
    case pagina(URL, Int)
    case blanca(CGSize)
}

/// Mete en un PDF páginas en blanco o de otros. El PDF principal pone lo que es
/// del documento entero: título, marcadores, límites de impresión.
enum InsertarPaginas {

    // MARK: El orden

    /// Alterna los anversos con los reversos. Si falta alguna, las que sobran van al final.
    /// - Parameter alReves: los reversos se escanearon dando la vuelta al taco, así que el primero es el de la última hoja.
    static func intercalar(_ a: URL, paginas n: Int, con b: URL, paginas m: Int, alReves: Bool) -> [Hoja] {
        var salida: [Hoja] = []
        for i in 1...max(n, m, 1) {
            if i <= n { salida.append(.pagina(a, i)) }
            if i <= m { salida.append(.pagina(b, alReves ? m + 1 - i : i)) }
        }
        return salida
    }

    /// Los archivos y páginas para `--pages`, con las seguidas juntas. El principal es siempre «.».
    static func argumentos(_ hojas: [Hoja], principal: URL, blancas: [CGSize: URL]) -> [String] {
        var salida: [(archivo: String, tramos: [ClosedRange<Int>])] = []
        for hoja in hojas {
            let archivo: String, n: Int
            switch hoja {
            case let .pagina(url, pagina): (archivo, n) = (mismo(url, principal) ? "." : url.path, pagina)
            case let .blanca(tamano): (archivo, n) = (blancas[tamano]?.path ?? "", 1)
            }
            guard salida.last?.archivo == archivo, let ultimo = salida.last?.tramos.last else {
                salida.append((archivo, [n...n]))
                continue
            }
            let i = salida.count - 1
            if ultimo.upperBound + 1 == n {
                salida[i].tramos[salida[i].tramos.count - 1] = ultimo.lowerBound...n
            } else {
                salida[i].tramos.append(n...n)
            }
        }
        return salida.flatMap { [$0.archivo, $0.tramos.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",")] }
    }

    private static func mismo(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath() == b.standardizedFileURL.resolvingSymlinksInPath()
    }

    // MARK: Guardar

    /// Escribe el resultado y devuelve lo que conviene saber de él.
    static func guardar(_ hojas: [Hoja], principal: URL, en destino: URL,
                        motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> [String] {
        guard let motor else { throw ErrorInsertar.sinQpdf }
        guard !hojas.isEmpty else { throw ErrorPDF.sinPaginas }
        var documentos = [principal: try OperacionesPDF.abrir(principal)]
        for case let .pagina(url, n) in hojas {
            let documento = try documentos[url] ?? OperacionesPDF.abrir(url)
            documentos[url] = documento
            guard (1...documento.pageCount).contains(n) else { throw ErrorPDF.paginaFueraDeRango(n, total: documento.pageCount) }
        }
        try OperacionesPDF.comprobarDestino(destino, origenes: Array(documentos.keys))

        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("insertar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let temporal = destino.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { for url in [carpeta, temporal] { try? FileManager.default.removeItem(at: url) } }

        var blancas: [CGSize: URL] = [:]
        for case let .blanca(tamano) in hojas where blancas[tamano] == nil {
            blancas[tamano] = try crearBlanca(tamano, en: carpeta.appendingPathComponent("blanca-\(blancas.count).pdf"))
        }
        try await qpdf([principal.path, "--pages"] + argumentos(hojas, principal: principal, blancas: blancas) + ["--", temporal.path],
                       crea: temporal, motor: motor)
        try await quitarEtiquetas(hojas, principal: principal, documentos: documentos, de: temporal, carpeta: carpeta, motor: motor)
        try comprobar(temporal, hojas: hojas, documentos: documentos)
        let avisos = await avisos(temporal, principal: principal, documentos: documentos)
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return avisos
    }

    private static func qpdf(_ argumentos: [String], crea salida: URL, motor: MotorQpdf) async throws {
        let (codigo, texto) = try await motor.ejecutar(argumentos: argumentos)
        guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: salida.path) else {
            throw ErrorInsertar.qpdfFallo(Limpieza.ultimaLinea(texto))
        }
    }

    private static func crearBlanca(_ tamano: CGSize, en url: URL) throws -> URL {
        var caja = CGRect(origin: .zero, size: tamano)
        guard let contexto = CGContext(url as CFURL, mediaBox: &caja, nil) else { throw ErrorPDF.noSeEscribe(url.lastPathComponent) }
        contexto.beginPDFPage(nil)
        contexto.endPDFPage()
        contexto.closePDF()
        return url
    }

    /// Las etiquetas de accesibilidad de una página insertada son números que se buscan en
    /// las del documento: aquí llevarían al texto de otra página. Se quitan.
    private static func quitarEtiquetas(_ hojas: [Hoja], principal: URL, documentos: [URL: PDFDocument], de url: URL,
                                        carpeta: URL, motor: MotorQpdf) async throws {
        var ajenas: Set<Int> = []
        for (i, hoja) in hojas.enumerated() {
            guard case let .pagina(origen, n) = hoja, !mismo(origen, principal),
                  let d = documentos[origen]?.page(at: n - 1)?.pageRef?.dictionary else { continue }
            var numero: CGPDFInteger = 0
            if CGPDFDictionaryGetInteger(d, "StructParents", &numero) { ajenas.insert(i) }
        }
        guard !ajenas.isEmpty else { return }
        let objetos = try await Limpieza.objetos(de: url, motor: motor)
        let claves = objetos.paginas()
        guard claves.count == hojas.count else { throw ErrorPDF.verificacionFallida(esperadas: hojas.count, obtenidas: claves.count) }
        var cambios: [String: Any] = [:]
        for i in ajenas {
            guard var pagina = objetos.diccionarioPropio(claves[i]) else { continue }
            pagina.removeValue(forKey: "/StructParents")
            cambios[claves[i]] = ["value": pagina]
            for nota in objetos.lista(pagina["/Annots"]) ?? [] {
                guard let clave = (nota as? String).flatMap(Objetos.clave), var d = objetos.diccionarioPropio(clave),
                      d.removeValue(forKey: "/StructParent") != nil else { continue }
                cambios[clave] = ["value": d]
            }
        }
        let json = carpeta.appendingPathComponent("cambios.json"), limpio = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        // Junto al destino: entre discos distintos no se puede sustituir un archivo por otro.
        defer { try? FileManager.default.removeItem(at: limpio) }
        try JSONSerialization.data(withJSONObject: ["qpdf": [objetos.cabecera, cambios]], options: .withoutEscapingSlashes).write(to: json)
        try await qpdf([url.path, "--update-from-json=\(json.path)", limpio.path], crea: limpio, motor: motor)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: limpio)
    }

    /// Cada página, contra la suya de partida.
    private static func comprobar(_ url: URL, hojas: [Hoja], documentos: [URL: PDFDocument]) throws {
        let guardado = PDFDocument(url: url)
        guard let guardado, guardado.pageCount == hojas.count else {
            throw ErrorPDF.verificacionFallida(esperadas: hojas.count, obtenidas: guardado?.pageCount ?? 0)
        }
        for (i, hoja) in hojas.enumerated() {
            guard let pagina = guardado.page(at: i) else { throw ErrorInsertar.noCoincide(i + 1) }
            let tamano = TamanoPagina.tamanoVisible(pagina)
            func mide(_ t: CGSize) -> Bool { abs(t.width - tamano.width) < 0.1 && abs(t.height - tamano.height) < 0.1 }
            switch hoja {
            case let .blanca(t):
                guard mide(t), (pagina.string ?? "").isEmpty else { throw ErrorInsertar.noCoincide(i + 1) }
            case let .pagina(origen, n):
                guard let antes = documentos[origen]?.page(at: n - 1), mide(TamanoPagina.tamanoVisible(antes)),
                      antes.rotation == pagina.rotation, antes.string == pagina.string,
                      antes.annotations.count == pagina.annotations.count else { throw ErrorInsertar.noCoincide(i + 1) }
            }
        }
    }

    private static func avisos(_ copia: URL, principal: URL, documentos: [URL: PDFDocument]) async -> [String] {
        var avisos = await Perdidas.avisos(original: principal, copia: copia)
        for (url, documento) in documentos.sorted(by: { $0.key.path < $1.key.path }) where !mismo(url, principal) {
            let nombre = url.lastPathComponent
            if documento.isEncrypted { avisos.append("los límites de «\(nombre)» no pasan a la copia") }
            if (try? Data(contentsOf: url, options: .mappedIfSafe))?.range(of: Data("/ByteRange".utf8)) != nil {
                avisos.append("la firma digital de «\(nombre)» no vale en la copia")
            }
            if let catalogo = documento.documentRef?.catalog {
                var capas: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(catalogo, "OCProperties", &capas) {
                    avisos.append("«\(nombre)» tiene capas: las que estén ocultas pueden verse")
                }
            }
        }
        return avisos
    }
}
