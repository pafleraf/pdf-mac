import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-word-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let a4 = CGRect(x: 0, y: 0, width: 595, height: 842)
private let largo = "Este es un párrafo inventado sobre una biblioteca imaginaria, con sus horarios y las personas que la visitan cada semana para leer o estudiar con calma. "

private func texto(_ t: String, _ r: CGRect, _ ctx: CGContext, _ fuente: String = "Helvetica", _ tamano: CGFloat = 11, centro: Bool = false) {
    let p = NSMutableParagraphStyle()
    if centro { p.alignment = .center }
    let a = NSAttributedString(string: t, attributes: [.font: NSFont(name: fuente, size: tamano)!, .paragraphStyle: p])
    CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(a), CFRange(), CGPath(rect: r, transform: nil), nil), ctx)
}

private func foto(_ ancho: Int = 600, _ alto: Int = 400) throws -> Data {
    let c = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    for i in 0..<20 {
        c.setFillColor(CGColor(srgbRed: CGFloat(i) / 20, green: 0.5, blue: 1 - CGFloat(i) / 20, alpha: 1))
        c.fill(CGRect(x: i * ancho / 20, y: 0, width: ancho / 20 + 1, height: alto))
    }
    let datos = NSMutableData()
    let destino = try #require(CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destino, try #require(c.makeImage()), nil)
    #expect(CGImageDestinationFinalize(destino))
    return datos as Data
}

private func imagen(_ jpeg: Data) -> CGImage {
    CGImage(jpegDataProviderSource: CGDataProvider(data: jpeg as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

private func pdf(en url: URL, _ paginas: [(CGRect, (CGContext) -> Void)]) throws {
    var caja = a4
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for (papel, dibujar) in paginas {
        var papel = papel
        ctx.beginPage(mediaBox: &papel)
        dibujar(ctx)
        ctx.endPage()
    }
    ctx.closePDF()
}

private func parrafos(_ d: DocumentoWord) -> [ParrafoWord] {
    d.secciones.flatMap(\.bloques).compactMap { if case let .parrafo(p) = $0 { p } else { nil } }
}

private func imagenes(_ d: DocumentoWord) -> [ImagenWord] {
    d.secciones.flatMap(\.bloques).compactMap { if case let .imagen(i, _, _, _) = $0 { i } else { nil } }
}

private func tablas(_ d: DocumentoWord) -> [TablaWord] {
    d.secciones.flatMap(\.bloques).compactMap { if case let .tabla(t) = $0 { t } else { nil } }
}

/// Letras de una línea con su sitio, como salen del PDF; 0,01 de ancho cada una.
private func letras(_ t: String, x: CGFloat = 0.1, y: CGFloat = 0.5, tamano: CGFloat = 11, negrita: Bool = false, enlace: URL? = nil) -> [CaracterMD] {
    t.enumerated().map { i, c in
        let a = x + CGFloat(i) * 0.01
        return CaracterMD(letra: c, indice: i, centro: CGPoint(x: a + 0.005, y: y), tamano: tamano, negrita: negrita, cursiva: false, enlace: enlace, extremos: a...(a + 0.01))
    }
}

private func bloque(_ lineas: [String], x: CGFloat = 0.1, y: CGFloat = 0.5) -> BloqueMD {
    let salto = CaracterMD(letra: "\n", indice: 0, centro: .zero, tamano: 11, negrita: false, cursiva: false, enlace: nil)
    let todas = lineas.enumerated().flatMap { n, l in letras(l, x: x, y: y - CGFloat(n) * 0.02) + (n + 1 < lineas.count ? [salto] : []) }
    let plano = lineas.joined(separator: " ")
    return BloqueMD(tipo: .parrafo, texto: plano, plano: plano,
                    marco: CGRect(x: x, y: y - CGFloat(lineas.count) * 0.02 + 0.01, width: CGFloat(lineas.map(\.count).max()!) * 0.01, height: CGFloat(lineas.count) * 0.02),
                    tamano: 11, lineas: lineas.count, letras: todas)
}

private func componer(_ bloques: [BloqueMD], tablas: [PiezaTabla] = []) -> DocumentoWord {
    Compositor.componer([PaginaWord(tamano: a4.size, bloques: bloques)], piezas: tablas, titulo: "prueba", respetarPaginas: false)
}

@Suite("PDF a Word: el archivo")
struct PruebasArchivoWord {
    @Test("Lo escrito se lee igual: signos, saltos, enlaces, listas, tablas combinadas e imágenes")
    func idaYVuelta() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let i = ImagenWord(datos: try foto(), ext: "jpg", marco: .zero, tamano: CGSize(width: 90, height: 60))
        var s = SeccionWord(papel: a4.size)
        s.bloques = [
            .parrafo(ParrafoWord(estilo: .titulo(1), trozos: [TrozoWord(texto: "Título & «signos» <raros> \"\u{1}")], alineacion: .centro)),
            .parrafo(ParrafoWord(trozos: [TrozoWord(texto: "  Uno\nDos\tTres "), TrozoWord(texto: "web", negrita: true, enlace: "https://ejemplo.org/?a=1&b=2"), TrozoWord(texto: " fin", cursiva: true, tamano: 9.5)])),
            .parrafo(ParrafoWord(estilo: .lista(0), trozos: [TrozoWord(texto: "Punto")])),
            .parrafo(ParrafoWord(estilo: .lista(1), trozos: [TrozoWord(texto: "Tres")])),
            .tabla(TablaWord(filas: [[CeldaWord(trozos: [TrozoWord(texto: "A")], vertical: .empieza), CeldaWord(trozos: [TrozoWord(texto: "BC")], columnas: 2)],
                                     [CeldaWord(vertical: .sigue), CeldaWord(trozos: [TrozoWord(texto: "B")]), CeldaWord()]], anchos: [50, 60, 70], cabecera: true)),
            .tabla(TablaWord(filas: [[CeldaWord(trozos: [TrozoWord(texto: "Otra")])]], anchos: [100])),
            .salto,
            .imagen(i, tamano: i.tamano, alineacion: .centro, descripcion: "Imagen 1"),
            .imagen(i, tamano: i.tamano, alineacion: .izquierda, descripcion: "Imagen 2"),
        ]
        var otra = SeccionWord(papel: CGSize(width: 842, height: 595))
        otra.bloques = [.tabla(TablaWord(filas: [[CeldaWord(trozos: [TrozoWord(texto: "Final")])]], anchos: [100]))]
        let d = DocumentoWord(titulo: "Prueba & más", listas: [.vinetas, ListaWord(formato: "decimal", texto: "%1.", inicio: 3)], secciones: [s, otra])
        let url = carpeta.appendingPathComponent("p.docx")
        try ArchivoWord.escribir(d, en: url)

        let leido = try ArchivoWord.leer(url)
        #expect(leido.parrafos == ["Título & «signos» <raros> \"", "  Uno\nDos\tTres web fin", "Punto", "Tres", "A", "BC", "B", "Otra", "Final"])
        #expect(leido == ArchivoWord.Leido(parrafos: leido.parrafos, titulos: 1, enListas: 2, tablas: 3, filas: 4, celdas: 7, imagenes: 2, enlaces: 1))
        // La misma imagen dos veces se guarda una sola, con sus bytes originales.
        let archivos = try Zip.leer(Data(contentsOf: url))
        #expect(archivos.filter { $0.key.hasPrefix("word/media/") }.map(\.value) == [i.datos])
        let xml = String(decoding: try #require(archivos["word/document.xml"]), as: UTF8.self)
        #expect(xml.components(separatedBy: "<w:sectPr>").count == 3)
        #expect(xml.contains(#"w:orient="landscape""#))
        #expect(xml.contains(#"<w:gridSpan w:val="2"/>"#) && xml.contains(#"<w:vMerge w:val="restart"/>"#))
        #expect(xml.components(separatedBy: "<w:tblBorders>").count == 4)
        // Entre dos tablas y al final tiene que haber un párrafo.
        #expect(!xml.contains("</w:tbl><w:tbl>") && !xml.contains("</w:tbl><w:sectPr>"))
        // Otro lector: el del sistema, el que usa TextEdit.
        let sistema = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil).string
        for t in ["Título & «signos» <raros>", "Dos", "web", "Punto", "BC", "Final"] { #expect(sistema.contains(t)) }
    }

    @Test("Un archivo tocado no pasa la comprobación")
    func tocado() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let url = carpeta.appendingPathComponent("p.docx")
        var s = SeccionWord(papel: a4.size)
        s.bloques = [.parrafo(ParrafoWord(trozos: [TrozoWord(texto: "Hola")]))]
        try ArchivoWord.escribir(DocumentoWord(titulo: "p", secciones: [s]), en: url)
        var datos = try Data(contentsOf: url)
        datos[try #require(datos.range(of: Data("Hola".utf8))).lowerBound] = 0x4A
        try datos.write(to: url)
        #expect(throws: ErrorWord.noCoincide("el archivo")) { try ArchivoWord.leer(url) }
    }

    @Test("Solo pasan los enlaces que Word admite")
    func enlaces() throws {
        #expect(Compositor.enlace(URL(string: "https://ejemplo.org/a?b=1&c=2")) == "https://ejemplo.org/a?b=1&c=2")
        #expect(Compositor.enlace(URL(string: "mailto:info@ejemplo.org")) == "mailto:info@ejemplo.org")
        #expect(Compositor.enlace(URL(string: "javascript:alert(1)")) == nil)
        #expect(Compositor.enlace(URL(fileURLWithPath: "/etc/hosts")) == nil)
        #expect(Compositor.enlace(URL(string: "https:nada")) == nil)
        #expect(Compositor.enlace(nil) == nil)
    }
}

@Suite("PDF a Word: montar el documento")
struct PruebasCompositor {
    @Test("Las líneas se unen, pero los saltos del autor se quedan")
    func saltos() throws {
        let ancha = String(repeating: "palabra ", count: 8) + "x"
        let seguido = componer([bloque([ancha, ancha, ancha, "final corto"])])
        #expect(parrafos(seguido).map { $0.texto.contains("\n") } == [false])
        let direccion = componer([bloque([ancha], y: 0.8), bloque(["Calle Falsa, 12", "28000 Ciudad", "Teléfono 600"])])
        #expect(parrafos(direccion).last?.texto == "Calle Falsa, 12\n28000 Ciudad\nTeléfono 600")
    }

    @Test("Un párrafo partido en líneas sueltas vuelve a ser uno; dos párrafos, no")
    func lineasSueltas() throws {
        let ancha = "esta línea llega hasta el borde derecho de la página, o casi del"
        let junto = componer([bloque([ancha], y: 0.60), bloque(["todo, y aquí sigue."], y: 0.58)])
        #expect(parrafos(junto).map(\.texto) == [ancha + " todo, y aquí sigue."])
        // Como los da Vision: con un salto al final y el marco pegado a las letras.
        var arriba = bloque([ancha, ""], y: 0.60), abajo = bloque(["todo, y sigue.", ""], y: 0.584)
        arriba.marco = CGRect(x: 0.1, y: 0.596, width: 0.64, height: 0.0085)
        abajo.marco = CGRect(x: 0.1, y: 0.580, width: 0.14, height: 0.0085)
        #expect(parrafos(componer([arriba, abajo])).count == 1)
        // Una palabra larga que no cabía deja la línea corta.
        let larga = componer([bloque([ancha], y: 0.62), bloque(["esta se queda corta porque detrás viene la palabra"], y: 0.60), bloque(["desproporcionadamente larga"], y: 0.58)])
        #expect(parrafos(larga).last?.texto.hasSuffix("la palabra desproporcionadamente larga") == true)
        #expect(parrafos(componer([bloque([ancha], y: 0.60), bloque(["Otra frase."], y: 0.58)])).count == 2)
        #expect(parrafos(componer([bloque([ancha], y: 0.60), bloque(["todo, pero lejos."], y: 0.50)])).count == 2)
        #expect(parrafos(componer([bloque([ancha], y: 0.7), bloque(["corta"], y: 0.60), bloque(["todo, tras una corta"], y: 0.58)])).count == 3)
    }

    @Test("La frase partida entre dos páginas se une, con su guion")
    func entrePaginas() throws {
        func p(_ t: String) -> ParrafoWord { ParrafoWord(trozos: [TrozoWord(texto: t)]) }
        #expect(Compositor.unir(p("termina en la"), p("página siguiente"))?.texto == "termina en la página siguiente")
        #expect(Compositor.unir(p("el trata-"), p("miento sigue"))?.texto == "el tratamiento sigue")
        #expect(Compositor.unir(p("Acaba aquí."), p("minúscula")) == nil)
        #expect(Compositor.unir(p("acaba aquí"), p("Mayúscula")) == nil)
    }

    @Test("Centrado y a la derecha, por su sitio en la página")
    func alineacion() throws {
        let ancha = String(repeating: "a", count: 80)
        let d = componer([bloque([ancha], y: 0.9), bloque([String(repeating: "b", count: 20)], x: 0.4, y: 0.8),
                          bloque([String(repeating: "c", count: 20)], x: 0.7, y: 0.7), bloque(["ddd"], y: 0.6)])
        #expect(parrafos(d).map(\.alineacion) == [.izquierda, .centro, .derecha, .izquierda])
    }

    @Test("Las listas conservan su numeración y su primer número")
    func numeracion() throws {
        #expect(Compositor.numeracion(["3.", "4.", "5."]) == ListaWord(formato: "decimal", texto: "%1.", inicio: 3))
        #expect(Compositor.numeracion(["a)", "b)"]) == ListaWord(formato: "lowerLetter", texto: "%1)", inicio: 1))
        #expect(Compositor.numeracion(["(1)", "(2)"]) == ListaWord(formato: "decimal", texto: "(%1)", inicio: 1))
        #expect(Compositor.numeracion(["1.", "3."]) == nil)
        #expect(Compositor.numeracion(["1.1", "1.2"]) == nil)
        func lista(_ marcas: [String]) -> BloqueMD {
            BloqueMD(tipo: .lista(numerada: true, elementos: marcas), marco: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.1), elementos: marcas.map { ElementoMD(marca: $0, letras: letras("texto")) })
        }
        let d = componer([lista(["1.", "2."]), lista(["1.", "2."]), lista(["•"]), lista(["-"]), lista(["1.1", "1.2"])])
        // Cada lista numerada cuenta desde el principio; las viñetas comparten una.
        #expect(d.listas.count == 3)
        #expect(parrafos(d).map(\.estilo) == [.lista(0), .lista(0), .lista(1), .lista(1), .lista(2), .lista(2), .marcado, .marcado])
        #expect(parrafos(d).last?.texto == "1.2\ttexto")
    }

    @Test("Celdas combinadas hacia el lado y hacia abajo")
    func combinadas() throws {
        func c(_ f: Int, _ c: Int) -> CeldaMD { CeldaMD(fila: f, columna: c) }
        let marco = CGRect(x: 0.1, y: 0.4, width: 0.5, height: 0.2)
        var pieza = PiezaTabla(pagina: 0, marco: marco, celdas: [["Trimestre", "Consultas", ""], ["", "Primeras", "Sucesivas"], ["Uno", "12", "7"], ["Dos", "15", "123456"]])
        pieza.cubiertas = [c(0, 2): c(0, 1), c(1, 0): c(0, 0)]
        let b = BloqueMD(tipo: .tabla([]), plano: "x", marco: marco, tabla: TablaMD(celdas: pieza.celdas))
        let t = try #require(tablas(componer([b], tablas: [pieza])).first)
        #expect(t.filas.map { $0.map(\.columnas) } == [[1, 2], [1, 1, 1], [1, 1, 1], [1, 1, 1]])
        #expect(t.filas[0][0].vertical == .empieza && t.filas[1][0].vertical == .sigue && t.filas[2][0].vertical == .no)
        #expect(t.filas[2][1].alineacion == .derecha)
        #expect(t.anchos.count == 3 && t.anchos.reduce(0, +) <= a4.width)
    }

    @Test("Una tabla ancha cabe en la hoja")
    func anchos() throws {
        let marco = CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2)
        let pieza = PiezaTabla(pagina: 0, marco: marco, celdas: [["Código", largo, largo + largo], ["1", "dos", "Electroencefalografista"]])
        let b = BloqueMD(tipo: .tabla([]), plano: "x", marco: marco, tabla: TablaMD(celdas: pieza.celdas))
        let d = componer([b], tablas: [pieza]), t = try #require(tablas(d).first)
        #expect(abs(t.anchos.reduce(0, +) - d.secciones[0].hueco.width) < 1)
        #expect(t.anchos.allSatisfy { $0 > 24 })
    }

    @Test("Las páginas enormes se reducen a un papel que Word admite")
    func enorme() throws {
        let d = Compositor.componer([PaginaWord(tamano: CGSize(width: 2480, height: 3508), bloques: [bloque(["hola"])])], piezas: [], titulo: "p", respetarPaginas: false)
        #expect(abs(d.secciones[0].papel.height - 842) < 1 && abs(d.secciones[0].papel.width - 595) < 1)
    }
}

@Suite("PDF a Word: imágenes y fuentes")
struct PruebasDibujos {
    private func pagina(_ dibujar: @escaping (CGContext) -> Void) throws -> (PDFDocument, PDFPage) {
        let carpeta = try carpetaTemporal(), url = carpeta.appendingPathComponent("p.pdf")
        defer { try? FileManager.default.removeItem(at: carpeta) }
        try pdf(en: url, [(a4, dibujar)])
        let d = try #require(PDFDocument(data: Data(contentsOf: url)))
        return (d, try #require(d.page(at: 0)))
    }

    @Test("La foto va con sus bytes y su sitio; girada o recortada, como se ve")
    func sitio() throws {
        let jpeg = try foto(), i = imagen(jpeg)
        let (d, p) = try pagina { c in
            c.draw(i, in: CGRect(x: 59.5, y: 421, width: 297.5, height: 210.5))
            c.saveGState(); c.clip(to: CGRect(x: 400, y: 100, width: 50, height: 50)); c.draw(i, in: CGRect(x: 380, y: 80, width: 180, height: 120)); c.restoreGState()
        }
        defer { withExtendedLifetime(d) {} }
        let r = Dibujos.leer(p, numero: 1, bloques: [], conTexto: false)
        #expect(r.imagenes.count == 2)
        #expect(r.imagenes[0].datos == jpeg && r.imagenes[0].ext == "jpg")
        #expect(abs(r.imagenes[0].marco.minX - 0.1) < 0.002 && abs(r.imagenes[0].marco.minY - 0.5) < 0.002 && abs(r.imagenes[0].marco.width - 0.5) < 0.002)
        #expect(r.imagenes[1].ext == "png" && abs(r.imagenes[1].tamano.width - 50) < 1 && abs(r.imagenes[1].tamano.height - 50) < 1)

        p.rotation = 90
        let g = Dibujos.leer(p, numero: 1, bloques: [], conTexto: false)
        #expect(g.imagenes[0].ext == "png" && abs(g.imagenes[0].tamano.width - 210.5) < 1 && abs(g.imagenes[0].tamano.height - 297.5) < 1)
        #expect(abs(g.imagenes[0].marco.minX - 0.5) < 0.002 && abs(g.imagenes[0].marco.maxY - 0.9) < 0.002)
    }

    @Test("Un escaneo no se copia como imagen; una foto a toda página sin texto, sí")
    func escaneo() throws {
        let i = imagen(try foto())
        let (d, p) = try pagina { $0.draw(i, in: a4) }
        defer { withExtendedLifetime(d) {} }
        #expect(Dibujos.leer(p, numero: 1, bloques: [], conTexto: false).imagenes.count == 1)
        var b = bloque(["Un texto reconocido bastante largo"])
        b.reconocido = true
        #expect(Dibujos.leer(p, numero: 1, bloques: [b], conTexto: false).imagenes.isEmpty)
        // Con texto de verdad encima es un fondo: se avisa.
        let fondo = Dibujos.leer(p, numero: 1, bloques: [bloque(["Un texto de verdad bastante largo"])], conTexto: true)
        #expect(fondo.imagenes.isEmpty && fondo.fondos == 1)
    }

    @Test("Un gráfico de barras se copia como imagen con sus rótulos; un recuadro con párrafos, no")
    func grafico() throws {
        let (d, p) = try pagina { c in
            for (n, h) in [60, 110, 85, 140].enumerated() { c.fill(CGRect(x: 100 + n * 60, y: 400, width: 55, height: h)) }
            c.stroke(CGRect(x: 95, y: 398, width: 245, height: 150))
        }
        defer { withExtendedLifetime(d) {} }
        var rotulo = bloque(["Ene"], x: 0.2, y: 0.462)
        rotulo.marco = CGRect(x: 0.2, y: 0.457, width: 0.03, height: 0.012)
        let r = Dibujos.leer(p, numero: 1, bloques: [rotulo], conTexto: true)
        #expect(r.imagenes.count == 1 && r.imagenes.first?.dibujo == true && r.tapados == [0])

        var dentro = bloque(["uno", "dos", "tres", "cuatro", "cinco"])
        dentro.marco = CGRect(x: 0.2, y: 0.5, width: 0.3, height: 0.1)
        let caja = Dibujos.leer(p, numero: 1, bloques: [dentro], conTexto: true)
        #expect(caja.imagenes.isEmpty && caja.tapados.isEmpty && caja.omitidos == 1)
    }

    @Test("El logotipo de cada página se quita; una foto suelta, no")
    func repetidas() throws {
        let logo = ImagenWord(datos: Data([1]), ext: "png", marco: CGRect(x: 0.1, y: 0.92, width: 0.1, height: 0.05), tamano: .zero)
        let suelta = ImagenWord(datos: Data([2]), ext: "png", marco: CGRect(x: 0.1, y: 0.4, width: 0.5, height: 0.3), tamano: .zero)
        var paginas = (0..<4).map { PaginaWord(tamano: a4.size, bloques: [], dibujos: DibujosPagina(imagenes: $0 == 2 ? [logo, suelta] : [logo])) }
        #expect(ConversorWord.quitarImagenesRepetidas(&paginas) == 4)
        #expect(paginas.map { $0.dibujos.imagenes.count } == [0, 0, 1, 0])
    }

    @Test("Negrita, cursiva y remates por el nombre de la fuente")
    func fuentes() {
        #expect(FuentePropia(nombre: "BAAAAA+LiberationSerif-BoldItalic") == FuentePropia(nombre: "Times-BoldItalic"))
        let f = FuentePropia(nombre: "BAAAAA+LiberationSerif-Bold")
        #expect(f.negrita && !f.cursiva && f.serif)
        let s = FuentePropia(nombre: "ABCDEF+LiberationSans", rasgos: 4)
        #expect(!s.negrita && !s.cursiva && !s.serif)
        #expect(FuentePropia(nombre: "F1", rasgos: 1 << 6 | 1 << 18).negrita)
    }

    @Test("Los trazos que se tocan van juntos")
    func agrupar() {
        let g = Dibujos.agrupar([CGRect(x: 0, y: 0, width: 1, height: 1), CGRect(x: 5, y: 0, width: 1, height: 1), CGRect(x: 1.2, y: 0, width: 1, height: 1)], separacion: CGSize(width: 0.5, height: 0.5))
        #expect(g.map { $0.sorted() } == [[0, 2], [1]])
    }
}

@Suite("PDF a Word: de principio a fin")
struct PruebasConversorWord {
    /// Dos páginas en vertical, una apaisada y otra en vertical, con pie, gráfico, foto y una frase partida.
    private func guia(en url: URL, _ jpeg: Data) throws {
        let i = imagen(jpeg)
        func pie(_ c: CGContext, _ n: Int) { texto("Biblioteca Imaginaria · Página \(n) de 4", CGRect(x: 60, y: 25, width: 475, height: 20), c, "Helvetica", 8) }
        try pdf(en: url, [
            (a4, { c in
                pie(c, 1)
                texto("Guía de la biblioteca", CGRect(x: 60, y: 740, width: 475, height: 40), c, "Helvetica-Bold", 24, centro: true)
                texto(largo + largo, CGRect(x: 60, y: 640, width: 475, height: 90), c)
                c.draw(i, in: CGRect(x: 60, y: 400, width: 300, height: 200))
                texto(largo + "La frase termina en la", CGRect(x: 60, y: 60, width: 475, height: 70), c)
            }),
            (a4, { c in
                pie(c, 2)
                texto("página siguiente, y aquí acaba.", CGRect(x: 60, y: 770, width: 475, height: 18), c)
                texto(largo, CGRect(x: 60, y: 640, width: 475, height: 90), c)
            }),
            (CGRect(x: 0, y: 0, width: 842, height: 595), { c in pie(c, 3); texto(largo + largo, CGRect(x: 60, y: 400, width: 700, height: 80), c) }),
            (a4, { c in pie(c, 4); texto("Última página. " + largo, CGRect(x: 60, y: 640, width: 475, height: 80), c) }),
        ])
    }

    @Test("Título, foto en su sitio, frase unida, pie quitado y papel de cada página")
    func completo() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let url = carpeta.appendingPathComponent("guia.pdf"), jpeg = try foto()
        try guia(en: url, jpeg)
        let original = try Data(contentsOf: url)
        let r = try await ConversorWord.convertir(url)
        #expect(r.paginas == 4 && r.reconocidas == 0 && r.aviso == nil && r.quitados == 4)
        #expect(r.documento.secciones.map { $0.papel.width > $0.papel.height } == [false, true, false])
        #expect(r.documento.tamano == 11 && r.documento.fuente == "Arial")
        let textos = parrafos(r.documento)
        #expect(textos.first?.estilo == .titulo(1) && textos.first?.alineacion == .centro && textos.first?.texto == "Guía de la biblioteca")
        #expect(textos.contains { $0.texto.hasSuffix("La frase termina en la página siguiente, y aquí acaba.") })
        #expect(!textos.contains { $0.texto.contains("Imaginaria · Página") })
        #expect(imagenes(r.documento).map(\.datos) == [jpeg])
        // La foto queda entre el primer párrafo y el segundo.
        let orden = r.documento.secciones[0].bloques.map { if case .imagen = $0 { "i" } else { "p" } }.joined()
        #expect(orden.hasPrefix("ppip"))

        let uno = try ConversorWord.guardar(r.documento, junto: url), dos = try ConversorWord.guardar(r.documento, junto: url)
        #expect([uno.lastPathComponent, dos.lastPathComponent] == ["guia.docx", "guia (2).docx"])
        #expect(try Data(contentsOf: url) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path).count == 3)

        let hojas = try await ConversorWord.convertir(url, opciones: OpcionesWord(quitarRepetidos: false, respetarPaginas: true))
        #expect(hojas.documento.secciones[0].bloques.count { $0 == .salto } == 1)
        #expect(parrafos(hojas.documento).count { $0.texto.contains("Imaginaria · Página") } == 4)
    }

    @Test("Un escaneo avisa y no repite la página como imagen; uno vacío no crea nada")
    func escaneado() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = carpeta.appendingPathComponent("a.pdf"), url = carpeta.appendingPathComponent("escaneo.pdf")
        try pdf(en: origen, [(a4, { c in texto(largo + largo, CGRect(x: 60, y: 600, width: 475, height: 120), c, "Helvetica", 13) })])
        let d = try #require(PDFDocument(url: origen)), p = try #require(d.page(at: 0))
        let i = try Conversiones.renderizar(p, numero: 1, ppp: 200)
        try pdf(en: url, [(a4, { $0.draw(i, in: a4) })])
        let r = try await ConversorWord.convertir(url)
        #expect(r.reconocidas == 1 && r.aviso?.contains("revísalo") == true && imagenes(r.documento).isEmpty)
        #expect(parrafos(r.documento).map(\.texto).joined(separator: " ").contains("biblioteca imaginaria"))
        #expect(parrafos(r.documento).flatMap(\.trozos).allSatisfy { $0.tamano == nil })

        let vacio = carpeta.appendingPathComponent("vacio.pdf")
        try pdf(en: vacio, [(a4, { _ in })])
        await #expect(throws: ErrorWord.sinContenido("vacio.pdf")) { try await ConversorWord.convertir(vacio) }
    }
}

@MainActor
@Suite("Vista Rápida en PDF a Word")
struct PruebasVistaRapida {
    @Observable final class Interruptor { var visible = true }

    struct Pantalla: View {
        let interruptor: Interruptor
        let url: URL
        var body: some View {
            HSplitView {
                Text("Lista")
                if interruptor.visible { VistaRapida(url: url) } else { Text("Nada") }
            }
        }
    }

    /// Al volver a convertir, la vista previa se quita. Antes eso cerraba la app.
    @Test func quitarLaVistaPreviaNoCierraLaApp() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try "Texto ficticio".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let interruptor = Interruptor()
        let ventana = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        ventana.isReleasedWhenClosed = false
        ventana.contentView = NSHostingView(rootView: Pantalla(interruptor: interruptor, url: url))
        ventana.orderBack(nil)
        for visible in [false, true, false] {
            try await Task.sleep(for: .milliseconds(500))
            interruptor.visible = visible
        }
        try await Task.sleep(for: .milliseconds(300))
        ventana.contentView = nil
        ventana.close()
    }
}
