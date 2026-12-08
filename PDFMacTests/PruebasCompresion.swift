import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpeta(_ nombre: String = UUID().uuidString) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-\(nombre)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// PDF con una imagen RGB tipo foto (degradado con grano) a mucha resolución
/// más una línea de texto por página. Sin pérdida apenas se comprime; al
/// remuestrear y pasar a JPEG baja mucho.
private func crearPDFConImagen(en carpeta: URL, nombre: String = "imagen.pdf", paginas: Int = 2, lado: Int = 2400) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(x: 0, y: 0, width: 300, height: 400)
    let info = [kCGPDFContextTitle: "Informe de prueba"] as CFDictionary
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, info))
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
    let datos = CFDataCreate(nil, bytes, bytes.count)!
    let imagen = try #require(CGImage(
        width: lado, height: lado, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: lado * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: CGDataProvider(data: datos)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    for n in 1...paginas {
        ctx.beginPDFPage(nil)
        ctx.draw(imagen, in: CGRect(x: 50, y: 150, width: 200, height: 200))
        let texto = NSAttributedString(string: "Página \(n)", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil),
        ])
        ctx.textPosition = CGPoint(x: 40, y: 60)
        CTLineDraw(CTLineCreateWithAttributedString(texto), ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

/// PDF con una imagen CMYK (como las de imprenta), con grano para que pese.
private func crearPDFConImagenCMYK(en carpeta: URL, lado: Int = 1200) throws -> URL {
    let url = carpeta.appendingPathComponent("cmyk.pdf")
    var caja = CGRect(x: 0, y: 0, width: 300, height: 400)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    var bytes = [UInt8](repeating: 0, count: lado * lado * 4)
    for i in stride(from: 0, to: bytes.count, by: 4) {
        bytes[i] = UInt8.random(in: 0...255)
        bytes[i + 1] = UInt8.random(in: 100...160)
        bytes[i + 2] = UInt8.random(in: 0...60)
        bytes[i + 3] = UInt8.random(in: 0...30)
    }
    let espacio = try #require(CGColorSpace(name: CGColorSpace.genericCMYK))
    let imagen = try #require(CGImage(
        width: lado, height: lado, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: lado * 4,
        space: espacio, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: CGDataProvider(data: CFDataCreate(nil, bytes, bytes.count)!)!, decode: nil,
        shouldInterpolate: true, intent: .defaultIntent))
    ctx.beginPDFPage(nil)
    ctx.draw(imagen, in: CGRect(x: 50, y: 150, width: 200, height: 200))
    ctx.endPDFPage()
    ctx.closePDF()
    return url
}

private func textos(_ url: URL) throws -> [String] {
    let documento = try #require(PDFDocument(url: url))
    return (0..<documento.pageCount).map {
        (documento.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@Suite(.serialized) struct PruebasCompresion {
    /// Pantalla solo pasa a sRGB los PDF con imágenes CMYK: con fotos con
    /// perfil de color no gana nada y tarda diez veces más.
    @Test func pantallaConvierteColorSoloConCMYK() async throws {
        let dir = try carpeta()
        let rgb = try crearPDFConImagen(en: dir, paginas: 1, lado: 600)
        let cmyk = try crearPDFConImagenCMYK(en: dir)
        #expect(try Analizador.analizar(cmyk).imagenes.map(\.color) == [.cmyk])

        #expect(PerfilCompresion.pantalla.argumentos(para: rgb).last == "-dColorConversionStrategy=/LeaveColorUnchanged")
        #expect(PerfilCompresion.pantalla.argumentos(para: cmyk).last == "-dColorConversionStrategy=/sRGB")
        #expect(PerfilCompresion.impresion.argumentos(para: cmyk) == PerfilCompresion.impresion.argumentos)
        // Si no se puede analizar, se convierte, como antes.
        #expect(PerfilCompresion.tieneImagenesDeImprenta(dir.appendingPathComponent("no-existe.pdf")))

        let r = try await Compresor.comprimir(cmyk, perfil: .pantalla, en: dir.appendingPathComponent("c.pdf"))
        let destino = try #require(r.destino)
        let colores = try Analizador.analizar(destino).imagenes.map(\.color)
        #expect(!colores.isEmpty && !colores.contains(.cmyk), "\(colores)")
    }

    @Test(arguments: [PerfilCompresion.pantalla, .impresion])
    func comprimeYConservaLoImportante(perfil: PerfilCompresion) async throws {
        let dir = try carpeta()
        let origen = try crearPDFConImagen(en: dir)
        let destino = dir.appendingPathComponent("salida.pdf")

        let resultado = try await Compresor.comprimir(origen, perfil: perfil, en: destino)

        #expect(resultado.guardado)
        #expect(resultado.reduccion > 0.5, "Reducción \(resultado.reduccion)")
        #expect(try Compresor.tamano(destino) == resultado.comprimido)
        #expect(try textos(destino) == ["Página 1", "Página 2"])
        let titulo = PDFDocument(url: destino)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        #expect(titulo == "Informe de prueba")
        let cabecera = try Data(contentsOf: destino).prefix(8)
        #expect(cabecera == Data("%PDF-1.7".utf8))
    }

    @Test func pantallaReduceMasQueImpresion() async throws {
        let dir = try carpeta()
        let origen = try crearPDFConImagen(en: dir)
        let pantalla = try await Compresor.comprimir(origen, perfil: .pantalla, en: dir.appendingPathComponent("p.pdf"))
        let impresion = try await Compresor.comprimir(origen, perfil: .impresion, en: dir.appendingPathComponent("i.pdf"))
        #expect(pantalla.comprimido < impresion.comprimido)
    }

    @Test func sinGananciaNoGuardaNada() async throws {
        let dir = try carpeta()
        let origen = try crearPDFConImagen(en: dir)
        let primera = dir.appendingPathComponent("una-vez.pdf")
        try await Compresor.comprimir(origen, perfil: .sinPerdida, en: primera)
        // Repetir sin pérdida sobre su propio resultado ya no gana el 1 % mínimo.
        let segunda = dir.appendingPathComponent("dos-veces.pdf")
        let resultado = try await Compresor.comprimir(primera, perfil: .sinPerdida, en: segunda)
        #expect(!resultado.guardado, "Reducción \(resultado.reduccion)")
        #expect(!FileManager.default.fileExists(atPath: segunda.path))
    }

    @Test func rutasConPorcentajeEspaciosYEñes() async throws {
        let dir = try carpeta("50% año \(UUID().uuidString)")
        let origen = try crearPDFConImagen(en: dir, nombre: "informe 100%d ñ.pdf", paginas: 1, lado: 600)
        let destino = dir.appendingPathComponent("informe 100%d ñ-comprimido.pdf")
        let resultado = try await Compresor.comprimir(origen, perfil: .pantalla, en: destino)
        #expect(resultado.guardado)
        #expect(FileManager.default.fileExists(atPath: destino.path))
    }

    @Test func conservaMarcadores() async throws {
        let dir = try carpeta()
        // Imágenes grandes, para que Pantalla tenga algo que reducir y guarde.
        let base = try crearPDFConImagen(en: dir, paginas: 3, lado: 1200)
        let marca = dir.appendingPathComponent("marca.ps")
        try Data("[/Title (Capítulo) /Page 2 /OUT pdfmark\n".utf8).write(to: marca)
        let origen = dir.appendingPathComponent("con-marcador.pdf")
        let motor = try #require(MotorGhostscript.localizar())
        _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                                      "-sOutputFile=\(origen.path)", base.path, marca.path])
        let destino = dir.appendingPathComponent("salida.pdf")
        try await Compresor.comprimir(origen, perfil: .pantalla, en: destino)
        let documento = try #require(PDFDocument(url: destino))
        let marcador = try #require(documento.outlineRoot?.child(at: 0))
        let pagina = try #require(marcador.destination?.page)
        #expect(documento.index(for: pagina) == 1)
    }

    @Test func rechazaLoQueNoEsPDFSinLlamarAGhostscript() async throws {
        let dir = try carpeta()
        let falso = dir.appendingPathComponent("falso.pdf")
        try Data("%PDF-1.7 roto".utf8).write(to: falso)
        await #expect(throws: ErrorPDF.noSeAbre("falso.pdf")) {
            try await Compresor.comprimir(falso, perfil: .pantalla, en: dir.appendingPathComponent("x.pdf"))
        }
    }

    @Test func noSobrescribeElOriginal() async throws {
        let dir = try carpeta()
        let origen = try crearPDFConImagen(en: dir, paginas: 1, lado: 300)
        await #expect(throws: ErrorPDF.destinoEsOrigen) {
            try await Compresor.comprimir(origen, perfil: .pantalla, en: origen)
        }
    }

    @Test func comprimeUnPDFConContrasenaDePropietario() async throws {
        let dir = try carpeta()
        let base = try crearPDFConImagen(en: dir, paginas: 1, lado: 800)
        let protegido = dir.appendingPathComponent("propietario.pdf")
        let documento = try #require(PDFDocument(url: base))
        #expect(documento.write(to: protegido, withOptions: [.ownerPasswordOption: "dueño"]))
        let resultado = try await Compresor.comprimir(protegido, perfil: .pantalla, en: dir.appendingPathComponent("s.pdf"))
        #expect(resultado.guardado)
    }

    @Test func cancelarParaGhostscriptYNoDejaNada() async throws {
        let dir = try carpeta()
        let origen = try crearPDFConImagen(en: dir, paginas: 12, lado: 3000)
        let destino = dir.appendingPathComponent("cancelado.pdf")
        let inicio = ContinuousClock.now
        let tarea = Task { try await Compresor.comprimir(origen, perfil: .impresion, en: destino) }
        try await Task.sleep(for: .milliseconds(300))
        tarea.cancel()
        await #expect(throws: CancellationError.self) { try await tarea.value }
        #expect(ContinuousClock.now - inicio < .seconds(5))
        #expect(!FileManager.default.fileExists(atPath: destino.path))
        let restos = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(Set(restos) == ["imagen.pdf"])
    }
}
