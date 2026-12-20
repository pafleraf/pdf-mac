import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errores de «Añadir texto», con el texto que ve el usuario.
enum ErrorAnadido: LocalizedError, Equatable {
    case nadaQueAnadir
    case paginaFueraDeRango(Int, total: Int)
    case imagenIlegible(String)

    var errorDescription: String? {
        switch self {
        case .nadaQueAnadir: "Aún no has añadido nada a la página."
        case let .paginaFueraDeRango(pagina, total): "La página \(pagina) no existe: el documento tiene \(total)."
        case let .imagenIlegible(nombre): "No se puede leer la imagen «\(nombre)»."
        }
    }
}

/// Algo que se pone encima de una página: texto, una marca, una imagen…
///
/// Las medidas van en puntos sobre la página tal como se ve (con el giro
/// aplicado), con el origen arriba a la izquierda y la y hacia abajo.
struct Anadido: Identifiable, Equatable, Sendable {
    enum Clase: String, CaseIterable, Identifiable, Sendable {
        case texto, si, no, imagen, recuadro, tapar, linea, flecha
        var id: Self { self }
        var nombre: String {
            switch self {
            case .texto: "Texto"
            case .si: "Marca ✓"
            case .no: "Marca ✗"
            case .imagen: "Imagen"
            case .recuadro: "Recuadro"
            case .tapar: "Tapar en blanco"
            case .linea: "Línea"
            case .flecha: "Flecha"
            }
        }
        var simbolo: String {
            switch self {
            case .texto: "textformat"
            case .si: "checkmark"
            case .no: "xmark"
            case .imagen: "photo"
            case .recuadro: "rectangle"
            case .tapar: "rectangle.fill"
            case .linea: "line.diagonal"
            case .flecha: "arrow.up.right"
            }
        }
        /// Las líneas van de un punto a otro: su marco puede tener ancho o alto negativos.
        var esLinea: Bool { self == .linea || self == .flecha }
    }

    enum Color: String, CaseIterable, Identifiable, Sendable {
        case negro, azul, rojo
        var id: Self { self }
        var nombre: String { rawValue.capitalized }
        var cg: CGColor {
            switch self {
            case .negro: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)
            case .azul: CGColor(srgbRed: 0.05, green: 0.2, blue: 0.65, alpha: 1)
            case .rojo: CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)
            }
        }
    }

    enum Grosor: String, CaseIterable, Identifiable, Sendable {
        case fino, medio, grueso
        var id: Self { self }
        var nombre: String { rawValue.capitalized }
        var puntos: CGFloat {
            switch self {
            case .fino: 0.75
            case .medio: 1.5
            case .grueso: 3
            }
        }
    }

    var id = UUID()
    var clase: Clase
    /// Página, desde 0.
    var pagina: Int
    /// Para las líneas, el origen es el punto de salida y el tamaño, lo que se
    /// desplaza hasta el de llegada.
    var marco: CGRect
    var texto = ""
    /// Tamaño de la letra, en puntos.
    var tamano: CGFloat = 12
    var negrita = false
    /// El texto se ensancha con lo que se escribe. Si se cambia el ancho a
    /// mano, pasa a partirse en líneas a ese ancho.
    var anchoLibre = true
    var color = Color.negro
    var grosor = Grosor.medio
    /// Los bytes de la imagen (PNG o JPEG).
    var imagen: Data?

    /// El rectángulo que ocupa, con ancho y alto positivos.
    var limites: CGRect { marco.standardized }

    /// Los extremos de una línea. Ojo: `marco.maxX` de un rectángulo con ancho
    /// negativo da el borde derecho, no el final de la línea.
    var desde: CGPoint { marco.origin }
    var hasta: CGPoint { CGPoint(x: marco.origin.x + marco.size.width, y: marco.origin.y + marco.size.height) }
}

enum Anadidos {
    static let tamanos: ClosedRange<CGFloat> = 6...72
    static let familia = "Helvetica"

    // MARK: Texto

    private static func fuente(_ a: Anadido) -> CTFont {
        CTFontCreateWithName((a.negrita ? "Helvetica-Bold" : familia) as CFString, a.tamano, nil)
    }

    private static func textoConAtributos(_ a: Anadido) -> NSAttributedString {
        NSAttributedString(string: a.texto.isEmpty ? " " : a.texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente(a),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): a.color.cg,
        ])
    }

    /// Lo que ocupa el texto: a su ancho natural, o partido al ancho del marco.
    static func tamanoTexto(_ a: Anadido) -> CGSize {
        let marco = CTFramesetterCreateWithAttributedString(textoConAtributos(a))
        let limite = CGSize(width: a.anchoLibre ? CGFloat.greatestFiniteMagnitude : max(a.marco.width, a.tamano),
                            height: .greatestFiniteMagnitude)
        let medida = CTFramesetterSuggestFrameSizeWithConstraints(marco, CFRange(), nil, limite, nil)
        // Un poco de holgura para que CoreText no corte la última línea al dibujar.
        return CGSize(width: ceil(a.anchoLibre ? medida.width + 2 : a.marco.width), height: ceil(medida.height + 2))
    }

    /// El mismo añadido con el marco ajustado a su contenido (solo cambia el texto).
    static func ajustado(_ a: Anadido) -> Anadido {
        guard a.clase == .texto else { return a }
        var nuevo = a
        nuevo.marco.size = tamanoTexto(a)
        return nuevo
    }

    // MARK: Imágenes

    /// Lee una imagen para ponerla en la página. JPEG y PNG se guardan con sus
    /// bytes; el resto de formatos (HEIC, TIFF…) se pasan a PNG.
    static func leerImagen(_ url: URL) throws -> (datos: Data, tamano: CGSize) {
        guard let datos = try? Data(contentsOf: url),
              let fuente = CGImageSourceCreateWithData(datos as CFData, nil),
              let imagen = CGImageSourceCreateImageAtIndex(fuente, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ErrorAnadido.imagenIlegible(url.lastPathComponent) }
        let propiedades = CGImageSourceCopyPropertiesAtIndex(fuente, 0, nil) as? [CFString: Any]
        var ancho = CGFloat(imagen.width), alto = CGFloat(imagen.height)
        // Las fotos del móvil suelen venir giradas con la orientación EXIF.
        let orientacion = (propiedades?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        if orientacion >= 5 { swap(&ancho, &alto) }
        let tipo = CGImageSourceGetType(fuente) as String?
        if orientacion == 1, tipo == UTType.jpeg.identifier || tipo == UTType.png.identifier {
            return (datos, CGSize(width: ancho, height: alto))
        }
        // Se redibuja derecha y en PNG.
        let opciones = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: max(imagen.width, imagen.height)] as CFDictionary
        guard let derecha = CGImageSourceCreateThumbnailAtIndex(fuente, 0, opciones) else {
            throw ErrorAnadido.imagenIlegible(url.lastPathComponent)
        }
        let salida = NSMutableData()
        guard let destino = CGImageDestinationCreateWithData(salida, UTType.png.identifier as CFString, 1, nil) else {
            throw ErrorAnadido.imagenIlegible(url.lastPathComponent)
        }
        CGImageDestinationAddImage(destino, derecha, nil)
        guard CGImageDestinationFinalize(destino) else { throw ErrorAnadido.imagenIlegible(url.lastPathComponent) }
        return (salida as Data, CGSize(width: derecha.width, height: derecha.height))
    }

    static func cgImagen(_ datos: Data) -> CGImage? {
        guard let fuente = CGImageSourceCreateWithData(datos as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(fuente, 0, nil)
    }

    // MARK: Dibujo

    /// Dibuja el añadido en un contexto con el espacio de la página tal como se
    /// ve, pero con la y hacia arriba (el de `CapaPagina`). `alto` es el alto de
    /// la página. Es el mismo dibujo para la vista previa y para el PDF.
    static func dibujar(_ a: Anadido, en contexto: CGContext, alto: CGFloat, imagen: CGImage? = nil) {
        // Rectángulo con la y hacia arriba.
        func arriba(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: alto - r.maxY, width: r.width, height: r.height) }
        func punto(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: alto - p.y) }
        let r = arriba(a.limites)
        contexto.saveGState()
        defer { contexto.restoreGState() }
        contexto.setStrokeColor(a.color.cg)
        contexto.setFillColor(a.color.cg)
        contexto.setLineWidth(a.grosor.puntos)
        switch a.clase {
        case .texto:
            guard !a.texto.isEmpty else { return }
            let tamano = tamanoTexto(a)
            // Arriba del marco, aunque el texto haya crecido.
            let caja = CGRect(x: r.minX, y: r.maxY - tamano.height, width: tamano.width, height: tamano.height)
            let marco = CTFramesetterCreateWithAttributedString(textoConAtributos(a))
            let dibujo = CTFramesetterCreateFrame(marco, CFRange(), CGPath(rect: caja, transform: nil), nil)
            contexto.textMatrix = .identity
            CTFrameDraw(dibujo, contexto)
        case .si, .no:
            let lado = min(r.width, r.height)
            let c = CGRect(x: r.midX - lado / 2, y: r.midY - lado / 2, width: lado, height: lado).insetBy(dx: lado * 0.12, dy: lado * 0.12)
            contexto.setLineWidth(max(1, lado * 0.13))
            contexto.setLineCap(.round)
            contexto.setLineJoin(.round)
            if a.clase == .si {
                contexto.move(to: CGPoint(x: c.minX, y: c.minY + c.height * 0.5))
                contexto.addLine(to: CGPoint(x: c.minX + c.width * 0.38, y: c.minY + c.height * 0.12))
                contexto.addLine(to: CGPoint(x: c.maxX, y: c.maxY - c.height * 0.05))
            } else {
                contexto.move(to: CGPoint(x: c.minX, y: c.minY))
                contexto.addLine(to: CGPoint(x: c.maxX, y: c.maxY))
                contexto.move(to: CGPoint(x: c.minX, y: c.maxY))
                contexto.addLine(to: CGPoint(x: c.maxX, y: c.minY))
            }
            contexto.strokePath()
        case .imagen:
            guard let cg = imagen ?? a.imagen.flatMap(cgImagen) else { return }
            contexto.interpolationQuality = .high
            contexto.draw(cg, in: r)
        case .recuadro:
            contexto.stroke(r.insetBy(dx: a.grosor.puntos / 2, dy: a.grosor.puntos / 2))
        case .tapar:
            contexto.setFillColor(CGColor(gray: 1, alpha: 1))
            contexto.fill(r)
        case .linea, .flecha:
            let desde = punto(a.desde)
            let hasta = punto(a.hasta)
            contexto.setLineCap(.round)
            let largo = hypot(hasta.x - desde.x, hasta.y - desde.y)
            guard largo > 0.5 else { return }
            let punta = a.clase == .flecha ? min(max(7, a.grosor.puntos * 5), largo * 0.6) : 0
            let ux = (hasta.x - desde.x) / largo, uy = (hasta.y - desde.y) / largo
            // La línea acaba donde empieza la punta, para que no asome por ella.
            contexto.move(to: desde)
            contexto.addLine(to: CGPoint(x: hasta.x - ux * punta * 0.8, y: hasta.y - uy * punta * 0.8))
            contexto.strokePath()
            if punta > 0 {
                let base = CGPoint(x: hasta.x - ux * punta, y: hasta.y - uy * punta)
                let media = punta * 0.45
                contexto.move(to: hasta)
                contexto.addLine(to: CGPoint(x: base.x - uy * media, y: base.y + ux * media))
                contexto.addLine(to: CGPoint(x: base.x + uy * media, y: base.y - ux * media))
                contexto.closePath()
                contexto.fillPath()
            }
        }
    }

    // MARK: Guardar

    /// Pone los añadidos en una copia del PDF. El original no se toca.
    static func guardar(_ origen: URL, anadidos: [Anadido], en destino: URL) throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try DocumentoConCapas(origen)
        let marcadas = try preparar(documento, anadidos: anadidos)
        try Sellos.guardarYComprobar(documento, origen: origen, en: destino, marcadas: marcadas)
    }

    /// Añade los dibujos a las capas. Devuelve las páginas en las que se tiene
    /// que notar el cambio, para comprobar la copia: no cuentan las que solo
    /// llevan «tapar», porque sobre una zona en blanco no se ve.
    @discardableResult
    static func preparar(_ documento: DocumentoConCapas, anadidos: [Anadido]) throws -> [Int] {
        let utiles = anadidos.filter { !($0.clase == .texto && $0.texto.isEmpty) }
        guard !utiles.isEmpty else { throw ErrorAnadido.nadaQueAnadir }
        let total = documento.numeroDePaginas
        if let fuera = utiles.first(where: { !(0..<total).contains($0.pagina) }) {
            throw ErrorAnadido.paginaFueraDeRango(fuera.pagina + 1, total: total)
        }
        for (indice, lista) in Dictionary(grouping: utiles, by: \.pagina) {
            guard let pagina = documento.pagina(indice) else { continue }
            let alto = pagina.tamanoVisible.height
            // Las imágenes se decodifican una vez, no en cada dibujo.
            let imagenes = Dictionary(lista.compactMap { a in a.imagen.flatMap(cgImagen).map { (a.id, $0) } },
                                      uniquingKeysWith: { a, _ in a })
            for a in lista where a.clase == .imagen && imagenes[a.id] == nil {
                throw ErrorAnadido.imagenIlegible("imagen de la página \(indice + 1)")
            }
            pagina.anadir { contexto in
                for a in lista { dibujar(a, en: contexto, alto: alto, imagen: imagenes[a.id]) }
            }
        }
        return Set(utiles.filter { $0.clase != .tapar }.map(\.pagina)).sorted()
    }
}
