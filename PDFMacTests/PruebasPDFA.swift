import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-pdfa-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func contenido(_ carpeta: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: carpeta.path)) ?? []).sorted()
}

private func veraPDF() throws -> MotorVeraPDF {
    try #require(MotorVeraPDF.localizar(), "Falta veraPDF: brew install verapdf")
}

private let frases = [
    "Revisión programada: refiere mejoría y fiebre ocasional.",
    "Ácido fólico, metotrexato y ibuprofeno según pauta.",
]

/// PDF hecho con Quartz, como los de «Guardar como PDF» de macOS: fuentes
/// TrueType sin ToUnicode.
private func crearPDFQuartz(_ nombre: String, en carpeta: URL, jpeg: Data? = nil, anchoFoto: CGFloat = 300) throws -> URL {
    let base = carpeta.appendingPathComponent("base-\(UUID().uuidString).pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(base as CFURL, mediaBox: &caja, nil))
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
    for n in 0..<2 {
        ctx.beginPDFPage(nil)
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: frases[n], attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
        ]))
        ctx.textPosition = CGPoint(x: 60, y: 760)
        CTLineDraw(linea, ctx)
        if n == 0, let jpeg {
            let fuenteImagen = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
            let imagen = try #require(CGImageSourceCreateImageAtIndex(fuenteImagen, 0, nil))
            ctx.draw(imagen, in: CGRect(x: 60, y: 300, width: anchoFoto, height: anchoFoto * 2 / 3))
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    let destino = carpeta.appendingPathComponent(nombre)
    try FileManager.default.moveItem(at: base, to: destino)
    return destino
}

/// El mismo PDF con título e índice, añadidos con pdfmark de Ghostscript
/// (que tampoco añade ToUnicode a las fuentes).
private func crearPDFConIndice(_ nombre: String, en carpeta: URL) async throws -> URL {
    let base = try crearPDFQuartz("base-\(UUID().uuidString).pdf", en: carpeta)
    let marca = carpeta.appendingPathComponent("marca-\(UUID().uuidString).ps")
    try Data("[/Title (Segunda pagina) /Page 2 /OUT pdfmark\n[/Title (Informe de prueba) /DOCINFO pdfmark\n".utf8).write(to: marca)
    let destino = carpeta.appendingPathComponent(nombre)
    let motor = try #require(MotorGhostscript.localizar())
    _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                                  "-sOutputFile=\(destino.path)", base.path, marca.path])
    try FileManager.default.removeItem(at: base)
    try FileManager.default.removeItem(at: marca)
    return destino
}

/// JPEG de una foto sintética (degradado con ruido), como el de una cámara.
private func jpegFoto() throws -> Data {
    let ancho = 640, alto = 480
    let espacio = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0, space: espacio,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let pixeles = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    var semilla: UInt32 = 7
    for y in 0..<alto {
        for x in 0..<ancho {
            semilla = semilla &* 1_103_515_245 &+ 12345
            let i = (y * ctx.bytesPerRow) + x * 4
            pixeles[i] = UInt8((x * 255) / ancho)
            pixeles[i + 1] = UInt8((y * 255) / alto)
            pixeles[i + 2] = UInt8(truncatingIfNeeded: semilla >> 24)
        }
    }
    let imagen = try #require(ctx.makeImage())
    let datos = NSMutableData()
    let destino = try #require(CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    #expect(CGImageDestinationFinalize(destino))
    return datos as Data
}

/// Un rectángulo en CMYK de dispositivo, que no casa con el perfil sRGB de PDF/A.
private func crearPDFCMYK(en carpeta: URL) async throws -> URL {
    let ps = carpeta.appendingPathComponent("cmyk.ps")
    try Data("%!PS\n0 1 1 0 setcmykcolor 100 100 200 200 rectfill\nshowpage\n".utf8).write(to: ps)
    let destino = carpeta.appendingPathComponent("cmyk.pdf")
    let motor = try #require(MotorGhostscript.localizar())
    _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                                  "-sColorConversionStrategy=LeaveColorUnchanged", "-sOutputFile=\(destino.path)", ps.path])
    try FileManager.default.removeItem(at: ps)
    return destino
}

@Suite(.serialized) struct PruebasPDFA {

    @Test func conservaTextoTituloEIndice() async throws {
        _ = try veraPDF()
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDFConIndice("informe.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("informe-pdfa.pdf")
        let r = try await ConversorPDFA.convertir(origen, en: destino)

        #expect(r.validado)
        #expect(!r.coloresConvertidos)
        #expect(r.caracteresPerdidos == 0)
        let antes = TextoPDF.normalizado(TextoPDF.extraer(origen))
        let despues = TextoPDF.normalizado(TextoPDF.extraer(destino))
        #expect(!antes.isEmpty)
        #expect(antes == despues)
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Informe de prueba")
        #expect(documento.outlineRoot?.child(at: 0)?.label == "Segunda pagina")
        let cabecera = String(decoding: try Data(contentsOf: destino).prefix(8), as: UTF8.self)
        #expect(cabecera == "%PDF-1.7")
        #expect(contenido(carpeta) == ["informe-pdfa.pdf", "informe.pdf"])
    }

    /// Sin la reparación de ToUnicode, Ghostscript deja este texto ilegible.
    @Test func reparadorAnadeToUnicodeALasFuentesDeQuartz() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDFQuartz("informe.pdf", en: carpeta)
        let reparado = carpeta.appendingPathComponent("reparado.pdf")
        let qpdf = try #require(MotorQpdf.localizar())
        let arregladas = try await ReparadorTexto.arreglar(origen, en: reparado, carpeta: carpeta, motor: qpdf)
        #expect(arregladas > 0)
        let antes = TextoPDF.normalizado(TextoPDF.extraer(origen))
        let despues = TextoPDF.normalizado(TextoPDF.extraer(reparado))
        #expect(antes == despues)
        // Una segunda pasada ya no tiene nada que arreglar.
        let otra = carpeta.appendingPathComponent("otra.pdf")
        #expect(try await ReparadorTexto.arreglar(reparado, en: otra, carpeta: carpeta, motor: qpdf) == 0)
        #expect(!FileManager.default.fileExists(atPath: otra.path))
    }

    /// Un PDF guardado desde macOS, con texto y una foto, no debe dar falsos avisos en «Comprimir».
    @Test func comprimirUnPDFDeMacOSNoPierdeTexto() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearPDFQuartz("informe.pdf", en: carpeta, jpeg: try jpegFoto(), anchoFoto: 60)
        #expect(TextoPDF.extraer(origen).contains("metotrexato"))
        var gris = AjustesPersonalizados()
        gris.color = .grises
        let ajustes: [any AjustesGhostscript] = PerfilCompresion.allCases + [gris]
        for (i, ajuste) in ajustes.enumerated() {
            let copia = carpeta.appendingPathComponent("copia-\(i).pdf")
            let r = try await Compresor.comprimir(origen, ajustes: ajuste, en: copia)
            // «Sin pérdida» no toca la foto, así que puede no reducir nada.
            if ajuste as? PerfilCompresion != .sinPerdida { #expect(r.guardado, "ajuste \(i)") }
            if r.guardado { #expect(await Perdidas.avisos(original: origen, copia: copia) == [], "ajuste \(i)") }
        }
    }

    /// Ghostscript quita en PDF/A los enlaces sin la marca «se imprime».
    @Test func conservaLosEnlaces() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = carpeta.appendingPathComponent("enlace.pdf"), destino = carpeta.appendingPathComponent("enlace-pdfa.pdf")
        var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
        let ctx = try #require(CGContext(origen as CFURL, mediaBox: &caja, nil))
        ctx.beginPDFPage(nil)
        ctx.setURL(try #require(URL(string: "https://example.com/guia")) as CFURL, for: CGRect(x: 60, y: 700, width: 200, height: 20))
        ctx.endPDFPage()
        ctx.closePDF()
        #expect(PDFDocument(url: origen)?.page(at: 0)?.annotations.count == 1)
        let r = try await ConversorPDFA.convertir(origen, en: destino)
        #expect(r.validado)
        #expect(PDFDocument(url: destino)?.page(at: 0)?.annotations.first?.url?.absoluteString == "https://example.com/guia")
    }

    @Test func losEnlacesOcultosSeDejan() {
        func enlace(_ f: Int?) -> [String: Any] {
            var d: [String: Any] = ["/Subtype": "/Link", "/Rect": [0, 0, 1, 1]]
            d["/F"] = f
            return d
        }
        #expect(ReparadorTexto.imprimirEnlaces(enlace(2)) == nil)
        #expect(ReparadorTexto.imprimirEnlaces(enlace(4)) == nil)
        #expect((ReparadorTexto.imprimirEnlaces(enlace(nil)) as? [String: Any])?["/F"] as? Int == 4)
        // Metido dentro de la página en vez de en su propio objeto.
        let pagina = ReparadorTexto.imprimirEnlaces(["/Type": "/Page", "/Annots": ["7 0 R", enlace(16)]] as [String: Any]) as? [String: Any]
        let notas = pagina?["/Annots"] as? [Any]
        #expect(notas?.first as? String == "7 0 R")
        #expect((notas?.last as? [String: Any])?["/F"] as? Int == 20)
    }

    @Test func lasFotosJPEGQuedanIntactas() async throws {
        _ = try veraPDF()
        let carpeta = try carpetaTemporal()
        let jpeg = try jpegFoto()
        let origen = try crearPDFQuartz("foto.pdf", en: carpeta, jpeg: jpeg)
        #expect(try Data(contentsOf: origen).range(of: jpeg) != nil, "Quartz debería incrustar el JPEG tal cual")
        let destino = carpeta.appendingPathComponent("foto-pdfa.pdf")
        let r = try await ConversorPDFA.convertir(origen, en: destino)
        #expect(r.validado)
        #expect(try Data(contentsOf: destino).range(of: jpeg) != nil)
    }

    @Test func colorCMYKDeDispositivoPasaARGB() async throws {
        _ = try veraPDF()
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDFCMYK(en: carpeta)
        let destino = carpeta.appendingPathComponent("cmyk-pdfa.pdf")
        let r = try await ConversorPDFA.convertir(origen, en: destino)
        #expect(r.validado)
        #expect(r.coloresConvertidos)
        #expect(try await veraPDF().cumple(destino))
    }

    @Test func sinVeraPDFConvierteAunqueNoValida() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDFQuartz("informe.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("informe-pdfa.pdf")
        let r = try await ConversorPDFA.convertir(origen, en: destino, veraPDF: nil)
        #expect(!r.validado)
        #expect(r.coloresConvertidos)
        #expect(r.caracteresPerdidos == 0)
        if let vera = MotorVeraPDF.localizar() {
            #expect(try await vera.cumple(destino))
        }
    }

    @Test func rechazaLoQueNoSePuedeConvertir() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDFQuartz("informe.pdf", en: carpeta)
        await #expect(throws: ErrorPDF.destinoEsOrigen) {
            try await ConversorPDFA.convertir(origen, en: origen)
        }
        let protegido = carpeta.appendingPathComponent("protegido.pdf")
        try await Contrasenas.proteger(origen, en: protegido, opciones: OpcionesProteccion(abrir: "clave"))
        await #expect(throws: ErrorPDF.protegido("protegido.pdf")) {
            try await ConversorPDFA.convertir(protegido, en: carpeta.appendingPathComponent("p-pdfa.pdf"))
        }
        let roto = carpeta.appendingPathComponent("roto.pdf")
        try Data("%PDF-1.7\nesto no es un PDF".utf8).write(to: roto)
        await #expect(throws: ErrorPDF.noSeAbre("roto.pdf")) {
            try await ConversorPDFA.convertir(roto, en: carpeta.appendingPathComponent("r-pdfa.pdf"))
        }
        #expect(contenido(carpeta) == ["informe.pdf", "protegido.pdf", "roto.pdf"])
    }

    @Test func cancelarNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDFQuartz("informe.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("informe-pdfa.pdf")
        let tarea = Task { try await ConversorPDFA.convertir(origen, en: destino) }
        tarea.cancel()
        await #expect(throws: CancellationError.self) { try await tarea.value }
        #expect(contenido(carpeta) == ["informe.pdf"])
    }

    @Test func cuentaDeCaracteresPerdidos() {
        #expect(TextoPDF.perdidos(original: "Refiere fiebre", resultado: "Reﬁere ﬁebre") == 0)
        #expect(TextoPDF.perdidos(original: "Refiere", resultado: "Reere") == 2)
        #expect(TextoPDF.perdidos(original: "a b", resultado: "ab c") == 0)
    }

    @Test @MainActor func mensajeDelResultado() {
        let url = URL(fileURLWithPath: "/tmp/x-pdfa.pdf")
        let bueno = ResultadoPDFA(destino: url, validado: true, coloresConvertidos: false,
                                  caracteresOriginal: 100, caracteresPerdidos: 0, tamanoOriginal: 1, tamanoNuevo: 2048)
        guard case let .hecho(mensaje, _) = VistaPDFA.estado(de: bueno) else { Issue.record("debería ser .hecho"); return }
        #expect(mensaje.contains("cumple PDF/A-2b"))
        let conPerdida = ResultadoPDFA(destino: url, validado: true, coloresConvertidos: false,
                                       caracteresOriginal: 200, caracteresPerdidos: 3, tamanoOriginal: 1, tamanoNuevo: 2048)
        guard case let .hechoConAviso(aviso, _) = VistaPDFA.estado(de: conPerdida) else { Issue.record("debería avisar"); return }
        #expect(aviso.contains("3 de 200"))
        guard case let .hechoConAviso(formulario, _) = VistaPDFA.estado(de: bueno, avisos: ["se han perdido los marcadores"])
        else { Issue.record("debería avisar"); return }
        #expect(formulario.hasSuffix("cumple PDF/A-2b según veraPDF. Atención: se han perdido los marcadores"))
        guard case let .hechoConAviso(ambos, _) = VistaPDFA.estado(de: conPerdida, avisos: ["se han perdido los marcadores"])
        else { Issue.record("debería avisar"); return }
        #expect(ambos.contains("Atención: se han perdido los marcadores; se han perdido 3 de 200"))
        let sinValidar = ResultadoPDFA(destino: url, validado: false, coloresConvertidos: true,
                                       caracteresOriginal: 100, caracteresPerdidos: 0, tamanoOriginal: 1, tamanoNuevo: 2048)
        guard case let .hechoConAviso(otro, _) = VistaPDFA.estado(de: sinValidar) else { Issue.record("debería avisar"); return }
        #expect(otro.contains("sin validar"))
    }
}
