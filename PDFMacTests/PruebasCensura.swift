import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

/// PDF escrito a mano, con el texto en Helvetica estándar: así el texto
/// original sale tal cual en los bytes y se puede buscar en el archivo.
private func pdfCrudo(_ objetos: [Int: String], info: Int?, en url: URL) throws {
    var salida = "%PDF-1.7\n"
    var posiciones: [Int: Int] = [:]
    for numero in objetos.keys.sorted() {
        posiciones[numero] = salida.utf8.count
        salida += "\(numero) 0 obj\n\(objetos[numero]!)\nendobj\n"
    }
    let xref = salida.utf8.count
    let tamano = (objetos.keys.max() ?? 0) + 1
    salida += "xref\n0 \(tamano)\n0000000000 65535 f \n"
    for numero in 1..<tamano {
        if let posicion = posiciones[numero] {
            salida += String(format: "%010d 00000 n \n", posicion)
        } else {
            salida += "0000000000 65535 f \n"
        }
    }
    let infoTexto = info.map { " /Info \($0) 0 R" } ?? ""
    salida += "trailer\n<< /Size \(tamano) /Root 1 0 R\(infoTexto) >>\nstartxref\n\(xref)\n%%EOF\n"
    try Data(salida.utf8).write(to: url)
}

private func flujo(_ contenido: String, extra: String = "") -> String {
    "<< /Length \(contenido.utf8.count)\(extra) >>\nstream\n\(contenido)\nendstream"
}

private func lineas(_ textos: [(String, Int)]) -> String {
    textos.map { "BT /F1 14 Tf 72 \($0.1) Td (\($0.0)) Tj ET" }.joined(separator: "\n")
}

/// Historia inventada con el nombre repetido en todos los rincones donde
/// podría quedarse: texto, nota de otra página, campo de formulario,
/// marcador, título, XMP, adjunto y texto alternativo.
private func historia(en carpeta: URL, giro: Int = 0) throws -> URL {
    let url = carpeta.appendingPathComponent(giro == 0 ? "historia.pdf" : "historia-girada.pdf")
    let xmp = "<x:xmpmeta xmlns:x='adobe:ns:meta/'><dc>Juan Secreto en XMP</dc></x:xmpmeta>"
    let objetos: [Int: String] = [
        1: "<< /Type /Catalog /Pages 2 0 R /Outlines 8 0 R /AcroForm << /Fields [10 0 R] >> /Metadata 12 0 R"
            + " /StructTreeRoot 13 0 R /MarkInfo << /Marked true >> /Names << /EmbeddedFiles << /Names [(datos.txt) 16 0 R] >> >> >>",
        2: "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
        3: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Rotate \(giro) /Resources << /Font << /F1 5 0 R >> >>"
            + " /Contents 6 0 R /Annots [10 0 R] >>",
        4: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >>"
            + " /Contents 7 0 R /Annots [11 0 R] >>",
        5: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        6: flujo(lineas([("Paciente: Juan Secreto, DNI 12345678Z", 700),
                         ("Telefono 612 345 678 y correo juan@ejemplo.es", 670),
                         ("Diagnostico: artritis reumatoide", 640)])),
        7: flujo(lineas([("Pagina dos sin datos personales", 700)])),
        8: "<< /Type /Outlines /First 9 0 R /Last 18 0 R /Count 2 >>",
        9: "<< /Title (Juan Secreto) /Parent 8 0 R /Next 18 0 R /Dest [3 0 R /XYZ 0 800 0] >>",
        10: "<< /Type /Annot /Subtype /Widget /FT /Tx /T (nombre) /V (Juan Secreto en un campo) /Rect [72 560 272 580] /P 3 0 R >>",
        11: "<< /Type /Annot /Subtype /Text /Rect [300 600 320 620] /Contents (Llamar a Juan Secreto) /P 4 0 R >>",
        12: "<< /Type /Metadata /Subtype /XML /Length \(xmp.utf8.count) >>\nstream\n\(xmp)\nendstream",
        13: "<< /Type /StructTreeRoot /K 14 0 R >>",
        14: "<< /Type /StructElem /S /P /P 13 0 R /Pg 3 0 R /ActualText (Juan Secreto alternativo) /K 0 >>",
        15: "<< /Title (Historia de Juan Secreto) /Author (Equipo de prueba) >>",
        16: "<< /Type /Filespec /F (datos.txt) /EF << /F 17 0 R >> >>",
        17: flujo("Juan Secreto adjunto", extra: " /Type /EmbeddedFile"),
        18: "<< /Title (Resumen) /Parent 8 0 R /Prev 9 0 R /Dest [4 0 R /XYZ 0 800 0] >>",
    ]
    try pdfCrudo(objetos, info: 15, en: url)
    return url
}

/// Copia «escaneada»: cada página como imagen JPEG, sin texto.
private func escanear(_ origen: URL, en carpeta: URL) throws -> URL {
    let documento = try #require(PDFDocument(url: origen))
    let url = carpeta.appendingPathComponent("escaneada.pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for i in 0..<documento.pageCount {
        let pagina = try #require(documento.page(at: i))
        let imagen = try Conversiones.renderizar(pagina, numero: i + 1, ppp: 200)
        let datos = NSMutableData()
        let destino = try #require(CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        #expect(CGImageDestinationFinalize(destino))
        let jpeg = try #require(CGImageSourceCreateWithData(datos, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        var marco = pagina.bounds(for: .cropBox)
        ctx.beginPage(mediaBox: &marco)
        ctx.draw(jpeg, in: marco)
        ctx.endPage()
    }
    ctx.closePDF()
    return url
}

/// El archivo descomprimido con qpdf, para buscar texto en sus bytes.
private func bytesSinComprimir(_ url: URL) throws -> String? {
    let qpdf = "/opt/homebrew/bin/qpdf"
    guard FileManager.default.isExecutableFile(atPath: qpdf) else { return nil }
    let salida = url.deletingLastPathComponent().appendingPathComponent("qdf-\(url.lastPathComponent)")
    let proceso = Process()
    proceso.executableURL = URL(fileURLWithPath: qpdf)
    proceso.arguments = ["--qdf", "--object-streams=disable", url.path, salida.path]
    proceso.standardError = FileHandle.nullDevice
    try proceso.run()
    proceso.waitUntilExit()
    let datos = try Data(contentsOf: salida)
    return String(decoding: datos, as: UTF8.self)
}

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasCensura-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func texto(_ url: URL, pagina: Int) -> String {
    PDFDocument(url: url)?.page(at: pagina)?.string ?? ""
}

@Suite(.serialized) struct PruebasCensura {
    @Test func buscaSinMayusculasNiTildesYPalabrasEnteras() throws {
        let expresion = try #require(Censura.expresion("Pérez"))
        func encuentra(_ texto: String) -> Bool {
            expresion.firstMatch(in: texto, range: NSRange(location: 0, length: (texto as NSString).length)) != nil
        }
        #expect(encuentra("Sra. PEREZ García"))
        #expect(encuentra("perez,"))
        #expect(encuentra("Pérez"))
        #expect(!encuentra("Perezoso"))
        let nombre = try #require(Censura.expresion("juan   perez"))
        #expect(nombre.firstMatch(in: "Juan\nPérez", range: NSRange(location: 0, length: 10)) != nil)
        let ana = try #require(Censura.expresion("Ana"))
        #expect(ana.firstMatch(in: "Mariana", range: NSRange(location: 0, length: 7)) == nil)
        #expect(Censura.expresion("   ") == nil)
        // Los signos se buscan tal cual, sin hacer de expresión regular.
        let correo = try #require(Censura.expresion("a.b+c@x.es"))
        #expect(correo.firstMatch(in: "escribe a a.b+c@x.es hoy", range: NSRange(location: 0, length: 24)) != nil)
        #expect(correo.firstMatch(in: "aXb+c@x.es", range: NSRange(location: 0, length: 10)) == nil)
    }

    @Test func detectaDatosPersonales() {
        let texto = """
        DNI 12.345.678-Z y NIE X1234567L. Tel. 612 345 678 o +34 912 34 56 78.
        Correo ana.perez@salud.es. Nacida el 03/05/1961, ingreso el 3 de mayo de 2024.
        NHC 4567890. Código 12345. Año 2024.
        """
        let textos = [TextoPagina(texto: texto)]
        let marcas = Censura.detectar(Set(TipoDato.allCases), en: textos, documento: PDFDocument())
        let porTipo = Dictionary(grouping: marcas) { marca -> String in
            if case let .dato(tipo) = marca.origen { return tipo.rawValue }
            return "?"
        }.mapValues { $0.map(\.texto) }
        #expect(porTipo["dni"] == ["12.345.678-Z", "X1234567L"])
        #expect(porTipo["telefono"] == ["612 345 678", "+34 912 34 56 78"])
        #expect(porTipo["correo"] == ["ana.perez@salud.es"])
        #expect(porTipo["fecha"] == ["03/05/1961", "3 de mayo de 2024"])
        #expect(porTipo["numero"] == ["4567890"])
        // Solo lo pedido.
        let soloCorreo = Censura.detectar([.correo], en: textos, documento: PDFDocument())
        #expect(soloCorreo.map(\.texto) == ["ana.perez@salud.es"])
    }

    @Test func noQuedaNadaDebajoNiEnOtrosRincones() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try historia(en: carpeta)
        // El original tiene el nombre en todos los sitios que se comprueban luego.
        if let crudo = try bytesSinComprimir(origen) {
            for trozo in ["(Paciente: Juan Secreto", "Juan Secreto en un campo", "Llamar a Juan Secreto", "Juan Secreto en XMP",
                          "Juan Secreto alternativo", "Historia de Juan Secreto", "Juan Secreto adjunto", "(Juan Secreto)"] {
                #expect(crudo.contains(trozo), "falta en el original: \(trozo)")
            }
        }
        let textos = try await Censura.leer(origen)
        #expect(textos.count == 2 && !textos[0].reconocida)
        let documento = try #require(PDFDocument(url: origen))
        var marcas = Censura.buscar("juan secreto", en: textos, documento: documento)
        #expect(marcas.count == 1)
        marcas += Censura.detectar([.dni, .telefono, .correo], en: textos, documento: documento)
        #expect(marcas.count == 4)
        #expect(marcas.allSatisfy { !$0.rects.isEmpty && $0.pagina == 0 })

        let destino = carpeta.appendingPathComponent("historia-censurado.pdf")
        let resultado = try Censura.censurar(origen, marcas: marcas, quitarMetadatos: true, en: destino)
        #expect(resultado == ResultadoCensura(paginas: 1, marcas: 4, notasQuitadas: 1))

        let primera = texto(destino, pagina: 0)
        for tapado in ["Juan", "Secreto", "12345678Z", "612", "678", "juan@ejemplo.es"] {
            #expect(!primera.contains(tapado), "sigue «\(tapado)»")
        }
        // El resto se puede seguir copiando y buscando.
        for libre in ["Paciente:", "DNI", "Telefono", "correo", "Diagnostico: artritis reumatoide"] {
            #expect(primera.contains(libre), "falta «\(libre)»")
        }
        // La otra página sigue igual, pero sin la nota que repetía el nombre.
        let guardado = try #require(PDFDocument(url: destino))
        #expect(texto(destino, pagina: 1) == texto(origen, pagina: 1))
        #expect(guardado.page(at: 1)?.annotations.isEmpty == true)
        #expect(guardado.page(at: 0)?.annotations.isEmpty == true)
        #expect(guardado.documentAttributes?["Title"] == nil)
        #expect(guardado.documentAttributes?["Author"] == nil)
        #expect(guardado.outlineRoot == nil)

        if let crudo = try bytesSinComprimir(destino) {
            for trozo in ["Juan", "Secreto", "12345678Z", "ejemplo.es", "EmbeddedFile", "AcroForm", "StructTreeRoot", "Metadata"] {
                #expect(!crudo.contains(trozo), "queda «\(trozo)» en los bytes")
            }
            #expect(crudo.contains("Pagina dos sin datos personales"))
        }
    }

    @Test func conservaTituloYMarcadoresSinLoTapado() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try historia(en: carpeta)
        let textos = try await Censura.leer(origen)
        let documento = try #require(PDFDocument(url: origen))
        let marcas = Censura.buscar("Juan Secreto", en: textos, documento: documento)
        let destino = carpeta.appendingPathComponent("con-datos.pdf")
        try Censura.censurar(origen, marcas: marcas, quitarMetadatos: false, en: destino)
        let guardado = try #require(PDFDocument(url: destino))
        // El título llevaba el nombre: fuera. El autor no: se queda.
        #expect(guardado.documentAttributes?["Title"] == nil)
        #expect(guardado.documentAttributes?["Author"] as? String == "Equipo de prueba")
        // El marcador con el nombre desaparece; el otro sigue apuntando a la página 2.
        let raiz = try #require(guardado.outlineRoot)
        #expect(raiz.numberOfChildren == 1)
        let resumen = try #require(raiz.child(at: 0))
        #expect(resumen.label == "Resumen")
        let pagina = try #require(resumen.destination?.page)
        #expect(guardado.index(for: pagina) == 1)
    }

    @Test func respetaLasCoincidenciasQueSeDejan() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try historia(en: carpeta)
        let textos = try await Censura.leer(origen)
        let documento = try #require(PDFDocument(url: origen))
        var marcas = Censura.detectar([.dni], en: textos, documento: documento)
        marcas += Censura.buscar("Diagnostico", en: textos, documento: documento)
        #expect(marcas.count == 2)
        // Se deja sin tapar el diagnóstico: el DNI se tapa y la comprobación no se queja.
        marcas[1].activa = false
        let destino = carpeta.appendingPathComponent("parcial.pdf")
        let resultado = try Censura.censurar(origen, marcas: marcas, quitarMetadatos: true, en: destino)
        #expect(resultado.marcas == 1)
        let primera = texto(destino, pagina: 0)
        #expect(!primera.contains("12345678Z"))
        #expect(primera.contains("Diagnostico"))
        #expect(primera.contains("Juan Secreto"))
    }

    @Test func siAlgoQuedaNoSeGuarda() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try historia(en: carpeta)
        let textos = try await Censura.leer(origen)
        let documento = try #require(PDFDocument(url: origen))
        var marcas = Censura.buscar("Diagnostico", en: textos, documento: documento)
        // Una marca activa sin sitio en la página: su texto sigue ahí.
        marcas.append(MarcaCensura(pagina: 1, rects: [], texto: "Pagina dos", origen: .busqueda("Pagina dos")))
        let destino = carpeta.appendingPathComponent("no.pdf")
        let todas = marcas
        #expect(throws: ErrorCensura.quedaTexto("Pagina dos", pagina: 2)) {
            _ = try Censura.censurar(origen, marcas: todas, quitarMetadatos: true, en: destino)
        }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
        #expect(throws: ErrorCensura.sinMarcas) {
            _ = try Censura.censurar(origen, marcas: [], quitarMetadatos: true, en: destino)
        }
    }

    @Test func rectanguloAManoYPaginaGirada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try historia(en: carpeta, giro: 90)
        let documento = try #require(PDFDocument(url: origen))
        let pagina = try #require(documento.page(at: 0))
        #expect(Censura.tamanoVisible(pagina) == CGSize(width: 842, height: 595))
        let textos = try await Censura.leer(origen)
        var marcas = Censura.buscar("artritis reumatoide", en: textos, documento: documento)
        #expect(marcas.count == 1)
        // A mano: el mismo sitio que ocupa «Paciente:», visto en la página girada.
        let rango = (textos[0].texto as NSString).range(of: "Paciente:")
        let rects = Censura.marcos(rango, en: textos[0], pagina: pagina)
        #expect(rects.count == 1)
        marcas.append(MarcaCensura(pagina: 0, rects: rects, texto: "", origen: .manual))
        let destino = carpeta.appendingPathComponent("girada-censurada.pdf")
        try Censura.censurar(origen, marcas: marcas, quitarMetadatos: true, en: destino)
        let guardado = try #require(PDFDocument(url: destino))
        let nueva = try #require(guardado.page(at: 0))
        #expect(nueva.rotation == 0)
        #expect(nueva.bounds(for: .cropBox).size == CGSize(width: 842, height: 595))
        let primera = nueva.string ?? ""
        #expect(!primera.contains("artritis"))
        #expect(!primera.contains("Paciente"))
        #expect(primera.contains("Juan Secreto"))
        #expect(primera.contains("Diagnostico"))
    }

    @Test func paginaEscaneada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let escaneada = try escanear(try historia(en: carpeta), en: carpeta)
        let textos = try await Censura.leer(escaneada)
        #expect(textos.allSatisfy { $0.reconocida })
        let documento = try #require(PDFDocument(url: escaneada))
        let marcas = Censura.buscar("Secreto", en: textos, documento: documento)
        // El escaneo también lleva pintado el valor del campo del formulario.
        #expect(marcas.count == 2, "\(textos.map(\.texto))")
        let destino = carpeta.appendingPathComponent("escaneada-censurada.pdf")
        try Censura.censurar(escaneada, marcas: marcas, quitarMetadatos: true, en: destino)
        // Reconocida otra vez, ya no sale; lo de al lado sí.
        let despues = try await Censura.leer(destino)
        #expect(!despues[0].texto.contains("Secreto"))
        #expect(despues[0].texto.contains("Diagnostico"))
        #expect(despues[1].texto == textos[1].texto)
    }
}
