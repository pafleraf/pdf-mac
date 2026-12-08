import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-ocr-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let lineasEscaneo = [
    "Primera línea: revisión programada",
    "Segunda línea: rigidez matutina",
    "Tercera línea: metotrexato semanal",
]
/// Altura (en puntos de pantalla, desde abajo) de la línea base de cada línea del escaneo.
private func baseLinea(_ i: Int) -> CGFloat { 700 - CGFloat(i) * 60 }
private let tamanoA4 = CGSize(width: 595, height: 842)

/// Imagen JPEG de un folio A4 a 150 ppp con las líneas de prueba, como un escaneo.
private func jpegEscaneo() throws -> Data {
    let escala: CGFloat = 150 / 72
    let ancho = Int(tamanoA4.width * escala), alto = Int(tamanoA4.height * escala)
    let espacio = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0, space: espacio,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
    ctx.scaleBy(x: escala, y: escala)
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
    for (i, texto) in lineasEscaneo.enumerated() {
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
        ]))
        ctx.textPosition = CGPoint(x: 60, y: baseLinea(i))
        CTLineDraw(linea, ctx)
    }
    let imagen = try #require(ctx.makeImage())
    let datos = NSMutableData()
    let destino = try #require(CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    #expect(CGImageDestinationFinalize(destino))
    return datos as Data
}

/// PDF de una página escaneada. `girada`: el contenido va tumbado y la página
/// lleva /Rotate 90, de modo que se ve derecho (como sale de muchos escáneres).
/// `origen` desplaza la caja de la página. `conTexto` añade una página de texto normal.
private func crearEscaneo(_ nombre: String, en carpeta: URL, girada: Bool = false,
                          origen: CGPoint = .zero, conTexto: Bool = false) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    let jpeg = try jpegEscaneo()
    let imagen = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    let tamano = girada ? CGSize(width: tamanoA4.height, height: tamanoA4.width) : tamanoA4
    var caja = CGRect(origin: origen, size: tamano)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    ctx.beginPDFPage(nil)
    ctx.translateBy(x: origen.x, y: origen.y)
    if girada {
        // Girado 90° a la izquierda: con /Rotate 90 se ve derecho.
        ctx.translateBy(x: tamano.width, y: 0)
        ctx.rotate(by: .pi / 2)
    }
    ctx.draw(imagen, in: CGRect(origin: .zero, size: tamanoA4))
    ctx.endPDFPage()
    if conTexto {
        ctx.beginPDFPage(nil)
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: "Ya tengo texto", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil),
        ]))
        ctx.textPosition = CGPoint(x: origen.x + 60, y: origen.y + 400)
        CTLineDraw(linea, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    if girada {
        let documento = try #require(PDFDocument(url: url))
        documento.page(at: 0)?.rotation = 90
        #expect(documento.write(to: url))
    }
    return url
}

/// Rectángulo de pantalla (caja de recorte, ya girada) donde se selecciona `palabra`.
private func dondeEsta(_ palabra: String, en documento: PDFDocument, pagina indice: Int = 0) throws -> CGRect {
    let pagina = try #require(documento.page(at: indice))
    let seleccion = try #require(documento.findString(palabra, withOptions: [.caseInsensitive])
        .first { $0.pages.first === pagina }, "no se encuentra «\(palabra)»")
    return seleccion.bounds(for: pagina).applying(pagina.transform(for: .cropBox))
}

/// Comprueba que cada palabra cae en su línea y a la derecha del margen.
private func comprobarPosiciones(_ documento: PDFDocument, recorte: CGPoint = .zero) throws {
    for (i, palabra) in ["revisión", "rigidez", "metotrexato"].enumerated() {
        let rect = try dondeEsta(palabra, en: documento)
        let base = baseLinea(i) - recorte.y
        #expect(rect.midY > base - 4 && rect.midY < base + 20, "\(palabra): \(rect) frente a línea base \(base)")
        #expect(rect.minX > 60 - recorte.x && rect.maxX < 520 - recorte.x, "\(palabra): \(rect)")
    }
}

private func mismosPixeles(_ a: PDFPage, _ b: PDFPage) throws -> Bool {
    let ia = try Conversiones.renderizar(a, numero: 1, ppp: 72)
    let ib = try Conversiones.renderizar(b, numero: 1, ppp: 72)
    guard ia.width == ib.width, ia.height == ib.height else { return false }
    func datos(_ i: CGImage) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: i.width * i.height * 4)
        let espacio = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: &d, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4,
                          space: espacio, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return d
    }
    return zip(datos(ia), datos(ib)).allSatisfy { abs(Int($0) - Int($1)) <= 2 }
}

@Suite(.serialized) struct PruebasOCR {
    @Test func reconoceSinTocarLaImagen() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearEscaneo("escaneo.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("ocr.pdf")
        let resultado = try await Reconocedor.reconocer(origen, en: destino)
        #expect(resultado.reconocidas == 1 && resultado.conTexto == 0 && resultado.lineas == 3)

        let documento = try #require(PDFDocument(url: destino))
        let texto = try #require(documento.page(at: 0)?.string)
        #expect(texto.contains("revisión programada"))
        #expect(texto.contains("metotrexato"))
        try comprobarPosiciones(documento)
        // La capa es invisible: la página se ve igual.
        // Se retiene el documento: dibujar una página sin su documento no está admitido.
        let documentoOriginal = try #require(PDFDocument(url: origen))
        let original = try #require(documentoOriginal.page(at: 0))
        #expect(try mismosPixeles(original, try #require(documento.page(at: 0))))
        // El JPEG sigue siendo el mismo.
        let antes = try Analizador.analizar(origen).imagenes
        let despues = try Analizador.analizar(destino).imagenes
        #expect(despues.map(\.compresion) == [.jpeg])
        #expect(despues.map(\.bytes) == antes.map(\.bytes))
    }

    @Test func paginaGirada() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearEscaneo("girado.pdf", en: carpeta, girada: true)
        let destino = carpeta.appendingPathComponent("ocr.pdf")
        let resultado = try await Reconocedor.reconocer(origen, en: destino)
        #expect(resultado.lineas == 3)
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.page(at: 0)?.rotation == 90)
        #expect(documento.page(at: 0)?.string?.contains("revisión programada") == true)
        try comprobarPosiciones(documento)
    }

    @Test func cajaConOrigenYRecorte() async throws {
        let carpeta = try carpetaTemporal()
        let base = try crearEscaneo("desplazado.pdf", en: carpeta, origen: CGPoint(x: 100, y: 50))
        // Recorte de 30 puntos por la izquierda y 40 por abajo.
        let preparado = try #require(PDFDocument(url: base))
        let pagina = try #require(preparado.page(at: 0))
        let media = pagina.bounds(for: .mediaBox)
        pagina.setBounds(CGRect(x: media.minX + 30, y: media.minY + 40, width: media.width - 60, height: media.height - 80), for: .cropBox)
        let origen = carpeta.appendingPathComponent("recortado.pdf")
        #expect(preparado.write(to: origen))

        let destino = carpeta.appendingPathComponent("ocr.pdf")
        try await Reconocedor.reconocer(origen, en: destino)
        let documento = try #require(PDFDocument(url: destino))
        try comprobarPosiciones(documento, recorte: CGPoint(x: 30, y: 40))
        // Se retiene el documento: dibujar una página sin su documento no está admitido.
        let documentoOriginal = try #require(PDFDocument(url: origen))
        let original = try #require(documentoOriginal.page(at: 0))
        #expect(try mismosPixeles(original, try #require(documento.page(at: 0))))
    }

    @Test func soloPaginasSinTextoYNoRepite() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearEscaneo("mixto.pdf", en: carpeta, conTexto: true)
        let destino = carpeta.appendingPathComponent("ocr.pdf")
        let resultado = try await Reconocedor.reconocer(origen, en: destino)
        #expect(resultado.reconocidas == 1 && resultado.conTexto == 1)
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.page(at: 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) == "Ya tengo texto")

        // Una segunda pasada no añade otra capa.
        await #expect(throws: ErrorOCR.yaTieneTexto) {
            try await Reconocedor.reconocer(destino, en: carpeta.appendingPathComponent("otra.pdf"))
        }
        #expect(!FileManager.default.fileExists(atPath: carpeta.appendingPathComponent("otra.pdf").path))
    }

    @Test func conservaTituloMarcadoresYEnlaces() async throws {
        let carpeta = try carpetaTemporal()
        let base = try crearEscaneo("base.pdf", en: carpeta)
        let marca = carpeta.appendingPathComponent("marca.ps")
        try Data("[/Title (Capitulo) /Page 1 /OUT pdfmark\n[/Title (Informe escaneado) /DOCINFO pdfmark\n".utf8).write(to: marca)
        let conMarcas = carpeta.appendingPathComponent("marcas.pdf")
        let motor = try #require(MotorGhostscript.localizar(), "Falta Ghostscript")
        _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                                      "-sOutputFile=\(conMarcas.path)", base.path, marca.path])
        let preparado = try #require(PDFDocument(url: conMarcas))
        let enlace = PDFAnnotation(bounds: CGRect(x: 50, y: 50, width: 100, height: 20), forType: .link, withProperties: nil)
        enlace.url = URL(string: "https://example.com")
        preparado.page(at: 0)?.addAnnotation(enlace)
        let origen = carpeta.appendingPathComponent("origen.pdf")
        #expect(preparado.write(to: origen))

        let destino = carpeta.appendingPathComponent("ocr.pdf")
        try await Reconocedor.reconocer(origen, en: destino)
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Informe escaneado")
        #expect(documento.outlineRoot?.child(at: 0)?.label == "Capitulo")
        let anotaciones = try #require(documento.page(at: 0)).annotations
        #expect(anotaciones.count == 1)
        #expect(anotaciones.first?.url == URL(string: "https://example.com"))
    }

    @Test func cancelarNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearEscaneo("escaneo.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("ocr.pdf")
        let tarea = Task { try await Reconocedor.reconocer(origen, en: destino) }
        tarea.cancel()
        await #expect(throws: CancellationError.self) { try await tarea.value }
        let quedan = try FileManager.default.contentsOfDirectory(atPath: carpeta.path)
        #expect(quedan == ["escaneo.pdf"])
    }

    @Test func lineaTorcida() {
        // Línea inclinada 45° en una pantalla de 100 × 100.
        let linea = Reconocedor.linea(texto: "x", abajoIzquierda: CGPoint(x: 0.1, y: 0.1),
                                      abajoDerecha: CGPoint(x: 0.5, y: 0.5), arribaIzquierda: CGPoint(x: 0.05, y: 0.15),
                                      pantalla: CGSize(width: 100, height: 100))
        #expect(abs(linea.angulo - .pi / 4) < 0.001)
        #expect(abs(linea.ancho - 40 * 2.squareRoot()) < 0.001)
        #expect(abs(linea.alto - 5 * 2.squareRoot()) < 0.001)
        #expect(linea.origen == CGPoint(x: 10, y: 10))
    }
}
