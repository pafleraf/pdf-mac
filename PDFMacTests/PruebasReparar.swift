import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasReparar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// PDF sano de varias páginas, cada una con su número escrito.
private func pdfSano(_ paginas: Int, en carpeta: URL) throws -> URL {
    let url = carpeta.appendingPathComponent("sano.pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
    for numero in 1...paginas {
        ctx.beginPDFPage(nil)
        for fila in 0..<30 {
            let texto = NSAttributedString(string: "Página \(numero), línea \(fila): texto de relleno para que ocupe.",
                                           attributes: [NSAttributedString.Key(kCTFontAttributeName as String): fuente])
            ctx.textPosition = CGPoint(x: 72, y: 780 - CGFloat(fila) * 22)
            CTLineDraw(CTLineCreateWithAttributedString(texto), ctx)
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

/// Copia con los bytes cambiados por `estropear`.
private func estropeado(_ sano: URL, nombre: String, _ estropear: (inout Data) -> Void) throws -> URL {
    var datos = try Data(contentsOf: sano)
    estropear(&datos)
    let url = sano.deletingLastPathComponent().appendingPathComponent(nombre)
    try datos.write(to: url)
    return url
}

private func paginas(_ url: URL) -> Int { PDFDocument(url: url)?.pageCount ?? -1 }

@Suite(.serialized) struct PruebasReparar {
    let qpdf = MotorQpdf.localizar()
    let ghostscript = MotorGhostscript.localizar()

    @Test func unPDFSanoSaleIgualYLoDice() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let sano = try pdfSano(6, en: carpeta)
        let destino = carpeta.appendingPathComponent("sano-reparado.pdf")
        let r = try await Reparador.reparar(sano, en: destino)
        #expect(r == ResultadoReparacion(metodo: .qpdf, paginas: 6, enBlanco: 0, sinDanos: true, paginasAntes: 6))
        #expect(PDFDocument(url: destino)?.page(at: 5)?.string?.contains("Página 6, línea 0") == true)
    }

    @Test func sinTablaDeObjetosLaRehaceQpdf() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let sano = try pdfSano(6, en: carpeta)
        let roto = try estropeado(sano, nombre: "sinxref.pdf") { datos in
            let xref = try! #require(datos.range(of: Data("xref".utf8), options: .backwards))
            datos = datos.prefix(upTo: xref.lowerBound)
        }
        // PDFKit lo abre rehaciendo la tabla él mismo; otros lectores no.
        let destino = carpeta.appendingPathComponent("sinxref-reparado.pdf")
        let r = try await Reparador.reparar(roto, en: destino)
        #expect(r.metodo == .qpdf)
        #expect(r.paginas == 6)
        #expect(!r.sinDanos)
        #expect(r.paginasAntes == 6)
        #expect(PDFDocument(url: destino)?.page(at: 5)?.string?.contains("Página 6") == true)
    }

    @Test func unArchivoCortadoLoSalvaGhostscript() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let sano = try pdfSano(6, en: carpeta)
        let roto = try estropeado(sano, nombre: "cortado.pdf") { datos in
            datos = datos.prefix(datos.count * 7 / 10)
        }
        #expect(paginas(roto) == -1)
        let destino = carpeta.appendingPathComponent("cortado-reparado.pdf")
        let r = try await Reparador.reparar(roto, en: destino)
        #expect(r.paginas >= 1)
        #expect(paginas(destino) == r.paginas)
        // Lo que se recupera es el texto de verdad, no páginas en blanco.
        #expect(PDFDocument(url: destino)?.page(at: 0)?.string?.contains("Página 1, línea 0") == true)
    }

    @Test func cuentaLasPaginasQueSeHanPerdido() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let sano = try pdfSano(4, en: carpeta)
        // Se borra con ceros el contenido de una página.
        let roto = try estropeado(sano, nombre: "ceros.pdf") { datos in
            var desde = datos.startIndex
            var flujos: [Range<Data.Index>] = []
            while let inicio = datos.range(of: Data("stream\n".utf8), in: desde..<datos.endIndex),
                  let fin = datos.range(of: Data("endstream".utf8), in: inicio.upperBound..<datos.endIndex) {
                flujos.append(inicio.upperBound..<fin.lowerBound)
                desde = fin.upperBound
            }
            // Quartz escribe el contenido de la página 1, el perfil de color y
            // luego el de la página 2.
            let pagina2 = flujos[2]
            datos.replaceSubrange(pagina2, with: Data(count: pagina2.count))
        }
        let destino = carpeta.appendingPathComponent("ceros-reparado.pdf")
        let r = try await Reparador.reparar(roto, en: destino)
        #expect(r.paginas == 4)
        #expect(r.enBlanco == 1)
    }

    @Test func soloConUnoDeLosDosProgramas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let sano = try pdfSano(3, en: carpeta)
        let roto = try estropeado(sano, nombre: "sinxref.pdf") { datos in
            let xref = try! #require(datos.range(of: Data("xref".utf8), options: .backwards))
            datos = datos.prefix(upTo: xref.lowerBound)
        }
        let soloGS = carpeta.appendingPathComponent("solo-gs.pdf")
        let r1 = try await Reparador.reparar(roto, en: soloGS, qpdf: nil, ghostscript: ghostscript)
        #expect(r1.metodo == .ghostscript && r1.paginas == 3)
        let soloQpdf = carpeta.appendingPathComponent("solo-qpdf.pdf")
        let r2 = try await Reparador.reparar(roto, en: soloQpdf, qpdf: qpdf, ghostscript: nil)
        #expect(r2.metodo == .qpdf && r2.paginas == 3)
        await #expect(throws: ErrorReparar.sinProgramas) {
            try await Reparador.reparar(roto, en: carpeta.appendingPathComponent("nada.pdf"), qpdf: nil, ghostscript: nil)
        }
    }

    @Test func loQueNoSePuedeRepararNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let texto = carpeta.appendingPathComponent("notas.pdf")
        try Data(String(repeating: "esto no es un PDF\n", count: 50).utf8).write(to: texto)
        let destino = carpeta.appendingPathComponent("notas-reparado.pdf")
        await #expect(throws: ErrorReparar.noEsPDF("notas.pdf")) {
            try await Reparador.reparar(texto, en: destino)
        }
        // Solo la cabecera: Ghostscript saca una página en blanco, que no cuenta.
        let vacio = carpeta.appendingPathComponent("vacio.pdf")
        try Data("%PDF-1.7\n%%EOF\n".utf8).write(to: vacio)
        await #expect(throws: ErrorReparar.irrecuperable("vacio.pdf")) {
            try await Reparador.reparar(vacio, en: destino)
        }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
        let ocultos = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).filter { $0.hasPrefix(".") }
        #expect(ocultos.isEmpty)
    }

    @Test func conContrasenaPideQuitarlaAntes() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let sano = try pdfSano(2, en: carpeta)
        let protegido = carpeta.appendingPathComponent("protegido.pdf")
        try await Contrasenas.proteger(sano, en: protegido, opciones: OpcionesProteccion(abrir: "clave1234"))
        await #expect(throws: ErrorReparar.protegido("protegido.pdf")) {
            try await Reparador.reparar(protegido, en: carpeta.appendingPathComponent("p-reparado.pdf"))
        }
    }
}
