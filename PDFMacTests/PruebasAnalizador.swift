import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpeta() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Imagen RGB tipo foto (degradado con grano).
private func imagenFoto(lado: Int) throws -> CGImage {
    var generador = SystemRandomNumberGenerator()
    var bytes = [UInt8](repeating: 0, count: lado * lado * 4)
    for y in 0..<lado {
        for x in 0..<lado {
            let i = (y * lado + x) * 4
            let grano = Int.random(in: -12...12, using: &generador)
            bytes[i] = UInt8(clamping: x * 200 / lado + 30 + grano)
            bytes[i + 1] = UInt8(clamping: y * 180 / lado + 40 + grano)
            bytes[i + 2] = UInt8(clamping: (x + y) * 100 / lado + 60 + grano)
        }
    }
    return try #require(CGImage(
        width: lado, height: lado, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: lado * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: CGDataProvider(data: CFDataCreate(nil, bytes, bytes.count)!)!, decode: nil,
        shouldInterpolate: true, intent: .defaultIntent))
}

/// La misma imagen recodificada como JPEG, para que Quartz la incruste tal cual (DCTDecode).
private func comoJPEG(_ imagen: CGImage) throws -> CGImage {
    let datos = NSMutableData()
    let destino = try #require(CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
    #expect(CGImageDestinationFinalize(destino))
    let fuente = try #require(CGImageSourceCreateWithData(datos, nil))
    return try #require(CGImageSourceCreateImageAtIndex(fuente, 0, nil))
}

/// PDF de `paginas` páginas con `imagen` dibujada a `puntos` de lado y una línea de texto.
private func crearPDF(_ url: URL, imagen: CGImage, puntos: CGFloat, paginas: Int = 1) throws {
    var caja = CGRect(x: 0, y: 0, width: 300, height: 400)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for n in 1...paginas {
        ctx.beginPDFPage(nil)
        ctx.draw(imagen, in: CGRect(x: 20, y: 120, width: puntos, height: puntos))
        let texto = NSAttributedString(string: "Página \(n)", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 18, nil),
        ])
        ctx.textPosition = CGPoint(x: 20, y: 40)
        CTLineDraw(CTLineCreateWithAttributedString(texto), ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
}

/// PDF escrito a mano para los casos raros:
/// - recursos en el nodo /Pages (heredados), no en la página;
/// - imagen indexada de 2×2 dibujada a 1 pulgada (2 ppp);
/// - máscara de 1 bit;
/// - un formulario que se dibuja a sí mismo (bucle);
/// - Helvetica sin incrustar.
private func pdfAMano(_ url: URL) throws {
    let contenido = "q 72 0 0 72 10 10 cm /Im1 Do Q q 36 0 0 36 100 10 cm /Mk1 Do Q /Fm1 Do BT /F1 12 Tf 10 300 Td (Hola) Tj ET"
    let formulario = "q 144 0 0 144 0 0 cm /Im1 Do Q /Fm1 Do"
    let objetos: [String] = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 400 400] /Resources << /XObject << /Im1 5 0 R /Mk1 6 0 R /Fm1 7 0 R >> /Font << /F1 8 0 R >> >> >>",
        "<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>",
        "<< /Length \(contenido.utf8.count) >>\nstream\n\(contenido)\nendstream",
        "<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /BitsPerComponent 8 /ColorSpace [/Indexed /DeviceRGB 1 <000000FFFFFF>] /Length 4 >>\nstream\n\u{0}\u{1}\u{1}\u{0}\nendstream",
        "<< /Type /XObject /Subtype /Image /Width 8 /Height 1 /BitsPerComponent 1 /ImageMask true /Length 1 >>\nstream\nU\nendstream",
        "<< /Type /XObject /Subtype /Form /BBox [0 0 400 400] /Resources << /XObject << /Im1 5 0 R /Fm1 7 0 R >> >> /Length \(formulario.utf8.count) >>\nstream\n\(formulario)\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    var texto = "%PDF-1.4\n"
    var posiciones: [Int] = []
    for (i, cuerpo) in objetos.enumerated() {
        posiciones.append(texto.utf8.count)
        texto += "\(i + 1) 0 obj\n\(cuerpo)\nendobj\n"
    }
    let xref = texto.utf8.count
    texto += "xref\n0 \(objetos.count + 1)\n0000000000 65535 f \n"
    for p in posiciones { texto += String(format: "%010d 00000 n \n", p) }
    texto += "trailer\n<< /Size \(objetos.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    try Data(texto.utf8).write(to: url)
}

// MARK: - Analizador

@Suite struct PruebasAnalizador {
    @Test func imagenRepetidaEnVariasPaginas() throws {
        let dir = try carpeta()
        let url = dir.appendingPathComponent("tres.pdf")
        try crearPDF(url, imagen: try imagenFoto(lado: 600), puntos: 200, paginas: 3)

        let analisis = try Analizador.analizar(url)

        #expect(analisis.paginas == 3)
        #expect(analisis.imagenes.reduce(0) { $0 + $1.usos } == 3)
        for imagen in analisis.imagenes {
            #expect(imagen.ancho == 600)
            #expect(abs((imagen.ppp ?? 0) - 216) < 1)  // 600 px en 200 pt
            #expect(imagen.color == .rgb)
        }
        #expect(analisis.fuentes.map(\.nombre) == ["Helvetica"])
        #expect(analisis.fuentesSinIncrustar.isEmpty)
    }

    @Test func ghostscriptGuardaUnaSolaVezLaImagenRepetida() async throws {
        let dir = try carpeta()
        let url = dir.appendingPathComponent("tres.pdf")
        try crearPDF(url, imagen: try imagenFoto(lado: 600), puntos: 200, paginas: 3)
        let salida = dir.appendingPathComponent("gs.pdf")
        // Resultado que no tiene por qué ser más pequeño: se usa el motor directamente.
        let motor = try #require(MotorGhostscript.localizar())
        _ = try await motor.ejecutar(Compresor.argumentosComunes + PerfilCompresion.sinPerdida.argumentos
            + ["-sOutputFile=\(salida.path)", "-f", url.path])

        let analisis = try Analizador.analizar(salida)

        #expect(analisis.imagenes.count == 1)
        #expect(analisis.imagenes.first?.usos == 3)
    }

    @Test func imagenDentroDeUnFormulario() throws {
        let dir = try carpeta()
        let base = dir.appendingPathComponent("base.pdf")
        try crearPDF(base, imagen: try imagenFoto(lado: 600), puntos: 200)
        // Dibujar la página de otro PDF la incrusta como formulario; a la mitad
        // de tamaño, la imagen pasa de 216 a 432 ppp.
        let url = dir.appendingPathComponent("formulario.pdf")
        let pagina = try #require(CGPDFDocument(base as CFURL)?.page(at: 1))
        var caja = CGRect(x: 0, y: 0, width: 300, height: 400)
        let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
        ctx.beginPDFPage(nil)
        ctx.scaleBy(x: 0.5, y: 0.5)
        ctx.drawPDFPage(pagina)
        ctx.endPDFPage()
        ctx.closePDF()

        let analisis = try Analizador.analizar(url)

        let imagen = try #require(analisis.imagenes.first)
        #expect(abs((imagen.ppp ?? 0) - 432) < 2)
    }

    @Test func casosRarosEscritosAMano() throws {
        let dir = try carpeta()
        let url = dir.appendingPathComponent("raro.pdf")
        try pdfAMano(url)

        let analisis = try Analizador.analizar(url)

        let indexada = try #require(analisis.imagenes.first { $0.color == .indexado })
        #expect(indexada.ancho == 2)
        // En la página a 72 pt (2 ppp); dentro del formulario a 144 pt (1 ppp). Cuenta el más grande.
        #expect(abs((indexada.ppp ?? 0) - 1) < 0.01)
        // Página + formulario; el formulario se llama a sí mismo y no se repite.
        #expect(indexada.usos == 2)
        #expect(analisis.imagenes.contains { $0.color == .mascara })
        #expect(analisis.fuentesSinIncrustar.map(\.nombre) == ["Helvetica"])
    }

    @Test func rechazaLoQueNoAbre() throws {
        let dir = try carpeta()
        let url = dir.appendingPathComponent("roto.pdf")
        try Data("%PDF-1.7 nada".utf8).write(to: url)
        #expect(throws: ErrorPDF.noSeAbre("roto.pdf")) { try Analizador.analizar(url) }
    }

    @Test func quitaPrefijoDeSubconjunto() {
        #expect(AnalisisTexto.nombreFuente("ABCDEF+Georgia") == "Georgia")
        #expect(AnalisisTexto.nombreFuente("Abcdef+Georgia") == "Abcdef+Georgia")
        #expect(AnalisisTexto.nombreFuente("Helvetica") == "Helvetica")
    }
}

// MARK: - Personalizado (comprobado con el analizador)

@Suite(.serialized) struct PruebasPersonalizado {
    @Test func resolucionPorDebajoDelUmbralDeGhostscript() async throws {
        // 2400 px en 200 pt = 864 ppp. A 600 ppp la relación es 1,44: Ghostscript
        // no la tocaría con su umbral por defecto (1,5); Personalizado sí.
        let dir = try carpeta()
        let origen = dir.appendingPathComponent("o.pdf")
        try crearPDF(origen, imagen: try imagenFoto(lado: 2400), puntos: 200)
        var ajustes = AjustesPersonalizados()
        ajustes.resolucion = 600
        ajustes.calidad = .maxima
        let destino = dir.appendingPathComponent("d.pdf")

        let resultado = try await Compresor.comprimir(origen, ajustes: ajustes, en: destino)

        #expect(resultado.guardado)
        let imagen = try #require(try Analizador.analizar(destino).imagenes.first)
        #expect(abs((imagen.ppp ?? 0) - 600) < 5)
        #expect(imagen.compresion == .jpeg)
    }

    @Test func recomprimeJPEGSinRemuestrear() async throws {
        let dir = try carpeta()
        let origen = dir.appendingPathComponent("jpeg.pdf")
        try crearPDF(origen, imagen: try comoJPEG(try imagenFoto(lado: 1500)), puntos: 250)
        #expect(try Analizador.analizar(origen).imagenes.first?.compresion == .jpeg)
        var ajustes = AjustesPersonalizados()
        ajustes.reducirResolucion = false
        ajustes.calidad = .baja

        let resultado = try await Compresor.comprimir(origen, ajustes: ajustes, en: dir.appendingPathComponent("d.pdf"))

        #expect(resultado.guardado)
        #expect(resultado.reduccion > 0.3, "Reducción \(resultado.reduccion)")
        let imagen = try #require(try Analizador.analizar(dir.appendingPathComponent("d.pdf")).imagenes.first)
        #expect(imagen.ancho == 1500)
    }

    @Test func escalaDeGrises() async throws {
        let dir = try carpeta()
        let origen = dir.appendingPathComponent("o.pdf")
        try crearPDF(origen, imagen: try imagenFoto(lado: 1200), puntos: 200)
        var ajustes = AjustesPersonalizados()
        ajustes.color = .grises
        let destino = dir.appendingPathComponent("d.pdf")

        try await Compresor.comprimir(origen, ajustes: ajustes, en: destino)

        let analisis = try Analizador.analizar(destino)
        #expect(!analisis.imagenes.isEmpty)
        #expect(analisis.imagenes.allSatisfy { $0.color == .gris })
    }

    @Test func pantallaDejaLasImagenesA150EnRGB() async throws {
        let dir = try carpeta()
        let origen = dir.appendingPathComponent("o.pdf")
        try crearPDF(origen, imagen: try imagenFoto(lado: 2400), puntos: 200)
        let destino = dir.appendingPathComponent("d.pdf")
        try await Compresor.comprimir(origen, perfil: PerfilCompresion.pantalla, en: destino)
        let imagen = try #require(try Analizador.analizar(destino).imagenes.first)
        #expect(abs((imagen.ppp ?? 0) - 150) < 2)
        #expect(imagen.color == .rgb)
    }

    @Test func valoresGuardadosRarosNoLleganAGhostscript() throws {
        let raro = #"{"reducirResolucion":true,"resolucion":12345,"calidad":"rarisima","color":"ultravioleta"}"#
        let ajustes = try #require(AjustesPersonalizados(rawValue: raro))
        #expect(ajustes.resolucion == 600)
        #expect(ajustes.calidad == .alta)
        #expect(ajustes.color == .sinCambiar)
        #expect(AjustesPersonalizados(rawValue: "no es json") == nil)
    }

    @Test func idaYVueltaComoTexto() throws {
        var ajustes = AjustesPersonalizados()
        ajustes.resolucion = 200
        ajustes.calidad = .baja
        ajustes.color = .grises
        ajustes.reducirResolucion = false
        #expect(AjustesPersonalizados(rawValue: ajustes.rawValue) == ajustes)
    }

    @Test func soloResolucionesPermitidas() {
        var ajustes = AjustesPersonalizados()
        ajustes.resolucion = 9
        #expect(ajustes.resolucion == 72)
        ajustes.resolucion = 170
        #expect(ajustes.resolucion == 150)
    }
}

@Suite struct PruebasProbarPerfiles {
    @Test func mideSinDejarArchivos() async throws {
        let dir = try carpeta()
        let origen = dir.appendingPathComponent("o.pdf")
        try crearPDF(origen, imagen: try imagenFoto(lado: 1200), puntos: 200)
        let antes = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("pdfmac-prueba-") }

        let medidas = try await Compresor.probar(origen, perfiles: [
            ("Pantalla", PerfilCompresion.pantalla), ("Sin pérdida", PerfilCompresion.sinPerdida),
        ])

        #expect(medidas.map(\.nombre) == ["Pantalla", "Sin pérdida"])
        #expect(medidas[0].mereceLaPena)
        #expect(medidas[0].comprimido < medidas[0].original)
        #expect(medidas.allSatisfy { $0.error == nil })
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["o.pdf"])
        let despues = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("pdfmac-prueba-") }
        #expect(Set(despues) == Set(antes))
    }

    @Test func observacionesDelPDFEscritoAMano() throws {
        let dir = try carpeta()
        let url = dir.appendingPathComponent("raro.pdf")
        try pdfAMano(url)
        let lineas = AnalisisTexto.observaciones(try Analizador.analizar(url))
        #expect(lineas.contains { $0.hasPrefix("Fuentes sin incrustar (Helvetica)") })
        #expect(lineas.contains { $0.contains("no pasan de 2 ppp") })
    }
}
