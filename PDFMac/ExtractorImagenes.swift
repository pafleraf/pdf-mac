import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errores de Extraer imágenes, con el texto que ve el usuario.
enum ErrorExtraer: LocalizedError, Equatable {
    case sinImagenes
    case soloPequenas(Int)
    case ilegibles(Int)
    case noSeEscribe(String)

    var errorDescription: String? {
        switch self {
        case .sinImagenes: "No hay imágenes en las páginas elegidas. No se ha creado nada."
        case let .soloPequenas(n):
            "Solo hay \(n == 1 ? "1 imagen pequeña" : "\(n) imágenes pequeñas"). Desmarca «Saltar imágenes pequeñas» para sacarlas."
        case let .ilegibles(n):
            "\(n == 1 ? "Hay 1 imagen" : "Hay \(n) imágenes"), pero en un formato que no se puede leer. No se ha creado nada."
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        }
    }
}

struct OpcionesExtraer: Sendable, Equatable {
    /// Páginas desde 0; `nil` son todas.
    var paginas: [Int]?
    /// Se saltan las imágenes cuyo lado más largo mida menos que esto, en píxeles. 0: ninguna.
    var minimo = 100
}

struct ResultadoExtraer: Sendable, Equatable {
    var carpeta: URL
    var archivos: [URL]
    /// Imágenes que ya se habían guardado (la misma en varias páginas).
    var repetidas: Int
    var pequenas: Int
    /// Imágenes en un formato que no se sabe pasar a PNG.
    var noLeidas: Int
}

/// Saca las imágenes que lleva un PDF tal como están guardadas. Los JPEG se
/// copian sin tocar; el resto se pasa a PNG, con su transparencia.
enum ExtractorImagenes {

    /// Una imagen ya lista para escribir.
    private enum Salida {
        case bytes(Data, extension: String)
        case imagen(CGImage)
    }

    private struct Encontrada {
        var pagina: Int
        var flujo: CGPDFStreamRef
    }

    // MARK: Recorrer

    /// Las imágenes de una página, en el orden de sus nombres, también las que
    /// van dentro de grupos (Form XObject).
    private static func imagenes(de pagina: CGPDFPage) -> [CGPDFStreamRef] {
        var resultado: [CGPDFStreamRef] = []
        var vistos = Set<Int>()
        func recorrer(_ recursos: CGPDFDictionaryRef?) {
            guard let recursos else { return }
            var objetos: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(recursos, "XObject", &objetos), let objetos else { return }
            var porNombre: [(String, CGPDFStreamRef)] = []
            CGPDFDictionaryApplyBlock(objetos, { clave, objeto, _ in
                var flujo: CGPDFStreamRef?
                if CGPDFObjectGetValue(objeto, .stream, &flujo), let flujo {
                    porNombre.append((String(cString: clave), flujo))
                }
                return true
            }, nil)
            for (_, flujo) in porNombre.sorted(by: { $0.0.localizedStandardCompare($1.0) == .orderedAscending }) {
                guard vistos.insert(unsafeBitCast(flujo, to: Int.self)).inserted, let dic = CGPDFStreamGetDictionary(flujo) else { continue }
                switch nombre(dic, "Subtype") {
                case "Image": resultado.append(flujo)
                case "Form":
                    var interiores: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(dic, "Resources", &interiores) { recorrer(interiores) }
                default: break
                }
            }
        }
        recorrer(recursos(de: pagina))
        return resultado
    }

    /// Los recursos de la página, o los heredados del árbol de páginas.
    private static func recursos(de pagina: CGPDFPage) -> CGPDFDictionaryRef? {
        var actual = pagina.dictionary
        while let dic = actual {
            var recursos: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(dic, "Resources", &recursos) { return recursos }
            var padre: CGPDFDictionaryRef?
            actual = CGPDFDictionaryGetDictionary(dic, "Parent", &padre) ? padre : nil
        }
        return nil
    }

    // MARK: Leer una imagen

    private static func nombre(_ dic: CGPDFDictionaryRef, _ clave: String) -> String? {
        var valor: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dic, clave, &valor), let valor else { return nil }
        return String(cString: valor)
    }

    private static func entero(_ dic: CGPDFDictionaryRef, _ clave: String) -> Int? {
        var valor: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(dic, clave, &valor) ? Int(valor) : nil
    }

    private static func booleano(_ dic: CGPDFDictionaryRef, _ clave: String) -> Bool {
        var valor: CGPDFBoolean = 0
        return CGPDFDictionaryGetBoolean(dic, clave, &valor) && valor != 0
    }

    static func tamano(_ flujo: CGPDFStreamRef) -> (ancho: Int, alto: Int)? {
        guard let dic = CGPDFStreamGetDictionary(flujo),
              let ancho = entero(dic, "Width"), let alto = entero(dic, "Height"), ancho > 0, alto > 0
        else { return nil }
        return (ancho, alto)
    }

    /// Espacio de color de la imagen y cuántos componentes tiene cada píxel.
    private static func espacio(_ objeto: CGPDFObjectRef?) -> (CGColorSpace, Int)? {
        guard let objeto else { return nil }
        var nombrePtr: UnsafePointer<CChar>?
        if CGPDFObjectGetValue(objeto, .name, &nombrePtr), let nombrePtr {
            switch String(cString: nombrePtr) {
            case "DeviceGray", "CalGray", "G": return (CGColorSpaceCreateDeviceGray(), 1)
            case "DeviceRGB", "CalRGB", "RGB": return (CGColorSpaceCreateDeviceRGB(), 3)
            case "DeviceCMYK", "CMYK": return (CGColorSpaceCreateDeviceCMYK(), 4)
            default: return nil
            }
        }
        var lista: CGPDFArrayRef?
        guard CGPDFObjectGetValue(objeto, .array, &lista), let lista else { return nil }
        var tipoPtr: UnsafePointer<CChar>?
        guard CGPDFArrayGetName(lista, 0, &tipoPtr), let tipoPtr else { return nil }
        switch String(cString: tipoPtr) {
        case "CalGray": return (CGColorSpaceCreateDeviceGray(), 1)
        case "CalRGB": return (CGColorSpaceCreateDeviceRGB(), 3)
        case "ICCBased":
            var flujo: CGPDFStreamRef?
            guard CGPDFArrayGetStream(lista, 1, &flujo), let flujo, let dic = CGPDFStreamGetDictionary(flujo) else { return nil }
            let n = entero(dic, "N") ?? 3
            var formato = CGPDFDataFormat.raw
            if let datos = CGPDFStreamCopyData(flujo, &formato) as Data?, let icc = CGColorSpace(iccData: datos as CFData),
               icc.numberOfComponents == n {
                return (icc, n)
            }
            switch n {
            case 1: return (CGColorSpaceCreateDeviceGray(), 1)
            case 4: return (CGColorSpaceCreateDeviceCMYK(), 4)
            default: return (CGColorSpaceCreateDeviceRGB(), 3)
            }
        case "Indexed", "I":
            var baseObjeto: CGPDFObjectRef?
            var maximo: CGPDFInteger = 0
            guard CGPDFArrayGetObject(lista, 1, &baseObjeto), let base = espacio(baseObjeto)?.0,
                  CGPDFArrayGetInteger(lista, 2, &maximo) else { return nil }
            var tabla: Data?
            var cadena: CGPDFStringRef?
            var flujo: CGPDFStreamRef?
            if CGPDFArrayGetString(lista, 3, &cadena), let cadena, let bytes = CGPDFStringGetBytePtr(cadena) {
                tabla = Data(bytes: bytes, count: CGPDFStringGetLength(cadena))
            } else if CGPDFArrayGetStream(lista, 3, &flujo), let flujo {
                var formato = CGPDFDataFormat.raw
                tabla = CGPDFStreamCopyData(flujo, &formato) as Data?
            }
            let necesarios = (Int(maximo) + 1) * base.numberOfComponents
            guard var tabla, tabla.count >= necesarios else { return nil }
            tabla = tabla.prefix(necesarios)
            let indexado = tabla.withUnsafeBytes { bytes in
                CGColorSpace(indexedBaseSpace: base, last: Int(maximo),
                             colorTable: bytes.bindMemory(to: UInt8.self).baseAddress!)
            }
            return indexado.map { ($0, 1) }
        default:
            return nil
        }
    }

    /// Lee los números del array `Decode`, si lo tiene.
    private static func decodificacion(_ dic: CGPDFDictionaryRef) -> [CGFloat]? {
        var lista: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dic, "Decode", &lista), let lista else { return nil }
        return (0..<CGPDFArrayGetCount(lista)).map { i in
            var valor: CGPDFReal = 0
            return CGPDFArrayGetNumber(lista, i, &valor) ? valor : 0
        }
    }

    /// Una imagen sin comprimir (Quartz ya ha deshecho los filtros) convertida en `CGImage`.
    private static func bruta(_ datos: Data, dic: CGPDFDictionaryRef, ancho: Int, alto: Int) -> CGImage? {
        let mascara = booleano(dic, "ImageMask")
        let bits = mascara ? 1 : (entero(dic, "BitsPerComponent") ?? 8)
        var objetoEspacio: CGPDFObjectRef?
        _ = CGPDFDictionaryGetObject(dic, "ColorSpace", &objetoEspacio)
        guard let (espacio, componentes) = mascara ? (CGColorSpaceCreateDeviceGray(), 1) : espacio(objetoEspacio) as (CGColorSpace, Int)?,
              [1, 2, 4, 8, 16].contains(bits)
        else { return nil }
        let porFila = (ancho * componentes * bits + 7) / 8
        guard datos.count >= porFila * alto, let proveedor = CGDataProvider(data: datos as CFData) else { return nil }
        var decode = decodificacion(dic)
        // En una máscara, el 0 es lo que se pinta: se ve negro sobre blanco.
        if mascara, decode == nil { decode = [0, 1] }
        let info: CGBitmapInfo = bits == 16 ? .byteOrder16Big : []
        return CGImage(width: ancho, height: alto, bitsPerComponent: bits, bitsPerPixel: bits * componentes,
                       bytesPerRow: porFila, space: espacio, bitmapInfo: info, provider: proveedor,
                       decode: decode, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Lo que hay que escribir para esta imagen, o `nil` si no se sabe leer.
    private static func salida(_ flujo: CGPDFStreamRef) -> Salida? {
        guard let dic = CGPDFStreamGetDictionary(flujo), let medida = tamano(flujo) else { return nil }
        let ancho = medida.ancho, alto = medida.alto
        var formato = CGPDFDataFormat.raw
        guard let datos = CGPDFStreamCopyData(flujo, &formato) as Data? else { return nil }

        var mascaraSuave: CGPDFStreamRef?
        let conTransparencia = CGPDFDictionaryGetStream(dic, "SMask", &mascaraSuave)
        var objetoEspacio: CGPDFObjectRef?
        _ = CGPDFDictionaryGetObject(dic, "ColorSpace", &objetoEspacio)
        let cmyk = espacio(objetoEspacio)?.1 == 4

        var imagen: CGImage?
        switch formato {
        case .JPEG2000, .jpegEncoded:
            // Un JPEG normal se copia tal cual. Los CMYK y los que llevan
            // transparencia aparte se pasan a PNG, que se ve igual en todas partes.
            if !cmyk, !conTransparencia { return .bytes(datos, extension: formato == .JPEG2000 ? "jp2" : "jpg") }
            guard let fuente = CGImageSourceCreateWithData(datos as CFData, nil),
                  var leida = CGImageSourceCreateImageAtIndex(fuente, 0, nil) else { return nil }
            // ImageIO invierte siempre los JPEG CMYK con marca de Adobe, como los
            // guarda Photoshop. En un PDF lo que manda es `Decode`: Quartz los guarda
            // invertidos con `Decode [1 0 …]` y Ghostscript sin invertir y sin `Decode`.
            if cmyk, conMarcaAdobe(datos) != (decodificacion(dic)?.first == 1), let invertida = invertir(leida) {
                leida = invertida
            }
            imagen = leida
        case .raw:
            imagen = bruta(datos, dic: dic, ancho: ancho, alto: alto)
        @unknown default:
            return nil
        }
        guard var resultado = imagen else { return nil }
        if conTransparencia, let mascaraSuave, let alfa = salida(mascaraSuave).flatMap({ s -> CGImage? in
            if case let .imagen(i) = s { return i }
            if case let .bytes(d, _) = s, let f = CGImageSourceCreateWithData(d as CFData, nil) {
                return CGImageSourceCreateImageAtIndex(f, 0, nil)
            }
            return nil
        }) {
            resultado = conAlfa(resultado, mascara: alfa) ?? resultado
        }
        return .imagen(enRGB(resultado) ?? resultado)
    }

    /// CMYK y otros espacios que PNG no admite se pasan a sRGB.
    private static func enRGB(_ imagen: CGImage) -> CGImage? {
        guard let espacio = imagen.colorSpace, espacio.model == .cmyk || espacio.model == .indexed else {
            return nil
        }
        return dibujar(imagen, alfa: nil)
    }

    private static func conAlfa(_ imagen: CGImage, mascara: CGImage) -> CGImage? {
        dibujar(imagen, alfa: mascara)
    }

    private static func dibujar(_ imagen: CGImage, alfa: CGImage?) -> CGImage? {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: imagen.width, height: imagen.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let marco = CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height)
        if let alfa { ctx.clip(to: marco, mask: alfa) }
        ctx.interpolationQuality = .none
        ctx.draw(imagen, in: marco)
        return ctx.makeImage()
    }

    /// Si el JPEG lleva el segmento APP14 «Adobe» (FF EE … "Adobe").
    private static func conMarcaAdobe(_ datos: Data) -> Bool {
        let cabecera = datos.prefix(64 * 1024)
        guard let rango = cabecera.range(of: Data("Adobe".utf8)), rango.lowerBound >= cabecera.startIndex + 4 else { return false }
        return cabecera[rango.lowerBound - 4] == 0xFF && cabecera[rango.lowerBound - 3] == 0xEE
    }

    private static func invertir(_ imagen: CGImage) -> CGImage? {
        let ancho = imagen.width, alto = imagen.height
        guard let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                                  space: CGColorSpaceCreateDeviceCMYK(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let datos = ctx.data else { return nil }
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        let bytes = datos.bindMemory(to: UInt8.self, capacity: ancho * alto * 4)
        for i in 0..<(ancho * alto * 4) { bytes[i] = 255 - bytes[i] }
        return ctx.makeImage()
    }

    // MARK: Para otros documentos

    /// La imagen lista para meterla en un documento: el JPEG original, o PNG.
    static func paraDocumento(_ flujo: CGPDFStreamRef) -> (Data, String)? {
        switch salida(flujo) {
        case let .bytes(datos, ext) where ext == "jpg": return (datos, "jpg")
        case let .bytes(datos, _):
            // Word no abre JPEG 2000.
            guard let fuente = CGImageSourceCreateWithData(datos as CFData, nil), let imagen = CGImageSourceCreateImageAtIndex(fuente, 0, nil) else { return nil }
            return png(imagen).map { ($0, "png") }
        case let .imagen(imagen): return png(imagen).map { ($0, "png") }
        case nil: return nil
        }
    }

    /// Una plantilla de un solo color: por sí sola no dice de cuál.
    static func esMascara(_ flujo: CGPDFStreamRef) -> Bool {
        CGPDFStreamGetDictionary(flujo).map { booleano($0, "ImageMask") } ?? false
    }

    static func png(_ imagen: CGImage) -> Data? {
        let datos = NSMutableData()
        guard let destino = CGImageDestinationCreateWithData(datos, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destino, imagen, nil)
        return CGImageDestinationFinalize(destino) ? datos as Data : nil
    }

    // MARK: Extraer

    /// Guarda las imágenes en una carpeta nueva dentro de `carpeta`, llamada
    /// como el PDF con «-imagenes». Si falla, no deja nada.
    @discardableResult
    static func extraer(_ origen: URL, opciones: OpcionesExtraer = OpcionesExtraer(), en carpeta: URL) throws -> ResultadoExtraer {
        let total = try OperacionesPDF.numeroDePaginas(origen)
        guard let documento = CGPDFDocument(origen as CFURL) else { throw ErrorPDF.noSeAbre(origen.lastPathComponent) }
        // Los flujos de imagen son del documento: tiene que seguir abierto hasta el final.
        return try withExtendedLifetime(documento) {
            try extraer(de: documento, total: total, origen: origen, opciones: opciones, en: carpeta)
        }
    }

    private static func extraer(de documento: CGPDFDocument, total: Int, origen: URL,
                                opciones: OpcionesExtraer, en carpeta: URL) throws -> ResultadoExtraer {
        let indices = opciones.paginas ?? Array(0..<total)
        for i in indices where !(0..<total).contains(i) { throw ErrorPDF.paginaFueraDeRango(i + 1, total: total) }

        // Primero se busca todo, sin escribir nada.
        var encontradas: [Encontrada] = []
        var pequenas = 0
        for i in Set(indices).sorted() {
            try Task.checkCancellation()
            guard let pagina = documento.page(at: i + 1) else { continue }
            for flujo in imagenes(de: pagina) {
                guard let medida = tamano(flujo) else { continue }
                if max(medida.ancho, medida.alto) < opciones.minimo {
                    pequenas += 1
                    continue
                }
                encontradas.append(Encontrada(pagina: i, flujo: flujo))
            }
        }
        guard !encontradas.isEmpty else {
            throw pequenas > 0 ? ErrorExtraer.soloPequenas(pequenas) : ErrorExtraer.sinImagenes
        }

        let destino = Conversiones.libre(en: carpeta, base: "\(origen.nombreSinExtension)-imagenes", extension: nil)
        do {
            try FileManager.default.createDirectory(at: destino, withIntermediateDirectories: false)
        } catch {
            throw ErrorExtraer.noSeEscribe(destino.lastPathComponent)
        }
        do {
            let cifras = max(3, String(total).count)
            var guardadas: [URL] = []
            var huellas = Set<Data>()
            var repetidas = 0, noLeidas = 0
            var porPagina: [Int: Int] = [:]
            for encontrada in encontradas {
                try Task.checkCancellation()
                try autoreleasepool {
                    var formato = CGPDFDataFormat.raw
                    guard let bytes = CGPDFStreamCopyData(encontrada.flujo, &formato) as Data? else {
                        noLeidas += 1
                        return
                    }
                    // Mismos datos con otra transparencia u otra paleta son otra imagen.
                    var resumen = SHA256()
                    resumen.update(data: bytes)
                    if let dic = CGPDFStreamGetDictionary(encontrada.flujo) {
                        var otro: CGPDFStreamRef?
                        for clave in ["SMask", "Mask"] where CGPDFDictionaryGetStream(dic, clave, &otro) {
                            var f = CGPDFDataFormat.raw
                            if let otro, let datos = CGPDFStreamCopyData(otro, &f) as Data? { resumen.update(data: datos) }
                        }
                        var objeto: CGPDFObjectRef?
                        if CGPDFDictionaryGetObject(dic, "ColorSpace", &objeto), let objeto {
                            resumen.update(data: Data(String(describing: espacio(objeto)?.0).utf8))
                        }
                    }
                    if let medida = tamano(encontrada.flujo) { resumen.update(data: Data("\(medida.ancho)x\(medida.alto)".utf8)) }
                    let huella = Data(resumen.finalize())
                    guard huellas.insert(huella).inserted else {
                        repetidas += 1
                        return
                    }
                    guard let salida = salida(encontrada.flujo) else {
                        noLeidas += 1
                        return
                    }
                    let n = (porPagina[encontrada.pagina] ?? 0) + 1
                    porPagina[encontrada.pagina] = n
                    let numero = String(encontrada.pagina + 1)
                    let base = "pagina-\(String(repeating: "0", count: max(0, cifras - numero.count)))\(numero)-\(n)"
                    switch salida {
                    case let .bytes(datos, ext):
                        let url = destino.appendingPathComponent("\(base).\(ext)")
                        do { try datos.write(to: url) } catch { throw ErrorExtraer.noSeEscribe(url.lastPathComponent) }
                        guardadas.append(url)
                    case let .imagen(imagen):
                        let url = destino.appendingPathComponent("\(base).png")
                        guard let escritor = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                            throw ErrorExtraer.noSeEscribe(url.lastPathComponent)
                        }
                        CGImageDestinationAddImage(escritor, imagen, nil)
                        guard CGImageDestinationFinalize(escritor) else { throw ErrorExtraer.noSeEscribe(url.lastPathComponent) }
                        guardadas.append(url)
                    }
                }
            }
            guard !guardadas.isEmpty else { throw noLeidas > 0 ? ErrorExtraer.ilegibles(noLeidas) : ErrorExtraer.sinImagenes }
            return ResultadoExtraer(carpeta: destino, archivos: guardadas, repetidas: repetidas, pequenas: pequenas, noLeidas: noLeidas)
        } catch {
            try? FileManager.default.removeItem(at: destino)
            throw error
        }
    }
}
