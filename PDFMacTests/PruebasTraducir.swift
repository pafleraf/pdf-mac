import AppKit
import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpeta() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-traducir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Un PDF escrito a mano: objetos numerados desde 1; el 1 es el catálogo.
private func pdfAMano(_ objetos: [String], en url: URL) throws {
    var datos = Data("%PDF-1.7\n".utf8), sitios: [Int] = []
    for (i, o) in objetos.enumerated() {
        sitios.append(datos.count)
        datos.append(Data("\(i + 1) 0 obj\n\(o)\nendobj\n".data(using: .isoLatin1)!))
    }
    let xref = datos.count
    datos.append(Data("xref\n0 \(objetos.count + 1)\n0000000000 65535 f \n".utf8))
    for s in sitios { datos.append(Data(String(format: "%010d 00000 n \n", s).utf8)) }
    datos.append(Data("trailer\n<< /Size \(objetos.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
    try datos.write(to: url)
}

private func flujo(_ s: String, _ dic: String = "") -> String { "<< \(dic) /Length \(s.data(using: .isoLatin1)!.count) >>\nstream\n\(s)\nendstream" }

/// Página de 400 × 300 con texto en `contenido`, más las páginas que se pidan.
private func paginas(_ contenidos: [String], extra: String = "", grupo: String = "BT /F1 12 Tf 20 20 Td (Grupo comun) Tj ET 0 0 1 rg 20 10 60 4 re f",
                     en url: URL) throws {
    var o = ["<< /Type /Catalog /Pages 2 0 R >>", "", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
             flujo(grupo, "/Type /XObject /Subtype /Form /BBox [0 0 400 300] /Resources << /Font << /F1 3 0 R >> >>")]
    var hijos: [String] = []
    for c in contenidos {
        o.append(flujo(c))
        o.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] \(extra) /Contents \(o.count) 0 R /Resources << /Font << /F1 3 0 R >> /XObject << /G1 4 0 R >> >> >>")
        hijos.append("\(o.count) 0 R")
    }
    o[0] = "<< /Type /Catalog /Pages 2 0 R /Outlines \(o.count + 1) 0 R >>"
    o.append("<< /Type /Outlines /First \(o.count + 2) 0 R /Last \(o.count + 2) 0 R /Count 1 >>")
    o.append("<< /Title (Inicio) /Parent \(o.count) 0 R /Dest [\(hijos[0]) /Fit] >>")
    o[1] = "<< /Type /Pages /Kids [\(hijos.joined(separator: " "))] /Count \(hijos.count) >>"
    try pdfAMano(o, en: url)
}

private func textoDe(_ url: URL, _ pagina: Int = 0) -> String {
    guard let p = PDFDocument(url: url)?.page(at: pagina) else { return "(no se abre)" }
    let t: String? = p.string
    return (t ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
}

private func puntos(_ url: URL, _ pagina: Int = 0) throws -> (bytes: [UInt8], ancho: Int, alto: Int) {
    let p = try #require(PDFDocument(url: url)?.page(at: pagina))
    let caja = p.bounds(for: .cropBox), tumbada = p.rotation % 180 != 0
    let w = Int(tumbada ? caja.height : caja.width), h = Int(tumbada ? caja.width : caja.height)
    var bytes = [UInt8](repeating: 255, count: w * h * 4)
    let c = try #require(CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(.white)
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    p.draw(with: .cropBox, to: c)
    return (bytes, w, h)
}

private func distintos(_ a: (bytes: [UInt8], ancho: Int, alto: Int), _ b: (bytes: [UInt8], ancho: Int, alto: Int), fuera: CGRect? = nil) -> Int {
    var n = 0
    for y in 0..<a.alto { for x in 0..<a.ancho {
        // La primera fila de la imagen es la de arriba.
        if let fuera, fuera.contains(CGPoint(x: CGFloat(x), y: CGFloat(a.alto - 1 - y))) { continue }
        let i = (y * a.ancho + x) * 4
        if (0..<3).contains(where: { abs(Int(a.bytes[i + $0]) - Int(b.bytes[i + $0])) > 8 }) { n += 1 }
    } }
    return n
}

@Suite("Quitar el texto")
struct PruebasQuitarTexto {
    let motor = MotorQpdf.localizar()

    private func quitar(_ url: URL, _ cuales: [Int] = [0]) async throws -> (URL, [Int: TextoQuitado]) {
        let destino = url.deletingLastPathComponent().appendingPathComponent("sin.pdf")
        let r = try await QuitarTexto.quitar(url, paginas: cuales, en: destino, motor: try #require(motor))
        return (destino, r)
    }

    @Test("Quita el texto y deja igual la banda, las líneas y una imagen con «Tj» dentro")
    func quitaSoloTexto() async throws {
        let dir = try carpeta(), url = dir.appendingPathComponent("a.pdf")
        // Imagen de 3 × 1 en gris cuyos bytes son « Tj», y cadenas con paréntesis y barras.
        try paginas(["""
        0.1 0.2 0.6 rg 0 240 400 40 re f
        BT 1 1 1 rg /F1 18 Tf 20 252 Td (Cabecera \\(uno\\) \\\\ Tj) Tj ET
        q 90 0 0 30 280 100 cm BI /W 3 /H 1 /CS /G /BPC 8 ID  Tj EI Q
        0 g BT /F1 12 Tf 14 TL 20 200 Td [(Pri) -20 (mera)] TJ T* <5365> Tj (gunda) ' 1 2 (tercera) " ET % (nada) Tj
        1 0 0 RG 20 90 m 200 90 l S
        """], en: url)
        let (sin, r) = try await quitar(url)
        #expect(r == [0: .quitado])
        #expect(textoDe(sin).isEmpty)
        #expect(PDFDocument(url: sin)?.outlineRoot?.child(at: 0)?.label == "Inicio")
        let antes = try puntos(url), despues = try puntos(sin)
        #expect(distintos(antes, despues) > 200)
        #expect(distintos(antes, despues, fuera: CGRect(x: 15, y: 140, width: 240, height: 135)) == 0)
    }

    @Test("Un grupo que comparten dos páginas solo cambia en la que se pide")
    func grupoCompartido() async throws {
        let dir = try carpeta(), url = dir.appendingPathComponent("a.pdf")
        try paginas(["/G1 Do BT /F1 12 Tf 20 200 Td (Una) Tj ET", "/G1 Do BT /F1 12 Tf 20 200 Td (Dos) Tj ET"], en: url)
        let (sin, r) = try await quitar(url)
        #expect(r == [0: .quitado])
        #expect(textoDe(sin).isEmpty)
        #expect(textoDe(sin, 1).contains("Grupo comun"))
        #expect(distintos(try puntos(url, 1), try puntos(sin, 1)) == 0)
        // La raya azul del grupo sigue en la primera.
        #expect(distintos(try puntos(url), try puntos(sin), fuera: CGRect(x: 15, y: 16, width: 120, height: 200)) == 0)
    }

    @Test("Deja en su sitio el texto que se lee en vertical", arguments: [0, 90, 180, 270])
    func girado(_ giro: Int) async throws {
        let dir = try carpeta(), url = dir.appendingPathComponent("a.pdf")
        // Una escritura derecha en pantalla y otra atravesada, según el giro de la página.
        let (c, s) = [0: (1, 0), 90: (0, 1), 180: (-1, 0), 270: (0, -1)][giro]!
        try paginas(["BT /F1 12 Tf \(c) \(s) \(-s) \(c) 200 150 Tm (Derecho) Tj ET BT /F1 12 Tf \(-s) \(c) \(-c) \(-s) 100 150 Tm (Lateral) Tj ET"],
                    extra: "/Rotate \(giro) /CropBox [20 30 380 290]", en: url)
        let (sin, r) = try await quitar(url)
        #expect(r == [0: .quitado])
        let texto = textoDe(sin)
        #expect(texto.contains("Lateral"))
        #expect(!texto.contains("Derecho"))
    }

    @Test("No toca un escaneo con OCR, un texto usado como recorte ni una página sin texto")
    func rechaza() async throws {
        let dir = try carpeta(), url = dir.appendingPathComponent("a.pdf")
        try paginas(["0.8 g 0 0 400 300 re f BT 3 Tr /F1 12 Tf 20 200 Td (Reconocido) Tj ET",
                     "q BT 7 Tr /F1 60 Tf 20 200 Td (Recorte) Tj ET 1 0 0 rg 0 0 400 300 re f Q", "0.5 g 10 10 50 50 re f"], en: url)
        let (sin, r) = try await quitar(url, [0, 1, 2])
        #expect(r == [0: .escaneada, 1: .noSePuede, 2: .sinTexto])
        for p in 0..<3 { #expect(distintos(try puntos(url, p), try puntos(sin, p)) == 0) }
        #expect(textoDe(sin).contains("Reconocido"))
    }

    @Test("Conserva enlaces y fotos en un PDF hecho con Quartz")
    func conservaLoDemas() async throws {
        let dir = try carpeta(), url = dir.appendingPathComponent("a.pdf"), previo = dir.appendingPathComponent("b.pdf")
        var caja = CGRect(x: 0, y: 0, width: 400, height: 300)
        let c = try #require(CGContext(previo as CFURL, mediaBox: &caja, nil))
        c.beginPDFPage(nil)
        let foto = try #require(CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for i in 0..<8 { foto.setFillColor(CGColor(srgbRed: CGFloat(i) / 8, green: 0.4, blue: 0.7, alpha: 1)); foto.fill(CGRect(x: i * 10, y: 0, width: 10, height: 60)) }
        c.draw(try #require(foto.makeImage()), in: CGRect(x: 200, y: 50, width: 160, height: 120))
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Texto inventado", attributes: [.font: NSFont.systemFont(ofSize: 14)])), c)
        c.endPDFPage()
        c.closePDF()
        let d = try #require(PDFDocument(url: previo)), p = try #require(d.page(at: 0))
        let enlace = PDFAnnotation(bounds: CGRect(x: 0, y: 0, width: 90, height: 16), forType: .link, withProperties: nil)
        enlace.url = URL(string: "https://example.org")
        p.addAnnotation(enlace)
        #expect(d.write(to: url))

        let (sin, r) = try await quitar(url)
        #expect(r == [0: .quitado])
        let fin = try #require(PDFDocument(url: sin))
        #expect(fin.page(at: 0)?.annotations.first?.url?.absoluteString == "https://example.org")
        #expect(textoDe(sin).isEmpty)
        #expect(distintos(try puntos(url), try puntos(sin), fuera: CGRect(x: 0, y: -5, width: 150, height: 25)) == 0)
    }
}

/// Pone delante el idioma y guarda lo que se le pide.
private final class TraductorDeMentira: Traductor, @unchecked Sendable {
    let hacer: @Sendable (String) -> String
    var pedidos: [[TrozoTexto]] = []
    init(_ hacer: @escaping @Sendable (String) -> String) { self.hacer = hacer }
    func traducir(_ textos: [[TrozoTexto]]) -> AsyncThrowingStream<(Int, [TrozoTexto]), any Error> {
        pedidos = textos
        return AsyncThrowingStream { s in
            // Al revés: el orden de llegada no importa.
            for (i, t) in textos.enumerated().reversed() { s.yield((i, t.map { TrozoTexto(texto: hacer($0.texto), negrita: $0.negrita, cursiva: $0.cursiva) })) }
            s.finish()
        }
    }
}

@Suite("Traducir PDF")
@MainActor
struct PruebasTraducir {
    private func preparar(_ url: URL, _ paginas: [Int] = [0]) async throws -> DocumentoTraducible {
        try await Traduccion.preparar(url, paginas: paginas, en: url.deletingLastPathComponent())
    }

    private func bloque(_ d: DocumentoTraducible, _ t: String) throws -> BloqueTexto {
        try #require(d.bloques.first { BloqueTexto.plano($0.original).contains(t) }, "falta «\(t)» en \(d.bloques.map { BloqueTexto.plano($0.original) })")
    }

    private func traducidos(_ d: DocumentoTraducible, _ hacer: @escaping @Sendable (String) -> String) async throws -> [BloqueTexto] {
        var b = d.bloques
        try await Traduccion.traducir(b, con: TraductorDeMentira(hacer)) { ids, t in for i in ids { b[i].texto = t } }
        return b
    }

    /// Una página inventada con lo que suele dar problemas.
    private func muestra(_ url: URL) throws {
        try paginas(["""
        0.1 0.2 0.6 rg 0 250 400 50 re f
        BT 1 1 1 rg /F1 18 Tf 1 0 0 1 143.5 268 Tm (Annual report) Tj ET
        0 g BT /F1 11 Tf 14 TL 30 225 Td (The imaginary library opened its doors to the) Tj T* (visitors on Monday morning and closed them) Tj T* (late in the afternoon.) Tj ET
        0.5 G 30 120 300 40 re S 30 140 m 330 140 l S 180 120 m 180 160 l S
        BT /F1 11 Tf 1 0 0 1 36 146 Tm (Visitors) Tj ET BT /F1 11 Tf 1 0 0 1 36 126 Tm (Loans) Tj ET
        BT /F1 11 Tf 1 0 0 1 297 146 Tm (1,250) Tj ET BT /F1 11 Tf 1 0 0 1 306 126 Tm (320) Tj ET
        BT /F1 1 Tf 9 0 0 9 30 20 Tm (Page 7) Tj ET
        """], en: url)
    }

    @Test("Cada letra va a un bloque, con su color, su sitio y sus números sin traducir")
    func bloques() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try muestra(url)
        let d = try await preparar(url)
        #expect(d.intactas.isEmpty)
        func letras(_ s: String) -> [Character] { s.filter { !$0.isWhitespace }.sorted() }
        #expect(letras(d.bloques.map { BloqueTexto.plano($0.original) }.joined()) == letras(textoDe(url)))

        let titulo = try bloque(d, "Annual report")
        #expect(titulo.color.rojo > 0.9 && titulo.color.azul > 0.9)
        #expect(titulo.alineacion == .centro)
        #expect(abs(titulo.base - 268) < 0.5)
        let parrafo = try bloque(d, "imaginary library")
        #expect(BloqueTexto.plano(parrafo.original) == "The imaginary library opened its doors to the visitors on Monday morning and closed them late in the afternoon.")
        #expect(parrafo.lineas == 3)
        #expect(abs(parrafo.interlinea - 14) < 0.5)
        #expect(parrafo.color.rojo < 0.15)
        let cifra = try bloque(d, "1,250")
        #expect(!cifra.traducible)
        #expect(cifra.alineacion == .derecha)
        #expect(cifra.hueco.minX > 179)
        #expect(try bloque(d, "Visitors").hueco.maxX < 181)
        #expect(abs(try bloque(d, "Page 7").tamano - 9) < 0.5)
    }

    @Test("No junta elementos de lista, columnas sin rayas ni las líneas de una dirección")
    func separa() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas(["""
        BT /F1 11 Tf 14 TL 40 270 Td (\\225 Longer opening hours) Tj T* (\\225 A new room for the children) Tj T* (2. Free wireless access) Tj ET
        BT /F1 11 Tf 1 0 0 1 40 190 Tm (Reading) Tj ET BT /F1 11 Tf 1 0 0 1 160 190 Tm (Morning) Tj ET
        BT /F1 11 Tf 1 0 0 1 40 176 Tm (Delivery) Tj ET BT /F1 11 Tf 1 0 0 1 160 176 Tm (Evening) Tj ET
        0.1 0.2 0.6 rg 40 120 60 18 re f 102 120 60 18 re f 1 g BT /F1 11 Tf 1 0 0 1 60 125 Tm (Visitors) Tj ET BT /F1 11 Tf 1 0 0 1 106 125 Tm (Changes) Tj ET
        0 g BT /F1 11 Tf 13 TL 1 0 0 1 40 80 Tm (Imaginary Library of the North) Tj T* (Invented Street) Tj T* (Nowhere) Tj ET
        """], en: url)
        let textos = Set(try await preparar(url).bloques.map { BloqueTexto.plano($0.original) })
        let faltan = ["Longer opening hours", "A new room for the children", "2.", "Free wireless access", "Reading", "Morning", "Delivery", "Evening",
                  "Visitors", "Changes", "Imaginary Library of the North", "Invented Street", "Nowhere"].filter { !textos.contains($0) }
        #expect(faltan == [], "Hay \(textos.sorted())")
    }

    @Test("La copia lleva la traducción y no el original, sin tocar lo demás")
    func guarda() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf"), destino = url.deletingLastPathComponent().appendingPathComponent("a-es.pdf")
        try muestra(url)
        let antes = try Data(contentsOf: url)
        let d = try await preparar(url)
        let b = try await traducidos(d) { $0.replacingOccurrences(of: "Annual report", with: "Informe anual").replacingOccurrences(of: "Visitors", with: "Visitantes ñ") }
        try Escritura.guardar(d, bloques: b, en: destino)
        let t = textoDe(destino)
        #expect(t.contains("Informe anual") && t.contains("Visitantes ñ") && t.contains("1,250"))
        #expect(!t.contains("Annual"))
        #expect(PDFDocument(url: destino)?.outlineRoot?.child(at: 0)?.label == "Inicio")
        #expect(try Data(contentsOf: url) == antes)
        // Con el mismo texto, las letras caen casi donde estaban.
        let igual = url.deletingLastPathComponent().appendingPathComponent("igual.pdf")
        try Escritura.guardar(d, bloques: d.bloques, en: igual)
        #expect(distintos(try puntos(url), try puntos(igual)) < distintos(try puntos(url), try puntos(d.sinTexto)) / 2)
    }

    @Test("Si la traducción es más larga baja la letra, y si ni así cabe lo dice")
    func ajuste() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try muestra(url)
        let d = try await preparar(url)
        var celda = try bloque(d, "Loans")
        #expect(Escritura.componer(celda).escala == 1)
        celda.texto = [TrozoTexto(texto: "Préstamos de libros a domicilio")]
        let c = Escritura.componer(celda)
        #expect(c.escala < 1 && c.escala >= Escritura.escalaMinima)
        #expect(!c.desborda)
        celda.texto = [TrozoTexto(texto: String(repeating: "Préstamos de libros ", count: 20))]
        #expect(Escritura.componer(celda).desborda)
    }

    @Test("Traduce una vez los textos repetidos y conserva la negrita de una corrección")
    func repetidos() async throws {
        let base = BloqueTexto(id: 0, pagina: 0, original: [.init(texto: "Report", negrita: true)], texto: [], marco: .zero, hueco: .zero, base: 0, tamano: 10,
                               interlinea: 12, lineas: 1, serif: false, alineacion: .izquierda)
        var bloques = [base, base, base]
        bloques[1].id = 1
        bloques[2].id = 2
        bloques[2].original = [.init(texto: "12,5 %")]
        let traductor = TraductorDeMentira { "[\($0)]" }
        var vistos: [Int] = []
        try await Traduccion.traducir(bloques, con: traductor) { ids, t in
            vistos += ids
            #expect(t == [.init(texto: "[Report]", negrita: true)])
        }
        #expect(traductor.pedidos.count == 1)
        #expect(vistos.sorted() == [0, 1])
        #expect(base.corregido("Informe") == [.init(texto: "Informe", negrita: true)])
        #expect(TraductorApple.trozos(TraductorApple.conEstilo([.init(texto: "a "), .init(texto: "b", negrita: true, cursiva: true)])) == [.init(texto: "a "), .init(texto: "b", negrita: true, cursiva: true)])
    }

    @Test("Avisa de las páginas que no toca y no inventa trabajo si no hay texto")
    func intactas() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas(["BT /F1 12 Tf 30 200 Td (Some words to translate) Tj ET", "0.8 g 0 0 400 300 re f BT 3 Tr /F1 12 Tf 20 200 Td (Scanned words) Tj ET",
                     "0.5 g 10 10 50 50 re f", "BT /F1 12 Tf 0 1 -1 0 200 40 Tm (Sideways words on the page) Tj ET"], en: url)
        let d = try await preparar(url, [0, 1, 2, 3])
        #expect(d.intactas == [1: .escaneada, 2: .sinTexto, 3: .tumbada])
        #expect(Set(d.bloques.map(\.pagina)) == [0])
        await #expect(throws: ErrorTraduccion.nadaQueTraducir("a.pdf", nil)) { try await preparar(url, [1, 2]) }
        await #expect(throws: ErrorTraduccion.nadaQueTraducir("a.pdf", .tumbada)) { try await preparar(url, [3]) }
    }
}
