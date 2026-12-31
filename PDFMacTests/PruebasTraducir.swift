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

    @Test("Quita el texto aunque los datos de la página den barras en base64")
    func barras() async throws {
        let dir = try carpeta(), url = dir.appendingPathComponent("a.pdf")
        // Con tres desplazamientos, alguno de los «?» cae donde da una barra.
        try paginas(["", " ", "  "].map { "%\($0)????\nBT /F1 12 Tf 20 200 Td (Que?) Tj ET 20 90 50 5 re f" }, en: url)
        let (sin, r) = try await quitar(url, [0, 1, 2])
        #expect(r == [0: .quitado, 1: .quitado, 2: .quitado])
        for p in 0..<3 { #expect(textoDe(sin, p).isEmpty) }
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
    private func preparar(_ url: URL, _ paginas: [Int] = [0]) async throws -> DocumentoEnBloques {
        try await Traduccion.preparar(url, paginas: paginas, en: url.deletingLastPathComponent())
    }

    private func bloque(_ d: DocumentoEnBloques, _ t: String) throws -> BloqueTexto {
        try #require(d.bloques.first { BloqueTexto.plano($0.original).contains(t) }, "falta «\(t)» en \(d.bloques.map { BloqueTexto.plano($0.original) })")
    }

    private func traducidos(_ d: DocumentoEnBloques, _ hacer: @escaping @Sendable (String) -> String) async throws -> [BloqueTexto] {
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

@Suite("Editar texto")
@MainActor
struct PruebasEditarTexto {
    private let motor = MotorQpdf.localizar()

    private func leer(_ url: URL, _ pagina: Int = 0) async throws -> PaginaEditable {
        try await EdicionTexto.leer(url, pagina: pagina, en: url.deletingLastPathComponent())
    }

    private func bloque(_ p: PaginaEditable, _ t: String) throws -> BloqueTexto {
        try #require(p.bloques.first { BloqueTexto.plano($0.original).contains(t) }, "falta «\(t)» en \(p.bloques.map { BloqueTexto.plano($0.original) })")
    }

    private func cambio(_ b: BloqueTexto, _ nuevo: String) -> CambioTexto {
        var c = CambioTexto(b)
        c.escribir(nuevo, siVacio: TrozoTexto(texto: ""))
        return c
    }

    /// Las órdenes de dibujo de una página, tal cual.
    private func contenido(_ url: URL, _ pagina: Int) -> Data? {
        var flujo: CGPDFStreamRef?, formato = CGPDFDataFormat.raw
        guard let d = CGPDFDocument(url as CFURL)?.page(at: pagina + 1)?.dictionary, CGPDFDictionaryGetStream(d, "Contents", &flujo), let flujo else { return nil }
        return CGPDFStreamCopyData(flujo, &formato) as Data?
    }

    /// Guarda cambiando los textos que contienen cada clave.
    private func guardar(_ url: URL, _ p: PaginaEditable, _ nuevos: [String: String]) async throws -> URL {
        let destino = url.deletingLastPathComponent().appendingPathComponent("editado-\(UUID().uuidString).pdf")
        var cambios: [ClaveTexto: CambioTexto] = [:]
        for (t, n) in nuevos {
            let b = try bloque(p, t)
            cambios[ClaveTexto(pagina: p.pagina, bloque: b.id)] = cambio(b, n)
        }
        try await EdicionTexto.guardar(url, paginas: [p], cambios: cambios, en: destino)
        return destino
    }

    private let muestra = """
        0.1 0.2 0.6 rg 0 250 400 50 re f BT 1 1 1 rg /F1 18 Tf 1 0 0 1 30 268 Tm (Informe anual) Tj ET
        0 g BT /F1 11 Tf 14 TL 30 225 Td (La biblioteca imaginaria abre sus puertas a los) Tj T* (visitantes el lunes por la manana y las cierra) Tj (muy tarde.) ' ET
        BT /F1 11 Tf 1 0 0 1 30 150 Tm (Fecha: 3 de mayo) Tj ET BT /F1 11 Tf 1 0 0 1 220 150 Tm (Sala 12) Tj ET
        q 1 0 0 RG 20 100 m 380 100 l S Q /G1 Do
        """

    @Test("Numera los escritos con su sitio, también dentro de un grupo, y quita solo los que se piden")
    func escritos() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf"), sin = url.deletingLastPathComponent().appendingPathComponent("sin.pdf")
        try paginas(["BT /F1 10 Tf 12 TL 30 200 Td (Uno) Tj ( seguido) Tj T* (Dos) Tj (Tres) ' 0 -20 TD (Cuatro) Tj T* (Cinco) Tj ET q 2 0 0 2 10 10 cm /G1 Do Q"], en: url)
        let motor = try #require(motor)
        let e = try await QuitarTexto.escritos(url, pagina: 0, motor: motor)
        #expect(e.map(\.inicio) == [CGPoint(x: 30, y: 200), .init(x: 30, y: 188), .init(x: 30, y: 176), .init(x: 30, y: 156), .init(x: 30, y: 136), .init(x: 50, y: 50)])
        #expect(e.map(\.tamano) == [10, 10, 10, 10, 10, 24])
        let r = try await QuitarTexto.quitar(url, paginas: [0], solo: [0: [0, 3, 5]], en: sin, motor: motor)
        #expect(r == [0: .quitado])
        #expect(textoDe(sin).split(whereSeparator: \.isWhitespace) == ["Dos", "Tres", "Cinco"])
    }

    @Test("Solo cambia el texto corregido: lo demás, la otra página y el original quedan igual")
    func soloEse() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas([muestra, "/G1 Do " + muestra], en: url)
        let antes = try Data(contentsOf: url), p = try await leer(url)
        #expect(p.intacta == nil)
        for b in p.bloques { #expect(try await EdicionTexto.seSepara(p, b.id), "\(BloqueTexto.plano(b.original))") }
        let hecho = try await guardar(url, p, ["Fecha": "Fecha: 14 de junio"])
        let t = textoDe(hecho)
        #expect(t.contains("Fecha: 14 de junio") && t.contains("Sala 12") && t.contains("biblioteca imaginaria"))
        #expect(!t.contains("3 de mayo"))
        #expect(distintos(try puntos(url), try puntos(hecho)) > 20)
        #expect(distintos(try puntos(url), try puntos(hecho), fuera: CGRect(x: 28, y: 145, width: 110, height: 17)) == 0)
        #expect(distintos(try puntos(url, 1), try puntos(hecho, 1)) == 0)
        #expect(contenido(hecho, 1) == contenido(url, 1))
        #expect(PDFDocument(url: hecho)?.outlineRoot?.child(at: 0)?.label == "Inicio")
        #expect(try Data(contentsOf: url) == antes)
    }

    @Test("Cambia a la vez la primera y la última página y deja igual la de en medio")
    func variasPaginas() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        // Cada una con sus textos en otro orden, para que no valga la numeración de otra.
        try paginas(["BT /F1 12 Tf 30 200 Td (Aparte uno) Tj ET " + muestra, muestra, "/G1 Do BT /F1 12 Tf 30 60 Td (Aviso final) Tj ET BT /F1 12 Tf 200 60 Td (Se queda) Tj ET"], en: url)
        let hojas = [try await leer(url, 2), try await leer(url, 0)]
        let final = try bloque(hojas[0], "Aviso"), fecha = try bloque(hojas[1], "Fecha"), destino = url.deletingLastPathComponent().appendingPathComponent("b.pdf")
        try await EdicionTexto.guardar(url, paginas: hojas, cambios: [ClaveTexto(pagina: 2, bloque: final.id): cambio(final, "Nota nueva"),
                                                                      ClaveTexto(pagina: 0, bloque: fecha.id): cambio(fecha, "Fecha: 14 de junio")], en: destino)
        let t = (0..<3).map { textoDe(destino, $0) }
        #expect(t[0].contains("14 de junio") && !t[0].contains("3 de mayo") && t[0].contains("Aparte uno") && !t[0].contains("Nota"))
        #expect(t[2].contains("Nota nueva") && !t[2].contains("Aviso") && t[2].contains("Se queda") && !t[2].contains("junio"))
        #expect(contenido(destino, 1) == contenido(url, 1) && t[1] == textoDe(url, 1))
        #expect(distintos(try puntos(url, 2), try puntos(destino, 2), fuera: final.marco.insetBy(dx: -8, dy: -4)) == 0)
    }

    @Test("Cambia un párrafo de varias líneas y borra un texto entero")
    func parrafoYBorrado() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas([muestra], en: url)
        let p = try await leer(url), parrafo = try bloque(p, "biblioteca")
        #expect(parrafo.lineas == 3)
        let hecho = try await guardar(url, p, ["biblioteca": BloqueTexto.plano(parrafo.original).replacingOccurrences(of: "lunes", with: "martes"), "Sala 12": ""])
        let t = textoDe(hecho)
        #expect(t.contains("martes") && !t.contains("lunes") && !t.contains("Sala"))
        #expect(t.contains("Grupo comun"))
        #expect(distintos(try puntos(url), try puntos(hecho), fuera: CGRect(x: 28, y: 145, width: 340, height: 95)) == 0)
    }

    @Test("Con la página girada, lo nuevo sale derecho y en su sitio", arguments: [90, 180, 270])
    func girada(_ giro: Int) async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        let (c, s) = [90: (0, 1), 180: (-1, 0), 270: (0, -1)][giro]!
        try paginas(["BT /F1 12 Tf \(c) \(s) \(-s) \(c) 200 150 Tm (Derecho uno) Tj ET BT /F1 12 Tf \(c) \(s) \(-s) \(c) \(200 - 40 * s) \(150 + 40 * c) Tm (Otro texto) Tj ET"],
                    extra: "/Rotate \(giro) /CropBox [20 30 380 290] \(giro == 90 ? "/TrimBox [30 50 370 280]" : "")", en: url)
        let p = try await leer(url), b = try bloque(p, "Derecho")
        #expect(try await EdicionTexto.seSepara(p, b.id))
        let hecho = try await guardar(url, p, ["Derecho": "Derecho dos"])
        #expect(textoDe(hecho).contains("Derecho dos") && textoDe(hecho).contains("Otro texto"))
        #expect(distintos(try puntos(url), try puntos(hecho), fuera: b.marco.insetBy(dx: -4, dy: -4)) == 0)
    }

    @Test("Dos textos escritos de una vez se vuelven a escribir los dos")
    func compartido() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas(["BT /F1 12 Tf 30 200 Td [(Nombre) -6000 (Edad)] TJ ET BT /F1 12 Tf 30 150 Td (Aparte) Tj ET"], en: url)
        let p = try await leer(url), nombre = try bloque(p, "Nombre"), edad = try bloque(p, "Edad")
        #expect(p.companeros[nombre.id] == [nombre.id, edad.id])
        #expect(p.companeros[try bloque(p, "Aparte").id]?.count == 1)
        let t = textoDe(try await guardar(url, p, ["Nombre": "Apellido"]))
        #expect(t.contains("Apellido") && t.contains("Edad") && t.contains("Aparte") && !t.contains("Nombre"))
    }

    @Test("Una negrita hecha escribiendo dos veces se quita entera")
    func negritaFalsa() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas(["BT /F1 12 Tf 30 200 Td (Importante) Tj ET BT /F1 12 Tf 30.3 200 Td (Importante) Tj ET BT /F1 12 Tf 30 150 Td (Aparte) Tj ET"], en: url)
        let p = try await leer(url)
        for b in p.bloques { #expect(try await EdicionTexto.seSepara(p, b.id), "\(BloqueTexto.plano(b.original))") }
    }

    @Test("Si al quitar un texto cambia otra cosa, lo dice y no guarda")
    func noSeSepara() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas([muestra], en: url)
        var p = try await leer(url)
        let fecha = try bloque(p, "Fecha"), sala = try bloque(p, "Sala 12"), destino = url.deletingLastPathComponent().appendingPathComponent("no.pdf")
        let clave = ClaveTexto(pagina: 0, bloque: fecha.id), bueno = p.escritos[fecha.id]!
        // De más: se llevaría también la sala. De menos: el texto viejo seguiría debajo.
        for malo in [bueno.union(p.escritos[sala.id]!), p.escritos[sala.id]!, []] {
            p.escritos[fecha.id] = malo
            #expect(try await !EdicionTexto.seSepara(p, fecha.id))
            await #expect(throws: ErrorEdicionTexto.noSeSepara(pagina: 1)) {
                try await EdicionTexto.guardar(url, paginas: [p], cambios: [clave: cambio(fecha, "Hoy")], en: destino)
            }
            #expect(!FileManager.default.fileExists(atPath: destino.path))
        }
    }

    @Test("Dice por qué no se puede editar una página, y una con solo cifras sí")
    func intactas() async throws {
        let url = try carpeta().appendingPathComponent("a.pdf")
        try paginas(["BT /F1 12 Tf 30 200 Td (1.250) Tj ET", "0.8 g 0 0 400 300 re f BT 3 Tr /F1 12 Tf 20 200 Td (Reconocido) Tj ET",
                     "0.5 g 10 10 50 50 re f", "BT /F1 12 Tf 0 1 -1 0 200 40 Tm (Palabras tumbadas en la pagina) Tj ET"], en: url)
        var motivos: [MotivoIntacta?] = []
        for i in 0..<4 { motivos.append(try await leer(url, i).intacta) }
        #expect(motivos == [nil, .escaneada, .sinTexto, .tumbada])
        #expect(textoDe(try await guardar(url, try await leer(url), ["1.250": "1.300"])).contains("1.300"))
    }

    @Test("Lo escrito toma el estilo de al lado y lo demás conserva el suyo")
    func estilos() {
        var c = CambioTexto(BloqueTexto(id: 0, pagina: 0, original: [], texto: [.init(texto: "El "), .init(texto: "lunes", negrita: true), .init(texto: " abre")], marco: .zero, hueco: .zero,
                                        base: 0, tamano: 10, interlinea: 12, lineas: 1, serif: false, alineacion: .izquierda))
        c.escribir("El lunes 4 abre", siVacio: .init(texto: ""))
        #expect(c.texto == [.init(texto: "El "), .init(texto: "lunes 4", negrita: true), .init(texto: " abre")] || c.texto == [.init(texto: "El "), .init(texto: "lunes", negrita: true), .init(texto: " 4 abre")])
        c.escribir("El lunes 4 cierra", siVacio: .init(texto: ""))
        #expect(c.plano == "El lunes 4 cierra" && c.texto.contains { $0.negrita && $0.texto.hasPrefix("lunes") })
        c.poner(negrita: true)
        #expect(c.texto == [.init(texto: "El lunes 4 cierra", negrita: true)])
        c.escribir("", siVacio: .init(texto: ""))
        #expect(c.texto.isEmpty)
        c.escribir("Nuevo", siVacio: .init(texto: "", cursiva: true))
        #expect(c.texto == [.init(texto: "Nuevo", cursiva: true)])
    }

    @Test("Usa la letra del PDF si está en el Mac, y no una parecida sin decirlo")
    func letra() {
        #expect(EdicionTexto.instalada("Georgia-Bold") == "Georgia-Bold")
        #expect(EdicionTexto.instalada("Arial,Bold") == "ArialMT")
        #expect(EdicionTexto.instalada("TimesNewRoman") == "TimesNewRomanPSMT")
        #expect(EdicionTexto.instalada("LetraQueNoExiste-Regular") == nil)
        #expect(FuentePropia.sinPrefijo("ABCDEF+Georgia") == "Georgia")
    }
}
