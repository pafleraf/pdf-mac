import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasComparar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Un PDF A4 con una línea de texto por elemento; cada lista es una página.
private func pdf(_ paginas: [[String]], nombre: String, en carpeta: URL) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
    for lineas in paginas {
        ctx.beginPDFPage(nil)
        for (i, linea) in lineas.enumerated() {
            let texto = NSAttributedString(string: linea, attributes: [.font: fuente])
            ctx.textPosition = CGPoint(x: 60, y: 760 - CGFloat(i) * 24)
            CTLineDraw(CTLineCreateWithAttributedString(texto), ctx)
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

private let contratoOriginal = [
    ["Cláusula primera: el plazo de pago es de 30 días.",
     "Cláusula segunda: el precio incluye el transporte.",
     "Cláusula tercera: las partes se someten a los tribunales."],
    ["Firmado en Madrid."],
]

private let contratoNuevo = [
    ["Cláusula primera: el plazo de pago es de 45 días.",
     "Cláusula segunda: el precio incluye el transporte."],
    ["Firmado en Madrid.",
     "Anexo: lista de precios."],
]

/// Texto de la página dentro de un rectángulo (en puntos de la página sin girar).
private func texto(en marco: MarcoPagina, de url: URL) throws -> String {
    let pagina = try #require(PDFDocument(url: url)?.page(at: marco.pagina))
    return pagina.selection(for: marco.rect)?.string ?? ""
}

/// Píxeles teñidos de un color dentro de un rectángulo de una página del informe.
private func tenidos(_ url: URL, pagina indice: Int, en rect: CGRect, rojo: Bool) throws -> Int {
    let pagina = try #require(PDFDocument(url: url)?.page(at: indice))
    let rep = NSBitmapImageRep(cgImage: try Conversiones.renderizar(pagina, numero: indice + 1, ppp: 72))
    var cuenta = 0
    let alto = rep.pixelsHigh
    for y in Int(rect.minY)..<Int(rect.maxY) {
        for x in Int(rect.minX)..<Int(rect.maxX) {
            // La imagen tiene el origen arriba; la página, abajo.
            guard let c = rep.colorAt(x: x, y: alto - 1 - y) else { continue }
            let marcado = rojo
                ? c.redComponent > 0.9 && c.greenComponent < 0.85 && c.blueComponent < 0.85
                : c.greenComponent > 0.85 && c.redComponent < 0.85 && c.blueComponent < 0.85
            if marcado { cuenta += 1 }
        }
    }
    return cuenta
}

@Suite(.serialized) struct PruebasComparar {
    @Test func agrupaLosCambiosEnBloques() {
        let a = "el plazo es de 30 días".split(separator: " ").map(String.init)
        let b = "el plazo es de 45 días hábiles".split(separator: " ").map(String.init)
        let bloques = Comparador.bloques(a, b)
        #expect(bloques.map(\.quitado) == [4..<5, 6..<6])
        #expect(bloques.map(\.anadido) == [4..<5, 6..<7])
        #expect(Comparador.bloques(a, a).isEmpty)
    }

    /// Quitar la frase del medio puede verse como «uno. Frase dos.» o como
    /// «Frase dos. Frase»: se prefiere el corte en final de frase.
    @Test func losTrozosEmpiezanYAcabanEnFinalDeFrase() {
        let a = "Frase uno. Frase dos. Frase tres.".split(separator: " ").map(String.init)
        let b = "Frase uno. Frase tres.".split(separator: " ").map(String.init)
        let bloques = Comparador.bloques(a, b)
        #expect(bloques.count == 1)
        #expect(bloques.first.map { Array(a[$0.quitado]) } == ["Frase", "dos."])
        #expect(Comparador.bloques(b, a).first.map { Array(a[$0.anadido]) } == ["Frase", "dos."])
    }

    @Test func lasComillasYGuionesTipograficosNoSonCambios() {
        #expect(Comparador.normalizar("«hola»") == Comparador.normalizar("“hola”"))
        #expect(Comparador.normalizar("2020–2021") == "2020-2021")
        #expect(Comparador.normalizar("e\u{301}") == "é")
    }

    @Test func encuentraLoCambiadoLoQuitadoYLoAnadido() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let antes = try pdf(contratoOriginal, nombre: "v1.pdf", en: carpeta)
        let despues = try pdf(contratoNuevo, nombre: "v2.pdf", en: carpeta)
        let r = try await Comparador.comparar(antes, con: despues)
        #expect(r.paginasAntes == 2 && r.paginasDespues == 2 && r.reconocidas == 0)
        #expect(r.cambios.map(\.tipo) == [.cambiado, .quitado, .anadido])
        #expect(r.cambios.map(\.id) == [1, 2, 3])

        let plazo = r.cambios[0]
        #expect(plazo.antes == "30" && plazo.despues == "45")
        #expect(plazo.paginaAntes == 0 && plazo.paginaDespues == 0)
        let marcoAntes = try #require(plazo.marcosAntes.first)
        let marcoDespues = try #require(plazo.marcosDespues.first)
        #expect(try texto(en: marcoAntes, de: antes).contains("30"))
        #expect(try texto(en: marcoDespues, de: despues).contains("45"))

        let quitado = r.cambios[1]
        #expect(quitado.antes == "Cláusula tercera: las partes se someten a los tribunales.")
        #expect(quitado.despues.isEmpty && quitado.marcosDespues.isEmpty)
        #expect(quitado.paginaAntes == 0)
        // Sin nada que marcar en la nueva, se salta a la palabra de al lado.
        #expect(quitado.anclaDespues != nil)

        let anadido = r.cambios[2]
        #expect(anadido.despues == "Anexo: lista de precios.")
        #expect(anadido.paginaDespues == 1 && anadido.paginaAntes == 1)
        #expect(anadido.marcosDespues.allSatisfy { $0.pagina == 1 })
    }

    @Test func dosVersionesIgualesNoTienenDiferencias() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let antes = try pdf(contratoOriginal, nombre: "a.pdf", en: carpeta)
        // Mismo texto con las líneas repartidas de otra forma.
        let despues = try pdf([contratoOriginal[0] + contratoOriginal[1]], nombre: "b.pdf", en: carpeta)
        let r = try await Comparador.comparar(antes, con: despues)
        #expect(r.sinDiferencias)
        #expect(r.palabrasAntes == r.palabrasDespues)
    }

    @Test func unCambioQuePasaDeUnaPaginaALaSiguiente() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let antes = try pdf([["Esto es lo último de la página uno"], ["comienzo de la página dos"]], nombre: "a.pdf", en: carpeta)
        let despues = try pdf([["Esto es lo último de la página UNO"], ["COMIENZO de la página dos"]], nombre: "b.pdf", en: carpeta)
        let r = try await Comparador.comparar(antes, con: despues)
        let cambio = try #require(r.cambios.first)
        #expect(r.cambios.count == 1)
        #expect(cambio.antes == "uno comienzo" && cambio.despues == "UNO COMIENZO")
        #expect(Set(cambio.marcosAntes.map(\.pagina)) == [0, 1])
        #expect(Set(cambio.marcosDespues.map(\.pagina)) == [0, 1])
    }

    @Test func elInformeLlevaLaListaYLasDosVersionesMarcadas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let antes = try pdf(contratoOriginal, nombre: "v1.pdf", en: carpeta)
        let despues = try pdf(contratoNuevo, nombre: "v2.pdf", en: carpeta)
        let r = try await Comparador.comparar(antes, con: despues)
        let destino = carpeta.appendingPathComponent("informe.pdf")
        try Comparador.informe(r, antes: antes, despues: despues, en: destino)

        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.pageCount == 1 + 2 + 2)
        let resumen = documento.page(at: 0)?.string ?? ""
        #expect(resumen.contains("3 cambios: 1 cambiado, 1 añadido y 1 quitado."))
        #expect(resumen.contains("Antes: «30»") && resumen.contains("Después: «45»"))
        let indice = try #require(documento.outlineRoot)
        #expect(indice.numberOfChildren == 3)
        #expect(indice.child(at: 1)?.destination?.page == documento.page(at: 1))
        #expect(indice.child(at: 2)?.destination?.page == documento.page(at: 3))

        // «30» en rojo en el original (página 2 del informe) y «45» en verde en la nueva (página 4).
        let rojo = try #require(r.cambios[0].marcosAntes.first).rect
        let verde = try #require(r.cambios[0].marcosDespues.first).rect
        #expect(try tenidos(destino, pagina: 1, en: rojo, rojo: true) > 10)
        #expect(try tenidos(destino, pagina: 3, en: verde, rojo: false) > 10)
        // La línea de «Firmado», que no cambia, no se marca.
        #expect(try tenidos(destino, pagina: 2, en: CGRect(x: 60, y: 758, width: 100, height: 12), rojo: true) == 0)
        let ocultos = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).filter { $0.hasPrefix(".") }
        #expect(ocultos.isEmpty)
    }

    @Test func sinDiferenciasElInformeLoDice() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let antes = try pdf(contratoOriginal, nombre: "a.pdf", en: carpeta)
        let despues = try pdf(contratoOriginal, nombre: "b.pdf", en: carpeta)
        let r = try await Comparador.comparar(antes, con: despues)
        let destino = carpeta.appendingPathComponent("informe.pdf")
        try Comparador.informe(r, antes: antes, despues: despues, en: destino)
        #expect(PDFDocument(url: destino)?.page(at: 0)?.string?.contains("No hay diferencias en el texto.") == true)
    }

    @Test func loQueNoSePuedeComparar() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let antes = try pdf(contratoOriginal, nombre: "a.pdf", en: carpeta)
        let blanco1 = try pdf([[]], nombre: "blanco1.pdf", en: carpeta)
        let blanco2 = try pdf([[]], nombre: "blanco2.pdf", en: carpeta)
        await #expect(throws: ErrorComparar.mismoArchivo) {
            _ = try await Comparador.comparar(antes, con: antes)
        }
        await #expect(throws: ErrorComparar.sinTexto("blanco1.pdf")) {
            _ = try await Comparador.comparar(blanco1, con: blanco2)
        }
        // Uno vacío contra uno con texto: todo sale como añadido.
        let r = try await Comparador.comparar(blanco1, con: antes)
        #expect(r.cambios.map(\.tipo) == [.anadido])
    }
}
