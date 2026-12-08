import CoreGraphics
import Foundation

/// Qué contiene un PDF, para explicar qué se puede ganar al comprimirlo.
/// Solo tipos de valor: se calcula fuera del hilo principal.
struct AnalisisPDF: Equatable, Sendable {
    var tamano: Int64
    var paginas: Int
    var version: String
    var cifrado: Bool
    /// Cada imagen distinta una sola vez, aunque aparezca en varias páginas.
    var imagenes: [ImagenPDF]
    var fuentes: [FuentePDF]

    var bytesImagenes: Int64 { imagenes.reduce(0) { $0 + $1.bytes } }
    var proporcionImagenes: Double { tamano > 0 ? min(1, Double(bytesImagenes) / Double(tamano)) : 0 }
    var fuentesSinIncrustar: [FuentePDF] { fuentes.filter { !$0.incrustada } }
    /// Resolución efectiva más alta de todas las imágenes, si las hay.
    var pppMaxima: Double? { imagenes.compactMap(\.ppp).max() }
}

struct ImagenPDF: Equatable, Sendable {
    enum Compresion: String, Sendable { case jpeg, flate, jbig2, ccitt, jpeg2000, otra, ninguna }
    enum Color: String, Sendable { case rgb, cmyk, gris, indexado, mascara, otro }

    var ancho: Int
    var alto: Int
    /// Bytes del flujo tal como está guardado en el archivo.
    var bytes: Int64
    var compresion: Compresion
    var color: Color
    /// Veces que se dibuja (en todas las páginas).
    var usos: Int
    /// Resolución efectiva (ppp) en el uso en que se ve más grande, es decir,
    /// la más baja de sus usos. `nil` si no se llega a dibujar.
    var ppp: Double?
}

struct FuentePDF: Equatable, Sendable {
    var nombre: String
    var incrustada: Bool
}

enum Analizador {
    /// Formularios anidados más allá de esto no se recorren (evita bucles).
    static let profundidadMaxima = 8

    static func analizar(_ url: URL) throws -> AnalisisPDF {
        // Misma puerta que el resto de la app: si PDFKit no lo abre, no se analiza.
        _ = try OperacionesPDF.abrir(url)
        guard let documento = CGPDFDocument(url as CFURL) else {
            throw ErrorPDF.noSeAbre(url.lastPathComponent)
        }
        let recorrido = Recorrido()
        for numero in stride(from: 1, through: documento.numberOfPages, by: 1) {
            guard let pagina = documento.page(at: numero) else { continue }
            recorrido.recorrer(pagina)
        }
        let cabecera = (try? FileHandle(forReadingFrom: url).read(upToCount: 8)) ?? Data()
        let version = String(decoding: cabecera, as: UTF8.self).replacingOccurrences(of: "%PDF-", with: "")
        return AnalisisPDF(
            tamano: (try? Compresor.tamano(url)) ?? 0,
            paginas: documento.numberOfPages,
            version: version,
            cifrado: documento.isEncrypted,
            imagenes: recorrido.imagenesEnOrden(),
            fuentes: recorrido.fuentesEnOrden()
        )
    }
}

// MARK: - Recorrido del contenido

/// Estado mientras se leen los flujos de contenido. Clase porque CGPDFScanner
/// llama a funciones de C que solo reciben un puntero.
private final class Recorrido {
    var ctm = CGAffineTransform.identity
    var pila: [CGAffineTransform] = []
    /// Formularios que se están recorriendo ahora mismo (para no entrar en bucle).
    var formulariosActivos: Set<CGPDFStreamRef> = []
    var profundidad = 0

    private var imagenes: [CGPDFStreamRef: ImagenPDF] = [:]
    private var ordenImagenes: [CGPDFStreamRef] = []
    private var fuentes: [CGPDFDictionaryRef: FuentePDF] = [:]
    private var ordenFuentes: [CGPDFDictionaryRef] = []

    private lazy var tabla: CGPDFOperatorTableRef = Self.crearTabla()

    func recorrer(_ pagina: CGPDFPage) {
        ctm = .identity
        pila = []
        if let diccionario = pagina.dictionary { anotarFuentes(enRecursosDe: diccionario) }
        let contenido = CGPDFContentStreamCreateWithPage(pagina)
        escanear(contenido)
    }

    func escanear(_ contenido: CGPDFContentStreamRef) {
        let escaner = CGPDFScannerCreate(contenido, tabla, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(escaner)
    }

    func imagenesEnOrden() -> [ImagenPDF] { ordenImagenes.compactMap { imagenes[$0] } }
    func fuentesEnOrden() -> [FuentePDF] { ordenFuentes.compactMap { fuentes[$0] } }

    // MARK: Imágenes

    func dibujar(nombre: UnsafePointer<CChar>, escaner: CGPDFScannerRef) {
        let contenido = CGPDFScannerGetContentStream(escaner)
        // Busca en los recursos de la página, los heredados y los del formulario actual.
        guard let objeto = CGPDFContentStreamGetResource(contenido, "XObject", nombre) else { return }
        var flujo: CGPDFStreamRef?
        guard CGPDFObjectGetValue(objeto, .stream, &flujo), let flujo,
              let diccionario = CGPDFStreamGetDictionary(flujo) else { return }
        switch leerNombre(diccionario, "Subtype") {
        case "Image": anotarImagen(flujo, diccionario)
        case "Form": entrarEnFormulario(flujo, diccionario, contenidoPadre: contenido)
        default: break
        }
    }

    private func anotarImagen(_ flujo: CGPDFStreamRef, _ d: CGPDFDictionaryRef) {
        let clave = flujo
        // El cuadrado unidad de la imagen, transformado, da su tamaño en puntos.
        let ancho = hypot(ctm.a, ctm.b)
        let alto = hypot(ctm.c, ctm.d)
        var imagen = imagenes[clave] ?? nuevaImagen(d, clave: clave)
        imagen.usos += 1
        if ancho > 0.5, alto > 0.5 {
            let ppp = min(Double(imagen.ancho) / (ancho / 72), Double(imagen.alto) / (alto / 72))
            imagen.ppp = min(imagen.ppp ?? .infinity, ppp)
        }
        imagenes[clave] = imagen
    }

    private func nuevaImagen(_ d: CGPDFDictionaryRef, clave: CGPDFStreamRef) -> ImagenPDF {
        ordenImagenes.append(clave)
        var ancho = 0, alto = 0, bytes = 0
        CGPDFDictionaryGetInteger(d, "Width", &ancho)
        CGPDFDictionaryGetInteger(d, "Height", &alto)
        CGPDFDictionaryGetInteger(d, "Length", &bytes)
        return ImagenPDF(ancho: ancho, alto: alto, bytes: Int64(bytes),
                         compresion: compresion(d), color: color(d), usos: 0, ppp: nil)
    }

    private func compresion(_ d: CGPDFDictionaryRef) -> ImagenPDF.Compresion {
        // Si hay varios filtros encadenados, el que cuenta es el último.
        var filtro = leerNombre(d, "Filter")
        var lista: CGPDFArrayRef?
        if filtro == nil, CGPDFDictionaryGetArray(d, "Filter", &lista), let lista {
            let n = CGPDFArrayGetCount(lista)
            var ultimo: UnsafePointer<CChar>?
            if n > 0, CGPDFArrayGetName(lista, n - 1, &ultimo), let ultimo { filtro = String(cString: ultimo) }
        }
        switch filtro {
        case nil: return .ninguna
        case "DCTDecode": return .jpeg
        case "FlateDecode": return .flate
        case "JBIG2Decode": return .jbig2
        case "CCITTFaxDecode": return .ccitt
        case "JPXDecode": return .jpeg2000
        default: return .otra
        }
    }

    private func color(_ d: CGPDFDictionaryRef) -> ImagenPDF.Color {
        var mascara = false
        if CGPDFDictionaryGetBoolean(d, "ImageMask", &mascara), mascara { return .mascara }
        var objeto: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(d, "ColorSpace", &objeto), let objeto else {
            // Sin espacio de color: JPEG 2000 lo lleva dentro; 1 bit suele ser blanco y negro.
            var bits = 0
            CGPDFDictionaryGetInteger(d, "BitsPerComponent", &bits)
            return bits == 1 ? .mascara : .otro
        }
        return Self.color(de: objeto)
    }

    static func color(de objeto: CGPDFObjectRef, nivel: Int = 0) -> ImagenPDF.Color {
        guard nivel < 4 else { return .otro }
        var nombre: UnsafePointer<CChar>?
        if CGPDFObjectGetValue(objeto, .name, &nombre), let nombre {
            switch String(cString: nombre) {
            case "DeviceRGB", "CalRGB": return .rgb
            case "DeviceCMYK": return .cmyk
            case "DeviceGray", "CalGray": return .gris
            default: return .otro
            }
        }
        var lista: CGPDFArrayRef?
        guard CGPDFObjectGetValue(objeto, .array, &lista), let lista else { return .otro }
        var primero: UnsafePointer<CChar>?
        guard CGPDFArrayGetName(lista, 0, &primero), let primero else { return .otro }
        switch String(cString: primero) {
        case "ICCBased":
            // El número de componentes del perfil dice qué es.
            var flujo: CGPDFStreamRef?
            var n = 0
            guard CGPDFArrayGetStream(lista, 1, &flujo), let flujo, let d = CGPDFStreamGetDictionary(flujo),
                  CGPDFDictionaryGetInteger(d, "N", &n) else { return .otro }
            switch n {
            case 1: return .gris
            case 3: return .rgb
            case 4: return .cmyk
            default: return .otro
            }
        case "Indexed", "I": return .indexado
        case "CalRGB": return .rgb
        case "CalGray": return .gris
        default: return .otro
        }
    }

    // MARK: Formularios

    private func entrarEnFormulario(_ flujo: CGPDFStreamRef, _ d: CGPDFDictionaryRef, contenidoPadre: CGPDFContentStreamRef) {
        let clave = flujo
        guard profundidad < Analizador.profundidadMaxima, !formulariosActivos.contains(clave) else { return }
        formulariosActivos.insert(clave)
        profundidad += 1
        let guardada = ctm
        let pilaGuardada = pila
        defer {
            ctm = guardada
            pila = pilaGuardada
            profundidad -= 1
            formulariosActivos.remove(clave)
        }
        var matriz: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(d, "Matrix", &matriz), let matriz, CGPDFArrayGetCount(matriz) == 6 {
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in 0..<6 { CGPDFArrayGetNumber(matriz, i, &v[i]) }
            ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(ctm)
        }
        var recursos: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(d, "Resources", &recursos)
        if let recursos { anotarFuentes(en: recursos) }
        // Sin recursos propios, el formulario usa los de quien lo dibuja: se le
        // pasa su propio diccionario (sin XObject ni Font) y las búsquedas
        // siguen hacia el contenido padre.
        let contenido = CGPDFContentStreamCreateWithStream(flujo, recursos ?? d, contenidoPadre)
        escanear(contenido)
    }

    // MARK: Fuentes

    /// Fuentes de los recursos de una página, incluidos los heredados de sus nodos padre.
    private func anotarFuentes(enRecursosDe pagina: CGPDFDictionaryRef) {
        var nodo: CGPDFDictionaryRef? = pagina
        var saltos = 0
        while let actual = nodo, saltos < 32 {
            var recursos: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(actual, "Resources", &recursos), let recursos {
                anotarFuentes(en: recursos)
                return
            }
            var padre: CGPDFDictionaryRef?
            nodo = CGPDFDictionaryGetDictionary(actual, "Parent", &padre) ? padre : nil
            saltos += 1
        }
    }

    private func anotarFuentes(en recursos: CGPDFDictionaryRef) {
        var tipos: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(recursos, "Font", &tipos), let tipos else { return }
        CGPDFDictionaryApplyBlock(tipos, { _, objeto, _ in
            var fuente: CGPDFDictionaryRef?
            if CGPDFObjectGetValue(objeto, .dictionary, &fuente), let fuente {
                self.anotarFuente(fuente)
            }
            return true
        }, nil)
    }

    private func anotarFuente(_ d: CGPDFDictionaryRef) {
        let clave = d
        guard fuentes[clave] == nil else { return }
        let nombre = leerNombre(d, "BaseFont") ?? "(sin nombre)"
        let incrustada: Bool
        if leerNombre(d, "Subtype") == "Type3" {
            incrustada = true  // sus glifos están dibujados dentro del propio PDF
        } else if leerNombre(d, "Subtype") == "Type0" {
            var descendientes: CGPDFArrayRef?
            var hija: CGPDFDictionaryRef?
            if CGPDFDictionaryGetArray(d, "DescendantFonts", &descendientes), let descendientes,
               CGPDFArrayGetDictionary(descendientes, 0, &hija), let hija {
                incrustada = tieneArchivoDeFuente(hija)
            } else {
                incrustada = false
            }
        } else {
            incrustada = tieneArchivoDeFuente(d)
        }
        fuentes[clave] = FuentePDF(nombre: AnalisisTexto.nombreFuente(nombre), incrustada: incrustada)
        ordenFuentes.append(clave)
    }

    private func tieneArchivoDeFuente(_ d: CGPDFDictionaryRef) -> Bool {
        var descriptor: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(d, "FontDescriptor", &descriptor), let descriptor else { return false }
        var flujo: CGPDFStreamRef?
        for clave in ["FontFile", "FontFile2", "FontFile3"] where CGPDFDictionaryGetStream(descriptor, clave, &flujo) {
            return true
        }
        return false
    }

    // MARK: Tabla de operadores

    private static func crearTabla() -> CGPDFOperatorTableRef {
        let tabla = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(tabla, "q") { _, info in
            let r = Unmanaged<Recorrido>.fromOpaque(info!).takeUnretainedValue()
            r.pila.append(r.ctm)
        }
        CGPDFOperatorTableSetCallback(tabla, "Q") { _, info in
            let r = Unmanaged<Recorrido>.fromOpaque(info!).takeUnretainedValue()
            if let anterior = r.pila.popLast() { r.ctm = anterior }
        }
        CGPDFOperatorTableSetCallback(tabla, "cm") { escaner, info in
            let r = Unmanaged<Recorrido>.fromOpaque(info!).takeUnretainedValue()
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() { guard CGPDFScannerPopNumber(escaner, &v[i]) else { return } }
            r.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(r.ctm)
        }
        CGPDFOperatorTableSetCallback(tabla, "Do") { escaner, info in
            let r = Unmanaged<Recorrido>.fromOpaque(info!).takeUnretainedValue()
            var nombre: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(escaner, &nombre), let nombre else { return }
            r.dibujar(nombre: nombre, escaner: escaner)
        }
        return tabla
    }
}

private func leerNombre(_ d: CGPDFDictionaryRef, _ clave: String) -> String? {
    var nombre: UnsafePointer<CChar>?
    guard CGPDFDictionaryGetName(d, clave, &nombre), let nombre else { return nil }
    return String(cString: nombre)
}

// MARK: - Textos para el usuario

/// Lo que se le cuenta al usuario sobre el análisis. Solo hechos que
/// coinciden con lo medido; el tamaño real lo da la prueba de perfiles.
enum AnalisisTexto {
    /// «ABCDEF+Helvetica» → «Helvetica».
    static func nombreFuente(_ nombre: String) -> String {
        let partes = nombre.split(separator: "+", maxSplits: 1)
        if partes.count == 2, partes[0].count == 6, partes[0].allSatisfy(\.isUppercase) { return String(partes[1]) }
        return nombre
    }

    static func observaciones(_ a: AnalisisPDF) -> [String] {
        var lineas: [String] = []
        if a.imagenes.isEmpty {
            lineas.append("No tiene imágenes: casi todo es texto y estructura, así que se ganará poco con cualquier perfil.")
        } else {
            let porcentaje = a.proporcionImagenes.formatted(.percent.precision(.fractionLength(0)))
            let cuantas = a.imagenes.count == 1 ? "1 imagen" : "\(a.imagenes.count) imágenes"
            lineas.append("Las imágenes ocupan el \(porcentaje) del archivo (\(cuantas)).")
            if let maxima = a.pppMaxima {
                let ppp = Int(maxima.rounded())
                // Ghostscript solo remuestrea si supera 1,5 veces la resolución pedida.
                if maxima > 225 {
                    lineas.append("Hay imágenes a \(ppp) ppp: «Pantalla» las bajará a 150.")
                } else {
                    lineas.append("Las imágenes no pasan de \(ppp) ppp: «Pantalla» apenas cambiará su resolución.")
                }
                if maxima > 450 {
                    lineas.append("«Impresión» bajará las que pasen de 450 ppp a 300.")
                } else {
                    lineas.append("«Impresión» no cambiará su resolución.")
                }
            }
            let sinPerdida = a.imagenes.filter { [.flate, .ninguna].contains($0.compresion) && $0.color != .mascara }.count
            if sinPerdida > 0 {
                let sujeto = sinPerdida == 1 ? "1 imagen está guardada" : "\(sinPerdida) imágenes están guardadas"
                lineas.append("\(sujeto) sin pérdida: «Pantalla» e «Impresión» las pasan a JPEG. Suele reducir mucho, pero en escaneos casi blancos el archivo puede incluso crecer.")
            }
            let cmyk = a.imagenes.filter { $0.color == .cmyk }.count
            if cmyk > 0 {
                lineas.append("\(cmyk == 1 ? "1 imagen está" : "\(cmyk) imágenes están") en CMYK: «Pantalla» las pasa a RGB; «Impresión» y «Sin pérdida» las dejan igual.")
            }
        }
        let sinIncrustar = a.fuentesSinIncrustar.map(\.nombre)
        if !sinIncrustar.isEmpty {
            let nombres = sinIncrustar.prefix(4).joined(separator: ", ") + (sinIncrustar.count > 4 ? "…" : "")
            lineas.append("Fuentes sin incrustar (\(nombres)): al comprimir se incrustarán para que se vea igual en cualquier ordenador; el archivo puede crecer un poco.")
        }
        if a.cifrado {
            lineas.append("Tiene restricciones de propietario: el archivo comprimido saldrá sin ellas.")
        }
        return lineas
    }
}
