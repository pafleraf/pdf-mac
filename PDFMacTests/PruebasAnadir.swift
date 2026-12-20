import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasAnadir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Un A4 con «Impreso de prueba» arriba y, si se pide, «Secreto» en (72, 400)
/// visto desde arriba. `giro` gira la primera página.
private func impreso(en carpeta: URL, paginas: Int = 1, giro: Int = 0, secreto: Bool = false) throws -> URL {
    let url = carpeta.appendingPathComponent("impreso.pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
    for n in 1...paginas {
        ctx.beginPDFPage(nil)
        var lineas = [("Impreso de prueba \(n)", CGFloat(790))]
        if secreto { lineas.append(("Secreto", 842 - 400 - 14)) }
        for (texto, y) in lineas {
            ctx.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [.font: fuente])), ctx)
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    if giro != 0 {
        let documento = try #require(PDFDocument(url: url))
        documento.page(at: 0)?.rotation = giro
        #expect(documento.write(to: url))
    }
    return url
}

/// El sitio donde está `texto` en la página tal como se ve, con la y hacia abajo.
private func dondeEsta(_ texto: String, en url: URL, pagina indice: Int = 0) throws -> CGRect {
    let documento = try #require(PDFDocument(url: url))
    let pagina = try #require(documento.page(at: indice))
    let seleccion = try #require(documento.findString(texto, withOptions: []).first { $0.pages.contains(pagina) })
    let enPagina = seleccion.bounds(for: pagina)
    let visto = enPagina.applying(pagina.transform(for: .cropBox))
    let alto = Recorte.tamanoVisible(pagina).height
    return CGRect(x: visto.minX, y: alto - visto.maxY, width: visto.width, height: visto.height)
}

/// Color del punto (x, y) de la página vista, con la y hacia abajo, a 72 ppp.
private func color(en url: URL, x: CGFloat, y: CGFloat, pagina indice: Int = 0) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
    let pagina = try #require(PDFDocument(url: url)?.page(at: indice))
    let imagen = try Conversiones.renderizar(pagina, numero: indice + 1, ppp: 72)
    let bitmap = NSBitmapImageRep(cgImage: imagen)
    let c = try #require(bitmap.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB))
    return (c.redComponent, c.greenComponent, c.blueComponent)
}

private func pngRojo(ancho: Int, alto: Int, orientacion: Int? = nil, tipo: UTType = .png) throws -> Data {
    let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
    let imagen = try #require(ctx.makeImage())
    let datos = NSMutableData()
    let destino = try #require(CGImageDestinationCreateWithData(datos, tipo.identifier as CFString, 1, nil))
    let propiedades = orientacion.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
    CGImageDestinationAddImage(destino, imagen, propiedades)
    #expect(CGImageDestinationFinalize(destino))
    return datos as Data
}

@Suite("Añadir texto") struct PruebasAnadir {
    @Test func elTextoSeBuscaYQuedaDondeSePone() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try impreso(en: carpeta)
        let antes = try Data(contentsOf: origen)
        let texto = Anadidos.ajustado(Anadido(clase: .texto, pagina: 0, marco: CGRect(x: 150, y: 200, width: 0, height: 0),
                                              texto: "Lucía Pérez Ñúñez", tamano: 14))
        let destino = carpeta.appendingPathComponent("impreso-editado.pdf")
        try Anadidos.guardar(origen, anadidos: [texto], en: destino)

        let sitio = try dondeEsta("Lucía Pérez Ñúñez", en: destino)
        #expect(abs(sitio.minX - 150) < 3)
        #expect(abs(sitio.minY - 200) < 4)
        #expect(sitio.height < 20)
        // El original no cambia y el texto de antes sigue ahí.
        #expect(try Data(contentsOf: origen) == antes)
        #expect(PDFDocument(url: destino)?.string?.contains("Impreso de prueba 1") == true)
    }

    @Test func enUnaPaginaGiradaSeColocaComoSeVe() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try impreso(en: carpeta, giro: 90)
        // Girada, la página se ve apaisada: 842 de ancho y 595 de alto.
        let texto = Anadidos.ajustado(Anadido(clase: .texto, pagina: 0, marco: CGRect(x: 600, y: 500, width: 0, height: 0),
                                              texto: "Apaisado", tamano: 12))
        let destino = carpeta.appendingPathComponent("girado.pdf")
        try Anadidos.guardar(origen, anadidos: [texto], en: destino)

        let sitio = try dondeEsta("Apaisado", en: destino)
        #expect(abs(sitio.minX - 600) < 3)
        #expect(abs(sitio.minY - 500) < 4)
        // Y se lee derecho: más ancho que alto.
        #expect(sitio.width > sitio.height * 2)
    }

    @Test func marcasImagenYFlechaSeDibujanEnSuSitio() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try impreso(en: carpeta, paginas: 2)
        let imagen = try Anadidos.leerImagen({
            let url = carpeta.appendingPathComponent("rojo.png")
            try pngRojo(ancho: 40, alto: 20).write(to: url)
            return url
        }())
        let anadidos = [
            Anadido(clase: .no, pagina: 0, marco: CGRect(x: 100, y: 300, width: 30, height: 30)),
            Anadido(clase: .imagen, pagina: 0, marco: CGRect(x: 300, y: 300, width: 80, height: 40), imagen: imagen.datos),
            Anadido(clase: .flecha, pagina: 1, marco: CGRect(x: 100, y: 500, width: 300, height: 0), color: .azul, grosor: .grueso),
            // Hacia atrás y hacia arriba: el marco tiene ancho y alto negativos.
            Anadido(clase: .linea, pagina: 1, marco: CGRect(x: 400, y: 700, width: -300, height: -100), grosor: .grueso),
        ]
        let destino = carpeta.appendingPathComponent("marcas.pdf")
        try Anadidos.guardar(origen, anadidos: anadidos, en: destino)

        // El cruce de la ✗ es oscuro; fuera de ella, blanco.
        let cruce = try color(en: destino, x: 115, y: 315)
        #expect(cruce.r < 0.3 && cruce.g < 0.3)
        let fuera = try color(en: destino, x: 160, y: 315)
        #expect(fuera.r > 0.9 && fuera.g > 0.9)
        let rojo = try color(en: destino, x: 340, y: 320)
        #expect(rojo.r > 0.8 && rojo.g < 0.2)
        // La flecha está en la segunda página, azul.
        let linea = try color(en: destino, x: 250, y: 500, pagina: 1)
        #expect(linea.b > 0.5 && linea.r < 0.3)
        // La línea al revés pasa por su punto medio, (250, 650).
        let alReves = try color(en: destino, x: 250, y: 650, pagina: 1)
        #expect(alReves.r < 0.3 && alReves.g < 0.3)
        let primera = try color(en: destino, x: 250, y: 500)
        #expect(primera.b > 0.9 && primera.r > 0.9)
    }

    @Test func taparDejaBlancoPeroNoBorra() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try impreso(en: carpeta, secreto: true)
        let sitio = try dondeEsta("Secreto", en: origen)
        let tapa = Anadido(clase: .tapar, pagina: 0, marco: sitio.insetBy(dx: -4, dy: -4))
        let destino = carpeta.appendingPathComponent("tapado.pdf")
        // Solo con «tapar» no se puede comprobar que la página cambia, y no debe fallar.
        try Anadidos.guardar(origen, anadidos: [tapa], en: destino)

        for x in stride(from: sitio.minX + 1, to: sitio.maxX, by: 3) {
            let c = try color(en: destino, x: x, y: sitio.midY)
            #expect(c.r > 0.95 && c.g > 0.95 && c.b > 0.95)
        }
        // El texto sigue en el archivo: tapar no es censurar.
        #expect(PDFDocument(url: destino)?.string?.contains("Secreto") == true)
    }

    @Test func avisaSiNoHayNadaOLaPaginaNoExiste() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try impreso(en: carpeta)
        let destino = carpeta.appendingPathComponent("salida.pdf")
        #expect(throws: ErrorAnadido.nadaQueAnadir) { try Anadidos.guardar(origen, anadidos: [], en: destino) }
        let vacio = Anadido(clase: .texto, pagina: 0, marco: CGRect(x: 10, y: 10, width: 10, height: 10))
        #expect(throws: ErrorAnadido.nadaQueAnadir) { try Anadidos.guardar(origen, anadidos: [vacio], en: destino) }
        let fuera = Anadido(clase: .si, pagina: 4, marco: CGRect(x: 10, y: 10, width: 10, height: 10))
        #expect(throws: ErrorAnadido.paginaFueraDeRango(5, total: 1)) { try Anadidos.guardar(origen, anadidos: [fuera], en: destino) }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
    }

    @Test func elTextoSeAjustaASuContenido() {
        var texto = Anadido(clase: .texto, pagina: 0, marco: .zero, texto: "Corto", tamano: 12)
        let corto = Anadidos.ajustado(texto).marco.size
        texto.texto = "Bastante más largo que el anterior"
        let largo = Anadidos.ajustado(texto).marco.size
        #expect(largo.width > corto.width * 3)
        #expect(abs(largo.height - corto.height) < 1)

        // Con el ancho fijado a mano, se parte en líneas.
        texto.anchoLibre = false
        texto.marco.size.width = 80
        let partido = Anadidos.ajustado(texto).marco.size
        #expect(partido.width == 80)
        #expect(partido.height > corto.height * 2)

        // Dos líneas escritas a mano, dos líneas de alto.
        let dos = Anadidos.ajustado(Anadido(clase: .texto, pagina: 0, marco: .zero, texto: "Uno\nDos", tamano: 12)).marco.size
        #expect(dos.height > corto.height * 1.6)
    }

    @Test func leeLasImagenesYEnderezaLasGiradas() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        // Un PNG normal se guarda con sus mismos bytes.
        let png = try pngRojo(ancho: 40, alto: 20)
        let urlPNG = carpeta.appendingPathComponent("a.png")
        try png.write(to: urlPNG)
        let leida = try Anadidos.leerImagen(urlPNG)
        #expect(leida.datos == png)
        #expect(leida.tamano == CGSize(width: 40, height: 20))

        // Un JPEG girado 90° con EXIF (como las fotos del móvil) sale derecho.
        let urlJPEG = carpeta.appendingPathComponent("b.jpg")
        try pngRojo(ancho: 40, alto: 20, orientacion: 6, tipo: .jpeg).write(to: urlJPEG)
        let girada = try Anadidos.leerImagen(urlJPEG)
        #expect(girada.tamano == CGSize(width: 20, height: 40))
        let cg = try #require(Anadidos.cgImagen(girada.datos))
        #expect(cg.width == 20 && cg.height == 40)

        let rota = carpeta.appendingPathComponent("rota.png")
        try Data("no es una imagen".utf8).write(to: rota)
        #expect(throws: ErrorAnadido.imagenIlegible("rota.png")) { try Anadidos.leerImagen(rota) }
    }
}

