import CoreGraphics
import Foundation
import PDFKit

/// Errores de «Varias páginas por hoja», con el texto que ve el usuario.
enum ErrorHojas: LocalizedError, Equatable {
    case margenDemasiadoGrande
    case noCoincide(hoja: Int)

    var errorDescription: String? {
        switch self {
        case .margenDemasiadoGrande: "El margen es tan grande que no deja sitio para las páginas."
        case let .noCoincide(hoja): "Al comprobar el archivo guardado, la hoja \(hoja) no tiene las páginas donde deberían. No se ha guardado."
        }
    }
}

enum ModoHojas: Hashable, Sendable {
    /// 2, 4, 6, 9 o 16 páginas en cada hoja.
    case porHoja(Int)
    /// Dos por cara, en el orden que sale bien al doblar las hojas impresas por las dos caras.
    case folleto

    static let cantidades = [2, 4, 6, 9, 16]
}

enum TamanoHoja: String, CaseIterable, Identifiable, Sendable {
    case a4, carta, original

    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .a4: "A4"
        case .carta: "Carta"
        case .original: "Como el original"
        }
    }

    /// En vertical, en puntos. `original` es el de la primera página.
    func tamano(original: CGSize) -> CGSize {
        switch self {
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .carta: CGSize(width: 612, height: 792)
        case .original: CGSize(width: min(original.width, original.height), height: max(original.width, original.height))
        }
    }
}

enum OrientacionHoja: String, CaseIterable, Identifiable, Sendable {
    case automatica, vertical, horizontal
    var id: String { rawValue }
    var nombre: String {
        switch self {
        case .automatica: "Automática"
        case .vertical: "Vertical"
        case .horizontal: "Horizontal"
        }
    }
}

enum OrdenHojas: String, CaseIterable, Identifiable, Sendable {
    /// De izquierda a derecha y luego hacia abajo, como se lee.
    case porFilas
    /// De arriba abajo y luego a la columna siguiente.
    case porColumnas
    var id: String { rawValue }
    var nombre: String {
        switch self {
        case .porFilas: "Por filas"
        case .porColumnas: "Por columnas"
        }
    }
}

struct OpcionesHojas: Hashable, Sendable {
    var modo = ModoHojas.porHoja(2)
    var tamano = TamanoHoja.a4
    var orientacion = OrientacionHoja.automatica
    var orden = OrdenHojas.porFilas
    /// Alrededor de la hoja y entre páginas, en milímetros.
    var margen: CGFloat = 5
    var borde = false
}

/// Dónde va cada página: el tamaño de las hojas y, por hoja, qué página
/// (o ninguna, si queda en blanco) va en cada casilla.
struct PlanHojas: Equatable, Sendable {
    var tamanoHoja: CGSize
    /// Casillas de una hoja, en orden de lectura, con el origen abajo a la izquierda (como en PDF).
    var casillas: [CGRect]
    /// Por cada hoja, el índice de la página de cada casilla (nil = en blanco).
    var hojas: [[Int?]]
}

enum Hojas {

    /// Hojas (o caras, en el folleto) que salen. El folleto se completa hasta un múltiplo de cuatro páginas.
    static func numeroDeHojas(paginas: Int, modo: ModoHojas) -> Int {
        switch modo {
        case let .porHoja(n): max(1, (paginas + n - 1) / n)
        case .folleto: max(1, (paginas + 3) / 4) * 2
        }
    }

    /// Columnas y filas para `n` páginas: las dos formas si no es un cuadrado.
    static func rejillas(_ n: Int) -> [(columnas: Int, filas: Int)] {
        switch n {
        case 4: [(2, 2)]
        case 9: [(3, 3)]
        case 16: [(4, 4)]
        default:
            // 2 → 1×2 o 2×1; 6 → 2×3 o 3×2.
            (1...n).compactMap { c in
                guard n % c == 0 else { return nil }
                let f = n / c
                return abs(c - f) <= max(1, n / 3) ? (c, f) : nil
            }
        }
    }

    /// Calcula el plan para `paginas` páginas que se ven de `tamanos` (con su giro).
    static func plan(tamanos: [CGSize], opciones: OpcionesHojas) throws(ErrorHojas) -> PlanHojas {
        let referencia = tamanos.first ?? CGSize(width: 595, height: 842)
        let vertical = opciones.tamano.tamano(original: referencia)
        let horizontal = CGSize(width: vertical.height, height: vertical.width)
        let margen = opciones.margen * 72 / 25.4

        switch opciones.modo {
        case .folleto:
            // Dos casillas una junto a otra: la hoja va apaisada, salvo que se pida
            // vertical (entonces las páginas van una encima de otra).
            let hoja: CGSize = opciones.tamano == .original
                ? CGSize(width: referencia.width * 2, height: referencia.height)
                : (opciones.orientacion == .vertical ? vertical : horizontal)
            let enColumna = hoja.height > hoja.width
            let casillas = try rejilla(hoja: hoja, columnas: enColumna ? 1 : 2, filas: enColumna ? 2 : 1, margen: margen, orden: .porFilas)
            let caras = numeroDeHojas(paginas: tamanos.count, modo: .folleto)
            let total = caras * 2
            var hojas: [[Int?]] = []
            for cara in 0..<caras {
                let par = cara % 2 == 0 ? (total - 1 - cara, cara) : (cara, total - 1 - cara)
                hojas.append([par.0, par.1].map { $0 < tamanos.count ? $0 : nil })
            }
            return PlanHojas(tamanoHoja: hoja, casillas: casillas, hojas: hojas)

        case let .porHoja(n):
            let hojasPosibles: [CGSize] = switch opciones.orientacion {
            case .automatica: [vertical, horizontal]
            case .vertical: [vertical]
            case .horizontal: [horizontal]
            }
            // Se elige la combinación en que la página de referencia sale más grande.
            var mejor: (hoja: CGSize, columnas: Int, filas: Int, escala: CGFloat)?
            for hoja in hojasPosibles {
                for (c, f) in rejillas(n) {
                    let ancho = (hoja.width - margen * CGFloat(c + 1)) / CGFloat(c)
                    let alto = (hoja.height - margen * CGFloat(f + 1)) / CGFloat(f)
                    guard ancho > 0, alto > 0 else { continue }
                    let escala = min(ancho / referencia.width, alto / referencia.height)
                    if escala > (mejor?.escala ?? 0) + 0.0001 { mejor = (hoja, c, f, escala) }
                }
            }
            guard let mejor else { throw .margenDemasiadoGrande }
            let casillas = try rejilla(hoja: mejor.hoja, columnas: mejor.columnas, filas: mejor.filas, margen: margen, orden: opciones.orden)
            let hojas = stride(from: 0, to: max(tamanos.count, 1), by: n).map { inicio in
                (0..<n).map { inicio + $0 < tamanos.count ? inicio + $0 : nil }
            }
            return PlanHojas(tamanoHoja: mejor.hoja, casillas: casillas, hojas: hojas)
        }
    }

    private static func rejilla(hoja: CGSize, columnas: Int, filas: Int, margen: CGFloat, orden: OrdenHojas) throws(ErrorHojas) -> [CGRect] {
        let ancho = (hoja.width - margen * CGFloat(columnas + 1)) / CGFloat(columnas)
        let alto = (hoja.height - margen * CGFloat(filas + 1)) / CGFloat(filas)
        guard ancho > 1, alto > 1 else { throw .margenDemasiadoGrande }
        func casilla(columna: Int, fila: Int) -> CGRect {
            // La fila 0 es la de arriba; en PDF el origen está abajo.
            CGRect(x: margen + CGFloat(columna) * (ancho + margen),
                   y: hoja.height - margen - CGFloat(fila + 1) * alto - CGFloat(fila) * margen,
                   width: ancho, height: alto)
        }
        var casillas: [CGRect] = []
        switch orden {
        case .porFilas:
            for f in 0..<filas { for c in 0..<columnas { casillas.append(casilla(columna: c, fila: f)) } }
        case .porColumnas:
            for c in 0..<columnas { for f in 0..<filas { casillas.append(casilla(columna: c, fila: f)) } }
        }
        return casillas
    }

    /// Tamaño de una página tal como se ve: caja de recorte con el giro.
    static func tamanoVisible(_ pagina: PDFPage) -> CGSize {
        let caja = pagina.bounds(for: .cropBox)
        return pagina.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
    }

    /// Dónde queda la página dentro de su casilla: centrada, sin deformar.
    static func colocacion(_ tamano: CGSize, en casilla: CGRect) -> CGRect {
        let escala = min(casilla.width / tamano.width, casilla.height / tamano.height)
        let ancho = tamano.width * escala, alto = tamano.height * escala
        return CGRect(x: casilla.midX - ancho / 2, y: casilla.midY - alto / 2, width: ancho, height: alto)
    }

    /// Dibuja la hoja `indice` del plan en `contexto`, que tiene el tamaño de la hoja.
    static func dibujar(hoja indice: Int, de documento: PDFDocument, plan: PlanHojas, borde: Bool, en contexto: CGContext) {
        for (casilla, numero) in zip(plan.casillas, plan.hojas[indice]) {
            guard let numero, let pagina = documento.page(at: numero) else { continue }
            let tamano = tamanoVisible(pagina)
            let sitio = colocacion(tamano, en: casilla)
            contexto.saveGState()
            contexto.translateBy(x: sitio.minX, y: sitio.minY)
            contexto.scaleBy(x: sitio.width / tamano.width, y: sitio.height / tamano.height)
            contexto.clip(to: CGRect(origin: .zero, size: tamano))
            // PDFKit dibuja la página derecha (con su giro) desde el origen, con
            // las anotaciones tal como se ven.
            pagina.draw(with: .cropBox, to: contexto)
            contexto.restoreGState()
            if borde {
                contexto.saveGState()
                contexto.setStrokeColor(gray: 0.55, alpha: 1)
                contexto.setLineWidth(0.5)
                contexto.stroke(sitio.insetBy(dx: -0.25, dy: -0.25))
                contexto.restoreGState()
            }
        }
    }

    /// Imagen de una hoja para la vista previa, de `ancho` píxeles.
    static func vistaPrevia(_ url: URL, opciones: OpcionesHojas, hoja: Int = 0, ancho: Int = 900) throws -> CGImage {
        let documento = try OperacionesPDF.abrir(url)
        let tamanos = (0..<documento.pageCount).compactMap { documento.page(at: $0).map(tamanoVisible) }
        let plan = try plan(tamanos: tamanos, opciones: opciones)
        guard plan.hojas.indices.contains(hoja) else { throw ErrorPDF.paginaFueraDeRango(hoja + 1, total: plan.hojas.count) }
        let escala = CGFloat(ancho) / plan.tamanoHoja.width
        let alto = Int((plan.tamanoHoja.height * escala).rounded())
        guard let contexto = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ErrorPDF.noSeAbre(url.lastPathComponent) }
        contexto.setFillColor(gray: 1, alpha: 1)
        contexto.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
        contexto.scaleBy(x: escala, y: escala)
        dibujar(hoja: hoja, de: documento, plan: plan, borde: opciones.borde, en: contexto)
        guard let imagen = contexto.makeImage() else { throw ErrorPDF.noSeAbre(url.lastPathComponent) }
        return imagen
    }

    struct Resultado: Equatable, Sendable {
        var paginas: Int
        var hojas: Int
        /// Páginas en blanco añadidas al final (solo en el folleto).
        var enBlanco: Int
    }

    /// Guarda en `destino` el PDF con las páginas de `origen` colocadas según `opciones`,
    /// y comprueba que cada página con texto ha caído en su hoja y su casilla.
    static func montar(_ origen: URL, en destino: URL, opciones: OpcionesHojas) throws -> Resultado {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try OperacionesPDF.abrir(origen)
        let tamanos = (0..<documento.pageCount).compactMap { documento.page(at: $0).map(tamanoVisible) }
        let plan = try plan(tamanos: tamanos, opciones: opciones)

        let temporal = destino.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }
        var caja = CGRect(origin: .zero, size: plan.tamanoHoja)
        let titulo = documento.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        let info: [CFString: Any] = titulo.map { [kCGPDFContextTitle: $0] } ?? [:]
        guard let contexto = CGContext(temporal as CFURL, mediaBox: &caja, info as CFDictionary) else {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        for i in plan.hojas.indices {
            contexto.beginPDFPage(nil)
            dibujar(hoja: i, de: documento, plan: plan, borde: opciones.borde, en: contexto)
            contexto.endPDFPage()
        }
        contexto.closePDF()

        try comprobar(temporal, origen: documento, plan: plan)
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        let blancas = plan.hojas.joined().filter { $0 == nil }.count
        return Resultado(paginas: documento.pageCount, hojas: plan.hojas.count,
                         enBlanco: opciones.modo == .folleto ? blancas : 0)
    }

    /// Una palabra de la página que sirva para encontrarla en la hoja: la primera
    /// de cuatro letras o más que se vea (lo que queda fuera del recorte no pasa a la copia).
    static func palabraClave(_ pagina: PDFPage) -> String? {
        guard let texto = pagina.string else { return nil }
        let visible = pagina.bounds(for: .cropBox)
        let palabras: [Substring] = texto.split(whereSeparator: { !$0.isLetter })
        for palabra in palabras where palabra.count >= 4 {
            let rango = NSRange(palabra.startIndex..<palabra.endIndex, in: texto)
            if let caja = pagina.selection(for: rango)?.bounds(for: pagina), !caja.isEmpty, visible.contains(caja) {
                return String(palabra)
            }
        }
        return nil
    }

    /// Si `palabra` aparece en `pagina` con el centro dentro de `zona`.
    private static func esta(_ palabra: String, en zona: CGRect, de pagina: PDFPage) -> Bool {
        guard let texto = pagina.string else { return false }
        var resto = texto.startIndex..<texto.endIndex
        while let hallada = texto.range(of: palabra, options: [], range: resto) {
            if let caja = pagina.selection(for: NSRange(hallada, in: texto))?.bounds(for: pagina),
               zona.contains(CGPoint(x: caja.midX, y: caja.midY)) { return true }
            resto = hallada.upperBound..<texto.endIndex
        }
        return false
    }

    private static func comprobar(_ url: URL, origen: PDFDocument, plan: PlanHojas) throws {
        guard let copia = PDFDocument(url: url), copia.pageCount == plan.hojas.count else {
            throw ErrorPDF.verificacionFallida(esperadas: plan.hojas.count, obtenidas: PDFDocument(url: url)?.pageCount ?? 0)
        }
        for (i, hoja) in plan.hojas.enumerated() {
            guard let pagina = copia.page(at: i) else { throw ErrorHojas.noCoincide(hoja: i + 1) }
            let tamano = pagina.bounds(for: .mediaBox).size
            guard abs(tamano.width - plan.tamanoHoja.width) < 1, abs(tamano.height - plan.tamanoHoja.height) < 1 else {
                throw ErrorHojas.noCoincide(hoja: i + 1)
            }
            for (casilla, numero) in zip(plan.casillas, hoja) {
                guard let numero, let original = origen.page(at: numero), let palabra = palabraClave(original) else { continue }
                let dentro = esta(palabra, en: casilla.insetBy(dx: -1, dy: -1), de: pagina)
                if !dentro { throw ErrorHojas.noCoincide(hoja: i + 1) }
            }
        }
    }
}
