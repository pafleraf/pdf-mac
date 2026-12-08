import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-sellos-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// PDF de páginas en blanco. `giros` pone /Rotate a cada página; `recorte`
/// recorta todas las páginas por los cuatro lados; `texto` escribe una palabra en la primera.
private func crearPDF(_ nombre: String, en carpeta: URL, paginas: Int = 1, tamano: CGSize = CGSize(width: 595, height: 842),
                      giros: [Int] = [], recorte: CGFloat = 0, texto: String? = nil) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(origin: .zero, size: tamano)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for n in 0..<paginas {
        ctx.beginPDFPage(nil)
        if n == 0, let texto {
            let linea = CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil),
            ]))
            ctx.textPosition = CGPoint(x: 100, y: 400)
            CTLineDraw(linea, ctx)
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    if !giros.isEmpty || recorte > 0 {
        let documento = try #require(PDFDocument(url: url))
        for indice in 0..<documento.pageCount {
            let pagina = try #require(documento.page(at: indice))
            if indice < giros.count { pagina.rotation = giros[indice] }
            if recorte > 0 { pagina.setBounds(CGRect(origin: .zero, size: tamano).insetBy(dx: recorte, dy: recorte), for: .cropBox) }
        }
        #expect(documento.write(to: url))
    }
    return url
}

/// Píxeles RGBA (de arriba abajo) de una imagen.
private struct Pixeles {
    let ancho: Int, alto: Int
    let datos: [UInt8]

    init(_ imagen: CGImage) {
        ancho = imagen.width
        alto = imagen.height
        var d = [UInt8](repeating: 0, count: ancho * alto * 4)
        let espacio = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: &d, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                            space: espacio, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        datos = d
    }

    func gris(_ x: Int, _ y: Int) -> Int {
        let i = (y * ancho + x) * 4
        return (Int(datos[i]) + Int(datos[i + 1]) + Int(datos[i + 2])) / 3
    }

    /// ¿Hay algún píxel oscuro dentro del rectángulo (en puntos a 72 ppp, desde arriba a la izquierda)?
    func hayTinta(x: ClosedRange<Int>, y: ClosedRange<Int>, umbral: Int = 128) -> Bool {
        for yy in y.clamped(to: 0...(alto - 1)) {
            for xx in x.clamped(to: 0...(ancho - 1)) where gris(xx, yy) < umbral { return true }
        }
        return false
    }
}

private func renderizar(_ url: URL, pagina: Int = 0) throws -> Pixeles {
    let documento = try #require(PDFDocument(url: url))
    let p = try #require(documento.page(at: pagina))
    return Pixeles(try Conversiones.renderizar(p, numero: pagina + 1, ppp: 72))
}

@Suite struct PruebasNumeracion {
    @Test func cuentaDesdeYTotal() throws {
        var o = OpcionesNumeracion()
        #expect(try Sellos.etiquetas(total: 3, opciones: o) == [0: "1", 1: "2", 2: "3"])

        o.desdePagina = 2
        o.formato = .paginaDe
        #expect(try Sellos.etiquetas(total: 4, opciones: o) == [1: "Página 1 de 3", 2: "Página 2 de 3", 3: "Página 3 de 3"])

        o = OpcionesNumeracion()
        o.primerNumero = 10
        o.formato = .barra
        #expect(try Sellos.etiquetas(total: 3, opciones: o) == [0: "10 / 12", 1: "11 / 12", 2: "12 / 12"])

        o = OpcionesNumeracion()
        o.desdePagina = 3
        o.primerNumero = 0
        o.formato = .pagina
        #expect(try Sellos.etiquetas(total: 3, opciones: o) == [2: "Página 0"])
    }

    @Test func rechazaOpcionesImposibles() {
        var o = OpcionesNumeracion()
        o.desdePagina = 6
        #expect(throws: ErrorSello.desdeFueraDeRango(6, total: 5)) { try Sellos.etiquetas(total: 5, opciones: o) }
        o.desdePagina = 0
        #expect(throws: ErrorSello.desdeFueraDeRango(0, total: 5)) { try Sellos.etiquetas(total: 5, opciones: o) }
        o = OpcionesNumeracion()
        o.primerNumero = -1
        #expect(throws: ErrorSello.numeroNegativo) { try Sellos.etiquetas(total: 5, opciones: o) }
    }

    /// El número va abajo a la derecha de la página tal como se ve, sea cual sea el giro.
    @Test(arguments: [0, 90, 180, 270])
    func esquinaCorrectaConGiro(_ giro: Int) throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("g.pdf", en: carpeta, giros: [giro])
        let destino = carpeta.appendingPathComponent("n.pdf")
        var o = OpcionesNumeracion()
        o.posicion = .abajoDerecha
        o.tamano = 20
        #expect(try Sellos.numerar(origen, opciones: o, en: destino) == 1)

        let px = try renderizar(destino)
        let w = px.ancho, h = px.alto
        #expect((w > h) == (giro % 180 != 0))
        // Abajo a la derecha (a 1 cm del borde) hay tinta; en las otras esquinas, no.
        #expect(px.hayTinta(x: (w - 60)...(w - 20), y: (h - 60)...(h - 20)), "giro \(giro)")
        #expect(!px.hayTinta(x: 0...80, y: 0...80), "giro \(giro)")
        #expect(!px.hayTinta(x: (w - 80)...(w - 1), y: 0...80), "giro \(giro)")
        #expect(!px.hayTinta(x: 0...80, y: (h - 80)...(h - 1)), "giro \(giro)")
    }

    @Test func respetaElRecorte() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("r.pdf", en: carpeta, recorte: 50)
        let destino = carpeta.appendingPathComponent("n.pdf")
        var o = OpcionesNumeracion()
        o.posicion = .arribaIzquierda
        o.tamano = 20
        try Sellos.numerar(origen, opciones: o, en: destino)
        let px = try renderizar(destino)
        #expect(px.ancho == 495 && px.alto == 742)
        #expect(px.hayTinta(x: 25...60, y: 25...60))
    }

    @Test func vistaPreviaIgualQueLoGuardado() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("v.pdf", en: carpeta, giros: [90])
        let destino = carpeta.appendingPathComponent("n.pdf")
        var o = OpcionesNumeracion()
        o.formato = .paginaDe
        try Sellos.numerar(origen, opciones: o, en: destino)
        let previa = Pixeles(try Sellos.vistaPrevia(origen, pagina: 0, ppp: 72) { try Sellos.prepararNumeros($0, opciones: o) })
        let guardada = try renderizar(destino)
        #expect(previa.ancho == guardada.ancho && previa.alto == guardada.alto)
        let distintos = zip(previa.datos, guardada.datos).filter { abs(Int($0) - Int($1)) > 40 }.count
        #expect(distintos < 50, "\(distintos) bytes distintos")
        #expect(previa.hayTinta(x: 0...previa.ancho, y: (previa.alto - 40)...(previa.alto - 1)))
    }

    /// Un escaneo numerado sigue sin texto, así que el OCR lo reconocerá.
    @Test func noAnadeTexto() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("t.pdf", en: carpeta, paginas: 2, texto: "Hola")
        let destino = carpeta.appendingPathComponent("n.pdf")
        var o = OpcionesNumeracion()
        o.formato = .paginaDe
        try Sellos.numerar(origen, opciones: o, en: destino)
        let documento = try #require(PDFDocument(url: destino))
        let primera = (documento.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(primera == "Hola")
        let segunda = (documento.page(at: 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(segunda.isEmpty)
    }

    @Test func desdeFueraDeRangoNoCreaNada() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("d.pdf", en: carpeta, paginas: 2)
        var o = OpcionesNumeracion()
        o.desdePagina = 3
        #expect(throws: ErrorSello.desdeFueraDeRango(3, total: 2)) {
            try Sellos.numerar(origen, opciones: o, en: carpeta.appendingPathComponent("n.pdf"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["d.pdf"])
    }
}

@Suite struct PruebasMarcaDeAgua {
    @Test func translucidaYEnElCentro() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("m.pdf", en: carpeta, paginas: 2)
        let destino = carpeta.appendingPathComponent("marca.pdf")
        var o = OpcionesMarca()
        o.texto = "BORRADOR"
        o.opacidad = 0.3
        o.disposicion = .horizontal
        try Sellos.marcaDeAgua(origen, opciones: o, en: destino)

        for pagina in 0..<2 {
            let px = try renderizar(destino, pagina: pagina)
            // En la franja central hay gris mezclado con el blanco: ni blanco ni el gris puro (115).
            var minimo = 255
            for x in 0..<px.ancho { minimo = min(minimo, px.gris(x, px.alto / 2)) }
            #expect(minimo < 240 && minimo > 170, "página \(pagina + 1): \(minimo)")
            // Las esquinas siguen en blanco.
            #expect(!px.hayTinta(x: 0...60, y: 0...60, umbral: 250))
        }
        let cabecera = String(decoding: try Data(contentsOf: destino).prefix(8), as: UTF8.self)
        #expect(cabecera == "%PDF-1.3")
    }

    @Test func diagonalEnPaginaGirada() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("g.pdf", en: carpeta, giros: [90])
        let destino = carpeta.appendingPathComponent("marca.pdf")
        var o = OpcionesMarca()
        o.opacidad = 1
        try Sellos.marcaDeAgua(origen, opciones: o, en: destino)
        let px = try renderizar(destino)
        // Diagonal de abajo a la izquierda a arriba a la derecha de lo que se ve:
        // hay tinta cerca de esa diagonal y no en la contraria.
        let w = px.ancho, h = px.alto
        let a = (x: w / 4, y: h * 3 / 4), b = (x: w * 3 / 4, y: h / 4)
        #expect(px.hayTinta(x: (a.x - 20)...(a.x + 20), y: (a.y - 20)...(a.y + 20)))
        #expect(px.hayTinta(x: (b.x - 20)...(b.x + 20), y: (b.y - 20)...(b.y + 20)))
        #expect(!px.hayTinta(x: (w / 4 - 20)...(w / 4 + 20), y: (h / 4 - 20)...(h / 4 + 20)))
        #expect(!px.hayTinta(x: (w * 3 / 4 - 20)...(w * 3 / 4 + 20), y: (h * 3 / 4 - 20)...(h * 3 / 4 + 20)))
    }

    @Test func noAnadeTextoYConservaElQueHay() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("t.pdf", en: carpeta, texto: "Hola")
        let destino = carpeta.appendingPathComponent("marca.pdf")
        try Sellos.marcaDeAgua(origen, opciones: OpcionesMarca(), en: destino)
        let documento = try #require(PDFDocument(url: destino))
        let primera = (documento.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(primera == "Hola")
    }

    @Test func textoVacioNoCreaNada() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("v.pdf", en: carpeta)
        var o = OpcionesMarca()
        o.texto = "   "
        #expect(throws: ErrorSello.textoVacio) {
            try Sellos.marcaDeAgua(origen, opciones: o, en: carpeta.appendingPathComponent("m.pdf"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["v.pdf"])
    }
}
