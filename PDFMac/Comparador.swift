import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Errores de Comparar, con el texto que ve el usuario.
enum ErrorComparar: LocalizedError, Equatable {
    case mismoArchivo
    case sinTexto(String)
    case demasiadoLargo

    var errorDescription: String? {
        switch self {
        case .mismoArchivo: "Has elegido el mismo archivo dos veces."
        case let .sinTexto(nombre): "No se ha encontrado texto en «\(nombre)», ni reconociéndolo como escaneo."
        case .demasiadoLargo: "Los documentos son demasiado largos para compararlos (más de 200 000 palabras entre los dos)."
        }
    }
}

/// Un rectángulo en una página, en puntos de la página tal como se ve
/// (origen abajo a la izquierda, giro aplicado). La página empieza en 0.
struct MarcoPagina: Sendable, Equatable, Hashable {
    var pagina: Int
    var rect: CGRect
}

/// Un cambio entre las dos versiones: un trozo quitado, uno añadido o uno
/// sustituido por otro.
struct Cambio: Identifiable, Sendable, Equatable {
    enum Tipo: Sendable, Equatable { case cambiado, anadido, quitado }

    /// Empieza en 1, en el orden del documento.
    var id: Int
    var tipo: Tipo
    var antes: String
    var despues: String
    /// Dónde está en cada versión (si en una no hay nada, el sitio donde iría).
    var paginaAntes: Int
    var paginaDespues: Int
    var marcosAntes: [MarcoPagina]
    var marcosDespues: [MarcoPagina]
    /// Adonde saltar en cada versión: el primer marco, o la palabra de al lado.
    var anclaAntes: MarcoPagina?
    var anclaDespues: MarcoPagina?

    var nombreTipo: String {
        switch tipo {
        case .cambiado: "Cambiado"
        case .anadido: "Añadido"
        case .quitado: "Quitado"
        }
    }

    /// «pág. 3» o «pág. 3 → 4», contando desde 1.
    var textoPaginas: String {
        paginaAntes == paginaDespues ? "pág. \(paginaAntes + 1)" : "pág. \(paginaAntes + 1) → \(paginaDespues + 1)"
    }
}

struct ResultadoComparacion: Sendable, Equatable {
    var cambios: [Cambio]
    var paginasAntes: Int
    var paginasDespues: Int
    var palabrasAntes: Int
    var palabrasDespues: Int
    /// Páginas sin texto que se han leído con reconocimiento de texto.
    var reconocidas: Int

    var sinDiferencias: Bool { cambios.isEmpty }
}

/// Compara el texto de dos PDF palabra a palabra y monta el informe.
enum Comparador {
    static let maximoPalabras = 200_000
    /// Lo más largo que se copia de un cambio en la lista y el informe.
    static let maximoCaracteres = 300

    struct Palabra: Sendable, Equatable {
        var pagina: Int
        var rango: NSRange
        var texto: String
    }

    /// Las palabras de cada página, en orden. Las comillas y guiones
    /// tipográficos cuentan igual que los rectos.
    static func palabras(_ textos: [TextoPagina]) -> [Palabra] {
        var resultado: [Palabra] = []
        let expresion = try! NSRegularExpression(pattern: "\\S+")
        for (indice, texto) in textos.enumerated() {
            let cadena = texto.texto as NSString
            for coincidencia in expresion.matches(in: texto.texto, range: NSRange(location: 0, length: cadena.length)) {
                resultado.append(Palabra(pagina: indice, rango: coincidencia.range,
                                         texto: normalizar(cadena.substring(with: coincidencia.range))))
            }
        }
        return resultado
    }

    static func normalizar(_ palabra: String) -> String {
        var p = palabra.precomposedStringWithCanonicalMapping
        for (de, a) in [("“", "\""), ("”", "\""), ("„", "\""), ("«", "\""), ("»", "\""), ("‘", "'"), ("’", "'"),
                        ("–", "-"), ("—", "-"), ("\u{00AD}", "")] {
            p = p.replacingOccurrences(of: de, with: a)
        }
        return p
    }

    /// Trozos distintos: posiciones en `a` que se quitan y en `b` que se añaden,
    /// agrupadas en bloques seguidos.
    static func bloques(_ a: [String], _ b: [String]) -> [(quitado: Range<Int>, anadido: Range<Int>)] {
        let diferencia = b.difference(from: a)
        var quitados = Set<Int>(), anadidos = Set<Int>()
        for cambio in diferencia {
            switch cambio {
            case let .remove(offset, _, _): quitados.insert(offset)
            case let .insert(offset, _, _): anadidos.insert(offset)
            }
        }
        var resultado: [(Range<Int>, Range<Int>)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if quitados.contains(i) || anadidos.contains(j) {
                let i0 = i, j0 = j
                while quitados.contains(i) || anadidos.contains(j) {
                    while quitados.contains(i) { i += 1 }
                    while anadidos.contains(j) { j += 1 }
                }
                resultado.append((i0..<i, j0..<j))
            } else {
                i += 1
                j += 1
            }
        }
        return ajustar(resultado, a, b)
    }

    /// Un trozo solo quitado o solo añadido puede moverse por el texto igual
    /// que lo rodea sin cambiar el resultado («x Cláusula 6 … Cláusula» o
    /// «Cláusula 6 … x Cláusula»). Se coloca donde empiece y acabe en final
    /// de frase, que es como lo leería una persona.
    private static func ajustar(_ bloques: [(quitado: Range<Int>, anadido: Range<Int>)],
                                _ a: [String], _ b: [String]) -> [(quitado: Range<Int>, anadido: Range<Int>)] {
        func cierra(_ palabra: String) -> Bool { palabra.last.map { ".:;".contains($0) } ?? false }
        var resultado = bloques
        for k in resultado.indices {
            let (q, n) = resultado[k]
            guard q.isEmpty != n.isEmpty else { continue }
            // El trozo y la otra versión, desde el punto de vista del texto que lo tiene.
            let texto = q.isEmpty ? b : a
            let trozo = q.isEmpty ? n : q
            let limiteAntes = k > 0 ? (q.isEmpty ? resultado[k - 1].anadido.upperBound : resultado[k - 1].quitado.upperBound) : 0
            let limiteDespues = k + 1 < resultado.count
                ? (q.isEmpty ? resultado[k + 1].anadido.lowerBound : resultado[k + 1].quitado.lowerBound) : texto.count
            var desplazamientos = [0]
            var d = 0
            while trozo.lowerBound + d - 1 >= limiteAntes, texto[trozo.lowerBound + d - 1] == texto[trozo.upperBound + d - 1] {
                d -= 1
                desplazamientos.append(d)
            }
            d = 0
            while trozo.upperBound + d < limiteDespues, texto[trozo.lowerBound + d] == texto[trozo.upperBound + d] {
                d += 1
                desplazamientos.append(d)
            }
            func nota(_ d: Int) -> Int {
                let inicio = trozo.lowerBound + d, fin = trozo.upperBound + d
                return (inicio == 0 || cierra(texto[inicio - 1]) ? 2 : 0) + (cierra(texto[fin - 1]) ? 1 : 0)
            }
            // Ante un empate se queda donde estaba, y si no, lo más cerca.
            guard let mejor = desplazamientos.max(by: { (nota($0), -abs($0)) < (nota($1), -abs($1)) }), mejor != 0 else { continue }
            resultado[k] = (q.lowerBound + mejor..<q.upperBound + mejor, n.lowerBound + mejor..<n.upperBound + mejor)
        }
        return resultado
    }

    /// Compara el texto de las dos versiones. Las páginas sin texto se leen
    /// con reconocimiento de texto.
    static func comparar(
        _ antes: URL, con despues: URL,
        progreso: @escaping @Sendable (_ fase: String, _ hechas: Int, _ total: Int) -> Void = { _, _, _ in }
    ) async throws -> ResultadoComparacion {
        if antes.standardizedFileURL.resolvingSymlinksInPath() == despues.standardizedFileURL.resolvingSymlinksInPath() {
            throw ErrorComparar.mismoArchivo
        }
        let textosA = try await Censura.leer(antes) { progreso("Leyendo el original", $0, $1) }
        let textosB = try await Censura.leer(despues) { progreso("Leyendo la versión nueva", $0, $1) }
        let a = palabras(textosA), b = palabras(textosB)
        if a.isEmpty && b.isEmpty { throw ErrorComparar.sinTexto(antes.lastPathComponent) }
        guard a.count + b.count <= maximoPalabras else { throw ErrorComparar.demasiadoLargo }
        try Task.checkCancellation()
        progreso("Comparando", 0, 1)

        let documentoA = try OperacionesPDF.abrir(antes)
        let documentoB = try OperacionesPDF.abrir(despues)
        let trozos = bloques(a.map(\.texto), b.map(\.texto))
        var cambios: [Cambio] = []
        for (numero, trozo) in trozos.enumerated() {
            try Task.checkCancellation()
            let tipo: Cambio.Tipo = trozo.quitado.isEmpty ? .anadido : (trozo.anadido.isEmpty ? .quitado : .cambiado)
            let marcosA = marcos(Array(a[trozo.quitado]), textos: textosA, documento: documentoA)
            let marcosB = marcos(Array(b[trozo.anadido]), textos: textosB, documento: documentoB)
            let vecinaA = vecina(a, en: trozo.quitado.lowerBound)
            let vecinaB = vecina(b, en: trozo.anadido.lowerBound)
            cambios.append(Cambio(
                id: numero + 1, tipo: tipo,
                antes: texto(Array(a[trozo.quitado]), textos: textosA),
                despues: texto(Array(b[trozo.anadido]), textos: textosB),
                paginaAntes: a[trozo.quitado].first?.pagina ?? vecinaA?.pagina ?? 0,
                paginaDespues: b[trozo.anadido].first?.pagina ?? vecinaB?.pagina ?? 0,
                marcosAntes: marcosA, marcosDespues: marcosB,
                anclaAntes: marcosA.first ?? vecinaA.flatMap { marcos([$0], textos: textosA, documento: documentoA).first },
                anclaDespues: marcosB.first ?? vecinaB.flatMap { marcos([$0], textos: textosB, documento: documentoB).first }
            ))
        }
        return ResultadoComparacion(
            cambios: cambios, paginasAntes: textosA.count, paginasDespues: textosB.count,
            palabrasAntes: a.count, palabrasDespues: b.count,
            reconocidas: (textosA + textosB).filter(\.reconocida).count
        )
    }

    /// La palabra de antes del hueco, o la de después si es la primera.
    private static func vecina(_ palabras: [Palabra], en indice: Int) -> Palabra? {
        if indice > 0, indice - 1 < palabras.count { return palabras[indice - 1] }
        return palabras.indices.contains(indice) ? palabras[indice] : nil
    }

    /// El texto tal como está en la página (sin normalizar), recortado si es muy largo.
    private static func texto(_ trozo: [Palabra], textos: [TextoPagina]) -> String {
        let unido = trozo.map { (textos[$0.pagina].texto as NSString).substring(with: $0.rango) }.joined(separator: " ")
        return unido.count > maximoCaracteres ? String(unido.prefix(maximoCaracteres)) + "…" : unido
    }

    /// Rectángulos (uno por línea) de unas palabras seguidas, que pueden
    /// pasar de una página a la siguiente.
    private static func marcos(_ trozo: [Palabra], textos: [TextoPagina], documento: PDFDocument) -> [MarcoPagina] {
        let porPagina = Dictionary(grouping: trozo, by: \.pagina)
        return porPagina.keys.sorted().flatMap { pagina -> [MarcoPagina] in
            guard let primera = porPagina[pagina]?.first, let ultima = porPagina[pagina]?.last else { return [] }
            let rango = NSRange(location: primera.rango.location,
                                length: NSMaxRange(ultima.rango) - primera.rango.location)
            return Censura.marcos(rango, en: textos[pagina], pagina: documento.page(at: pagina))
                .map { MarcoPagina(pagina: pagina, rect: $0) }
        }
    }

    // MARK: Informe

    /// Guarda un PDF con la lista de cambios y las dos versiones marcadas:
    /// en rojo lo quitado del original y en verde lo añadido en la nueva.
    static func informe(_ resultado: ResultadoComparacion, antes: URL, despues: URL, en destino: URL) throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [antes, despues])
        let carpeta = destino.deletingLastPathComponent()
        let temporales = (0..<3).map { _ in carpeta.appendingPathComponent(".\(UUID().uuidString).pdf") }
        defer { for url in temporales { try? FileManager.default.removeItem(at: url) } }

        _ = try resumen(resultado, antes: antes, despues: despues, en: temporales[0])
        try marcado(antes, marcos: resultado.cambios.map { ($0.id, $0.marcosAntes) }, color: colorQuitado, en: temporales[1])
        try marcado(despues, marcos: resultado.cambios.map { ($0.id, $0.marcosDespues) }, color: colorAnadido, en: temporales[2])
        // Se monta en un documento nuevo: así el índice se guarda (en uno abierto
        // desde un archivo, PDFKit lo pierde al escribir).
        let documento = PDFDocument()
        var partes: [(String, PDFPage)] = []
        let titulos = ["Cambios", "Original: \(antes.lastPathComponent)", "Versión nueva: \(despues.lastPathComponent)"]
        let fuentes = try temporales.map { url throws in try OperacionesPDF.abrir(url) }
        for (fuente, titulo) in zip(fuentes, titulos) {
            for i in 0..<fuente.pageCount {
                guard let pagina = fuente.page(at: i) else { continue }
                documento.insert(pagina, at: documento.pageCount)
                if i == 0 { partes.append((titulo, pagina)) }
            }
        }
        let raiz = PDFOutline()
        documento.outlineRoot = raiz
        for (posicion, (titulo, pagina)) in partes.enumerated() {
            let entrada = PDFOutline()
            entrada.label = titulo
            entrada.destination = PDFDestination(page: pagina, at: CGPoint(x: 0, y: pagina.bounds(for: .cropBox).maxY))
            raiz.insertChild(entrada, at: posicion)
        }
        documento.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Comparación de \(antes.lastPathComponent) y \(despues.lastPathComponent)"]
        try OperacionesPDF.guardar(documento, en: destino)
        withExtendedLifetime(fuentes) {}
    }

    static let colorQuitado = CGColor(srgbRed: 1, green: 0.35, blue: 0.35, alpha: 1)
    static let colorAnadido = CGColor(srgbRed: 0.3, green: 0.85, blue: 0.35, alpha: 1)

    private static func marcado(_ url: URL, marcos: [(Int, [MarcoPagina])], color: CGColor, en destino: URL) throws {
        let documento = try DocumentoConCapas(url)
        var porPagina: [Int: [(Int, CGRect)]] = [:]
        for (numero, lista) in marcos {
            for marco in lista { porPagina[marco.pagina, default: []].append((numero, marco.rect)) }
        }
        for (indice, lista) in porPagina {
            guard let pagina = documento.pagina(indice) else { continue }
            pagina.anadir { ctx in
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(color.copy(alpha: 0.45) ?? color)
                for (_, rect) in lista { ctx.fill(rect) }
                ctx.setBlendMode(.normal)
                // El número del cambio en el margen izquierdo, una vez por cambio.
                var puestos = Set<Int>()
                for (numero, rect) in lista where puestos.insert(numero).inserted {
                    etiqueta("\(numero)", en: CGPoint(x: 3, y: rect.midY), color: color, ctx)
                }
            }
        }
        try documento.guardar(en: destino)
    }

    private static func etiqueta(_ texto: String, en punto: CGPoint, color: CGColor, _ ctx: CGContext) {
        let fuente = CTFontCreateWithName("Helvetica-Bold" as CFString, 7, nil)
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]))
        let ancho = CTLineGetTypographicBounds(linea, nil, nil, nil)
        let caja = CGRect(x: punto.x, y: punto.y - 5, width: ancho + 6, height: 10)
        ctx.setFillColor(color)
        ctx.addPath(CGPath(roundedRect: caja, cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.fillPath()
        ctx.textPosition = CGPoint(x: caja.minX + 3, y: caja.minY + 2.5)
        CTLineDraw(linea, ctx)
    }

    /// Páginas A4 con el resumen y la lista de cambios. Devuelve cuántas son.
    private static func resumen(_ r: ResultadoComparacion, antes: URL, despues: URL, en url: URL) throws -> Int {
        let texto = NSMutableAttributedString()
        func parrafo(_ cadena: String, tamano: CGFloat = 10, negrita: Bool = false, color: CGColor = CGColor(gray: 0, alpha: 1),
                     sangria: CGFloat = 0, antesDe: CGFloat = 0) {
            let estilo = NSMutableParagraphStyle()
            estilo.paragraphSpacingBefore = antesDe
            estilo.headIndent = sangria
            estilo.firstLineHeadIndent = sangria
            estilo.lineBreakMode = .byWordWrapping
            let fuente = CTFontCreateWithName((negrita ? "Helvetica-Bold" : "Helvetica") as CFString, tamano, nil)
            texto.append(NSAttributedString(string: cadena + "\n", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): fuente,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                .paragraphStyle: estilo,
            ]))
        }
        let gris = CGColor(gray: 0.35, alpha: 1)
        parrafo("Comparación de PDF", tamano: 18, negrita: true)
        parrafo("Original: \(antes.lastPathComponent) (\(paginas(r.paginasAntes)))", antesDe: 8)
        parrafo("Versión nueva: \(despues.lastPathComponent) (\(paginas(r.paginasDespues)))")
        parrafo("Fecha: \(Date().formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "es_ES"))))", color: gris)
        if r.sinDiferencias {
            parrafo("No hay diferencias en el texto.", tamano: 12, negrita: true, antesDe: 14)
        } else {
            let cuenta = { (tipo: Cambio.Tipo, palabra: String) -> String in
                let n = r.cambios.filter { $0.tipo == tipo }.count
                return "\(n) \(palabra)\(n == 1 ? "" : "s")"
            }
            parrafo("\(r.cambios.count == 1 ? "1 cambio" : "\(r.cambios.count) cambios"): \(cuenta(.cambiado, "cambiado")), \(cuenta(.anadido, "añadido")) y \(cuenta(.quitado, "quitado")).",
                    tamano: 12, negrita: true, antesDe: 14)
            parrafo("Detrás de esta lista van las dos versiones: en rojo lo quitado del original y en verde lo añadido en la nueva, con el número de cada cambio en el margen.",
                    color: gris)
            for cambio in r.cambios {
                parrafo("\(cambio.id). \(cambio.nombreTipo) · \(cambio.textoPaginas)", negrita: true, antesDe: 9)
                if !cambio.antes.isEmpty { parrafo("Antes: «\(cambio.antes)»", color: CGColor(srgbRed: 0.7, green: 0.1, blue: 0.1, alpha: 1), sangria: 14) }
                if !cambio.despues.isEmpty { parrafo("Después: «\(cambio.despues)»", color: CGColor(srgbRed: 0.1, green: 0.5, blue: 0.15, alpha: 1), sangria: 14) }
            }
        }
        if r.reconocidas > 0 {
            parrafo("\(paginas(r.reconocidas).capitalizedFirst) sin texto se han leído con reconocimiento de texto: puede haber diferencias que solo sean errores de lectura.",
                    color: gris, antesDe: 12)
        }

        var caja = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        guard let ctx = CGContext(url as CFURL, mediaBox: &caja, nil) else { throw ErrorPDF.noSeEscribe(url.lastPathComponent) }
        let marco = caja.insetBy(dx: 56, dy: 56)
        let composicion = CTFramesetterCreateWithAttributedString(texto)
        var inicio = 0
        var contadas = 0
        repeat {
            ctx.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(composicion, CFRange(location: inicio, length: 0), CGPath(rect: marco, transform: nil), nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
            contadas += 1
            let visible = CTFrameGetVisibleStringRange(frame)
            // Sin avance (no debería pasar) se corta para no repetir páginas sin fin.
            guard visible.length > 0 else { break }
            inicio += visible.length
        } while inicio < texto.length
        ctx.closePDF()
        return contadas
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
