import AppKit
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasHTML-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// HTML con título de fondo azul, un enlace, una tabla y texto para varias páginas.
private func html(en carpeta: URL) throws -> URL {
    let filas = (1...40).map { "<tr><td>Fila \($0)</td><td>\($0 * 7)</td><td>\($0 * 13)</td></tr>" }.joined()
    let parrafos = (1...60).map {
        "<p>Párrafo \($0). Texto de relleno para ocupar varias páginas al imprimir el documento de prueba.</p>"
    }.joined()
    let texto = """
    <!doctype html><html lang="es"><head><meta charset="utf-8"><title>Informe de prueba: ¿2026?</title>
    <style>body { font-family: -apple-system, Helvetica; } .fondo { background: #1e40af; color: white; padding: 20px; }</style>
    </head><body><h1 class="fondo">Informe de prueba</h1>
    <p>Más información en <a href="https://www.ejemplo.org/guia">la guía</a>.</p>
    <table border="1">\(filas)</table>\(parrafos)<p>Fin del documento</p></body></html>
    """
    let url = carpeta.appendingPathComponent("informe.html")
    try Data(texto.utf8).write(to: url)
    return url
}

/// Píxeles azules en la parte de arriba de la primera página.
private func azules(_ url: URL) throws -> Int {
    let pagina = try #require(PDFDocument(url: url)?.page(at: 0))
    let imagen = try Conversiones.renderizar(pagina, numero: 1, ppp: 36)
    let rep = NSBitmapImageRep(cgImage: imagen)
    var cuenta = 0
    for y in 0..<(rep.pixelsHigh / 5) {
        for x in 0..<rep.pixelsWide {
            if let color = rep.colorAt(x: x, y: y), color.blueComponent > 0.5, color.redComponent < 0.3 { cuenta += 1 }
        }
    }
    return cuenta
}

@MainActor
@Suite(.serialized) struct PruebasHTML {
    @Test func entiendeLasDirecciones() {
        #expect(ConversorHTML.direccion("ejemplo.org/guia")?.absoluteString == "https://ejemplo.org/guia")
        #expect(ConversorHTML.direccion("  http://ejemplo.org  ")?.absoluteString == "http://ejemplo.org")
        #expect(ConversorHTML.direccion("http://localhost:8080")?.absoluteString == "http://localhost:8080")
        #expect(ConversorHTML.direccion("hola") == nil)
        #expect(ConversorHTML.direccion("dos palabras.com") == nil)
        #expect(ConversorHTML.direccion("ftp://ejemplo.org") == nil)
        #expect(ConversorHTML.direccion("") == nil)
    }

    @Test func nombreDesdeElTitulo() {
        #expect(ConversorHTML.nombre(desde: "Informe: 2026/27?", reserva: "web") == "Informe 2026 27")
        #expect(ConversorHTML.nombre(desde: "  \n ", reserva: "web") == "web")
        #expect(ConversorHTML.nombre(desde: String(repeating: "a", count: 200), reserva: "web").count == 80)
    }

    @Test func convierteConTextoEnlacesYVariasPaginas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try html(en: carpeta)
        let destino = carpeta.appendingPathComponent("informe.pdf")
        let r = try await ConversorHTML.convertir(origen, opciones: OpcionesHTML(), en: destino)
        #expect(r.titulo == "Informe de prueba: ¿2026?")
        #expect(r.paginas >= 3)
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.pageCount == r.paginas)
        let pagina = try #require(documento.page(at: 0))
        #expect(pagina.bounds(for: .mediaBox).size.width.rounded() == 595)
        #expect(pagina.string?.contains("Informe de prueba") == true)
        #expect(pagina.annotations.compactMap(\.url).map(\.absoluteString) == ["https://www.ejemplo.org/guia"])
        let ultima = try #require(documento.page(at: documento.pageCount - 1))
        #expect(ultima.string?.contains("Fin del documento") == true)
        let ocultos = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).filter { $0.hasPrefix(".") }
        #expect(ocultos.isEmpty)
    }

    @Test func papelOrientacionYMargenes() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try html(en: carpeta)
        func convertir(_ opciones: OpcionesHTML, _ nombre: String) async throws -> (Int, CGSize) {
            let destino = carpeta.appendingPathComponent(nombre)
            let r = try await ConversorHTML.convertir(origen, opciones: opciones, en: destino)
            let caja = try #require(PDFDocument(url: destino)?.page(at: 0)).bounds(for: .mediaBox).size
            return (r.paginas, CGSize(width: caja.width.rounded(), height: caja.height.rounded()))
        }
        let (normal, a4) = try await convertir(OpcionesHTML(), "a4.pdf")
        #expect(a4 == CGSize(width: 595, height: 842))
        let (_, carta) = try await convertir(OpcionesHTML(papel: .carta), "carta.pdf")
        #expect(carta == CGSize(width: 612, height: 792))
        let (apaisadas, horizontal) = try await convertir(OpcionesHTML(horizontal: true), "horizontal.pdf")
        #expect(horizontal == CGSize(width: 842, height: 595))
        #expect(apaisadas > normal)
        let (sinMargen, _) = try await convertir(OpcionesHTML(margen: .ninguno), "sin-margen.pdf")
        #expect(sinMargen < normal)
    }

    @Test func fondosSoloSiSePiden() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try html(en: carpeta)
        let sin = carpeta.appendingPathComponent("sin.pdf")
        let con = carpeta.appendingPathComponent("con.pdf")
        try await ConversorHTML.convertir(origen, opciones: OpcionesHTML(), en: sin)
        try await ConversorHTML.convertir(origen, opciones: OpcionesHTML(fondos: true), en: con)
        #expect(try azules(sin) < 50)
        #expect(try azules(con) > 500)
    }

    @Test func loQueNoCargaNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let destino = carpeta.appendingPathComponent("nada.pdf")
        let falta = carpeta.appendingPathComponent("no-existe.html")
        await #expect(throws: ErrorHTML.self) {
            try await ConversorHTML.convertir(falta, opciones: OpcionesHTML(), en: destino)
        }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
        // Una dirección que nunca responde se corta por tiempo.
        let lenta = try #require(URL(string: "http://10.255.255.1/"))
        await #expect(throws: ErrorHTML.self) {
            try await ConversorHTML.convertir(lenta, opciones: OpcionesHTML(), en: destino, espera: .seconds(2))
        }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
    }
}
