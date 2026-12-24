import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-markdown-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Documento con todo lo que tiene que sobrevivir: títulos de tres niveles,
/// enlace oculto tras un texto, dirección a la vista, negrita y cursiva,
/// lista con viñetas, tabla y lista numerada.
private let html = """
<html><head><meta charset="utf-8"></head><body>
<h1>Informe de actividad 2026</h1>
<p>Este documento resume la actividad de la consulta. Más información en <a href="https://www.ejemplo.org/guia">la guía oficial</a> o en https://www.ejemplo.org.</p>
<h2>Objetivos</h2>
<ul><li>Reducir la lista de espera</li><li>Mejorar la educación sanitaria</li><li>Revisar los protocolos de tratamiento</li></ul>
<h2>Resultados por trimestre</h2>
<table border="1"><tr><th>Trimestre</th><th>Consultas</th><th>Primeras visitas</th></tr>
<tr><td>T1</td><td>412</td><td>88</td></tr><tr><td>T2</td><td>398</td><td>92</td></tr><tr><td>T3</td><td>455</td><td>101</td></tr></table>
<h3>Pasos siguientes</h3>
<ol><li>Analizar los datos</li><li>Presentar el informe</li></ol>
<p>Texto con <b>negrita</b> y <i>cursiva</i> en un párrafo final que es bastante largo para que ocupe más de una línea en la página y se vea cómo se unen las líneas.</p>
</body></html>
"""

/// PDF a partir de HTML con LibreOffice (como lo haría Writer).
private func pdfDesdeHTML(en carpeta: URL) async throws -> URL {
    let motor = try #require(MotorLibreOffice.localizar(), "Falta LibreOffice: brew install --cask libreoffice")
    let origen = carpeta.appendingPathComponent("informe.html")
    try Data(html.utf8).write(to: origen)
    let perfil = try carpetaTemporal()
    defer { try? FileManager.default.removeItem(at: perfil) }
    _ = try await ProgramaExterno.ejecutar(motor.ruta, argumentos: [
        "--headless", "--norestore", "--nolockcheck", "-env:UserInstallation=\(perfil.absoluteString)",
        "--convert-to", "pdf:writer_web_pdf_Export", "--outdir", carpeta.path, origen.path,
    ])
    let pdf = carpeta.appendingPathComponent("informe.pdf")
    #expect(FileManager.default.fileExists(atPath: pdf.path))
    return pdf
}

private let a4 = CGRect(x: 0, y: 0, width: 595, height: 842)

private func fuente(_ nombre: String, _ tamano: CGFloat) -> CTFont {
    CTFontCreateWithName(nombre as CFString, tamano, nil)
}

/// Escribe una línea con CoreText; `y` es la línea base desde abajo.
private func linea(_ texto: String, _ f: CTFont, x: CGFloat = 60, y: CGFloat, en ctx: CGContext) {
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): f,
    ]))
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(l, ctx)
}

/// Informe de varias páginas dibujado a mano: encabezado y pie repetidos
/// («Memoria anual · Servicio» y «Página N de M»), un título en negrita del
/// mismo tamaño que el texto y una palabra partida con guion al final de línea.
private func pdfConEncabezados(_ paginas: Int, en carpeta: URL, girada: Bool = false) throws -> URL {
    let url = carpeta.appendingPathComponent(girada ? "girado.pdf" : "memoria.pdf")
    var caja = a4
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    let normal = fuente("Helvetica", 12), negrita = fuente("Helvetica-Bold", 12), grande = fuente("Helvetica-Bold", 20)
    for p in 1...paginas {
        ctx.beginPDFPage(nil)
        linea("Memoria anual · Servicio de consultas", normal, y: 800, en: ctx)
        linea("Capítulo \(p)", grande, y: 720, en: ctx)
        linea("Resumen del periodo", negrita, y: 680, en: ctx)
        linea("Durante este periodo se ha revisado el trata-", normal, y: 650, en: ctx)
        linea("miento de todos los casos de la página \(p).", normal, y: 634, en: ctx)
        linea("Página \(p) de \(paginas)", normal, x: 260, y: 40, en: ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    if girada {
        let documento = try #require(PDFDocument(url: url))
        for i in 0..<documento.pageCount { documento.page(at: i)?.rotation = 90 }
        #expect(documento.write(to: url))
    }
    return url
}

/// Copia «escaneada»: cada página como imagen JPEG, sin texto seleccionable.
private func escanear(_ origen: URL, en carpeta: URL) throws -> URL {
    let documento = try #require(PDFDocument(url: origen))
    let url = carpeta.appendingPathComponent("escaneado.pdf")
    var caja = a4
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

@Suite(.serialized) struct PruebasMarkdown {
    @Test func conservaTitulosEnlacesListasYTablas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let pdf = try await pdfDesdeHTML(en: carpeta)
        let resultado = try await ConversorMarkdown.convertir(pdf)
        let md = resultado.markdown
        print("---- Markdown (HTML) ----\n\(md)----")
        #expect(resultado.paginas == 1)
        #expect(resultado.reconocidas == 0)
        #expect(md.hasPrefix("# Informe de actividad 2026\n"))
        #expect(md.contains("\n## Objetivos\n"))
        #expect(md.contains("\n## Resultados por trimestre\n\n| Trimestre"))
        #expect(md.contains("\n### Pasos siguientes\n"))
        #expect(md.contains("[la guía oficial](https://www.ejemplo.org/guia)"))
        #expect(md.contains("https://www.ejemplo.org."))
        #expect(md.contains("- Reducir la lista de espera\n- Mejorar la educación sanitaria\n- Revisar los protocolos de tratamiento"))
        #expect(md.contains("1. Analizar los datos\n2. Presentar el informe"))
        #expect(md.contains("| Trimestre | Consultas | Primeras visitas |\n| --- | --- | --- |\n| T1 | 412 | 88 |\n| T2 | 398 | 92 |\n| T3 | 455 | 101 |"))
        // La fuente va dentro del PDF y no está instalada: la negrita se lee de su nombre.
        #expect(md.contains("**negrita** y *cursiva*"))
        #expect(md.contains("que ocupe más de una línea en la página y se vea cómo se unen las líneas."))
        // Los textos de la lista y la tabla no se repiten como párrafos sueltos.
        #expect(md.components(separatedBy: "Reducir la lista de espera").count == 2)
        #expect(md.components(separatedBy: "412").count == 2)
    }

    @Test func quitaEncabezadosYPiesRepetidosYUnePalabrasPartidas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let pdf = try pdfConEncabezados(4, en: carpeta)
        let resultado = try await ConversorMarkdown.convertir(pdf)
        let md = resultado.markdown
        print("---- Markdown (memoria) ----\n\(md)----")
        #expect(resultado.quitados == 8)
        #expect(!md.contains("Memoria anual"))
        #expect(!md.contains("Página 2 de 4"))
        #expect(md.contains("# Capítulo 1\n"))
        #expect(md.contains("# Capítulo 4\n"))
        #expect(md.contains("## Resumen del periodo\n"))
        #expect(md.contains("se ha revisado el tratamiento de todos los casos de la página 3."))

        let sinQuitar = try await ConversorMarkdown.convertir(pdf, quitarRepetidos: false)
        #expect(sinQuitar.quitados == 0)
        #expect(sinQuitar.markdown.contains("Página 2 de 4"))
        #expect(sinQuitar.markdown.components(separatedBy: "Memoria anual").count == 5)
    }

    /// Con /Rotate 90 la página se ve tumbada; el texto tiene que salir igual.
    @Test func paginasGiradas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let pdf = try pdfConEncabezados(1, en: carpeta, girada: true)
        let md = try await ConversorMarkdown.convertir(pdf).markdown
        print("---- Markdown (girado) ----\n\(md)----")
        #expect(md.contains("Capítulo 1"))
        #expect(md.contains("tratamiento de todos los casos"))
    }

    @Test func unEscaneoSaleDelReconocimiento() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let escaneo = try escanear(try await pdfDesdeHTML(en: carpeta), en: carpeta)
        let resultado = try await ConversorMarkdown.convertir(escaneo)
        let md = resultado.markdown
        print("---- Markdown (escaneo) ----\n\(md)----")
        #expect(resultado.reconocidas == 1)
        #expect(md.hasPrefix("# Informe de actividad 2026\n"))
        #expect(md.contains("## Objetivos"))
        #expect(md.contains("- Reducir la lista de espera"))
        #expect(md.contains("| Trimestre | Consultas | Primeras visitas |\n| --- | --- | --- |"))
        #expect(md.contains("| T2 | 398 | 92 |"))
        #expect(md.contains("1. Analizar los datos"))
        // El título va antes de su tabla.
        let titulo = try #require(md.range(of: "Resultados por trimestre"))
        let tabla = try #require(md.range(of: "| Trimestre"))
        #expect(titulo.lowerBound < tabla.lowerBound)
    }

    @Test func guardaJuntoAlOriginalSinPisar() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = carpeta.appendingPathComponent("informe.pdf")
        let primero = try ConversorMarkdown.guardar("# Uno\n", junto: origen)
        let segundo = try ConversorMarkdown.guardar("# Dos\n", junto: origen)
        #expect(primero.lastPathComponent == "informe.md")
        #expect(segundo.lastPathComponent == "informe (2).md")
        #expect(try String(contentsOf: primero, encoding: .utf8) == "# Uno\n")
    }

    @Test func rechazaPDFSinTextoNiNadaQueReconocer() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let url = carpeta.appendingPathComponent("blanco.pdf")
        var caja = a4
        let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
        ctx.beginPDFPage(nil); ctx.endPDFPage(); ctx.closePDF()
        await #expect(throws: ErrorMarkdown.sinTexto("blanco.pdf")) {
            try await ConversorMarkdown.convertir(url)
        }
    }

    // MARK: Piezas sueltas

    @Test func escapaLoQueMarkdownTomariaPorFormato() {
        func enLinea(_ s: String) -> String { Texto.enLinea(Texto.caracteres(s)) }
        #expect(enLinea("Dosis *nueva* con `código`") == #"Dosis \*nueva\* con \`código\`"#)
        #expect(enLinea("# no es un título") == ##"\# no es un título"##)
        #expect(enLinea("- no es lista") == #"\- no es lista"#)
        #expect(enLinea("2026. Un año") == #"2026\. Un año"#)
        #expect(enLinea("nombre_de_archivo y [corchetes]") == "nombre_de_archivo y [corchetes]")
        #expect(Texto.celda(Texto.caracteres("a | b")) == #"a \| b"#)
    }

    @Test func uneLineasYPalabrasPartidas() {
        func unir(_ s: String) -> String { Texto.plano(Texto.unirLineas(Texto.caracteres(s))) }
        #expect(unir("el trata-\nmiento") == "el tratamiento")
        #expect(unir("línea uno\nlínea  dos ") == "línea uno línea dos")
        // Un guion delante de mayúscula o número no es una palabra partida.
        #expect(unir("Castilla-\nLa Mancha") == "Castilla- La Mancha")
        #expect(unir("de 10-\n20 días") == "de 10- 20 días")
    }

    @Test func estilosYEnlacesEnLinea() {
        let url = URL(string: "https://ejemplo.org/a b")!
        func c(_ s: String, negrita: Bool = false, cursiva: Bool = false, enlace: URL? = nil) -> [CaracterMD] {
            s.map { CaracterMD(letra: $0, indice: 0, centro: .zero, tamano: 12, negrita: negrita, cursiva: cursiva, enlace: enlace) }
        }
        let texto = c("Ver ") + c("esto", negrita: true) + c(" y ") + c("aquello", cursiva: true) + c(" en ") + c("la web", enlace: url) + c(".")
        #expect(Texto.enLinea(texto) == "Ver **esto** y *aquello* en [la web](https://ejemplo.org/a%20b).")
        // Todo en negrita no se marca: se decide como encabezado.
        #expect(Texto.enLinea(c("Resumen", negrita: true)) == "Resumen")
        let direccion = URL(string: "https://ejemplo.org")!
        #expect(Texto.enLinea(c("https://ejemplo.org", enlace: direccion)) == "<https://ejemplo.org>")
    }

    @Test func tablasSinFilasNiColumnasVacias() {
        let md = Escritor.tabla([["A", "", "B"], ["", "", ""], ["1", "", "2"]])
        #expect(md == "| A | B |\n| --- | --- |\n| 1 | 2 |")
        #expect(Escritor.tabla([["", ""]]) == nil)
    }

    @Test func ordenDeLecturaConDosColumnas() {
        func b(_ texto: String, x: CGFloat, y: CGFloat, ancho: CGFloat = 0.4) -> BloqueMD {
            BloqueMD(tipo: .parrafo, texto: texto, plano: texto, marco: CGRect(x: x, y: y, width: ancho, height: 0.05))
        }
        let desordenados = [b("D", x: 0.55, y: 0.6), b("Título", x: 0.1, y: 0.9, ancho: 0.8), b("B", x: 0.05, y: 0.6),
                            b("C", x: 0.55, y: 0.7), b("A", x: 0.05, y: 0.7), b("Pie", x: 0.1, y: 0.2, ancho: 0.8)]
        #expect(Orden.lectura(desordenados).map(\.plano) == ["Título", "A", "B", "C", "D", "Pie"])
        // Una sola columna con una fecha a la derecha: de arriba abajo.
        let simple = [b("Fecha", x: 0.7, y: 0.9, ancho: 0.2), b("Texto", x: 0.05, y: 0.8), b("Más", x: 0.05, y: 0.7)]
        #expect(Orden.lectura(simple).map(\.plano) == ["Fecha", "Texto", "Más"])
    }

    @Test func unaFraseEnMinusculaNoEsTitulo() {
        let largo = String(repeating: "texto normal ", count: 20)
        var paginas = [[BloqueMD(tipo: .parrafo, texto: "continuación de algo", plano: "continuación de algo", tamano: 16),
                        BloqueMD(tipo: .parrafo, texto: largo, plano: largo, tamano: 11)]]
        Escritor.asignarEncabezados(&paginas)
        #expect(paginas[0][0].tipo == .parrafo)
    }

    @Test func nivelesDeEncabezadoPorTamano() {
        func p(_ texto: String, _ tamano: CGFloat, negrita: Bool = false) -> BloqueMD {
            BloqueMD(tipo: .parrafo, texto: texto, plano: texto, tamano: tamano, negrita: negrita)
        }
        let largo = String(repeating: "texto normal ", count: 20)
        var paginas = [[p("Título", 24), p(largo, 11), p("Sección", 16), p(largo, 11), p("Apartado", 13),
                        p("En negrita", 11, negrita: true), p(largo, 11)]]
        Escritor.asignarEncabezados(&paginas)
        #expect(paginas[0].map(\.tipo) == [.encabezado(1), .parrafo, .encabezado(2), .parrafo, .encabezado(3), .encabezado(3), .parrafo])
    }
}
