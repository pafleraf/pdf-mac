import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Errores de marca de agua y numeración, con el texto que ve el usuario.
enum ErrorSello: LocalizedError, Equatable {
    case textoVacio
    case desdeFueraDeRango(Int, total: Int)
    case numeroNegativo
    case capaPerdida

    var errorDescription: String? {
        switch self {
        case .textoVacio: "Escribe el texto de la marca de agua."
        case let .desdeFueraDeRango(pagina, total): "La página \(pagina) no existe: el documento tiene \(total)."
        case .numeroNegativo: "El primer número no puede ser negativo."
        case .capaPerdida: "La marca no se ha guardado bien. No se ha creado la copia."
        }
    }
}

// MARK: - Opciones

struct OpcionesMarca: Equatable, Sendable {
    enum Color: String, CaseIterable, Identifiable, Sendable {
        case gris, rojo, azul
        var id: Self { self }
        var nombre: String { rawValue.capitalized }
        var cg: CGColor {
            switch self {
            case .gris: CGColor(srgbRed: 0.45, green: 0.45, blue: 0.45, alpha: 1)
            case .rojo: CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)
            case .azul: CGColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 1)
            }
        }
    }

    enum Disposicion: String, CaseIterable, Identifiable, Sendable {
        case diagonal, horizontal
        var id: Self { self }
        var nombre: String { rawValue.capitalized }
    }

    enum Tamano: String, CaseIterable, Identifiable, Sendable {
        case grande, mediano, pequeno
        var id: Self { self }
        var nombre: String { self == .pequeno ? "Pequeño" : rawValue.capitalized }
        /// Parte del ancho (o de la diagonal) que ocupa el texto.
        var proporcion: CGFloat {
            switch self {
            case .grande: 0.8
            case .mediano: 0.55
            case .pequeno: 0.35
            }
        }
    }

    var texto = "CONFIDENCIAL"
    var color = Color.gris
    /// Entre 0,1 y 1.
    var opacidad = 0.3
    var disposicion = Disposicion.diagonal
    var tamano = Tamano.grande
}

struct OpcionesNumeracion: Equatable, Sendable {
    enum Posicion: String, CaseIterable, Identifiable, Sendable {
        case arribaIzquierda, arribaCentro, arribaDerecha, abajoIzquierda, abajoCentro, abajoDerecha
        var id: Self { self }
        var nombre: String {
            switch self {
            case .arribaIzquierda: "Arriba a la izquierda"
            case .arribaCentro: "Arriba en el centro"
            case .arribaDerecha: "Arriba a la derecha"
            case .abajoIzquierda: "Abajo a la izquierda"
            case .abajoCentro: "Abajo en el centro"
            case .abajoDerecha: "Abajo a la derecha"
            }
        }
        var arriba: Bool { [.arribaIzquierda, .arribaCentro, .arribaDerecha].contains(self) }
    }

    enum Formato: String, CaseIterable, Identifiable, Sendable {
        case numero, pagina, paginaDe, barra
        var id: Self { self }
        func texto(_ n: Int, de ultimo: Int) -> String {
            switch self {
            case .numero: "\(n)"
            case .pagina: "Página \(n)"
            case .paginaDe: "Página \(n) de \(ultimo)"
            case .barra: "\(n) / \(ultimo)"
            }
        }
    }

    var posicion = Posicion.abajoCentro
    var formato = Formato.numero
    /// Número que lleva la primera página numerada.
    var primerNumero = 1
    /// Primera página (desde 1) que lleva número; las anteriores (portada…) no.
    var desdePagina = 1
    var tamano: CGFloat = 11
}

// MARK: - Motor

/// Marca de agua y números de página como capa encima del contenido.
///
/// Se dibujan como contornos de letra, no como texto: así no se mezclan con
/// el texto del documento al buscar o copiar, y el OCR sigue viendo como
/// «sin texto» una página escaneada aunque esté numerada.
enum Sellos {
    /// Distancia al borde de los números de página (1 cm).
    static let margen: CGFloat = 28

    // MARK: Marca de agua

    static func marcaDeAgua(_ origen: URL, opciones: OpcionesMarca, en destino: URL) throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try DocumentoConCapas(origen)
        let marcadas = try prepararMarca(documento, opciones: opciones)
        try guardarYComprobar(documento, origen: origen, en: destino, marcadas: marcadas)
    }

    /// Añade la marca a todas las páginas y devuelve sus índices.
    static func prepararMarca(_ documento: DocumentoConCapas, opciones: OpcionesMarca) throws -> [Int] {
        let texto = opciones.texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texto.isEmpty else { throw ErrorSello.textoVacio }
        let base = Trazado(texto, fuente: "Helvetica-Bold", tamano: 100)
        let opacidad = min(1, max(0.1, opciones.opacidad))
        let color = opciones.color.cg
        var marcadas: [Int] = []
        for indice in 0..<documento.numeroDePaginas {
            guard let pagina = documento.pagina(indice) else { continue }
            let visible = pagina.tamanoVisible
            let diagonal = opciones.disposicion == .diagonal
            let largo = diagonal ? hypot(visible.width, visible.height) : visible.width
            let angulo = diagonal ? atan2(visible.height, visible.width) : 0
            // Cabe a lo largo y, de alto, no pasa de un tercio del lado corto.
            let escala = min(largo * opciones.tamano.proporcion / base.ancho,
                             min(visible.width, visible.height) / 3 / base.alto)
            pagina.anadir { contexto in
                contexto.translateBy(x: visible.width / 2, y: visible.height / 2)
                contexto.rotate(by: angulo)
                contexto.scaleBy(x: escala, y: escala)
                contexto.translateBy(x: -base.ancho / 2, y: -base.centroVertical)
                contexto.setAlpha(opacidad)
                contexto.setFillColor(color)
                contexto.addPath(base.camino)
                contexto.fillPath()
            }
            marcadas.append(indice)
        }
        return marcadas
    }

    // MARK: Numeración

    /// Texto de cada página numerada (índice desde 0). Las anteriores a
    /// `desdePagina` no llevan número y no cuentan para el total.
    static func etiquetas(total: Int, opciones: OpcionesNumeracion) throws -> [Int: String] {
        guard total > 0, (1...total).contains(opciones.desdePagina) else {
            throw ErrorSello.desdeFueraDeRango(opciones.desdePagina, total: total)
        }
        guard opciones.primerNumero >= 0 else { throw ErrorSello.numeroNegativo }
        let primera = opciones.desdePagina - 1
        let ultimo = opciones.primerNumero + (total - 1 - primera)
        var resultado: [Int: String] = [:]
        for indice in primera..<total {
            resultado[indice] = opciones.formato.texto(opciones.primerNumero + indice - primera, de: ultimo)
        }
        return resultado
    }

    @discardableResult
    static func numerar(_ origen: URL, opciones: OpcionesNumeracion, en destino: URL) throws -> Int {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try DocumentoConCapas(origen)
        let numeradas = try prepararNumeros(documento, opciones: opciones)
        try guardarYComprobar(documento, origen: origen, en: destino, marcadas: numeradas)
        return numeradas.count
    }

    static func prepararNumeros(_ documento: DocumentoConCapas, opciones: OpcionesNumeracion) throws -> [Int] {
        let etiquetas = try etiquetas(total: documento.numeroDePaginas, opciones: opciones)
        let tamano = min(72, max(6, opciones.tamano))
        for (indice, texto) in etiquetas {
            guard let pagina = documento.pagina(indice) else { continue }
            let trazado = Trazado(texto, fuente: "Helvetica", tamano: tamano)
            let origen = posicion(de: trazado, en: pagina.tamanoVisible, opciones.posicion)
            pagina.anadir { contexto in
                contexto.translateBy(x: origen.x, y: origen.y)
                contexto.setFillColor(CGColor(gray: 0, alpha: 1))
                contexto.addPath(trazado.camino)
                contexto.fillPath()
            }
        }
        return etiquetas.keys.sorted()
    }

    /// Origen (línea base, a la izquierda) del número en la página tal como se ve.
    static func posicion(de trazado: Trazado, en visible: CGSize, _ posicion: OpcionesNumeracion.Posicion) -> CGPoint {
        let x: CGFloat = switch posicion {
        case .arribaIzquierda, .abajoIzquierda: margen
        case .arribaCentro, .abajoCentro: (visible.width - trazado.ancho) / 2
        case .arribaDerecha, .abajoDerecha: visible.width - margen - trazado.ancho
        }
        let y = posicion.arriba ? visible.height - margen - trazado.ascendente : margen
        return CGPoint(x: x, y: y)
    }

    // MARK: Guardar y vista previa

    /// Guarda y comprueba, con una imagen pequeña, que la primera página
    /// marcada se ve distinta del original. Si no, borra la copia.
    private static func guardarYComprobar(_ documento: DocumentoConCapas, origen: URL, en destino: URL, marcadas: [Int]) throws {
        try documento.guardar(en: destino)
        guard let indice = marcadas.first else { return }
        guard let antes = PDFDocument(url: origen), let despues = PDFDocument(url: destino),
              let a = antes.page(at: indice), let b = despues.page(at: indice),
              let imagenA = try? Conversiones.renderizar(a, numero: indice + 1, ppp: 36),
              let imagenB = try? Conversiones.renderizar(b, numero: indice + 1, ppp: 36),
              distintas(imagenA, imagenB)
        else {
            try? FileManager.default.removeItem(at: destino)
            throw ErrorSello.capaPerdida
        }
    }

    private static func distintas(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height,
              let da = a.dataProvider?.data, let db = b.dataProvider?.data else { return true }
        return da != db
    }

    /// Imagen de una página con la capa aplicada en memoria, sin guardar nada.
    static func vistaPrevia(_ origen: URL, pagina indice: Int, ppp: Int,
                            preparar: (DocumentoConCapas) throws -> [Int]) throws -> CGImage {
        let documento = try DocumentoConCapas(origen)
        _ = try preparar(documento)
        guard let pagina = documento.pagina(min(max(0, indice), documento.numeroDePaginas - 1)) else {
            throw ErrorPDF.sinPaginas
        }
        return try Conversiones.renderizar(pagina, numero: indice + 1, ppp: ppp)
    }
}

/// Contorno de un texto (sin fuentes incrustadas ni texto seleccionable).
struct Trazado: @unchecked Sendable {
    let camino: CGPath
    let ancho: CGFloat
    let ascendente: CGFloat
    let alto: CGFloat
    /// Altura del centro de las mayúsculas, para centrar en vertical.
    let centroVertical: CGFloat

    init(_ texto: String, fuente nombre: String, tamano: CGFloat) {
        let fuente = CTFontCreateWithName(nombre as CFString, tamano, nil)
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
        ]))
        var ascendente: CGFloat = 0, descendente: CGFloat = 0
        ancho = CTLineGetTypographicBounds(linea, &ascendente, &descendente, nil)
        self.ascendente = ascendente
        alto = ascendente + descendente
        centroVertical = CTFontGetCapHeight(fuente) / 2
        let camino = CGMutablePath()
        for run in (CTLineGetGlyphRuns(linea) as? [CTRun]) ?? [] {
            let atributos = CTRunGetAttributes(run) as NSDictionary
            let fuenteRun: CTFont = atributos[kCTFontAttributeName].map { $0 as! CTFont } ?? fuente
            let cuenta = CTRunGetGlyphCount(run)
            var glifos = [CGGlyph](repeating: 0, count: cuenta)
            var posiciones = [CGPoint](repeating: .zero, count: cuenta)
            CTRunGetGlyphs(run, CFRange(location: 0, length: cuenta), &glifos)
            CTRunGetPositions(run, CFRange(location: 0, length: cuenta), &posiciones)
            for (glifo, posicion) in zip(glifos, posiciones) {
                guard let contorno = CTFontCreatePathForGlyph(fuenteRun, glifo, nil) else { continue }
                camino.addPath(contorno, transform: CGAffineTransform(translationX: posicion.x, y: posicion.y))
            }
        }
        self.camino = camino
    }
}
