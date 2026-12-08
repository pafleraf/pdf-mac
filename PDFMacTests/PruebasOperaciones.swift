import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

/// Carpeta temporal propia de cada prueba.
private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Crea un PDF cuyas páginas dicen «<prefijo> <n>», para comprobar el orden.
private func crearPDF(_ nombre: String, paginas: Int, prefijo: String, en carpeta: URL) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(x: 0, y: 0, width: 300, height: 400)
    let info = [kCGPDFContextTitle: "Título \(prefijo)"] as CFDictionary
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, info))
    for n in 1...paginas {
        ctx.beginPDFPage(nil)
        let texto = NSAttributedString(string: "\(prefijo) \(n)", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil),
        ])
        ctx.textPosition = CGPoint(x: 40, y: 200)
        CTLineDraw(CTLineCreateWithAttributedString(texto), ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

private func textos(_ url: URL) throws -> [String] {
    let documento = try #require(PDFDocument(url: url))
    return (0..<documento.pageCount).map {
        (documento.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private func giros(_ url: URL) throws -> [Int] {
    let documento = try #require(PDFDocument(url: url))
    return (0..<documento.pageCount).map { documento.page(at: $0)?.rotation ?? -1 }
}

// MARK: - Rangos

@Suite struct PruebasRangos {
    @Test func interpretaRangosMixtos() throws {
        #expect(try Rangos.interpretar("1-3, 5, 8-", total: 10) == [1...3, 5...5, 8...10])
        #expect(try Rangos.interpretar(" 2 – 4 ;7", total: 7) == [2...4, 7...7])
    }

    @Test(arguments: [
        ("", Rangos.Error.vacio),
        (" , ", Rangos.Error.vacio),
        ("0", Rangos.Error.fueraDeRango("0", total: 5)),
        ("6", Rangos.Error.fueraDeRango("6", total: 5)),
        ("2-9", Rangos.Error.fueraDeRango("2-9", total: 5)),
        ("4-2", Rangos.Error.alReves("4-2")),
        ("a", Rangos.Error.noEntendido("a")),
        ("1-2-3", Rangos.Error.noEntendido("1-2-3")),
        ("-3", Rangos.Error.noEntendido("-3")),
    ])
    func rechazaEntradasMalas(texto: String, error: Rangos.Error) {
        #expect(throws: error) { try Rangos.interpretar(texto, total: 5) }
    }

    @Test func bloques() {
        #expect(Rangos.bloques(de: 3, total: 7) == [1...3, 4...6, 7...7])
        #expect(Rangos.bloques(de: 10, total: 4) == [1...4])
        #expect(Rangos.bloques(de: 0, total: 4).isEmpty)
    }
}

// MARK: - Operaciones

@Suite struct PruebasOperaciones {
    @Test func unirRespetaElOrden() throws {
        let carpeta = try carpetaTemporal()
        let a = try crearPDF("a.pdf", paginas: 2, prefijo: "A", en: carpeta)
        let b = try crearPDF("b.pdf", paginas: 3, prefijo: "B", en: carpeta)
        let destino = carpeta.appendingPathComponent("unido.pdf")

        let paginas = try OperacionesPDF.unir([b, a], en: destino)

        #expect(paginas == 5)
        #expect(try textos(destino) == ["B 1", "B 2", "B 3", "A 1", "A 2"])
        // Los originales siguen intactos.
        #expect(try textos(a) == ["A 1", "A 2"])
        let titulo = PDFDocument(url: destino)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        #expect(titulo == "unido")
    }

    @Test func unirNoPisaUnOriginal() throws {
        let carpeta = try carpetaTemporal()
        let a = try crearPDF("a.pdf", paginas: 1, prefijo: "A", en: carpeta)
        #expect(throws: ErrorPDF.destinoEsOrigen) { try OperacionesPDF.unir([a, a], en: a) }
        #expect(try textos(a) == ["A 1"])
    }

    @Test func archivoQueNoEsPDF() throws {
        let carpeta = try carpetaTemporal()
        let falso = carpeta.appendingPathComponent("falso.pdf")
        try Data("hola".utf8).write(to: falso)
        #expect(throws: ErrorPDF.noSeAbre("falso.pdf")) {
            try OperacionesPDF.unir([falso], en: carpeta.appendingPathComponent("x.pdf"))
        }
        #expect(!FileManager.default.fileExists(atPath: carpeta.appendingPathComponent("x.pdf").path))
    }

    @Test func pdfConContrasena() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("a.pdf", paginas: 1, prefijo: "A", en: carpeta)
        let protegido = carpeta.appendingPathComponent("protegido.pdf")
        let documento = try #require(PDFDocument(url: origen))
        #expect(documento.write(to: protegido, withOptions: [
            .userPasswordOption: "1234", .ownerPasswordOption: "5678",
        ]))
        #expect(throws: ErrorPDF.protegido("protegido.pdf")) { try OperacionesPDF.numeroDePaginas(protegido) }
    }

    @Test func dividirPorGrupos() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("doc.pdf", paginas: 5, prefijo: "P", en: carpeta)
        let salida = carpeta.appendingPathComponent("salida")
        try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)

        let creados = try OperacionesPDF.dividir(origen, grupos: [[1, 2], [5], [3, 4]], carpeta: salida, nombreBase: "doc")

        #expect(creados.map(\.lastPathComponent) == ["doc-1.pdf", "doc-2.pdf", "doc-3.pdf"])
        #expect(try creados.map(textos) == [["P 1", "P 2"], ["P 5"], ["P 3", "P 4"]])

        // Una segunda vez no pisa los anteriores.
        let otra = try OperacionesPDF.dividir(origen, grupos: [[1]], carpeta: salida, nombreBase: "doc")
        #expect(otra.map(\.lastPathComponent) == ["doc-1 (2).pdf"])
    }

    @Test func dividirRechazaPaginasInexistentes() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("doc.pdf", paginas: 2, prefijo: "P", en: carpeta)
        #expect(throws: ErrorPDF.paginaFueraDeRango(3, total: 2)) {
            try OperacionesPDF.dividir(origen, grupos: [[1], [3]], carpeta: carpeta, nombreBase: "doc")
        }
        #expect(!FileManager.default.fileExists(atPath: carpeta.appendingPathComponent("doc-1.pdf").path))
    }

    @Test func aplicarReordenaBorraYGira() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("doc.pdf", paginas: 4, prefijo: "P", en: carpeta)
        let destino = carpeta.appendingPathComponent("org.pdf")
        let plan: [OperacionesPDF.PaginaPlan] = [
            .init(original: 4, giro: 90),
            .init(original: 1),
            .init(original: 3, giro: -90),
        ]

        try OperacionesPDF.aplicar(plan, a: origen, en: destino)

        #expect(try textos(destino) == ["P 4", "P 1", "P 3"])
        #expect(try giros(destino) == [90, 0, 270])
        let titulo = PDFDocument(url: destino)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        #expect(titulo == "Título P")
        #expect(try textos(origen) == ["P 1", "P 2", "P 3", "P 4"])
    }

    @Test func girarSumaAlGiroQueYaTenia() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("doc.pdf", paginas: 1, prefijo: "P", en: carpeta)
        let paso1 = carpeta.appendingPathComponent("1.pdf")
        let paso2 = carpeta.appendingPathComponent("2.pdf")
        try OperacionesPDF.aplicar([.init(original: 1, giro: 270)], a: origen, en: paso1)
        try OperacionesPDF.aplicar([.init(original: 1, giro: 180)], a: paso1, en: paso2)
        #expect(try giros(paso2) == [90])
    }

    @Test func aplicarAdmitePaginasRepetidas() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("doc.pdf", paginas: 2, prefijo: "P", en: carpeta)
        let destino = carpeta.appendingPathComponent("rep.pdf")
        try OperacionesPDF.aplicar([.init(original: 1), .init(original: 1, giro: 90), .init(original: 2)], a: origen, en: destino)
        #expect(try textos(destino) == ["P 1", "P 1", "P 2"])
        #expect(try giros(destino) == [0, 90, 0])
    }

    @Test func aplicarRechazaPlanesMalos() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("doc.pdf", paginas: 2, prefijo: "P", en: carpeta)
        let destino = carpeta.appendingPathComponent("x.pdf")
        #expect(throws: ErrorPDF.sinPaginas) { try OperacionesPDF.aplicar([], a: origen, en: destino) }
        #expect(throws: ErrorPDF.giroNoValido(45)) {
            try OperacionesPDF.aplicar([.init(original: 1, giro: 45)], a: origen, en: destino)
        }
        #expect(throws: ErrorPDF.paginaFueraDeRango(3, total: 2)) {
            try OperacionesPDF.aplicar([.init(original: 3)], a: origen, en: destino)
        }
    }

    @Test func guardarSustituyeUnDestinoQueNoEsOrigen() throws {
        let carpeta = try carpetaTemporal()
        let a = try crearPDF("a.pdf", paginas: 1, prefijo: "A", en: carpeta)
        let viejo = try crearPDF("viejo.pdf", paginas: 3, prefijo: "V", en: carpeta)
        try OperacionesPDF.unir([a], en: viejo)
        #expect(try textos(viejo) == ["A 1"])
        let sobrantes = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).filter { $0.hasPrefix(".") }
        #expect(sobrantes.isEmpty)
    }

    @Test func normalizaGiros() {
        #expect([0, 90, -90, 360, 450, -270].map(OperacionesPDF.normalizarGiro) == [0, 90, 270, 0, 90, 90])
    }
}

@Suite struct PruebasMarcadores {
    /// Al reordenar y borrar, el marcador debe seguir apuntando a la misma página.
    /// PDFKit no guarda marcadores creados desde código, así que el PDF de partida
    /// se prepara con Ghostscript (pdfmark).
    @Test func reordenarConservaMarcadores() async throws {
        let carpeta = try carpetaTemporal()
        let base = try crearPDF("base.pdf", paginas: 4, prefijo: "P", en: carpeta)
        let marca = carpeta.appendingPathComponent("marca.ps")
        try Data("[/Title (Capítulo) /Page 2 /OUT pdfmark\n".utf8).write(to: marca)
        let origen = carpeta.appendingPathComponent("con-marcador.pdf")
        let motor = try #require(MotorGhostscript.localizar(), "Falta Ghostscript")
        _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                                      "-sOutputFile=\(origen.path)", base.path, marca.path])
        let original = try #require(PDFDocument(url: origen))
        let antes = try #require(original.outlineRoot?.child(at: 0))
        #expect(antes.destination?.page?.string?.trimmingCharacters(in: .whitespacesAndNewlines) == "P 2")

        let destino = carpeta.appendingPathComponent("org.pdf")
        try OperacionesPDF.aplicar([.init(original: 4), .init(original: 2, giro: 90), .init(original: 1)], a: origen, en: destino)

        let resultado = try #require(PDFDocument(url: destino))
        let marcador = try #require(resultado.outlineRoot?.child(at: 0))
        let pagina = try #require(marcador.destination?.page)
        #expect(pagina.string?.trimmingCharacters(in: .whitespacesAndNewlines) == "P 2")
        #expect(resultado.index(for: pagina) == 1)
    }
}
