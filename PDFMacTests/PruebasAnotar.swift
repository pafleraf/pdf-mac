import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func conCarpeta(_ cuerpo: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-anotar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try await cuerpo(url)
}

private let lineas = ["Primera línea del informe ficticio", "Segunda línea con más texto", "Tercera línea para terminar"]

/// PDF ficticio de tres líneas por hoja. Con `giro`, el texto va tumbado en la
/// página y se lee derecho al girarla, como en los apaisados de muchos programas.
/// Si se pide `tumbado`, no: se queda de lado, como al girar una página a mano.
private func crear(_ nombre: String, en carpeta: URL, hojas: Int = 1, giro: Int = 0, tumbado: Bool = false, corte: CGRect? = nil) throws -> URL {
    let base = carpeta.appendingPathComponent("base-\(nombre)"), url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(base as CFURL, mediaBox: &caja, nil))
    let textos = tumbado ? 0 : giro
    for _ in 0..<hojas {
        ctx.beginPDFPage(nil)
        if textos == 90 { ctx.translateBy(x: 595, y: 0) }
        if textos == 270 { ctx.translateBy(x: 0, y: 842) }
        if textos == 180 { ctx.translateBy(x: 595, y: 842) }
        ctx.rotate(by: CGFloat(textos) * .pi / 180)
        for (i, texto) in lineas.enumerated() {
            ctx.textPosition = CGPoint(x: 60, y: 400 - CGFloat(i) * 40)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil),
            ])), ctx)
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    let documento = try #require(PDFDocument(url: base))
    for i in 0..<hojas {
        documento.page(at: i)?.rotation = giro
        if let corte { documento.page(at: i)?.setBounds(corte, for: .cropBox) }
    }
    #expect(documento.write(to: url))
    try FileManager.default.removeItem(at: base)
    return url
}

/// PDF escrito a mano con marcas como las de Acrobat: un resaltado con su
/// ventana y su propio dibujo, una respuesta, un subrayado y un texto libre.
private func crearAjeno(en carpeta: URL) throws -> URL {
    let dibujo = "1 0.5 0 rg 60 695 160 22 re f"
    let texto = "BT /F1 18 Tf 60 700 Td (Texto marcado por otro programa) Tj 0 -40 Td (Segunda linea subrayada) Tj ET"
    let objetos = [
        "<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>",
        "<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>/Annots[6 0 R 7 0 R 8 0 R 9 0 R 11 0 R]>>",
        "<</Length \(texto.utf8.count)>>\nstream\n\(texto)\nendstream",
        "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
        "<</Type/Annot/Subtype/Highlight/F 4/Rect[58 693 222 719]/QuadPoints[60 717 220 717 60 695 220 695]/C[1 0.5 0]/T(Marta)/Contents(SECRETO)/RC(<body><p>SECRETO</p></body>)/M(D:20260301100000Z)/Popup 7 0 R/AP<</N 10 0 R>>>>",
        "<</Type/Annot/Subtype/Popup/Parent 6 0 R/Rect[400 600 580 700]/F 28>>",
        "<</Type/Annot/Subtype/Text/F 28/Rect[58 693 78 713]/IRT 6 0 R/T(Luis)/Contents(De acuerdo)/C[1 1 0]>>",
        "<</Type/Annot/Subtype/Underline/F 4/Rect[58 655 262 678]/QuadPoints[60 676 260 676 60 656 260 656]/C[0 0.5 0]/T(Marta)>>",
        "<</Type/XObject/Subtype/Form/BBox[58 693 222 719]/Length \(dibujo.utf8.count)>>\nstream\n\(dibujo)\nendstream",
        "<</Type/Annot/Subtype/FreeText/F 4/Rect[60 560 260 590]/DA(/Helv 14 Tf 0 0 1 rg)/Contents(Texto libre)/T(Marta)>>",
    ]
    var salida = "%PDF-1.7\n", sitios: [Int] = []
    for (i, o) in objetos.enumerated() {
        sitios.append(salida.utf8.count)
        salida += "\(i + 1) 0 obj\n\(o)\nendobj\n"
    }
    let tabla = salida.utf8.count
    salida += "xref\n0 \(objetos.count + 1)\n0000000000 65535 f \n" + sitios.map { String(format: "%010d 00000 n \n", $0) }.joined()
    salida += "trailer\n<</Size \(objetos.count + 1)/Root 1 0 R>>\nstartxref\n\(tabla)\n%%EOF\n"
    let url = carpeta.appendingPathComponent("ajeno.pdf")
    try Data(salida.utf8).write(to: url)
    return url
}

private func marcar(_ url: URL, _ texto: String, _ tipo: Anotacion.Tipo, _ color: ColorMarca = .amarillo, autor: String = "") throws -> [Anotacion] {
    let documento = try OperacionesPDF.abrir(url)
    let s = try #require(documento.findString(texto, withOptions: []).first)
    return Anotacion.marcar(s, en: documento, tipo: tipo, tinta: color.tinta(tipo), autor: autor)
}

/// Todo el contenido del PDF, con las tramas descomprimidas.
private func porDentro(_ url: URL) async throws -> String {
    let motor = try #require(MotorQpdf.localizar())
    let salida = url.deletingLastPathComponent().appendingPathComponent("dentro-\(UUID().uuidString).pdf")
    _ = try await motor.ejecutar(argumentos: ["--qdf", "--object-streams=disable", url.path, salida.path])
    return String(decoding: try Data(contentsOf: salida), as: UTF8.self)
}

@Suite struct PruebasAnotar {
    // MARK: Marcar y guardar

    @Test func cadaTipoSeGuardaYSeVuelveALeer() async throws {
        try await conCarpeta { base in
            let origen = try crear("a.pdf", en: base, hojas: 2), destino = base.appendingPathComponent("a-comentado.pdf")
            let antes = try Data(contentsOf: origen)
            var marcas = try marcar(origen, "Primera línea", .resaltado, .verde, autor: "Ana Autora")
            marcas[0].comentario = "Revisar «esto», ñ\ny otra línea"
            marcas += try marcar(origen, "Segunda", .subrayado, .rojo) + marcar(origen, "Tercera línea", .tachado, .azul)
            let documento = try OperacionesPDF.abrir(origen), pagina = try #require(documento.page(at: 1))
            var nota = Anotacion.nota(en: CGPoint(x: 594, y: 841), de: pagina, numero: 1, tinta: ColorMarca.rosa.tinta(.nota), autor: "")
            nota.comentario = "Nota suelta"
            marcas.append(nota)
            #expect(pagina.bounds(for: .cropBox).contains(nota.marco))

            let r = try Anotaciones.guardar(marcas, de: origen, en: destino)
            #expect(r == Anotaciones.Resultado(destino: destino, marcas: 4, avisos: []))
            #expect(try Data(contentsOf: origen) == antes)
            let leidas = try LienzoAnotaciones(destino).puestas
            #expect(leidas.map(\.tipo) == [.resaltado, .subrayado, .tachado, .nota])
            #expect(leidas.map(\.texto) == ["Primera línea", "Segunda", "Tercera línea", ""])
            #expect(leidas.map(\.comentario) == ["Revisar «esto», ñ\ny otra línea", "", "", "Nota suelta"])
            #expect(leidas.map(\.pagina) == [0, 0, 0, 1])
            #expect(leidas.map { ColorMarca($0.tinta, tipo: $0.tipo) } == [.verde, .rojo, .azul, .rosa])
            // Sin autor no se guarda ningún nombre, tampoco el del usuario del Mac.
            #expect(leidas.map(\.autor) == ["Ana Autora", "", "", ""])
            #expect(try await !porDentro(destino).contains(NSFullUserName()))
        }
    }

    @Test func variasLineasVanEnUnaMarcaYVariasPaginasEnVarias() async throws {
        try await conCarpeta { base in
            let documento = try OperacionesPDF.abrir(try crear("a.pdf", en: base, hojas: 2))
            let todo = try #require(documento.selectionForEntireDocument)
            let marcas = Anotacion.marcar(todo, en: documento, tipo: .resaltado, tinta: ColorMarca.amarillo.tinta(.resaltado), autor: "")
            #expect(marcas.map(\.pagina) == [0, 1])
            #expect(marcas.allSatisfy { $0.lineas.count == 3 && $0.texto == lineas.joined(separator: " ") })
        }
    }

    /// Dibuja la página y dice dónde hay color, en las coordenadas en que se ve.
    private func mancha(_ url: URL) throws -> (marco: CGRect, puntos: Int) {
        let pagina = try #require(PDFDocument(url: url)?.page(at: 0))
        let imagen = try Conversiones.renderizar(pagina, numero: 1, ppp: 72), ancho = imagen.width, alto = imagen.height
        let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        var marco = CGRect.null, puntos = 0
        for i in 0..<ancho * alto where Int(bytes[i * 4]) - Int(bytes[i * 4 + 2]) > 64 {
            marco = marco.union(CGRect(x: i % ancho, y: alto - 1 - i / ancho, width: 1, height: 1))
            puntos += 1
        }
        return (marco, puntos)
    }

    /// En una página girada, PDFKit deforma la marca si sus esquinas no van en el
    /// orden en que se lee. En una recortada, podría quedar desplazada.
    @Test(arguments: [0, 90, 180, 270], [false, true])
    func enPaginasGiradasYRecortadasQuedanSobreElTexto(_ giro: Int, _ recortada: Bool) async throws {
        try await conCarpeta { base in
            let corte = recortada ? CGRect(x: 50, y: 40, width: 520, height: 760) : nil
            let origen = try crear("g.pdf", en: base, giro: giro, corte: corte), frase = lineas[1]
            let pagina = try #require(PDFDocument(url: origen)?.page(at: 0))
            let resaltado = base.appendingPathComponent("r.pdf"), subrayado = base.appendingPathComponent("s.pdf")
            let marca = try marcar(origen, frase, .resaltado)[0], v = marca.marco.applying(pagina.transform(for: .cropBox)).standardized
            _ = try Anotaciones.guardar([marca], de: origen, en: resaltado)
            _ = try Anotaciones.guardar(marcar(origen, frase, .subrayado, .rojo), de: origen, en: subrayado)
            #expect(try LienzoAnotaciones(resaltado).puestas[0].texto == frase)
            #expect(v.width > v.height * 5)

            // PDFKit lo pinta un poco más bajo que el renglón, y las letras tapan parte.
            let r = try mancha(resaltado)
            #expect(v.insetBy(dx: -8, dy: -4).contains(r.marco), "\(r.marco) en \(v)")
            #expect(r.marco.width > v.width * 0.97 && r.marco.height > v.height * 0.7)
            #expect(Double(r.puntos) > 0.42 * v.width * v.height, "\(r.puntos) de \(v.width * v.height)")
            // La raya, a lo largo y por debajo de las letras.
            let s = try mancha(subrayado)
            #expect(s.marco.width > v.width * 0.97 && s.marco.height < 5, "\(s.marco) en \(v)")
            #expect(abs(s.marco.midY - v.minY) < v.height * 0.3)
        }
    }

    /// Texto que se ve de lado: la raya va por el pie de las letras.
    @Test(arguments: [90, 270]) func elTextoTumbadoSeSubrayaPorSuPie(_ giro: Int) async throws {
        try await conCarpeta { base in
            let origen = try crear("t.pdf", en: base, giro: giro, tumbado: true), destino = base.appendingPathComponent("s.pdf")
            let pagina = try #require(PDFDocument(url: origen)?.page(at: 0))
            let marca = try marcar(origen, lineas[1], .subrayado, .rojo)[0], v = marca.marco.applying(pagina.transform(for: .cropBox)).standardized
            #expect(marca.lineas.count == 1 && v.height > v.width * 5)
            _ = try Anotaciones.guardar([marca], de: origen, en: destino)
            #expect(try LienzoAnotaciones(destino).puestas[0].texto == lineas[1])
            let s = try mancha(destino)
            #expect(s.marco.height > v.height * 0.97 && s.marco.width < 5, "\(s.marco) en \(v)")
            #expect(abs(s.marco.midX - (giro == 90 ? v.minX : v.maxX)) < v.width * 0.3)
        }
    }

    @Test func laNotaNoSeSaleDeUnaPaginaRecortada() async throws {
        try await conCarpeta { base in
            let corte = CGRect(x: 50, y: 40, width: 520, height: 760)
            let pagina = try #require(PDFDocument(url: try crear("c.pdf", en: base, giro: 90, corte: corte))?.page(at: 0))
            for punto in [CGPoint(x: 51, y: 41), CGPoint(x: 569, y: 799), CGPoint(x: 300, y: 300)] {
                let nota = Anotacion.nota(en: punto, de: pagina, numero: 0, tinta: Tinta(1, 1, 0), autor: "")
                #expect(corte.contains(nota.marco) && nota.contiene(punto))
            }
        }
    }

    // MARK: Marcas de otros programas

    @Test func leeLasDeOtrosProgramasConSusRespuestas() async throws {
        try await conCarpeta { base in
            let puestas = try LienzoAnotaciones(try crearAjeno(en: base)).puestas
            #expect(puestas.map(\.tipo) == [.resaltado, .nota, .subrayado, .otra("FreeText")])
            #expect(puestas[0].texto.hasPrefix("Texto marcado"))
            #expect(puestas[2].texto.hasPrefix("Segunda linea"))
            #expect(puestas.map(\.autor) == ["Marta", "Luis", "Marta", "Marta"])
            #expect(puestas[1].respondeA == puestas[0].id)
            #expect(puestas.filter { $0.respondeA != nil }.count == 1)
        }
    }

    /// La norma pide las esquinas en redondo; Acrobat y casi todos, en zigzag.
    @Test func leeElTextoConLasEsquinasEnElOrdenDeLaNorma() async throws {
        try await conCarpeta { base in
            let url = try crearAjeno(en: base), zigzag = "60 717 220 717 60 695 220 695"
            let datos = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            #expect(datos.contains(zigzag))
            let antes = try LienzoAnotaciones(url).puestas[0].texto
            try Data(datos.replacingOccurrences(of: zigzag, with: "60 695 220 695 220 717 60 717").utf8).write(to: url)
            #expect(try LienzoAnotaciones(url).puestas[0].texto == antes)
        }
    }

    @Test func avisaDeQueLaFirmaDejaDeValer() async throws {
        try await conCarpeta { base in
            let origen = try crearAjeno(en: base)
            try (Data(contentsOf: origen) + Data("% /ByteRange\n".utf8)).write(to: origen)
            let r = try Anotaciones.guardar([], de: origen, en: base.appendingPathComponent("b.pdf"))
            #expect(r.avisos == ["la firma digital deja de valer en la copia"])
        }
    }

    @Test func editarUnaAjenaNoDejaElTextoAnterior() async throws {
        try await conCarpeta { base in
            let origen = try crearAjeno(en: base), destino = base.appendingPathComponent("b.pdf")
            var marcas = try LienzoAnotaciones(origen).puestas
            marcas[0].comentario = "Cambiado"
            marcas[0].tinta = ColorMarca.verde.tinta(.resaltado)
            _ = try Anotaciones.guardar(marcas, de: origen, en: destino)
            let leidas = try LienzoAnotaciones(destino).puestas
            #expect(leidas.count == 4)
            #expect(leidas[0].comentario == "Cambiado")
            #expect(ColorMarca(leidas[0].tinta, tipo: .resaltado) == .verde)
            #expect(leidas[0].autor == "Marta")
            #expect(leidas[1].respondeA == leidas[0].id)
            #expect(try await !porDentro(destino).contains("SECRETO"))
            // El dibujo que traía era naranja.
            let imagen = try #require(try Conversiones.renderizar(try #require(PDFDocument(url: destino)?.page(at: 0)), numero: 1, ppp: 72))
            let c = try #require(NSBitmapImageRep(cgImage: imagen).colorAt(x: 212, y: 842 - 712)?.usingColorSpace(.sRGB))
            #expect(c.greenComponent > c.redComponent)
        }
    }

    /// Si se quedara la respuesta, el comentario borrado seguiría dentro del archivo.
    @Test func borrarUnaSeLlevaSusRespuestas() async throws {
        try await conCarpeta { base in
            let origen = try crearAjeno(en: base), destino = base.appendingPathComponent("b.pdf")
            var marcas = try LienzoAnotaciones(origen).puestas
            marcas.quitar([marcas[0].id])
            #expect(marcas.map(\.tipo) == [.subrayado, .otra("FreeText")])
            _ = try Anotaciones.guardar(marcas, de: origen, en: destino)
            #expect(try LienzoAnotaciones(destino).puestas.count == 2)
            let dentro = try await porDentro(destino)
            #expect(!dentro.contains("SECRETO") && !dentro.contains("De acuerdo") && !dentro.contains("/Popup"))
        }
    }

    // MARK: Pantalla

    @Test func deshacerDejaElDocumentoComoEstaba() async throws {
        try await conCarpeta { base in
            let lienzo = try LienzoAnotaciones(try crearAjeno(en: base)), al = lienzo.puestas
            func clases() -> [String] { (lienzo.documento.page(at: 0)?.annotations ?? []).compactMap(\.type).filter { $0 != "Popup" }.sorted() }
            let antes = clases()
            var menos = al
            menos.quitar([al[0].id])
            #expect(lienzo.mostrar(menos) == [0])
            #expect(clases().count == antes.count - 2)
            lienzo.mostrar(al)
            #expect(clases() == antes)
            #expect(lienzo.mostrar(al).isEmpty)
        }
    }

    /// Con el comentario puesto, PDFKit saca su ventanita, donde se podría escribir sin que se guardara.
    @Test func enPantallaNoHayVentanitasNiAlDeshacer() async throws {
        try await conCarpeta { base in
            let lienzo = try LienzoAnotaciones(try crearAjeno(en: base), enPantalla: true), al = lienzo.puestas
            let pagina = try #require(lienzo.documento.page(at: 0))
            #expect(al[0].comentario == "SECRETO")
            var otras = al
            otras.quitar([al[0].id])
            otras[0].comentario = "Nuevo"
            for lista in [al, otras, al] {
                lienzo.mostrar(lista)
                #expect(!pagina.annotations.contains { $0.type == "Popup" })
                #expect(pagina.annotations.filter { $0.type != "FreeText" }.allSatisfy { ($0.contents ?? "").isEmpty })
            }
        }
    }

    @Test func laListaVaDeArribaAbajoConLasRespuestasDetras() async throws {
        try await conCarpeta { base in
            let origen = try crearAjeno(en: base), documento = try OperacionesPDF.abrir(origen)
            let puestas = try LienzoAnotaciones(origen).puestas
            #expect(Array(puestas.reversed()).enOrden(documento) == puestas)

            // En una girada, arriba es lo que se ve arriba.
            let girada = try crear("g.pdf", en: base, giro: 90)
            let marcas = try marcar(girada, "Tercera", .resaltado) + marcar(girada, "Primera", .resaltado) + marcar(girada, "Segunda", .tachado)
            #expect(marcas.enOrden(try OperacionesPDF.abrir(girada)).map(\.texto) == ["Primera", "Segunda", "Tercera"])
        }
    }

    // MARK: Errores y avisos

    @Test func sinCambiosOEncimaDelOriginalNoGuarda() async throws {
        try await conCarpeta { base in
            let origen = try crearAjeno(en: base), destino = base.appendingPathComponent("b.pdf")
            let marcas = try LienzoAnotaciones(origen).puestas
            #expect(throws: ErrorAnotaciones.sinCambios) { try Anotaciones.guardar(marcas.reversed(), de: origen, en: destino) }
            #expect(throws: ErrorPDF.destinoEsOrigen) { try Anotaciones.guardar([], de: origen, en: origen) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: base.path) == ["ajeno.pdf"])
        }
    }

    @Test func conservaElFormularioYLosPermisos() async throws {
        try await conCarpeta { base in
            let documento = try OperacionesPDF.abrir(try crear("a.pdf", en: base))
            let campo = PDFAnnotation(bounds: CGRect(x: 60, y: 200, width: 200, height: 24), forType: .widget, withProperties: nil)
            campo.widgetFieldType = .text
            campo.fieldName = "nombre"
            documento.page(at: 0)?.addAnnotation(campo)
            let origen = base.appendingPathComponent("f.pdf"), limitado = base.appendingPathComponent("l.pdf")
            #expect(documento.write(to: origen))
            #expect(documento.write(to: limitado, withOptions: [.ownerPasswordOption: "prueba"]))
            let r = try Anotaciones.guardar(try marcar(origen, "Primera", .resaltado), de: origen, en: base.appendingPathComponent("f2.pdf"))
            #expect(r.avisos.isEmpty)
            #expect(try Perdidas.Ficha(r.destino).campos == 1)
            let l = try Anotaciones.guardar(try marcar(limitado, "Primera", .resaltado), de: limitado, en: base.appendingPathComponent("l2.pdf"))
            #expect(l.avisos.isEmpty)
            #expect(try Perdidas.Ficha(l.destino).limitado)

            // Con los comentarios prohibidos, PDFKit no pone las marcas ni da error.
            let motor = try #require(MotorQpdf.localizar()), cerrado = base.appendingPathComponent("c.pdf")
            _ = try await motor.ejecutar(argumentos: ["--encrypt", "", "prueba", "256", "--annotate=n", "--modify=none", "--", origen.path, cerrado.path])
            #expect(throws: ErrorAnotaciones.noPermite("c.pdf")) { try LienzoAnotaciones(cerrado) }
        }
    }

    // MARK: Lista

    @Test func laListaSeExportaEnMarkdownYEnCSV() {
        var a = Anotacion(id: "1", pagina: 0, tipo: .resaltado, marco: .zero, tinta: Tinta(1, 1, 0), texto: "un  texto;\nraro",
                          comentario: "# Primero\n\n\nSegundo", autor: "Marta")
        a.fecha = nil
        let b = Anotacion(id: "2", pagina: 0, tipo: .nota, marco: .zero, tinta: Tinta(1, 1, 0), comentario: "Vale", autor: "Luis", respondeA: "1")
        let c = Anotacion(id: "3", pagina: 2, tipo: .tachado, marco: .zero, tinta: Tinta(1, 0, 0), texto: "=SUMA(A1)")
        #expect(Anotaciones.markdown([a, b, c], titulo: "x.pdf") == """
        # Marcas de x.pdf

        ## Página 1

        - **Resaltado** (Marta): «un texto; raro»

          \\# Primero

          Segundo

          - **Respuesta** (Luis)

            Vale

        ## Página 3

        - **Tachado**: «=SUMA(A1)»

        """)
        let csv = String(decoding: Anotaciones.csv([a, b, c]).dropFirst(3), as: UTF8.self)
        #expect(csv.hasPrefix("Página;Tipo;Texto marcado;Comentario;Autor;Fecha\r\n1;Resaltado;\"un  texto;\nraro\";"))
        #expect(csv.contains("1;Respuesta;;Vale;Luis;\r\n"))
        #expect(csv.contains("3;Tachado;'=SUMA(A1);;;\r\n"))
    }

    @Test func losColoresSeReconocen() {
        for tipo in [Anotacion.Tipo.resaltado, .subrayado, .tachado, .nota] {
            for c in ColorMarca.allCases { #expect(ColorMarca(Tinta(c.tinta(tipo).color), tipo: tipo) == c) }
        }
        #expect(ColorMarca(Tinta(0, 0, 0), tipo: .resaltado) == nil)
    }
}
