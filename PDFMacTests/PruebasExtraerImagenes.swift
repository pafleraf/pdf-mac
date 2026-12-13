import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasExtraer-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Una imagen de `ancho` × `alto` con un degradado, para que no se parezca a otra.
private func mapa(_ ancho: Int, _ alto: Int, gris: Bool = false, alfa: Bool = false, semilla: UInt8 = 0) throws -> CGImage {
    let espacio = gris ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!
    let info = gris ? CGImageAlphaInfo.none.rawValue : (alfa ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
    let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0, space: espacio, bitmapInfo: info))
    for y in stride(from: 0, to: alto, by: 4) {
        let t = CGFloat(y) / CGFloat(alto)
        ctx.setFillColor(gris ? CGColor(gray: t, alpha: 1)
                              : CGColor(srgbRed: t, green: CGFloat(semilla) / 255, blue: 1 - t, alpha: 1))
        // Con transparencia solo se pinta un círculo: las esquinas quedan transparentes.
        let franja = CGRect(x: 0, y: y, width: ancho, height: 4)
        if alfa {
            ctx.saveGState()
            ctx.addEllipse(in: CGRect(x: 0, y: 0, width: ancho, height: alto))
            ctx.clip()
            ctx.fill(franja)
            ctx.restoreGState()
        } else {
            ctx.fill(franja)
        }
    }
    return try #require(ctx.makeImage())
}

private func jpeg(_ imagen: CGImage) throws -> Data {
    let datos = NSMutableData()
    let destino = try #require(CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    #expect(CGImageDestinationFinalize(destino))
    return datos as Data
}

private func leer(_ url: URL) throws -> CGImage {
    let fuente = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCreateImageAtIndex(fuente, 0, nil))
}

/// Un PDF de tres páginas:
/// 1. una foto JPEG de 400 × 300, el logotipo (150 × 60) y un icono de 32 × 32;
/// 2. un dibujo de 200 × 200 con transparencia, una imagen en grises de 256 × 128 y el logotipo;
/// 3. el logotipo y, dentro de un grupo (otra página PDF dibujada encima), una imagen de 300 × 200.
private struct Muestra {
    var url: URL
    var foto: Data
}

private func muestra(en carpeta: URL) throws -> Muestra {
    let foto = try jpeg(try mapa(400, 300, semilla: 40))
    let fuenteFoto = try #require(CGImageSourceCreateWithData(foto as CFData, nil))
    let fotoImagen = try #require(CGImageSourceCreateImageAtIndex(fuenteFoto, 0, nil))
    let logo = try mapa(150, 60, semilla: 200)
    let icono = try mapa(32, 32, semilla: 90)
    let transparente = try mapa(200, 200, alfa: true, semilla: 120)
    let gris = try mapa(256, 128, gris: true)

    // El grupo: una página aparte con una imagen, que luego se dibuja en la página 3.
    let urlGrupo = carpeta.appendingPathComponent("grupo.pdf")
    var cajaGrupo = CGRect(x: 0, y: 0, width: 300, height: 200)
    let ctxGrupo = try #require(CGContext(urlGrupo as CFURL, mediaBox: &cajaGrupo, nil))
    ctxGrupo.beginPDFPage(nil)
    ctxGrupo.draw(try mapa(300, 200, semilla: 250), in: cajaGrupo)
    ctxGrupo.endPDFPage()
    ctxGrupo.closePDF()
    let paginaGrupo = try #require(CGPDFDocument(urlGrupo as CFURL)?.page(at: 1))

    let url = carpeta.appendingPathComponent("origen.pdf")
    var caja = CGRect(x: 0, y: 0, width: 600, height: 800)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    ctx.beginPDFPage(nil)
    ctx.draw(fotoImagen, in: CGRect(x: 50, y: 400, width: 400, height: 300))
    ctx.draw(logo, in: CGRect(x: 50, y: 720, width: 150, height: 60))
    ctx.draw(icono, in: CGRect(x: 500, y: 50, width: 32, height: 32))
    ctx.endPDFPage()
    ctx.beginPDFPage(nil)
    ctx.draw(transparente, in: CGRect(x: 50, y: 400, width: 200, height: 200))
    ctx.draw(gris, in: CGRect(x: 50, y: 100, width: 256, height: 128))
    ctx.draw(logo, in: CGRect(x: 50, y: 720, width: 150, height: 60))
    ctx.endPDFPage()
    ctx.beginPDFPage(nil)
    ctx.draw(logo, in: CGRect(x: 50, y: 720, width: 150, height: 60))
    ctx.saveGState()
    ctx.translateBy(x: 100, y: 300)
    ctx.drawPDFPage(paginaGrupo)
    ctx.restoreGState()
    ctx.endPDFPage()
    ctx.closePDF()
    try FileManager.default.removeItem(at: urlGrupo)
    return Muestra(url: url, foto: foto)
}

@Suite("Extraer imágenes")
struct PruebasExtraerImagenes {

    @Test func sacaCadaImagenUnaVezConSuTamano() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let m = try muestra(en: carpeta)

        let r = try ExtractorImagenes.extraer(m.url, en: carpeta)
        #expect(r.carpeta.lastPathComponent == "origen-imagenes")
        let nombres = r.archivos.map(\.lastPathComponent)
        #expect(nombres.count == 5, "\(nombres)")
        #expect(Set(nombres).count == nombres.count)
        #expect(nombres.allSatisfy { $0.hasPrefix("pagina-00") })

        // Los tamaños son los de las imágenes originales, no los de la página.
        var tamanos: [String] = []
        for url in r.archivos {
            let imagen = try leer(url)
            tamanos.append("\(imagen.width)x\(imagen.height)")
        }
        #expect(Set(tamanos) == ["400x300", "150x60", "200x200", "256x128", "300x200"], "\(tamanos)")
        // El logotipo sale una vez, de la página 1; en las otras dos cuenta como repetido.
        #expect(tamanos.filter { $0 == "150x60" }.count == 1)
        #expect(r.repetidas == 2)
        #expect(r.pequenas == 1)
        #expect(r.noLeidas == 0)
        // La imagen del grupo de la página 3 también sale.
        #expect(nombres.contains { $0.hasPrefix("pagina-003") })
    }

    @Test func elJPEGSaleIdenticoYElRestoEnPNG() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let m = try muestra(en: carpeta)

        let r = try ExtractorImagenes.extraer(m.url, en: carpeta)
        let jpgs = r.archivos.filter { $0.pathExtension == "jpg" }
        #expect(jpgs.count == 1)
        let foto = try #require(jpgs.first)
        #expect(try Data(contentsOf: foto) == m.foto)
        #expect(r.archivos.filter { $0.pathExtension == "png" }.count == 4)
    }

    @Test func laTransparenciaYElGrisSeConservan() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let m = try muestra(en: carpeta)

        let r = try ExtractorImagenes.extraer(m.url, en: carpeta)
        let imagenes = try r.archivos.map { ($0, try leer($0)) }

        let (_, circulo) = try #require(imagenes.first { $0.1.width == 200 })
        #expect(![.none, .noneSkipLast, .noneSkipFirst].contains(circulo.alphaInfo))
        // Esquina transparente, centro opaco.
        let ctx = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(circulo, in: CGRect(x: 0, y: 0, width: 200, height: 200))
        let pixeles = try #require(ctx.data).bindMemory(to: UInt8.self, capacity: 200 * 200 * 4)
        let alfa = { (x: Int, y: Int) in pixeles[(y * 200 + x) * 4 + 3] }
        #expect(alfa(2, 2) == 0)
        #expect(alfa(100, 100) == 255)

        let (_, gris) = try #require(imagenes.first { $0.1.width == 256 })
        #expect(gris.colorSpace?.model == .monochrome)
    }

    /// Color del centro de la mitad izquierda y de la derecha de una imagen extraída.
    private func colores(_ url: URL) throws -> (izquierda: [Int], derecha: [Int]) {
        let imagen = try leer(url)
        let (ancho, alto) = (imagen.width, imagen.height)
        let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        let p = try #require(ctx.data).bindMemory(to: UInt8.self, capacity: ancho * alto * 4)
        let color = { (x: Int) in (0..<3).map { Int(p[((alto / 2) * ancho + x) * 4 + $0]) } }
        return (color(ancho / 4), color(3 * ancho / 4))
    }

    @Test func unJPEGEnCMYKSaleConSusColores() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }

        // Cian a la izquierda y magenta a la derecha, en un JPEG CMYK como los de imprenta.
        let ctx = try #require(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800,
                                         space: CGColorSpaceCreateDeviceCMYK(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.setFillColor(CGColor(genericCMYKCyan: 1, magenta: 0, yellow: 0, black: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(genericCMYKCyan: 0, magenta: 1, yellow: 0, black: 0, alpha: 1))
        ctx.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        let datos = try jpeg(try #require(ctx.makeImage()))
        let fuente = try #require(CGImageSourceCreateWithData(datos as CFData, nil))
        let cmyk = try #require(CGImageSourceCreateImageAtIndex(fuente, 0, nil))
        #expect(cmyk.colorSpace?.model == .cmyk)

        // Quartz guarda el JPEG invertido, con `Decode [1 0 …]`.
        let deQuartz = carpeta.appendingPathComponent("quartz.pdf")
        var caja = CGRect(x: 0, y: 0, width: 300, height: 200)
        let pdf = try #require(CGContext(deQuartz as CFURL, mediaBox: &caja, nil))
        pdf.beginPDFPage(nil)
        pdf.draw(cmyk, in: CGRect(x: 50, y: 50, width: 200, height: 100))
        pdf.endPDFPage()
        pdf.closePDF()
        // Ghostscript lo vuelve a comprimir sin invertir y sin `Decode`.
        let deGhostscript = carpeta.appendingPathComponent("ghostscript.pdf")
        let motor = try #require(MotorGhostscript.localizar())
        _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-dSAFER", "-sDEVICE=pdfwrite",
                                      "-dAutoFilterColorImages=false", "-dColorImageFilter=/DCTEncode",
                                      "-sColorConversionStrategy=LeaveColorUnchanged",
                                      "-sOutputFile=\(deGhostscript.path)", deQuartz.path])

        // En los dos casos se pasa a PNG, que no admite CMYK, con los colores bien.
        for origen in [deQuartz, deGhostscript] {
            let r = try ExtractorImagenes.extraer(origen, en: carpeta)
            let archivo = try #require(r.archivos.first)
            #expect(archivo.pathExtension == "png")
            let (izquierda, derecha) = try colores(archivo)
            #expect(izquierda[0] < 60 && izquierda[1] > 120 && izquierda[2] > 180, "cian en \(origen.lastPathComponent): \(izquierda)")
            #expect(derecha[0] > 180 && derecha[1] < 60 && derecha[2] > 90, "magenta en \(origen.lastPathComponent): \(derecha)")
        }
    }

    @Test func unEscaneoDeUnBitSaleEnBlancoYNegro() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }

        // 1 bit por píxel, como un escaneo de fotocopiadora: mitad izquierda negra.
        let (ancho, alto, fila) = (400, 200, 50)
        var bytes = [UInt8](repeating: 0xFF, count: fila * alto)
        for y in 0..<alto { for x in 0..<(fila / 2) { bytes[y * fila + x] = 0 } }
        let proveedor = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let imagen = try #require(CGImage(width: ancho, height: alto, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: fila,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: proveedor,
                                          decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let unBit = carpeta.appendingPathComponent("unbit.pdf")
        var caja = CGRect(x: 0, y: 0, width: 500, height: 300)
        let pdf = try #require(CGContext(unBit as CFURL, mediaBox: &caja, nil))
        pdf.beginPDFPage(nil)
        pdf.draw(imagen, in: CGRect(x: 50, y: 50, width: 400, height: 200))
        pdf.endPDFPage()
        pdf.closePDF()
        // El mismo, comprimido en CCITT G4 por Ghostscript.
        let ccitt = carpeta.appendingPathComponent("ccitt.pdf")
        let motor = try #require(MotorGhostscript.localizar())
        _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-dSAFER", "-sDEVICE=pdfwrite",
                                      "-dMonoImageFilter=/CCITTFaxEncode", "-dAutoFilterMonoImages=false",
                                      "-dDownsampleMonoImages=false", "-sOutputFile=\(ccitt.path)", unBit.path])
        #expect(String(decoding: try Data(contentsOf: ccitt), as: UTF8.self).contains("/CCITTFaxDecode"))

        for origen in [unBit, ccitt] {
            let r = try ExtractorImagenes.extraer(origen, en: carpeta)
            let archivo = try #require(r.archivos.first)
            #expect(try leer(archivo).width == 400)
            let (izquierda, derecha) = try colores(archivo)
            #expect(izquierda == [0, 0, 0], "\(origen.lastPathComponent)")
            #expect(derecha == [255, 255, 255], "\(origen.lastPathComponent)")
        }
    }

    @Test func siNingunaSePuedeLeerLoDice() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }

        // Escrito a mano: una imagen en espacio de color Lab, que no se sabe pasar a PNG.
        let datos = Data(repeating: 0x80, count: 200 * 200 * 3)
        var cuerpo = Data("%PDF-1.4\n".utf8)
        var posiciones: [Int] = []
        func objeto(_ texto: String, flujo: Data? = nil) {
            posiciones.append(cuerpo.count)
            cuerpo.append(Data("\(posiciones.count) 0 obj\n\(texto)\n".utf8))
            if let flujo {
                cuerpo.append(Data("stream\n".utf8))
                cuerpo.append(flujo)
                cuerpo.append(Data("\nendstream\n".utf8))
            }
            cuerpo.append(Data("endobj\n".utf8))
        }
        objeto("<< /Type /Catalog /Pages 2 0 R >>")
        objeto("<< /Type /Pages /Kids [3 0 R] /Count 1 >>")
        objeto("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /XObject << /Im1 5 0 R >> >> /Contents 4 0 R >>")
        let contenido = Data("q 200 0 0 200 50 50 cm /Im1 Do Q".utf8)
        objeto("<< /Length \(contenido.count) >>", flujo: contenido)
        objeto("<< /Type /XObject /Subtype /Image /Width 200 /Height 200 /BitsPerComponent 8 /ColorSpace [/Lab << /WhitePoint [0.95 1 1.09] >>] /Length \(datos.count) >>", flujo: datos)
        let inicioXref = cuerpo.count
        var xref = "xref\n0 \(posiciones.count + 1)\n0000000000 65535 f \n"
        for p in posiciones { xref += String(format: "%010d 00000 n \n", p) }
        xref += "trailer\n<< /Size \(posiciones.count + 1) /Root 1 0 R >>\nstartxref\n\(inicioXref)\n%%EOF\n"
        cuerpo.append(Data(xref.utf8))
        let url = carpeta.appendingPathComponent("lab.pdf")
        try cuerpo.write(to: url)

        #expect(throws: ErrorExtraer.ilegibles(1)) { try ExtractorImagenes.extraer(url, en: carpeta) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["lab.pdf"])
    }

    @Test func soloLasPaginasElegidasYConPequenas() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let m = try muestra(en: carpeta)

        let r = try ExtractorImagenes.extraer(m.url, opciones: OpcionesExtraer(paginas: [0], minimo: 0), en: carpeta)
        let tamanos = try r.archivos.map { url -> String in
            let i = try leer(url)
            return "\(i.width)x\(i.height)"
        }
        #expect(Set(tamanos) == ["400x300", "150x60", "32x32"])
        #expect(r.pequenas == 0)
        #expect(r.archivos.allSatisfy { $0.lastPathComponent.hasPrefix("pagina-001-") })

        // Una segunda extracción no pisa la primera.
        let otra = try ExtractorImagenes.extraer(m.url, opciones: OpcionesExtraer(paginas: [1]), en: carpeta)
        #expect(otra.carpeta.lastPathComponent == "origen-imagenes (2)")
        #expect(FileManager.default.fileExists(atPath: r.carpeta.path))
    }

    @Test func sinImagenesNoCreaNada() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }

        // Solo texto y formas.
        let url = carpeta.appendingPathComponent("texto.pdf")
        var caja = CGRect(x: 0, y: 0, width: 600, height: 800)
        let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 100, y: 100, width: 200, height: 200))
        ctx.endPDFPage()
        ctx.closePDF()
        #expect(throws: ErrorExtraer.sinImagenes) { try ExtractorImagenes.extraer(url, en: carpeta) }

        // Si todas son más pequeñas que el mínimo, se avisa de cómo sacarlas.
        let m = try muestra(en: carpeta)
        let soloIcono = OpcionesExtraer(paginas: [0], minimo: 500)
        #expect(throws: ErrorExtraer.soloPequenas(3)) { try ExtractorImagenes.extraer(m.url, opciones: soloIcono, en: carpeta) }

        let contenido = try FileManager.default.contentsOfDirectory(atPath: carpeta.path)
        #expect(Set(contenido) == ["texto.pdf", "origen.pdf"])
    }

    @Test func unaPaginaQueNoExisteEsUnError() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let m = try muestra(en: carpeta)
        #expect(throws: ErrorPDF.paginaFueraDeRango(9, total: 3)) {
            try ExtractorImagenes.extraer(m.url, opciones: OpcionesExtraer(paginas: [8]), en: carpeta)
        }
    }
}
