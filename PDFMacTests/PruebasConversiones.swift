import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-conv-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func contenido(_ carpeta: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: carpeta.path)) ?? []).sorted()
}

/// PDF con páginas de los tamaños dados; cada una lleva un cuadro rojo en la esquina inferior izquierda.
private func crearPDF(_ nombre: String, tamanos: [CGSize], en carpeta: URL) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(origin: .zero, size: tamanos[0])
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for tamano in tamanos {
        var c = CGRect(origin: .zero, size: tamano)
        let datos = withUnsafeBytes(of: &c) { Data($0) } as CFData
        ctx.beginPDFPage([kCGPDFContextMediaBox: datos] as CFDictionary)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

/// Imagen de 400 × 300 con cuatro cuadrantes de colores distintos.
/// Arriba a la izquierda rojo, arriba a la derecha verde, abajo a la izquierda azul, abajo a la derecha amarillo.
private func imagenCuadrantes(ancho: Int = 400, alto: Int = 300, alfa: Bool = false) throws -> CGImage {
    let espacio = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0, space: espacio,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let w = CGFloat(ancho) / 2, h = CGFloat(alto) / 2
    let colores: [(CGFloat, CGFloat, CGFloat, CGRect)] = [
        (1, 0, 0, CGRect(x: 0, y: h, width: w, height: h)),
        (0, 1, 0, CGRect(x: w, y: h, width: w, height: h)),
        (0, 0, 1, CGRect(x: 0, y: 0, width: w, height: h)),
        (1, 1, 0, CGRect(x: w, y: 0, width: w, height: h)),
    ]
    for (r, g, b, rect) in colores {
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: alfa ? 0.5 : 1))
        ctx.fill(rect)
    }
    return try #require(ctx.makeImage())
}

private func guardarImagen(_ imagenes: [CGImage], como tipo: UTType, en url: URL, propiedades: [CFString: Any] = [:]) throws -> URL {
    let destino = try #require(CGImageDestinationCreateWithURL(url as CFURL, tipo.identifier as CFString, imagenes.count, nil))
    for imagen in imagenes { CGImageDestinationAddImage(destino, imagen, propiedades as CFDictionary) }
    #expect(CGImageDestinationFinalize(destino))
    return url
}

private func tamanoArchivo(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
}

/// Color RGB (0-255) de un píxel, contando desde arriba a la izquierda.
private func pixel(_ imagen: CGImage, x: Int, y: Int) throws -> [Int] {
    let espacio = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    var datos = [UInt8](repeating: 0, count: 4)
    let ctx = try #require(CGContext(data: &datos, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: espacio,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.draw(imagen, in: CGRect(x: -x, y: -(imagen.height - 1 - y), width: imagen.width, height: imagen.height))
    return datos.prefix(3).map(Int.init)
}

/// Compara un color con otro admitiendo diferencias de compresión.
private func parecido(_ a: [Int], _ b: [Int], tolerancia: Int = 40) -> Bool {
    zip(a, b).allSatisfy { abs($0 - $1) <= tolerancia }
}

private func colorEsquinas(_ imagen: CGImage) throws -> [[Int]] {
    let m = 10
    return try [
        pixel(imagen, x: m, y: m), pixel(imagen, x: imagen.width - m, y: m),
        pixel(imagen, x: m, y: imagen.height - m), pixel(imagen, x: imagen.width - m, y: imagen.height - m),
    ]
}

// MARK: - PDF a imagen

@Suite struct PruebasPDFAImagen {
    @Test func calculaPixelesSegunResolucionYGiro() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("a.pdf", tamanos: [CGSize(width: 300, height: 400)], en: carpeta)
        let documento = try #require(PDFDocument(url: url))
        let pagina = try #require(documento.page(at: 0))
        let a = Conversiones.pixeles(de: pagina, ppp: 150)
        #expect(a.ancho == 625 && a.alto == 833)
        pagina.rotation = 90
        let b = Conversiones.pixeles(de: pagina, ppp: 150)
        #expect(b.ancho == 833 && b.alto == 625)
    }

    @Test func exportaVariasPaginasEnSubcarpeta() throws {
        let carpeta = try carpetaTemporal()
        let tamanos = Array(repeating: CGSize(width: 300, height: 400), count: 12)
        let url = try crearPDF("informe.pdf", tamanos: tamanos, en: carpeta)
        let creados = try Conversiones.pdfAImagenes(url, paginas: [1, 3, 12], formato: .jpg, ppp: 150, carpeta: carpeta)
        #expect(creados.map(\.lastPathComponent) == ["informe-p01.jpg", "informe-p03.jpg", "informe-p12.jpg"])
        #expect(creados.allSatisfy { $0.deletingLastPathComponent().lastPathComponent == "informe" })
        let fuente = try #require(CGImageSourceCreateWithURL(creados[0] as CFURL, nil))
        let propiedades = try #require(CGImageSourceCopyPropertiesAtIndex(fuente, 0, nil) as? [CFString: Any])
        #expect(propiedades[kCGImagePropertyPixelWidth] as? Int == 625)
        #expect(propiedades[kCGImagePropertyPixelHeight] as? Int == 833)
        #expect((propiedades[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue == 150)
    }

    @Test func unaPaginaVaSueltaYSinPisarNada() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("doc.pdf", tamanos: [CGSize(width: 100, height: 100), CGSize(width: 100, height: 100)], en: carpeta)
        let primera = try Conversiones.pdfAImagenes(url, paginas: [2], formato: .png, ppp: 72, carpeta: carpeta)
        let segunda = try Conversiones.pdfAImagenes(url, paginas: [2], formato: .png, ppp: 72, carpeta: carpeta)
        #expect(primera.map(\.lastPathComponent) == ["doc-p2.png"])
        #expect(segunda.map(\.lastPathComponent) == ["doc-p2 (2).png"])
    }

    @Test func fondoBlancoYCajaDeRecorteDesplazada() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("c.pdf", tamanos: [CGSize(width: 400, height: 400)], en: carpeta)
        let documento = try #require(PDFDocument(url: url))
        let pagina = try #require(documento.page(at: 0))
        // Recorte que empieza a mitad del cuadro rojo (0-50): el rojo debe quedar abajo a la izquierda.
        pagina.setBounds(CGRect(x: 25, y: 25, width: 200, height: 100), for: .cropBox)
        let imagen = try Conversiones.renderizar(pagina, numero: 1, ppp: 72)
        #expect(imagen.width == 200 && imagen.height == 100)
        #expect(parecido(try pixel(imagen, x: 5, y: 95), [255, 0, 0]))
        #expect(parecido(try pixel(imagen, x: 150, y: 20), [255, 255, 255]))
    }

    @Test func paginaGiradaSaleGirada() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("g.pdf", tamanos: [CGSize(width: 400, height: 200)], en: carpeta)
        let documento = try #require(PDFDocument(url: url))
        let pagina = try #require(documento.page(at: 0))
        pagina.rotation = 90
        let imagen = try Conversiones.renderizar(pagina, numero: 1, ppp: 72)
        #expect(imagen.width == 200 && imagen.height == 400)
        // Girada 90° a la derecha, la esquina inferior izquierda pasa a la superior izquierda.
        #expect(parecido(try pixel(imagen, x: 5, y: 5), [255, 0, 0]))
        #expect(parecido(try pixel(imagen, x: 5, y: 395), [255, 255, 255]))
    }

    @Test func paginaEnormeFallaYBorraLoCreado() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("e.pdf", tamanos: [CGSize(width: 100, height: 100), CGSize(width: 5000, height: 5000)], en: carpeta)
        #expect(throws: ErrorConversion.demasiadoGrande(pagina: 2, ppp: 600)) {
            try Conversiones.pdfAImagenes(url, paginas: [1, 2], formato: .jpg, ppp: 600, carpeta: carpeta)
        }
        #expect(contenido(carpeta) == ["e.pdf"])
    }

    @Test func cancelarNoDejaNada() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("x.pdf", tamanos: [CGSize(width: 100, height: 100), CGSize(width: 100, height: 100)], en: carpeta)
        let senal = Cancelacion()
        #expect(throws: ErrorConversion.cancelada) {
            try Conversiones.pdfAImagenes(url, paginas: [1, 2], formato: .jpg, ppp: 72, carpeta: carpeta, cancelacion: senal) { hechas in
                if hechas == 1 { senal.cancelar() }
            }
        }
        #expect(contenido(carpeta) == ["x.pdf"])
    }

    @Test func paginaFueraDeRango() throws {
        let carpeta = try carpetaTemporal()
        let url = try crearPDF("r.pdf", tamanos: [CGSize(width: 100, height: 100)], en: carpeta)
        #expect(throws: ErrorPDF.paginaFueraDeRango(3, total: 1)) {
            try Conversiones.pdfAImagenes(url, paginas: [3], formato: .jpg, ppp: 72, carpeta: carpeta)
        }
    }

    @Test func cmykSaleEnRGB() throws {
        let corpus = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("pruebas/corpus/generados/05-cmyk-imprenta.pdf")
        let carpeta = try carpetaTemporal()
        let creados = try Conversiones.pdfAImagenes(corpus, paginas: [1], formato: .jpg, ppp: 72, carpeta: carpeta)
        let fuente = try #require(CGImageSourceCreateWithURL(creados[0] as CFURL, nil))
        let propiedades = try #require(CGImageSourceCopyPropertiesAtIndex(fuente, 0, nil) as? [CFString: Any])
        #expect(propiedades[kCGImagePropertyColorModel] as? String == (kCGImagePropertyColorModelRGB as String))
    }
}

// MARK: - Imagen a PDF

@Suite struct PruebasImagenAPDF {
    @Test func jpegEntraSinRecomprimir() throws {
        let carpeta = try carpetaTemporal()
        let jpg = try guardarImagen([imagenCuadrantes(ancho: 1600, alto: 1200)], como: .jpeg,
                                    en: carpeta.appendingPathComponent("foto.jpg"),
                                    propiedades: [kCGImageDestinationLossyCompressionQuality: 0.8])
        let destino = carpeta.appendingPathComponent("salida.pdf")
        #expect(try Conversiones.imagenesAPDF([jpg], opciones: .init(), en: destino) == 1)
        let analisis = try Analizador.analizar(destino)
        let imagen = try #require(analisis.imagenes.first)
        #expect(imagen.compresion == .jpeg)
        #expect(imagen.ancho == 1600 && imagen.alto == 1200)
        // Los datos del JPEG son los mismos que los del archivo (salvo la cabecera EXIF/JFIF).
        #expect(abs(Int(imagen.bytes) - tamanoArchivo(jpg)) < 2000)
        #expect(contenido(carpeta) == ["foto.jpg", "salida.pdf"])
    }

    @Test func heicPasaAJPEGYPNGSinPerdida() throws {
        let carpeta = try carpetaTemporal()
        let heic = try guardarImagen([imagenCuadrantes()], como: .heic, en: carpeta.appendingPathComponent("a.heic"))
        let png = try guardarImagen([imagenCuadrantes(alfa: true)], como: .png, en: carpeta.appendingPathComponent("b.png"))
        let destino = carpeta.appendingPathComponent("salida.pdf")
        #expect(try Conversiones.imagenesAPDF([heic, png], opciones: .init(), en: destino) == 2)
        let compresiones = try Analizador.analizar(destino).imagenes.map(\.compresion)
        #expect(compresiones.first == .jpeg)
        #expect(compresiones.dropFirst().allSatisfy { $0 == .flate })
    }

    @Test func tiffDeVariasPaginas() throws {
        let carpeta = try carpetaTemporal()
        let tiff = try guardarImagen([imagenCuadrantes(), imagenCuadrantes(), imagenCuadrantes()], como: .tiff,
                                     en: carpeta.appendingPathComponent("escaneo.tiff"))
        let destino = carpeta.appendingPathComponent("salida.pdf")
        #expect(try Conversiones.imagenesAPDF([tiff], opciones: .init(), en: destino) == 3)
        #expect(PDFDocument(url: destino)?.pageCount == 3)
    }

    @Test func ajustadaUsaLaResolucionDeLaImagen() throws {
        let carpeta = try carpetaTemporal()
        let escaneo = try guardarImagen([imagenCuadrantes(ancho: 600, alto: 900)], como: .png,
                                        en: carpeta.appendingPathComponent("e.png"),
                                        propiedades: [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300])
        // Otro tamaño: Quartz guarda una sola vez dos imágenes idénticas.
        let movil = try guardarImagen([imagenCuadrantes(ancho: 400, alto: 600)], como: .png,
                                      en: carpeta.appendingPathComponent("m.png"),
                                      propiedades: [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72])
        let destino = carpeta.appendingPathComponent("salida.pdf")
        try Conversiones.imagenesAPDF([escaneo, movil], opciones: .init(tamano: .ajustado), en: destino)
        let documento = try #require(PDFDocument(url: destino))
        let a = try #require(documento.page(at: 0)).bounds(for: .mediaBox).size
        let b = try #require(documento.page(at: 1)).bounds(for: .mediaBox).size
        #expect(abs(a.width - 144) < 0.5 && abs(a.height - 216) < 0.5)   // 600 px a 300 ppp = 2 pulgadas
        #expect(abs(b.width - 192) < 0.5 && abs(b.height - 288) < 0.5)   // 72 ppp no se cree: se supone 150
        let resoluciones = try Analizador.analizar(destino).imagenes.compactMap { $0.ppp.map { Int($0.rounded()) } }
        #expect(resoluciones.sorted() == [150, 300])
    }

    @Test func colocaEnA4SinAmpliarYConMargen() {
        let a4 = Conversiones.OpcionesPagina(tamano: .a4, margen: .grande)
        // Foto apaisada grande: página apaisada y la imagen reducida al hueco.
        let (p1, r1) = Conversiones.colocar(ancho: 4000, alto: 3000, ppp: 150, opciones: a4)
        #expect(p1.width > p1.height)
        #expect(r1.minX >= 40 - 0.01 && r1.maxX <= p1.width - 40 + 0.01 && r1.minY >= 40 - 0.01)
        // Imagen pequeña: se centra a su tamaño, sin ampliar.
        let (p2, r2) = Conversiones.colocar(ancho: 150, alto: 150, ppp: 150, opciones: a4)
        #expect(p2.width < p2.height)
        #expect(abs(r2.width - 72) < 0.01 && abs(r2.midX - p2.width / 2) < 0.01)
    }

    /// Las ocho orientaciones EXIF deben verse igual que como las muestra el sistema,
    /// tanto por el camino directo (TIFF, JPEG) como por el que pasa a JPEG (HEIC).
    @Test(arguments: 1...8, ["tiff", "jpg", "heic"])
    func respetaOrientacionEXIF(_ orientacion: Int, _ ext: String) throws {
        let carpeta = try carpetaTemporal()
        let tipo = try #require(UTType(filenameExtension: ext))
        let archivo = try guardarImagen([imagenCuadrantes()], como: tipo, en: carpeta.appendingPathComponent("o.\(ext)"),
                                        propiedades: [kCGImagePropertyOrientation: orientacion])
        let destino = carpeta.appendingPathComponent("o.pdf")
        try Conversiones.imagenesAPDF([archivo], opciones: .init(tamano: .ajustado), en: destino)
        let documento = try #require(PDFDocument(url: destino))
        let pagina = try #require(documento.page(at: 0))
        let resultado = try Conversiones.renderizar(pagina, numero: 1, ppp: 150)

        let fuente = try #require(CGImageSourceCreateWithURL(archivo as CFURL, nil))
        let esperada = try #require(CGImageSourceCreateThumbnailAtIndex(fuente, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 400,
        ] as CFDictionary))
        #expect((resultado.width > resultado.height) == (esperada.width > esperada.height))
        let obtenidos = try colorEsquinas(resultado)
        let esperados = try colorEsquinas(esperada)
        for (o, e) in zip(obtenidos, esperados) { #expect(parecido(o, e), "orientación \(orientacion), \(ext)") }
    }

    @Test func pngDe72PuntoAlgoSeTomaComo72() throws {
        let carpeta = try carpetaTemporal()
        let png = try guardarImagen([imagenCuadrantes(ancho: 300, alto: 300)], como: .png, en: carpeta.appendingPathComponent("p.png"),
                                    propiedades: [kCGImagePropertyDPIWidth: 72.009, kCGImagePropertyDPIHeight: 72.009])
        let preparada = try #require(try Conversiones.leerImagenes(png).first)
        #expect(preparada.ppp == Conversiones.pppSupuesta)
    }

    @Test func archivoQueNoEsImagenNoDejaNada() throws {
        let carpeta = try carpetaTemporal()
        let falso = carpeta.appendingPathComponent("nota.jpg")
        try Data("no soy una imagen".utf8).write(to: falso)
        #expect(throws: ErrorConversion.imagenNoLegible("nota.jpg")) {
            try Conversiones.imagenesAPDF([falso], opciones: .init(), en: carpeta.appendingPathComponent("s.pdf"))
        }
        #expect(contenido(carpeta) == ["nota.jpg"])
    }

    @Test func cancelarNoDejaNada() throws {
        let carpeta = try carpetaTemporal()
        let png = try guardarImagen([imagenCuadrantes()], como: .png, en: carpeta.appendingPathComponent("a.png"))
        let senal = Cancelacion()
        #expect(throws: ErrorConversion.cancelada) {
            try Conversiones.imagenesAPDF([png, png], opciones: .init(), en: carpeta.appendingPathComponent("s.pdf"),
                                          cancelacion: senal) { _ in senal.cancelar() }
        }
        #expect(contenido(carpeta) == ["a.png"])
    }
}
