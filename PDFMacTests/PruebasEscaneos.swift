import Accelerate
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-escaneos-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let a4 = CGRect(x: 0, y: 0, width: 595, height: 842)

private func escribir(_ c: CGContext, _ s: String, _ x: CGFloat, _ y: CGFloat, _ cuerpo: CGFloat = 11, gris: CGFloat = 0.15) {
    let linea = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
        .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, cuerpo, nil),
        .init(kCTForegroundColorAttributeName as String): CGColor(gray: gris, alpha: 1),
    ]))
    c.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(linea, c)
}

/// Lo que lleva un escaneo ficticio.
private struct Escaneo {
    enum Cosa { case texto, textoApretado, tabla, tablaApretada, lapiz, foto, franja, sello, recuadro }
    var cosas: Set<Cosa> = [.texto]
    var angulo = 0.0
    var borde = true
    var sombra = true
    var ppp: CGFloat = 150

    /// En puntos de la hoja, antes de torcerla.
    static let sitioLapiz = CGRect(x: 100, y: 84, width: 130, height: 22)
    static let sitioFoto = CGRect(x: 60, y: 420, width: 320, height: 240)
    static let sitioFranja = CGRect(x: 60, y: 715, width: 470, height: 44)
    static let sitioSello = CGRect(x: 420, y: 480, width: 90, height: 90)
    static let sitioRecuadro = CGRect(x: 60, y: 300, width: 300, height: 60)

    private static let ruido: [Float] = {
        var s: UInt64 = 7
        return (0..<60_000).map { _ in s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(s >> 60) - 8 }
    }()

    func imagen() -> CGImage {
        let w = Int(a4.width * ppp / 72), h = Int(a4.height * ppp / 72), rgb = CGColorSpaceCreateDeviceRGB()
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.scaleBy(x: ppp / 72, y: ppp / 72)
        c.setFillColor(gray: borde ? 0.05 : 0.9, alpha: 1)
        c.fill(a4)
        c.translateBy(x: a4.midX, y: a4.midY)
        c.rotate(by: angulo * .pi / 180)
        c.translateBy(x: -a4.midX, y: -a4.midY)
        let hoja = borde ? a4.insetBy(dx: 9, dy: 9) : a4.insetBy(dx: -200, dy: -200)
        c.saveGState()
        c.clip(to: hoja)
        let papel = CGGradient(colorsSpace: rgb, colors: [CGColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1),
                                                          CGColor(red: sombra ? 0.62 : 0.95, green: sombra ? 0.6 : 0.93, blue: sombra ? 0.56 : 0.88, alpha: 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(papel, start: CGPoint(x: 110, y: 720), end: CGPoint(x: 595, y: 36), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
        if cosas.contains(.texto) {
            for i in 0..<(cosas.contains(.foto) ? 8 : 34) { escribir(c, "La biblioteca imaginaria numero \(i) abre sus puertas todos los lunes de marzo", 60, (cosas.contains(.foto) ? 280 : 690) - CGFloat(i) * 15) }
        }
        if cosas.contains(.textoApretado) {
            for i in 0..<70 { escribir(c, String(repeating: "La biblioteca imaginaria numero \(i) abre sus puertas ", count: 2), 30, 802 - CGFloat(i) * 11, 10) }
        }
        if cosas.contains(.tablaApretada) {
            c.setStrokeColor(gray: 0.3, alpha: 1)
            for i in 0...64 { c.move(to: CGPoint(x: 29, y: 36 + i * 12)); c.addLine(to: CGPoint(x: 566, y: 36 + i * 12)) }
            for i in 0...12 { c.move(to: CGPoint(x: 29 + Double(i) * 44.75, y: 36)); c.addLine(to: CGPoint(x: 29 + Double(i) * 44.75, y: 804)) }
            c.strokePath()
            for i in 0..<64 { for k in 0..<12 { escribir(c, "\(i * 7919 + k * 1047)", 32 + CGFloat(k) * 44.75, 39 + CGFloat(i) * 12, 8) } }
        }
        if cosas.contains(.tabla) {
            c.setStrokeColor(gray: 0.3, alpha: 1)
            for i in 0...16 { c.move(to: CGPoint(x: 70, y: 200 + i * 28)); c.addLine(to: CGPoint(x: 510, y: 200 + i * 28)) }
            for i in 0...4 { c.move(to: CGPoint(x: 70 + i * 110, y: 200)); c.addLine(to: CGPoint(x: 70 + i * 110, y: 648)) }
            c.strokePath()
            for i in 0..<16 { for k in 0..<4 { escribir(c, "\(i * 37 + k)", 80 + CGFloat(k) * 110, 209 + CGFloat(i) * 28) } }
        }
        if cosas.contains(.foto) {
            c.saveGState()
            c.clip(to: Self.sitioFoto)
            let foto = CGGradient(colorsSpace: rgb, colors: [CGColor(red: 0.1, green: 0.2, blue: 0.1, alpha: 1), CGColor(red: 0.55, green: 0.35, blue: 0.2, alpha: 1),
                                                             CGColor(red: 0.5, green: 0.65, blue: 0.85, alpha: 1)] as CFArray, locations: [0, 0.5, 1])!
            c.drawLinearGradient(foto, start: Self.sitioFoto.origin, end: CGPoint(x: Self.sitioFoto.maxX, y: Self.sitioFoto.maxY), options: [])
            c.restoreGState()
        }
        if cosas.contains(.franja) {
            c.setFillColor(gray: 0.12, alpha: 1)
            c.fill(Self.sitioFranja)
            escribir(c, "CABECERA", 75, 728, 20, gris: 0.9)
        }
        if cosas.contains(.sello) { c.setFillColor(red: 0.75, green: 0.15, blue: 0.15, alpha: 1); c.fillEllipse(in: Self.sitioSello) }
        if cosas.contains(.recuadro) { c.setFillColor(red: 0.62, green: 0.78, blue: 0.92, alpha: 1); c.fill(Self.sitioRecuadro) }
        if cosas.contains(.lapiz) {
            c.setStrokeColor(gray: 0.3, alpha: 0.22)
            c.move(to: CGPoint(x: 103, y: 87))
            for i in 1...30 { c.addLine(to: CGPoint(x: 103 + CGFloat(i) * 4, y: 87 + CGFloat(i % 2) * 16)) }
            c.strokePath()
        }
        // El grano del escáner.
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<h {
            let grano = Array(Self.ruido[(y * 7919 % 50_000)..<(y * 7919 % 50_000 + w)])
            for k in 0..<3 {
                var fila = [Float](repeating: 0, count: w)
                vDSP_vfltu8(d + y * w * 4 + k, 4, &fila, 1, vDSP_Length(w))
                fila = vDSP.clip(vDSP.add(fila, grano), to: 0...255)
                vDSP_vfixru8(fila, 1, d + y * w * 4 + k, 4, vDSP_Length(w))
            }
        }
        return c.makeImage()!
    }

    /// El mismo, solo con blanco y negro puros.
    func unBit() -> CGImage {
        let i = imagen(), w = i.width, h = i.height, fila = (w + 7) / 8
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        var b = Data(count: fila * h)
        for y in 0..<h { for x in 0..<w where d[y * w + x] > 110 { b[y * fila + x / 8] |= 0x80 >> UInt8(x % 8) } }
        return CGImage(width: w, height: h, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: fila, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                       provider: CGDataProvider(data: b as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

/// Un PDF con una página por dibujo.
private func crear(_ nombre: String = "escaneo.pdf", en carpeta: URL, papel: CGRect = a4, _ paginas: [(CGContext) -> Void]) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = papel
    let c = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for p in paginas { c.beginPDFPage(nil); p(c); c.endPDFPage() }
    c.closePDF()
    return url
}

private func hoja(_ e: Escaneo) -> (CGContext) -> Void { let i = e.imagen(); return { $0.draw(i, in: a4) } }

private func conImagenes(_ url: URL, girar: Int = 0, preparar: (PDFDocument) -> Void = { _ in }) throws {
    let d = try #require(PDFDocument(url: url))
    if girar != 0 { for i in 0..<d.pageCount { d.page(at: i)?.rotation = girar } }
    preparar(d)
    try #require(d.write(to: url))
}

/// El color medio de un trozo de la página (en puntos, como se ve), de 0 a 255, y lo más oscuro que tiene.
private func color(_ url: URL, _ pagina: Int, _ r: CGRect) throws -> (medio: [Double], minimo: Int) {
    let p = try #require(PDFDocument(url: url)?.page(at: pagina))
    let i = try Conversiones.renderizar(p, numero: 1, ppp: 144), datos = try #require(i.dataProvider?.data as Data?)
    var suma = [0.0, 0.0, 0.0], n = 0.0, minimo = 255
    datos.withUnsafeBytes { (datos: UnsafeRawBufferPointer) in for y in (i.height - Int(r.maxY * 2))..<(i.height - Int(r.minY * 2)) { for x in Int(r.minX * 2)..<Int(r.maxX * 2) {
        let o = y * i.bytesPerRow + x * 4
        for k in 0..<3 { suma[k] += Double(datos[o + k]) }
        minimo = min(minimo, Int(datos[o + 1]))
        n += 1
    } } }
    return (suma.map { $0 / n }, minimo)
}

private func flujos(_ url: URL) async throws -> Objetos { try await Limpieza.objetos(de: url, motor: try #require(MotorQpdf.localizar())) }

@Suite("Mejorar escaneos") struct PruebasEscaneos {
    // MARK: Analizar

    fileprivate static let torcidas: [(Set<Escaneo.Cosa>, Double)] = [
        ([.texto], -6.0), ([.texto], -2.3), ([.texto], 0.0), ([.texto], 0.6), ([.texto], 8.5), ([.tabla], 3.7), ([.tabla], 0.0), ([.texto, .foto], 1.7),
    ]

    @Test(arguments: torcidas)
    fileprivate func encuentraElAngulo(cosas: Set<Escaneo.Cosa>, angulo: Double) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let p = try MejoraEscaneos.analizar(try crear(en: carpeta, [hoja(Escaneo(cosas: cosas, angulo: angulo))])).paginas[0]
        #expect(p.tipo == .escaneo)
        #expect(abs(p.angulo - angulo) < 0.1, "\(p.angulo)")
        #expect(p.conBorde && p.conFondo && !p.vacia)
        #expect(p.conFoto == cosas.contains(.foto))
    }

    @Test func distingueFotosFranjasYPaginasVacias() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let p = try MejoraEscaneos.analizar(try crear(en: carpeta, [
            hoja(Escaneo(cosas: [.texto, .franja, .sello])), hoja(Escaneo(cosas: [], angulo: 1.5)), hoja(Escaneo(cosas: [.lapiz], angulo: 1.5)),
            hoja(Escaneo(cosas: [.texto], borde: false)), hoja(Escaneo(cosas: [.texto, .recuadro])),
        ])).paginas
        #expect(p.map(\.conFoto) == [false, false, false, false, false])
        // La de lápiz también se propone: por eso se enseña y no se marca sola.
        #expect(p.map(\.vacia) == [false, true, true, false, false])
        #expect(p.map(\.conBorde) == [true, true, true, false, true])
        #expect(p[1].angulo == 0)
        #expect(ArreglosEscaneo().quitadas(p).isEmpty)
    }

    /// Una hoja llena de margen a margen apenas deja papel a la vista, pero no es una foto.
    @Test(arguments: [true, false]) func unaHojaApretadaNoEsUnaFoto(tabla: Bool) throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let url = try crear(en: carpeta, [hoja(Escaneo(cosas: [tabla ? .tablaApretada : .textoApretado], angulo: 1, borde: false))])
        let p = try MejoraEscaneos.analizar(url).paginas[0], receta = ArreglosEscaneo().receta(0, p)
        #expect(!p.conFoto && abs(abs(p.angulo) - 1) < 0.15 && receta.angulo != 0 && receta.fondo, "\(p)")
    }

    /// Una foto a toda página, como las de «Imagen a PDF»: no es papel que limpiar, ni su parte oscura un borde.
    @Test(arguments: [false, true]) func unaFotoEnteraNoSeToca(gris: Bool) throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let espacio = gris ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let c = try #require(CGContext(data: nil, width: 900, height: 1270, bitsPerComponent: 8, bytesPerRow: 0, space: espacio,
                                       bitmapInfo: gris ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue))
        // Un cielo, unas colinas y el suelo oscuro hasta el filo.
        let cielo = try #require(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(red: 0.9, green: 0.85, blue: 0.7, alpha: 1), CGColor(red: 0.3, green: 0.5, blue: 0.85, alpha: 1)] as CFArray, locations: [0, 1]))
        c.drawLinearGradient(cielo, start: CGPoint(x: 0, y: 500), end: CGPoint(x: 0, y: 1270), options: [.drawsBeforeStartLocation])
        for i in 0..<9 {
            c.setFillColor(red: 0.45 - Double(i) * 0.05, green: 0.5 - Double(i) * 0.05, blue: 0.3 - Double(i) * 0.03, alpha: 1)
            c.fillEllipse(in: CGRect(x: i * 173 % 900 - 400, y: -300 - i * 60, width: 900, height: 900))
        }
        let foto = try #require(c.makeImage())
        let p = try MejoraEscaneos.analizar(try crear(en: carpeta, [{ $0.draw(foto, in: a4) }])).paginas[0]
        #expect(p.tipo == .escaneo && p.conFoto && !p.conBorde && p.angulo == 0 && !p.vacia, "\(p)")
        #expect(ArreglosEscaneo().receta(0, p).vacia)
    }

    @Test func soloMiraLosEscaneos() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let imagen = Escaneo().imagen()
        let p = try MejoraEscaneos.analizar(try crear(en: carpeta, [
            { escribir($0, "Texto propio", 60, 700) },
            { $0.draw(imagen, in: a4); escribir($0, "Número 7 añadido", 60, 20) },
            { $0.draw(imagen, in: CGRect(x: 100, y: 300, width: 300, height: 400)) },
            { $0.draw(imagen, in: a4); $0.stroke(CGRect(x: 50, y: 50, width: 100, height: 100)) },
            { _ in },
            // Recortada: lo que se esconde no debe salir.
            { $0.clip(to: CGRect(x: 0, y: 30, width: 595, height: 782)); $0.draw(imagen, in: a4) },
        ])).paginas
        #expect(p.allSatisfy { $0 == PaginaEscaneo() }, "\(p)")
    }

    // MARK: Guardar

    private func mejorar(_ url: URL, _ cambio: (inout ArreglosEscaneo) -> Void = { _ in }) async throws -> (URL, MejoraEscaneos.Resultado) {
        let paginas = try MejoraEscaneos.analizar(url).paginas
        var a = ArreglosEscaneo()
        cambio(&a)
        let destino = url.deletingLastPathComponent().appendingPathComponent("s-\(UUID().uuidString).pdf")
        return (destino, try await MejoraEscaneos.guardar(url, en: destino, arreglos: a, paginas: paginas))
    }

    @Test(arguments: [0, 90, 180, 270]) func enderezaYLimpiaSinPerderElLapiz(girada: Int) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let e = Escaneo(cosas: [.texto, .lapiz], angulo: -2.3).imagen()
        // Con la página girada, la imagen va girada al revés: se ve siempre derecha.
        let papel = girada % 180 == 0 ? a4 : CGRect(x: 0, y: 0, width: a4.height, height: a4.width)
        let origen = try crear(en: carpeta, papel: papel, [{ c in
            c.translateBy(x: papel.midX, y: papel.midY)
            c.rotate(by: CGFloat(girada) * .pi / 180)
            c.draw(e, in: CGRect(x: -a4.midX, y: -a4.midY, width: a4.width, height: a4.height))
        }])
        if girada != 0 { try conImagenes(origen, girar: girada) }
        let (destino, r) = try await mejorar(origen)
        #expect(r.cambiadas == 1 && r.quitadas == 0 && r.despues > 0)
        let p = try #require(PDFDocument(url: destino)?.page(at: 0))
        #expect(p.rotation == girada && p.bounds(for: .mediaBox) == papel)
        let nueva = try MejoraEscaneos.analizar(destino).paginas[0]
        #expect(nueva.tipo == .escaneo && nueva.angulo == 0 && !nueva.conBorde && !nueva.conFondo, "\(nueva)")
        for filo in [CGRect(x: 0, y: 0, width: 595, height: 20), CGRect(x: 0, y: 822, width: 595, height: 20), CGRect(x: 0, y: 0, width: 20, height: 842), CGRect(x: 575, y: 0, width: 20, height: 842)] {
            let c = try color(destino, 0, filo)
            #expect(c.medio.allSatisfy { $0 > 250 } && c.minimo > 200, "\(filo): \(c)")
        }
        let lapiz = try color(destino, 0, Escaneo.sitioLapiz)
        #expect(lapiz.minimo < 225 && lapiz.medio[0] > 235)
        #expect(try color(destino, 0, CGRect(x: 300, y: 40, width: 200, height: 30)).medio.allSatisfy { $0 > 252 })
    }

    @Test func conservaFotosFranjasYSellos() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crear(en: carpeta, [hoja(Escaneo(cosas: [.texto, .foto])), hoja(Escaneo(cosas: [.texto, .franja, .sello, .recuadro]))])
        let (destino, _) = try await mejorar(origen)
        func igual(_ i: Int, _ r: CGRect, _ margen: Double) throws {
            let (a, b) = (try color(origen, i, r).medio, try color(destino, i, r).medio)
            #expect(zip(a, b).allSatisfy { abs($0 - $1) < margen }, "\(r): \(a) → \(b)")
        }
        // Con foto no se toca el fondo.
        for x in [80.0, 200, 320] { try igual(0, CGRect(x: x, y: 500, width: 40, height: 40), 4) }
        try igual(1, CGRect(x: 300, y: 725, width: 200, height: 25), 12)
        try igual(1, Escaneo.sitioSello.insetBy(dx: 25, dy: 25), 50)
        // Un recuadro de color no se vuelve blanco.
        let azul = try color(destino, 1, Escaneo.sitioRecuadro.insetBy(dx: 10, dy: 22)).medio
        #expect(azul[2] - azul[0] > 30, "\(azul)")
        // Si se pide, también se limpia la de la foto.
        let (limpia, _) = try await mejorar(origen) { $0[0].conFoto = true }
        #expect(try color(limpia, 0, CGRect(x: 300, y: 40, width: 200, height: 30)).medio.allSatisfy { $0 > 250 })
    }

    @Test func lasDemasPaginasQuedanIdenticas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crear(en: carpeta, [{ escribir($0, "Página con texto propio", 60, 700) }, hoja(Escaneo(angulo: 2)), hoja(Escaneo(angulo: 2))])
        let (destino, r) = try await mejorar(origen) { $0[2].comoEstaba = true }
        #expect(r.cambiadas == 1)
        #expect(PDFDocument(url: destino)?.page(at: 0)?.string?.contains("texto propio") == true)
        let motor = try #require(MotorQpdf.localizar())
        /// Los datos de una página tal como están en el archivo.
        func datos(_ url: URL, _ pagina: Int, _ clave: String) async throws -> String {
            let o = try await flujos(url), d = try #require(o.diccionarioPropio(o.paginas()[pagina]))
            let r: String = clave == "imagen"
                ? try #require(QuitarTexto.heredado("/Resources", de: d, objetos: o).flatMap { o.diccionario($0["/XObject"]) }?.values.first as? String)
                : try #require(d["/Contents"] as? String)
            let n = try #require(Objetos.numero(r)), salida = carpeta.appendingPathComponent("o-\(UUID().uuidString)")
            _ = try await motor.ejecutar(argumentos: ["--json-output", "--json-stream-data=inline", "--decode-level=none", "--json-object=\(n)", url.path, salida.path])
            let raiz = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: salida)) as? [String: Any])
            let tabla = try #require((raiz["qpdf"] as? [Any])?.last as? [String: Any])
            return try #require(((tabla["obj:\(n) 0 R"] as? [String: Any])?["stream"] as? [String: Any])?["data"] as? String)
        }
        #expect(try await datos(origen, 0, "contenido") == datos(destino, 0, "contenido"))
        #expect(try await datos(origen, 2, "imagen") == datos(destino, 2, "imagen"))
        #expect(try await datos(origen, 1, "contenido") != datos(destino, 1, "contenido"))
    }

    @Test func elBlancoYNegroSigueSiendoloSinEngordar() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let i = Escaneo(angulo: 1.2, sombra: false, ppp: 300).unBit()
        let origen = try crear(en: carpeta, [{ $0.draw(i, in: a4) }])
        let p = try MejoraEscaneos.analizar(origen).paginas[0]
        #expect(p.blancoYNegro && p.conBorde && !p.conFondo && abs(p.angulo - 1.2) < 0.1, "\(p)")
        let (destino, r) = try await mejorar(origen)
        let o = try await flujos(destino)
        let imagenes = o.tabla.keys.compactMap(o.diccionarioPropio).filter { $0["/Subtype"] as? String == "/Image" }
        #expect(imagenes.count == 1 && imagenes[0]["/BitsPerComponent"] as? Int == 1 && imagenes[0]["/Width"] as? Int == i.width)
        #expect(r.despues < r.antes * 2, "\(r)")
        #expect(try MejoraEscaneos.analizar(destino).paginas[0].angulo == 0)
        let papel = try color(destino, 0, CGRect(x: 300, y: 40, width: 200, height: 30)), texto = try color(destino, 0, CGRect(x: 60, y: 300, width: 300, height: 300))
        #expect(papel.minimo == 255 && texto.minimo < 40)
    }

    @Test func elGrisSigueSiendoGris() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let i = Escaneo(angulo: 1.2).imagen()
        let c = try #require(CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        let gris = try #require(c.makeImage())
        let (destino, _) = try await mejorar(try crear(en: carpeta, [{ $0.draw(gris, in: a4) }]))
        let o = try await flujos(destino)
        #expect(o.tabla.keys.compactMap(o.diccionarioPropio).first { $0["/Subtype"] as? String == "/Image" }?["/ColorSpace"] as? String == "/DeviceGray")
        #expect(try MejoraEscaneos.analizar(destino).paginas[0].angulo == 0)
    }

    /// El texto reconocido: sin girar se conserva tal cual, y al girar se vuelve a leer en su sitio nuevo.
    @Test(arguments: [0, 2.5]) func elTextoReconocidoSigueEnSuSitio(angulo: Double) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let i = Escaneo(angulo: angulo).imagen()
        let origen = try crear(en: carpeta, [{ c in
            c.draw(i, in: a4)
            c.setTextDrawingMode(.invisible)
            escribir(c, angulo == 0 ? "capa original" : "capa vieja", 60, 690)
        }])
        #expect(try MejoraEscaneos.analizar(origen).paginas[0].tipo == .escaneo)
        let (destino, _) = try await mejorar(origen)
        let d = try #require(PDFDocument(url: destino)), texto = d.string ?? ""
        #expect(try MejoraEscaneos.analizar(destino).paginas[0].tipo == .escaneo)
        #expect(try color(destino, 0, CGRect(x: 300, y: 40, width: 200, height: 30)).medio.allSatisfy { $0 > 250 })
        if angulo == 0 {
            #expect(texto.contains("capa original"))
        } else {
            #expect(!texto.contains("vieja") && texto.contains("biblioteca imaginaria"))
            // La primera línea, donde se ve una vez enderezada.
            let sitio = try #require(d.findString("numero 0 abre", withOptions: .caseInsensitive).first).bounds(for: try #require(d.page(at: 0)))
            #expect(abs(sitio.midY - 693) < 6 && sitio.minX > 130 && sitio.maxX < 330, "\(sitio)")
        }
    }

    @Test func conNotasNoSeEndereza() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crear(en: carpeta, [hoja(Escaneo(angulo: 2))])
        try conImagenes(origen) { d in
            let enlace = PDFAnnotation(bounds: CGRect(x: 60, y: 600, width: 200, height: 20), forType: .link, withProperties: nil)
            enlace.url = URL(string: "https://ejemplo.invalid")
            d.page(at: 0)?.addAnnotation(enlace)
        }
        let p = try MejoraEscaneos.analizar(origen).paginas[0]
        #expect(p.conNotas && p.angulo != 0 && ArreglosEscaneo().receta(0, p) == RecetaEscaneo(angulo: 0, borde: true, fondo: true))
        let (destino, _) = try await mejorar(origen)
        #expect(PDFDocument(url: destino)?.page(at: 0)?.annotations.count == 1)
        #expect(abs(try MejoraEscaneos.analizar(destino).paginas[0].angulo - 2) < 0.1)
    }

    @Test func quitaPaginasYRecolocaLosMarcadores() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let limpia = { (n: Int) in { (c: CGContext) in escribir(c, "Hoja \(n)", 60, 700) } }
        let sinIndice = try crear("base.pdf", en: carpeta, [limpia(1), hoja(Escaneo(cosas: [], borde: false)), limpia(3), hoja(Escaneo(cosas: [], borde: false))])
        let origen = carpeta.appendingPathComponent("indice.pdf")
        try await Marcadores.guardar((0..<4).map { Marcador(titulo: "M\($0 + 1)", destino: .pagina($0, altura: nil)) }, de: sinIndice, en: origen)
        let (destino, r) = try await mejorar(origen) { $0[1].quitar = true; $0[3].quitar = true }
        #expect(r.quitadas == 2 && r.cambiadas == 0)
        #expect(PDFDocument(url: destino)?.string?.split(separator: "\n").map(String.init) == ["Hoja 1", "Hoja 3"])
        #expect(try await Marcadores.leer(destino).marcadores.map(\.pagina) == [0, 1, 1, 1])
    }

    @Test func avisaYNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crear("a.pdf", en: carpeta, [hoja(Escaneo())]), destino = carpeta.appendingPathComponent("s.pdf")
        let p = try MejoraEscaneos.analizar(origen).paginas
        var nada = ArreglosEscaneo(), todas = ArreglosEscaneo()
        nada[0].comoEstaba = true
        todas[0].quitar = true
        await #expect(throws: ErrorEscaneo.nadaQueHacer) { try await MejoraEscaneos.guardar(origen, en: destino, arreglos: nada, paginas: p) }
        await #expect(throws: ErrorEscaneo.sinPaginas) { try await MejoraEscaneos.guardar(origen, en: destino, arreglos: todas, paginas: p) }
        await #expect(throws: ErrorEscaneo.sinQpdf) { try await MejoraEscaneos.guardar(origen, en: destino, arreglos: .init(), paginas: p, motor: nil) }
        await #expect(throws: (any Error).self) { try await MejoraEscaneos.guardar(origen, en: origen, arreglos: .init(), paginas: p) }
        let tarea = Task { try await MejoraEscaneos.guardar(origen, en: destino, arreglos: .init(), paginas: p) }
        tarea.cancel()
        await #expect(throws: (any Error).self) { try await tarea.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["a.pdf"])
    }

    @Test func lasRecetasSiguenLoElegido() {
        let p = PaginaEscaneo(tipo: .escaneo, angulo: 2, conBorde: true, conFondo: true, conFoto: true)
        var a = ArreglosEscaneo()
        #expect(a.receta(0, p) == RecetaEscaneo(angulo: 2, borde: true, fondo: false))
        a[0].conFoto = true
        a[0].angulo = -1
        #expect(a.receta(0, p) == RecetaEscaneo(angulo: -1, borde: true, fondo: true))
        (a.enderezar, a.borde) = (false, false)
        #expect(a.receta(0, p) == RecetaEscaneo(fondo: true))
        a[0].comoEstaba = true
        #expect(a.receta(0, p).vacia && a.receta(0, PaginaEscaneo()).vacia)
        // Volver a lo de partida no cuenta como cambio.
        (a.enderezar, a.borde) = (true, true)
        a[0] = .init()
        #expect(a == ArreglosEscaneo())
    }
}
