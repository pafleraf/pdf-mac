import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Errores de «Mejorar escaneos», con el texto que ve el usuario.
enum ErrorEscaneo: LocalizedError, Equatable {
    case sinQpdf
    case nadaQueHacer
    case sinPaginas
    case noSeLee(pagina: Int)
    case noCoincide(pagina: Int)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Falta qpdf, el programa que guarda la copia. Instálalo desde la Terminal con: brew install qpdf"
        case .nadaQueHacer: "Con estos ajustes no cambia ninguna página."
        case .sinPaginas: "Has marcado todas las páginas para quitarlas. Deja al menos una."
        case let .noSeLee(pagina): "No se ha podido leer la imagen de la página \(pagina)."
        case let .noCoincide(pagina): "Al comprobar la copia, la página \(pagina) no se ve como debería. No se ha guardado."
        }
    }
}

/// Lo que se ha encontrado en una página.
struct PaginaEscaneo: Equatable, Sendable {
    enum Tipo: Equatable, Sendable {
        case escaneo
        /// Tiene texto o dibujos propios: no se toca.
        case propia
    }

    var tipo = Tipo.propia
    /// Grados que está torcida, o 0.
    var angulo = 0.0
    var conBorde = false
    /// El papel no es blanco.
    var conFondo = false
    var conFoto = false
    var vacia = false
    /// Solo blanco y negro puros, sin grises.
    var blancoYNegro = false
    /// Lleva enlaces, notas o campos, que no se moverían al girar la imagen.
    var conNotas = false
}

/// Lo que se ha elegido hacer: lo general y lo propio de cada página (desde 0).
struct ArreglosEscaneo: Equatable, Sendable {
    struct Propio: Equatable, Sendable {
        var comoEstaba = false
        /// El ángulo corregido a mano.
        var angulo: Double?
        /// Limpiar el fondo aunque lleve una foto.
        var conFoto = false
        var quitar = false
    }

    var enderezar = true
    var borde = true
    var fondo = true
    private var propios: [Int: Propio] = [:]

    subscript(pagina: Int) -> Propio {
        get { propios[pagina] ?? Propio() }
        set { propios[pagina] = newValue == Propio() ? nil : newValue }
    }

    func receta(_ i: Int, _ p: PaginaEscaneo) -> RecetaEscaneo {
        let propio = self[i]
        guard p.tipo == .escaneo, !propio.comoEstaba else { return RecetaEscaneo() }
        return RecetaEscaneo(angulo: enderezar && !p.conNotas ? propio.angulo ?? p.angulo : 0,
                             borde: borde && p.conBorde,
                             fondo: fondo && p.conFondo && (!p.conFoto || propio.conFoto))
    }

    func quitadas(_ paginas: [PaginaEscaneo]) -> [Int] { paginas.indices.filter { self[$0].quitar } }
    func cambiadas(_ paginas: [PaginaEscaneo]) -> [Int] {
        paginas.indices.filter { !self[$0].quitar && !receta($0, paginas[$0]).vacia }
    }
}

/// Endereza los escaneos, quita el borde negro y blanquea el papel.
///
/// Solo cambian las páginas que son una imagen entera, y de ellas solo la
/// imagen: el resto del PDF se deja como está. La hoja conserva su tamaño.
enum MejoraEscaneos {
    struct Documento: Sendable {
        var paginas: [PaginaEscaneo]
        var firmado: Bool
    }

    struct Resultado: Equatable, Sendable {
        var cambiadas: Int
        var quitadas: Int
        var antes: Int
        var despues: Int
    }

    // MARK: La imagen de la página

    /// Dónde está el escaneo y con cuántos puntos.
    private struct Sitio {
        /// En puntos de la página tal como se ve.
        var marco: CGRect
        /// De la página a como se ve.
        var aVista: CGAffineTransform
        var ancho: Int, alto: Int
        var blancoYNegro: Bool
        var capa: Bool
        /// La matriz de la imagen, si solo hay una.
        var matriz: CGAffineTransform?

        /// Lleva el cuadrado unidad al marco, en coordenadas de la página.
        var colocada: CGAffineTransform {
            CGAffineTransform(a: marco.width, b: 0, c: 0, d: marco.height, tx: marco.minX, ty: marco.minY).concatenating(aVista.inverted())
        }
        var mm: CGSize { CGSize(width: marco.width / 72 * 25.4, height: marco.height / 72 * 25.4) }
    }

    /// `nil` si la página no es un escaneo.
    private static func sitio(_ pagina: PDFPage) -> Sitio? {
        guard let hoja = pagina.pageRef else { return nil }
        let lector = LectorDibujos(hoja)
        guard !lector.textoVisible, lector.trazos.isEmpty, !lector.imagenes.isEmpty else { return nil }
        let m = pagina.transform(for: .cropBox), vista = pagina.bounds(for: .cropBox).applying(m).standardized
        let aVista = m.concatenating(CGAffineTransform(translationX: -vista.minX, y: -vista.minY))

        var marco = CGRect.null, porPuntoX = 0.0, porPuntoY = 0.0, unica: (Int, Int)?
        for i in lector.imagenes {
            let t = i.matriz.concatenating(aVista)
            let derecha = abs(t.b) < 0.01 * abs(t.a) && abs(t.c) < 0.01 * abs(t.d)
            let tumbada = abs(t.a) < 0.01 * abs(t.b) && abs(t.d) < 0.01 * abs(t.c)
            guard derecha || tumbada, let (w, h) = ExtractorImagenes.tamano(i.flujo) else { return nil }
            let caja = CGRect(x: 0, y: 0, width: 1, height: 1).applying(t)
            guard caja.width > 0, caja.height > 0 else { return nil }
            unica = derecha ? (w, h) : (h, w)
            porPuntoX = max(porPuntoX, Double(unica!.0) / caja.width)
            porPuntoY = max(porPuntoY, Double(unica!.1) / caja.height)
            marco = marco.union(caja)
            // Recortada: lo que se esconde no debe salir a la luz.
            let visible = i.visible.applying(aVista), hoja = CGRect(origin: .zero, size: vista.size)
            guard caja.intersection(hoja).width - visible.intersection(hoja).width < 2,
                  caja.intersection(hoja).height - visible.intersection(hoja).height < 2 else { return nil }
        }
        let dentro = marco.intersection(CGRect(origin: .zero, size: vista.size))
        guard dentro.width * dentro.height > 0.85 * vista.width * vista.height else { return nil }

        var ancho = Int((marco.width * porPuntoX).rounded()), alto = Int((marco.height * porPuntoY).rounded())
        let sola = lector.imagenes.count == 1
        if sola, let unica { (ancho, alto) = unica }
        guard ancho >= 100, alto >= 100, ancho * alto <= Conversiones.maximoPixeles else { return nil }
        return Sitio(marco: marco, aVista: aVista, ancho: ancho, alto: alto,
                     blancoYNegro: sola && esBlancoYNegro(lector.imagenes[0].flujo), capa: lector.textoInvisible,
                     matriz: sola ? lector.imagenes[0].matriz : nil)
    }

    private static func esBlancoYNegro(_ flujo: CGPDFStreamRef) -> Bool {
        guard let d = CGPDFStreamGetDictionary(flujo) else { return false }
        var bits: CGPDFInteger = 0, mascara: CGPDFBoolean = 0, lista: CGPDFArrayRef?
        if CGPDFDictionaryGetBoolean(d, "ImageMask", &mascara), mascara != 0 { return true }
        guard CGPDFDictionaryGetInteger(d, "BitsPerComponent", &bits), bits == 1 else { return false }
        // Con paleta podrían ser otros dos colores.
        var tipo: UnsafePointer<CChar>?
        return !(CGPDFDictionaryGetArray(d, "ColorSpace", &lista) && lista.map { CGPDFArrayGetName($0, 0, &tipo) && ["Indexed", "I"].contains(String(cString: tipo!)) } == true)
    }

    /// El escaneo tal como se ve, a `ancho` × `alto`.
    private static func lienzo(_ pagina: PDFPage, _ s: Sitio, ancho: Int, alto: Int) -> LienzoEscaneo? {
        guard let hoja = pagina.pageRef, let l = LienzoEscaneo(ancho: ancho, alto: alto) else { return nil }
        l.ctx.saveGState()
        l.ctx.interpolationQuality = ancho == s.ancho && alto == s.alto ? .none : .high
        l.ctx.scaleBy(x: CGFloat(ancho) / s.marco.width, y: CGFloat(alto) / s.marco.height)
        l.ctx.translateBy(x: -s.marco.minX, y: -s.marco.minY)
        l.ctx.concatenate(s.aVista)
        l.ctx.drawPDFPage(hoja)
        l.ctx.restoreGState()
        return l
    }

    private static func reducido(_ pagina: PDFPage, _ s: Sitio, ppp: CGFloat) -> LienzoEscaneo? {
        let f = min(1, ppp / 72 * s.marco.width / CGFloat(s.ancho))
        return lienzo(pagina, s, ancho: max(1, Int(CGFloat(s.ancho) * f)), alto: max(1, Int(CGFloat(s.alto) * f)))
    }

    private static func aplicar(_ receta: RecetaEscaneo, a l: LienzoEscaneo, _ s: Sitio) -> LienzoEscaneo? {
        if receta.borde || receta.fondo {
            guard let papel = PapelEscaneo(l, mm: s.mm) else { return nil }
            papel.limpiar(l, fondo: receta.fondo && !s.blancoYNegro, borde: receta.borde)
        }
        return receta.angulo == 0 ? l : l.enderezado(receta.angulo)
    }

    // MARK: Analizar

    static func analizar(_ url: URL, progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) throws -> Documento {
        let documento = try OperacionesPDF.abrir(url)
        var paginas: [PaginaEscaneo] = []
        for i in 0..<documento.pageCount {
            try Task.checkCancellation()
            paginas.append(autoreleasepool { documento.page(at: i).map(analizar) ?? PaginaEscaneo() })
            progreso(i + 1, documento.pageCount)
        }
        return Documento(paginas: paginas, firmado: try TamanoPagina.leer(url).firmado)
    }

    private static func analizar(_ pagina: PDFPage) -> PaginaEscaneo {
        guard let s = sitio(pagina), let l = reducido(pagina, s, ppp: 150), let papel = PapelEscaneo(l, mm: s.mm) else { return PaginaEscaneo() }
        let medida = papel.medir(l), conNotas = !pagina.annotations.isEmpty
        return PaginaEscaneo(tipo: .escaneo, angulo: medida.angulo, conBorde: papel.conBorde,
                             conFondo: !s.blancoYNegro && papel.luz < 253, conFoto: papel.conFoto,
                             vacia: medida.tinta < 0.003 && !papel.conFoto && !conNotas, blancoYNegro: s.blancoYNegro, conNotas: conNotas)
    }

    // MARK: Vista previa

    /// La página entera, como está o como quedaría.
    static func vistaPrevia(_ url: URL, pagina i: Int, receta: RecetaEscaneo, ppp: Int = 110) throws -> CGImage {
        let documento = try OperacionesPDF.abrir(url)
        guard let pagina = documento.page(at: i) else { throw ErrorPDF.paginaFueraDeRango(i + 1, total: documento.pageCount) }
        guard !receta.vacia, let s = sitio(pagina) else { return try Conversiones.renderizar(pagina, numero: i + 1, ppp: ppp) }
        guard let nueva = reducido(pagina, s, ppp: CGFloat(ppp)).flatMap({ aplicar(receta, a: $0, s) })?.imagen else { throw ErrorEscaneo.noSeLee(pagina: i + 1) }
        return try Conversiones.renderizar(pagina, numero: i + 1, ppp: ppp) { ctx in
            ctx.draw(nueva, in: s.marco)
            ctx.concatenate(s.aVista)
            for nota in pagina.annotations { nota.draw(with: .mediaBox, in: ctx) }
        }
    }

    // MARK: Guardar

    /// Guarda en `destino` la copia arreglada. Las páginas que llevaban texto
    /// reconocido y se giran se reconocen de nuevo.
    static func guardar(_ origen: URL, en destino: URL, arreglos: ArreglosEscaneo, paginas: [PaginaEscaneo],
                        motor: MotorQpdf? = MotorQpdf.localizar(),
                        progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) async throws -> Resultado {
        guard let motor else { throw ErrorEscaneo.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try OperacionesPDF.abrir(origen)
        guard documento.pageCount == paginas.count else { throw ErrorPDF.verificacionFallida(esperadas: paginas.count, obtenidas: documento.pageCount) }
        let quitadas = Set(arreglos.quitadas(paginas)), cambiadas = arreglos.cambiadas(paginas)
        guard !quitadas.isEmpty || !cambiadas.isEmpty else { throw ErrorEscaneo.nadaQueHacer }
        guard quitadas.count < paginas.count else { throw ErrorEscaneo.sinPaginas }

        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("escaneos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: carpeta) }

        let objetos = try await Limpieza.objetos(de: origen, motor: motor), claves = objetos.paginas()
        guard claves.count == paginas.count else { throw ErrorPDF.verificacionFallida(esperadas: paginas.count, obtenidas: claves.count) }
        var parche = Parche(objetos: objetos, carpeta: carpeta)
        for (hechas, i) in cambiadas.enumerated() {
            try Task.checkCancellation()
            guard let pagina = documento.page(at: i), let s = sitio(pagina) else { throw ErrorEscaneo.noSeLee(pagina: i + 1) }
            let receta = arreglos.receta(i, paginas[i])
            let (imagen, codificada) = try autoreleasepool {
                guard let l = lienzo(pagina, s, ancho: s.ancho, alto: s.alto) else { throw ErrorEscaneo.noSeLee(pagina: i + 1) }
                let sinColor = s.blancoYNegro || esGris(l)
                guard let hecho = aplicar(receta, a: l, s), let imagen = hecho.imagen,
                      let datos = s.blancoYNegro ? Codificada.blancoYNegro(hecho) : Codificada.enTonos(imagen, gris: sinColor)
                else { throw ErrorEscaneo.noSeLee(pagina: i + 1) }
                return (imagen, datos)
            }
            // Sin girar, el texto reconocido sigue en su sitio y basta con cambiar la imagen.
            if s.capa, receta.angulo == 0, let matriz = s.matriz, parche.cambiarImagen(claves[i], codificada, de: matriz, a: s.colocada) {
                progreso(hechas + 1, cambiadas.count)
                continue
            }
            let lineas = s.capa ? try await Reconocedor.reconocer(imagen, pantalla: s.marco.size) : []
            parche.escribir(claves[i], codificada, en: s.colocada, texto: TextoInvisible.ordenes(lineas, marco: s.marco, aPagina: s.aVista.inverted()))
            progreso(hechas + 1, cambiadas.count)
        }
        try Task.checkCancellation()

        let hecho = carpeta.appendingPathComponent("hecho.pdf")
        try await escribir(parche, quitadas: quitadas, de: origen, en: hecho, carpeta: carpeta, motor: motor)
        try comprobar(hecho, documento, arreglos: arreglos, paginas: paginas, cambiadas: cambiadas, quitadas: quitadas)
        try Task.checkCancellation()
        // Se copia al lado y se cambia de golpe: un fallo a medias no deja nada a la vista.
        let temporal = destino.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }
        do {
            try FileManager.default.copyItem(at: hecho, to: temporal)
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        func peso(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return Resultado(cambiadas: cambiadas.count, quitadas: quitadas.count, antes: peso(origen), despues: peso(destino))
    }

    private static func escribir(_ parche: Parche, quitadas: Set<Int>, de origen: URL, en destino: URL, carpeta: URL, motor: MotorQpdf) async throws {
        var argumentos = [origen.path]
        if !parche.cambios.isEmpty {
            let json = carpeta.appendingPathComponent("cambios.json")
            try JSONSerialization.data(withJSONObject: ["qpdf": [parche.objetos.cabecera, parche.cambios]], options: .withoutEscapingSlashes).write(to: json)
            argumentos.append("--update-from-json=\(json.path)")
        }
        func ejecutar(_ argumentos: [String], _ salida: URL) async throws {
            let (codigo, texto) = try await motor.ejecutar(argumentos: argumentos + [salida.path])
            guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: salida.path) else { throw ErrorLimpieza.qpdfFallo(Limpieza.ultimaLinea(texto)) }
        }
        guard !quitadas.isEmpty else { return try await ejecutar(argumentos, destino) }

        var base = origen
        if !parche.cambios.isEmpty {
            base = carpeta.appendingPathComponent("cambiado.pdf")
            try await ejecutar(argumentos, base)
        }
        let quedan = parche.objetos.paginas().indices.filter { !quitadas.contains($0) }
        let menos = carpeta.appendingPathComponent("menos.pdf")
        try await ejecutar([base.path, "--pages", ".", quedan.map { "\($0 + 1)" }.joined(separator: ","), "--"], menos)

        // Un marcador que llevaba a una página quitada pasa a la siguiente que queda.
        let antes = try await Marcadores.leer(origen, motor: motor).marcadores
        guard antes.contains(where: { $0.pagina.map(quitadas.contains) == true }) else {
            try FileManager.default.moveItem(at: menos, to: destino)
            return
        }
        var ahora = try await Marcadores.leer(menos, motor: motor).marcadores
        guard ahora.count == antes.count else { throw ErrorMarcadores.noCoincide("el número de marcadores") }
        for (k, m) in antes.enumerated() {
            guard let p = m.pagina, quitadas.contains(p) else { continue }
            ahora[k].destino = .pagina(quedan.firstIndex { $0 > p } ?? quedan.count - 1, altura: nil)
        }
        try await Marcadores.guardar(ahora, de: menos, en: destino, motor: motor)
    }

    /// Cada página cambiada tiene que verse como en la app, y las demás igual que antes.
    private static func comprobar(_ url: URL, _ original: PDFDocument, arreglos: ArreglosEscaneo, paginas: [PaginaEscaneo],
                                  cambiadas: [Int], quitadas: Set<Int>) throws {
        let quedan = paginas.indices.filter { !quitadas.contains($0) }, cambiadas = Set(cambiadas)
        guard let hecho = PDFDocument(url: url), hecho.pageCount == quedan.count else {
            throw ErrorPDF.verificacionFallida(esperadas: quedan.count, obtenidas: PDFDocument(url: url)?.pageCount ?? 0)
        }
        for (k, i) in quedan.enumerated() {
            guard let a = original.page(at: i), let b = hecho.page(at: k), a.rotation == b.rotation,
                  a.bounds(for: .cropBox) == b.bounds(for: .cropBox), a.annotations.count == b.annotations.count
            else { throw ErrorEscaneo.noCoincide(pagina: i + 1) }
            guard cambiadas.contains(i) else {
                if a.string != b.string { throw ErrorEscaneo.noCoincide(pagina: i + 1) }
                continue
            }
            let bien = autoreleasepool { () -> Bool in
                guard let s = sitio(a), let t = sitio(b), t.ancho == s.ancho, t.alto == s.alto,
                      let esperado = reducido(a, s, ppp: 50).flatMap({ aplicar(arreglos.receta(i, paginas[i]), a: $0, s) })?.colores(60, 80),
                      let guardado = reducido(b, t, ppp: 50)?.colores(60, 80) else { return false }
                return (0..<3).allSatisfy { c in zip(esperado[c], guardado[c]).map { abs($0 - $1) }.reduce(0, +) / 4800 < 8 }
            }
            guard bien else { throw ErrorEscaneo.noCoincide(pagina: i + 1) }
        }
    }

    private static func esGris(_ l: LienzoEscaneo) -> Bool {
        var conColor = 0, vistos = 0
        for y in stride(from: 0, to: l.alto, by: 3) {
            let f = l.datos + y * l.porFila
            for x in stride(from: 0, to: l.ancho, by: 3) {
                let p = f + x * 4
                vistos += 1
                if max(p[0], p[1], p[2]) - min(p[0], p[1], p[2]) > 16 { conColor += 1 }
            }
        }
        return conColor * 20_000 < vistos
    }
}

// MARK: - Escribir en el PDF

/// Una imagen lista para meterla en el PDF.
private struct Codificada {
    var datos: Data
    var diccionario: [String: Any]

    static let calidad = 0.8

    static func enTonos(_ imagen: CGImage, gris: Bool) -> Codificada? {
        var imagen = imagen
        if gris {
            guard let ctx = CGContext(data: nil, width: imagen.width, height: imagen.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height))
            guard let sinColor = ctx.makeImage() else { return nil }
            imagen = sinColor
        }
        // Un escaneo gris casi blanco puede ocupar menos sin pérdida que en JPEG.
        var sinPerdida: Data?
        if gris, let crudo = imagen.dataProvider?.data as Data? {
            let filas = imagen.bytesPerRow == imagen.width ? crudo.prefix(imagen.width * imagen.height)
                : (0..<imagen.height).reduce(into: Data(capacity: imagen.width * imagen.height)) { $0 += crudo[($1 * imagen.bytesPerRow)..<($1 * imagen.bytesPerRow + imagen.width)] }
            sinPerdida = filas
        }
        let datos = NSMutableData()
        guard let salida = CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(salida, imagen, [kCGImageDestinationLossyCompressionQuality: calidad] as CFDictionary)
        guard CGImageDestinationFinalize(salida) else { return nil }
        if let sinPerdida, let comprimida = try? (sinPerdida as NSData).compressed(using: .zlib), comprimida.length < datos.length {
            // qpdf la comprime al guardar.
            return Codificada(datos: sinPerdida, diccionario: base(imagen.width, imagen.height, bits: 8, "/DeviceGray", filtro: nil))
        }
        return Codificada(datos: datos as Data, diccionario: base(imagen.width, imagen.height, bits: 8, gris ? "/DeviceGray" : "/DeviceRGB", filtro: "/DCTDecode"))
    }

    private static func base(_ ancho: Int, _ alto: Int, bits: Int, _ espacio: String, filtro: String?) -> [String: Any] {
        var d: [String: Any] = ["/Type": "/XObject", "/Subtype": "/Image", "/Width": ancho, "/Height": alto, "/BitsPerComponent": bits, "/ColorSpace": espacio]
        if let filtro { d["/Filter"] = filtro }
        return d
    }

    /// A un bit por punto, con la compresión que menos ocupe: la de los faxes o la de siempre.
    static func blancoYNegro(_ l: LienzoEscaneo) -> Codificada? {
        let porFila = (l.ancho + 7) / 8
        var bits = Data(count: porFila * l.alto)
        bits.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) in
            for y in 0..<l.alto {
                let f = l.datos + y * l.porFila
                for x in 0..<l.ancho where f[x * 4 + 1] >= 128 { b[y * porFila + x / 8] |= 0x80 >> UInt8(x % 8) }
            }
        }
        let normal = Codificada(datos: bits, diccionario: base(l.ancho, l.alto, bits: 1, "/DeviceGray", filtro: nil))
        guard let (fax, negroEsUno) = fax(bits, l.ancho, l.alto), let comprimido = try? (bits as NSData).compressed(using: .zlib), fax.count < comprimido.length else { return normal }
        var d = base(l.ancho, l.alto, bits: 1, "/DeviceGray", filtro: "/CCITTFaxDecode")
        d["/DecodeParms"] = ["/K": -1, "/Columns": l.ancho, "/Rows": l.alto, "/BlackIs1": negroEsUno]
        return Codificada(datos: fax, diccionario: d)
    }

    /// La compresión de los faxes (CCITT G4), sacada de un TIFF de una sola tira.
    private static func fax(_ bits: Data, _ ancho: Int, _ alto: Int) -> (Data, negroEsUno: Bool)? {
        let salida = NSMutableData()
        guard let proveedor = CGDataProvider(data: bits as CFData),
              let imagen = CGImage(width: ancho, height: alto, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: (ancho + 7) / 8,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: proveedor, decode: nil,
                                   shouldInterpolate: false, intent: .defaultIntent),
              let tiff = CGImageDestinationCreateWithData(salida, UTType.tiff.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(tiff, imagen, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 4]] as CFDictionary)
        guard CGImageDestinationFinalize(tiff) else { return nil }
        let t = [UInt8](salida as Data), menor = t.first == 0x49
        func numero(_ sitio: Int, _ bytes: Int) -> Int? {
            guard sitio >= 0, sitio + bytes <= t.count else { return nil }
            return (0..<bytes).reduce(0) { $0 | Int(t[sitio + $1]) << (8 * (menor ? $1 : bytes - 1 - $1)) }
        }
        guard let indice = numero(4, 4), let cuantas = numero(indice, 2) else { return nil }
        var e: [Int: (valor: Int, veces: Int)] = [:]
        for k in 0..<cuantas {
            let o = indice + 2 + k * 12
            guard let clave = numero(o, 2), let tipo = numero(o + 2, 2), let veces = numero(o + 4, 4), let valor = numero(o + 8, tipo == 3 ? 2 : 4) else { return nil }
            e[clave] = (valor, veces)
        }
        // Una sola tira, en G4, con el primer bit a la izquierda. En el TIFF, la etiqueta 262
        // dice si el cero es negro (1) o blanco (0); en los faxes siempre es blanco.
        guard e[259]?.valor == 4, e[266]?.valor ?? 1 == 1, let cero = e[262]?.valor, cero == 0 || cero == 1, let desde = e[273], desde.veces == 1, let largo = e[279]?.valor,
              desde.valor + largo <= t.count else { return nil }
        return (Data(t[desde.valor..<desde.valor + largo]), cero == 1)
    }
}

/// Los objetos que cambian, para `--update-from-json`. Los datos van en archivos
/// aparte: dentro del JSON, un documento largo no cabría en memoria.
private struct Parche {
    let objetos: Objetos
    let carpeta: URL
    private(set) var cambios: [String: Any] = [:]
    private var ultimo: Int

    init(objetos: Objetos, carpeta: URL) {
        self.objetos = objetos
        self.carpeta = carpeta
        ultimo = objetos.tabla.keys.compactMap { $0.hasPrefix("obj:") ? Objetos.numero(String($0.dropFirst(4))) : nil }.max() ?? 0
    }

    private mutating func nuevo(_ d: [String: Any], _ datos: Data) -> String? {
        ultimo += 1
        let archivo = carpeta.appendingPathComponent("\(ultimo).bin")
        guard (try? datos.write(to: archivo)) != nil else { return nil }
        cambios["obj:\(ultimo) 0 R"] = ["stream": ["dict": d, "datafile": archivo.path]]
        return "\(ultimo) 0 R"
    }

    private static func orden(_ m: CGAffineTransform) -> String {
        [m.a, m.b, m.c, m.d, m.tx, m.ty].map { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), $0) }.joined(separator: " ") + " cm"
    }

    /// La página pasa a ser solo la imagen y el texto invisible.
    mutating func escribir(_ clave: String, _ imagen: Codificada, en m: CGAffineTransform, texto: Data) {
        guard var pagina = objetos.diccionarioPropio(clave), let i = nuevo(imagen.diccionario, imagen.datos),
              let contenido = nuevo([:], Data("q \(Self.orden(m)) /Escaneo Do Q\n".utf8) + texto) else { return }
        var recursos: [String: Any] = ["/XObject": ["/Escaneo": i]]
        if !texto.isEmpty { recursos["/Font"] = ["/Invisible": ["/Type": "/Font", "/Subtype": "/Type1", "/BaseFont": "/Helvetica", "/Encoding": "/WinAnsiEncoding"]] }
        pagina["/Contents"] = contenido
        pagina["/Resources"] = recursos
        cambios[clave] = ["value": pagina]
    }

    /// Cambia la imagen sin tocar lo demás. Solo si la página usa una y está a la vista en sus recursos.
    mutating func cambiarImagen(_ clave: String, _ imagen: Codificada, de antes: CGAffineTransform, a ahora: CGAffineTransform) -> Bool {
        guard var pagina = objetos.diccionarioPropio(clave), var recursos = QuitarTexto.heredado("/Resources", de: pagina, objetos: objetos),
              var grupos = objetos.diccionario(recursos["/XObject"]), grupos.count == 1, let nombre = grupos.keys.first,
              objetos.diccionario(grupos[nombre])?["/Subtype"] as? String == "/Image", abs(antes.a * antes.d - antes.b * antes.c) > 0,
              let i = nuevo(imagen.diccionario, imagen.datos),
              // En el sitio de la imagen va un grupo que la coloca como se ha procesado: derecha.
              let grupo = nuevo(["/Type": "/XObject", "/Subtype": "/Form", "/BBox": [-1, -1, 2, 2], "/Resources": ["/XObject": ["/Escaneo": i]]],
                                Data("q \(Self.orden(ahora.concatenating(antes.inverted()))) /Escaneo Do Q\n".utf8)) else { return false }
        grupos[nombre] = grupo
        recursos["/XObject"] = grupos
        pagina["/Resources"] = recursos
        cambios[clave] = ["value": pagina]
        return true
    }
}

/// El texto reconocido, escrito con una fuente que tiene cualquier lector.
private enum TextoInvisible {
    static func ordenes(_ lineas: [LineaOCR], marco: CGRect, aPagina: CGAffineTransform) -> Data {
        var salida = ""
        func n(_ v: CGFloat) -> String { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), v) }
        for l in lineas where l.ancho > 0 && l.alto > 0 {
            guard let letras = l.texto.data(using: .windowsCP1252, allowLossyConversion: true), !letras.isEmpty else { continue }
            let cuerpo = l.alto * 0.8, fuente = CTFontCreateWithName("Helvetica" as CFString, cuerpo, nil)
            let natural = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(
                string: l.texto, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): fuente])), nil, nil, nil)
            guard natural > 0 else { continue }
            let m = CGAffineTransform(translationX: 0, y: CTFontGetDescent(fuente))
                .concatenating(CGAffineTransform(rotationAngle: l.angulo))
                .concatenating(CGAffineTransform(translationX: marco.minX + l.origen.x, y: marco.minY + l.origen.y))
                .concatenating(aPagina)
            salida += "BT 3 Tr /Invisible \(n(cuerpo)) Tf \(n(l.ancho / natural * 100)) Tz "
            salida += [m.a, m.b, m.c, m.d, m.tx, m.ty].map(n).joined(separator: " ") + " Tm <"
            salida += letras.map { String(format: "%02X", $0) }.joined() + "> Tj ET\n"
        }
        return salida.isEmpty ? Data() : Data("q\n\(salida)Q\n".utf8)
    }
}
