import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Synchronization
import UniformTypeIdentifiers

/// Errores de las conversiones, con el texto que ve el usuario.
enum ErrorConversion: LocalizedError, Equatable {
    case imagenNoLegible(String)
    case demasiadoGrande(pagina: Int, ppp: Int)
    case noSeEscribe(String)
    case sinImagenes
    case cancelada

    var errorDescription: String? {
        switch self {
        case let .imagenNoLegible(nombre): "No se puede leer «\(nombre)» como imagen."
        case let .demasiadoGrande(pagina, ppp):
            "La página \(pagina) es demasiado grande para exportarla a \(ppp) ppp. Prueba con menos resolución."
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        case .sinImagenes: "No hay ninguna imagen que convertir."
        case .cancelada: "Cancelado. No se ha guardado nada."
        }
    }
}

/// Señal de cancelación que se puede consultar desde cualquier hilo.
final class Cancelacion: Sendable {
    private let valor = Atomic<Bool>(false)
    func cancelar() { valor.store(true, ordering: .relaxed) }
    var cancelada: Bool { valor.load(ordering: .relaxed) }
}

enum Conversiones {

    // MARK: PDF a imagen

    enum FormatoImagen: String, CaseIterable, Identifiable, Sendable {
        case jpg, png
        var id: Self { self }
        var nombre: String { self == .jpg ? "JPG" : "PNG" }
        var tipo: UTType { self == .jpg ? .jpeg : .png }
    }

    /// Límite de píxeles por página (unos 400 MB de memoria en RGBA).
    static let maximoPixeles = 100_000_000
    static let calidadJPEG = 0.85

    /// Tamaño en píxeles de una página a `ppp`, ya girada como se ve.
    static func pixeles(de pagina: PDFPage, ppp: Int) -> (ancho: Int, alto: Int) {
        let caja = pagina.bounds(for: .cropBox)
        let girada = pagina.rotation % 180 != 0
        let escala = CGFloat(ppp) / 72
        let ancho = Int((caja.width * escala).rounded())
        let alto = Int((caja.height * escala).rounded())
        return girada ? (alto, ancho) : (ancho, alto)
    }

    /// Exporta las páginas pedidas (desde 1) como imágenes en `carpeta`.
    /// Si hay más de una, van en una subcarpeta con el nombre del PDF.
    /// Si falla o se cancela a mitad, se borra todo lo creado.
    static func pdfAImagenes(
        _ origen: URL, paginas numeros: [Int], formato: FormatoImagen, ppp: Int,
        carpeta: URL, cancelacion: Cancelacion = Cancelacion(),
        progreso: @Sendable (Int) -> Void = { _ in }
    ) throws -> [URL] {
        let documento = try OperacionesPDF.abrir(origen)
        let total = documento.pageCount
        guard !numeros.isEmpty else { throw ErrorPDF.sinPaginas }
        for n in numeros where !(1...total).contains(n) { throw ErrorPDF.paginaFueraDeRango(n, total: total) }

        let base = origen.nombreSinExtension
        var destino = carpeta
        var carpetaCreada: URL?
        if numeros.count > 1 {
            destino = libre(en: carpeta, base: base, extension: nil)
            do { try FileManager.default.createDirectory(at: destino, withIntermediateDirectories: false) } catch {
                throw ErrorConversion.noSeEscribe(destino.lastPathComponent)
            }
            carpetaCreada = destino
        }
        var creados: [URL] = []
        let cifras = max(2, String(total).count)
        do {
            for (hechas, n) in numeros.enumerated() {
                if cancelacion.cancelada { throw ErrorConversion.cancelada }
                guard let pagina = documento.page(at: n - 1) else { continue }
                let nombre = numeros.count == 1 ? "\(base)-p\(n)" : "\(base)-p\(String(repeating: "0", count: cifras - String(n).count))\(n)"
                let url = libre(en: destino, base: nombre, extension: formato.rawValue)
                try autoreleasepool {
                    let imagen = try renderizar(pagina, numero: n, ppp: ppp)
                    try escribir(imagen, en: url, formato: formato, ppp: ppp)
                }
                creados.append(url)
                progreso(hechas + 1)
            }
        } catch {
            if let carpetaCreada {
                try? FileManager.default.removeItem(at: carpetaCreada)
            } else {
                for url in creados { try? FileManager.default.removeItem(at: url) }
            }
            throw error
        }
        return creados
    }

    /// Dibuja la página en sRGB sobre fondo blanco, girada como se ve.
    /// `encima` dibuja después de la página, en puntos de la página tal como se ve.
    static func renderizar(_ pagina: PDFPage, numero: Int, ppp: Int,
                           encima: ((CGContext) -> Void)? = nil) throws -> CGImage {
        let (ancho, alto) = pixeles(de: pagina, ppp: ppp)
        guard ancho > 0, alto > 0, ancho * alto <= maximoPixeles else {
            throw ErrorConversion.demasiadoGrande(pagina: numero, ppp: ppp)
        }
        guard let espacio = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: espacio, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ErrorConversion.demasiadoGrande(pagina: numero, ppp: ppp) }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
        ctx.interpolationQuality = .high
        let escala = CGFloat(ppp) / 72
        ctx.scaleBy(x: escala, y: escala)
        // PDFKit aplica el giro y el origen de la caja de recorte.
        pagina.draw(with: .cropBox, to: ctx)
        encima?(ctx)
        guard let imagen = ctx.makeImage() else { throw ErrorConversion.demasiadoGrande(pagina: numero, ppp: ppp) }
        return imagen
    }

    private static func escribir(_ imagen: CGImage, en url: URL, formato: FormatoImagen, ppp: Int) throws {
        guard let destino = CGImageDestinationCreateWithURL(url as CFURL, formato.tipo.identifier as CFString, 1, nil) else {
            throw ErrorConversion.noSeEscribe(url.lastPathComponent)
        }
        var opciones: [CFString: Any] = [kCGImagePropertyDPIWidth: ppp, kCGImagePropertyDPIHeight: ppp]
        if formato == .jpg { opciones[kCGImageDestinationLossyCompressionQuality] = calidadJPEG }
        CGImageDestinationAddImage(destino, imagen, opciones as CFDictionary)
        guard CGImageDestinationFinalize(destino) else {
            try? FileManager.default.removeItem(at: url)
            throw ErrorConversion.noSeEscribe(url.lastPathComponent)
        }
    }

    // MARK: Imagen a PDF

    enum TamanoPagina: String, CaseIterable, Identifiable, Sendable {
        case ajustado, a4, carta
        var id: Self { self }
        var nombre: String {
            switch self {
            case .ajustado: "Ajustada a la imagen"
            case .a4: "A4"
            case .carta: "Carta (EE. UU.)"
            }
        }
        /// Vertical, en puntos.
        var medida: CGSize? {
            switch self {
            case .ajustado: nil
            case .a4: CGSize(width: 595.28, height: 841.89)
            case .carta: CGSize(width: 612, height: 792)
            }
        }
    }

    enum Margen: Int, CaseIterable, Identifiable, Sendable {
        case ninguno = 0, pequeno = 20, grande = 40
        var id: Self { self }
        var nombre: String {
            switch self {
            case .ninguno: "Sin margen"
            case .pequeno: "Pequeño"
            case .grande: "Grande"
            }
        }
    }

    struct OpcionesPagina: Equatable, Sendable {
        var tamano = TamanoPagina.a4
        var margen = Margen.ninguno
    }

    /// Resolución que se supone cuando la imagen no la dice o dice 72
    /// (lo habitual en fotos de móvil, donde el dato no significa nada).
    static let pppSupuesta: CGFloat = 150

    /// Una imagen ya preparada para entrar en el PDF.
    struct ImagenPreparada {
        let imagen: CGImage
        /// Orientación EXIF (1-8).
        let orientacion: Int
        let ppp: CGFloat
        /// Tamaño tal como se ve, ya aplicada la orientación.
        var anchoVisible: Int { orientacion >= 5 ? imagen.height : imagen.width }
        var altoVisible: Int { orientacion >= 5 ? imagen.width : imagen.height }
    }

    /// Lee las imágenes de un archivo: una, o todas las páginas si es un TIFF.
    /// Los JPEG y PNG se usan tal cual (Quartz copia el JPEG sin recomprimir y
    /// guarda el PNG sin pérdida). El resto (HEIC, WebP…) se pasa a JPEG de
    /// alta calidad: sin ese paso acabaría sin comprimir y ocupando ocho veces más.
    static func leerImagenes(_ url: URL) throws -> [ImagenPreparada] {
        guard let fuente = CGImageSourceCreateWithURL(url as CFURL, nil),
              let tipoID = CGImageSourceGetType(fuente) as String?,
              let tipo = UTType(tipoID)
        else { throw ErrorConversion.imagenNoLegible(url.lastPathComponent) }
        let indices: [Int] = tipo.conforms(to: .tiff)
            ? Array(0..<CGImageSourceGetCount(fuente))
            : [CGImageSourceGetPrimaryImageIndex(fuente)]
        let directo = tipo.conforms(to: .jpeg) || tipo.conforms(to: .png) || tipo.conforms(to: .tiff)
        var resultado: [ImagenPreparada] = []
        for indice in indices {
            guard let original = CGImageSourceCreateImageAtIndex(fuente, indice, nil) else { continue }
            let propiedades = CGImageSourceCopyPropertiesAtIndex(fuente, indice, nil) as? [CFString: Any] ?? [:]
            let orientacion = (propiedades[kCGImagePropertyOrientation] as? Int).flatMap { (1...8).contains($0) ? $0 : nil } ?? 1
            let pppLeida = (propiedades[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
            // Redondeado: muchos PNG guardan 72,009 (2835 puntos por metro).
            let ppp = pppLeida.rounded() > 72 ? CGFloat(pppLeida) : pppSupuesta
            let imagen = directo ? original : try aJPEG(original, nombre: url.lastPathComponent)
            resultado.append(ImagenPreparada(imagen: imagen, orientacion: orientacion, ppp: ppp))
        }
        guard !resultado.isEmpty else { throw ErrorConversion.imagenNoLegible(url.lastPathComponent) }
        return resultado
    }

    private static func aJPEG(_ imagen: CGImage, nombre: String) throws -> CGImage {
        let datos = NSMutableData()
        guard let destino = CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ErrorConversion.imagenNoLegible(nombre)
        }
        CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destino),
              let fuente = CGImageSourceCreateWithData(datos, nil),
              let jpeg = CGImageSourceCreateImageAtIndex(fuente, 0, nil)
        else { throw ErrorConversion.imagenNoLegible(nombre) }
        return jpeg
    }

    /// Tamaño de la página y rectángulo (ya orientado) donde va la imagen.
    static func colocar(ancho: Int, alto: Int, ppp: CGFloat, opciones: OpcionesPagina) -> (pagina: CGSize, imagen: CGRect) {
        let natural = CGSize(width: CGFloat(ancho) * 72 / ppp, height: CGFloat(alto) * 72 / ppp)
        let margen = CGFloat(opciones.margen.rawValue)
        guard let medida = opciones.tamano.medida else {
            let pagina = CGSize(width: natural.width + 2 * margen, height: natural.height + 2 * margen)
            return (pagina, CGRect(origin: CGPoint(x: margen, y: margen), size: natural))
        }
        // La página se pone apaisada si la imagen lo es.
        let pagina = ancho > alto ? CGSize(width: medida.height, height: medida.width) : medida
        let hueco = CGSize(width: pagina.width - 2 * margen, height: pagina.height - 2 * margen)
        // Se reduce para que quepa, pero nunca se amplía por encima de su tamaño natural.
        let escala = min(1, hueco.width / natural.width, hueco.height / natural.height)
        let tamano = CGSize(width: natural.width * escala, height: natural.height * escala)
        let origen = CGPoint(x: (pagina.width - tamano.width) / 2, y: (pagina.height - tamano.height) / 2)
        return (pagina, CGRect(origin: origen, size: tamano))
    }

    /// Junta las imágenes en un PDF, una por página, en el orden dado.
    @discardableResult
    static func imagenesAPDF(
        _ origenes: [URL], opciones: OpcionesPagina, en destino: URL,
        cancelacion: Cancelacion = Cancelacion(), progreso: @Sendable (Int) -> Void = { _ in }
    ) throws -> Int {
        guard !origenes.isEmpty else { throw ErrorConversion.sinImagenes }
        try OperacionesPDF.comprobarDestino(destino, origenes: origenes)
        let carpeta = destino.deletingLastPathComponent()
        let temporal = carpeta.appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }

        var caja = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let info: [CFString: Any] = [kCGPDFContextTitle: destino.nombreSinExtension, kCGPDFContextCreator: "PDF Mac"]
        guard let ctx = CGContext(temporal as CFURL, mediaBox: &caja, info as CFDictionary) else {
            throw ErrorConversion.noSeEscribe(destino.lastPathComponent)
        }
        var paginas = 0
        do {
            for (hechas, url) in origenes.enumerated() {
                if cancelacion.cancelada { throw ErrorConversion.cancelada }
                try autoreleasepool {
                    for preparada in try leerImagenes(url) {
                        dibujarPagina(preparada, opciones: opciones, en: ctx)
                        paginas += 1
                    }
                }
                progreso(hechas + 1)
            }
        } catch {
            ctx.closePDF()
            throw error
        }
        ctx.closePDF()

        let obtenidas = PDFDocument(url: temporal)?.pageCount ?? 0
        guard obtenidas == paginas else { throw ErrorPDF.verificacionFallida(esperadas: paginas, obtenidas: obtenidas) }
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorConversion.noSeEscribe(destino.lastPathComponent)
        }
        return paginas
    }

    private static func dibujarPagina(_ p: ImagenPreparada, opciones: OpcionesPagina, en ctx: CGContext) {
        let (tamano, marco) = colocar(ancho: p.anchoVisible, alto: p.altoVisible, ppp: p.ppp, opciones: opciones)
        var caja = CGRect(origin: .zero, size: tamano)
        let datosCaja = withUnsafeBytes(of: &caja) { Data($0) } as CFData
        ctx.beginPDFPage([kCGPDFContextMediaBox: datosCaja] as CFDictionary)
        ctx.saveGState()
        ctx.translateBy(x: marco.minX, y: marco.minY)
        ctx.concatenate(transformacionEXIF(p.orientacion, ancho: marco.width, alto: marco.height))
        // Tras la transformación se dibuja en el sistema de la imagen sin girar.
        let girada = p.orientacion >= 5
        ctx.interpolationQuality = .high
        ctx.draw(p.imagen, in: CGRect(x: 0, y: 0,
                                      width: girada ? marco.height : marco.width,
                                      height: girada ? marco.width : marco.height))
        ctx.restoreGState()
        ctx.endPDFPage()
    }

    /// Transformación que lleva la imagen guardada a como debe verse, dentro de
    /// un rectángulo visible de `ancho` × `alto` con origen abajo a la izquierda.
    /// Se gira al dibujar, sin tocar los datos, para que el JPEG pase tal cual.
    static func transformacionEXIF(_ orientacion: Int, ancho w: CGFloat, alto h: CGFloat) -> CGAffineTransform {
        switch orientacion {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)      // espejo horizontal
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)     // 180°
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)      // espejo vertical
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: w, ty: h)     // espejo + 90°
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: h)      // 90° horario
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)       // espejo + 270°
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)      // 90° antihorario
        default: .identity
        }
    }

    // MARK: Nombres

    /// `base.ext` (o la carpeta `base`) y si existe, `base (2)`, `base (3)`…
    static func libre(en carpeta: URL, base: String, extension ext: String?) -> URL {
        func nombre(_ sufijo: String) -> URL {
            let n = base + sufijo
            return carpeta.appendingPathComponent(ext.map { "\(n).\($0)" } ?? n)
        }
        var candidato = nombre("")
        var n = 2
        while FileManager.default.fileExists(atPath: candidato.path) {
            candidato = nombre(" (\(n))")
            n += 1
        }
        return candidato
    }
}
