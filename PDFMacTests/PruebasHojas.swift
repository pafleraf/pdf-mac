import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-hojas-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let palabras = ["Primera", "Segunda", "Tercera", "Cuarta", "Quinta", "Sexta", "Septima", "Octava", "Novena"]
private let a4 = CGSize(width: 595, height: 842)

/// Un PDF ficticio con una palabra distinta arriba a la izquierda de cada página
/// («Primera pagina», «Segunda pagina»…). `tamanos` da el de cada página.
private func crearPDF(_ nombre: String, en carpeta: URL, tamanos: [CGSize]) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(origin: .zero, size: a4)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 28, nil)
    for (i, tamano) in tamanos.enumerated() {
        var pagina = CGRect(origin: .zero, size: tamano)
        let info = [kCGPDFContextMediaBox: Data(bytes: &pagina, count: MemoryLayout<CGRect>.size)] as CFDictionary
        ctx.beginPDFPage(info)
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: "\(palabras[i]) pagina", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
        ]))
        ctx.textPosition = CGPoint(x: 40, y: tamano.height - 80)
        CTLineDraw(linea, ctx)
        ctx.stroke(CGRect(x: 10, y: 10, width: tamano.width - 20, height: tamano.height - 20))
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

/// Centro de la palabra en la hoja `indice` del PDF montado, si está.
private func centro(de palabra: String, en url: URL, hoja indice: Int) throws -> CGPoint? {
    let documento = try #require(PDFDocument(url: url))
    let pagina = try #require(documento.page(at: indice))
    return documento.findString(palabra, withOptions: [.caseInsensitive])
        .first { $0.pages.contains(pagina) }
        .map { let b = $0.bounds(for: pagina); return CGPoint(x: b.midX, y: b.midY) }
}

@Suite("Varias páginas por hoja") struct PruebasHojas {

    @Test func eligeLaHojaYLaRejillaQueMasAprovechan() throws {
        let cinco = Array(repeating: a4, count: 5)
        // Dos A4 verticales caben mejor una junto a otra en una hoja apaisada.
        let dos = try Hojas.plan(tamanos: cinco, opciones: OpcionesHojas(modo: .porHoja(2)))
        #expect(dos.tamanoHoja.width > dos.tamanoHoja.height)
        #expect(dos.casillas.count == 2)
        #expect(dos.casillas[0].minX < dos.casillas[1].minX)
        #expect(dos.hojas == [[0, 1], [2, 3], [4, nil]])
        // Cuatro, en una hoja vertical de 2×2, y la 2 a la derecha de la 1.
        let cuatro = try Hojas.plan(tamanos: cinco, opciones: OpcionesHojas(modo: .porHoja(4)))
        #expect(cuatro.tamanoHoja.height > cuatro.tamanoHoja.width)
        #expect(cuatro.casillas[1].minX > cuatro.casillas[0].minX)
        #expect(cuatro.casillas[2].maxY < cuatro.casillas[0].minY)
        // Por columnas, la 2 va debajo de la 1.
        let columnas = try Hojas.plan(tamanos: cinco, opciones: OpcionesHojas(modo: .porHoja(4), orden: .porColumnas))
        #expect(columnas.casillas[1].maxY < columnas.casillas[0].minY)
        #expect(columnas.casillas[1].minX == columnas.casillas[0].minX)
        // Seis en vertical: 2 columnas y 3 filas.
        let seis = try Hojas.plan(tamanos: cinco, opciones: OpcionesHojas(modo: .porHoja(6), orientacion: .vertical))
        #expect(Set(seis.casillas.map(\.minX)).count == 2)
        #expect(Hojas.rejillas(2).count == 2 && Hojas.rejillas(16).count == 1)
    }

    @Test func elFolletoSaleEnElOrdenDeDoblar() throws {
        let ocho = try Hojas.plan(tamanos: Array(repeating: a4, count: 8), opciones: OpcionesHojas(modo: .folleto))
        #expect(ocho.hojas == [[7, 0], [1, 6], [5, 2], [3, 4]])
        #expect(ocho.tamanoHoja == CGSize(width: 841.89, height: 595.28))
        // Cinco páginas: se completa hasta ocho con tres en blanco al final.
        let cinco = try Hojas.plan(tamanos: Array(repeating: a4, count: 5), opciones: OpcionesHojas(modo: .folleto))
        #expect(cinco.hojas == [[nil, 0], [1, nil], [nil, 2], [3, 4]])
        // Una sola página: una hoja por las dos caras.
        let una = try Hojas.plan(tamanos: [a4], opciones: OpcionesHojas(modo: .folleto))
        #expect(una.hojas == [[nil, 0], [nil, nil]])
        // La cuenta de la pantalla es la del plan.
        for n in 1...20 {
            for modo in [ModoHojas.folleto] + ModoHojas.cantidades.map(ModoHojas.porHoja) {
                let plan = try Hojas.plan(tamanos: Array(repeating: a4, count: n), opciones: OpcionesHojas(modo: modo))
                #expect(plan.hojas.count == Hojas.numeroDeHojas(paginas: n, modo: modo))
                #expect(plan.hojas.joined().compactMap { $0 }.sorted() == Array(0..<n))
            }
        }
    }

    @Test func cadaPaginaCaeEnSuHojaYSuCasilla() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("informe.pdf", en: carpeta, tamanos: Array(repeating: a4, count: 5))
        let destino = carpeta.appendingPathComponent("informe-por-hoja.pdf")
        let resultado = try Hojas.montar(origen, en: destino, opciones: OpcionesHojas(modo: .porHoja(2), borde: true))
        #expect(resultado == .init(paginas: 5, hojas: 3, enBlanco: 0))

        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.pageCount == 3)
        let ancho = try #require(documento.page(at: 0)).bounds(for: .mediaBox).width
        // El texto sigue siendo texto, y cada palabra está en su mitad.
        let primera = try #require(try centro(de: "Primera", en: destino, hoja: 0))
        let segunda = try #require(try centro(de: "Segunda", en: destino, hoja: 0))
        #expect(primera.x < ancho / 2 && segunda.x > ancho / 2)
        #expect(try centro(de: "Tercera", en: destino, hoja: 1) != nil)
        let quinta = try #require(try centro(de: "Quinta", en: destino, hoja: 2))
        #expect(quinta.x < ancho / 2)
        #expect(try centro(de: "Primera", en: destino, hoja: 1) == nil)
    }

    @Test func lasGiradasYLasDeOtroTamanoVanDerechas() throws {
        let carpeta = try carpetaTemporal()
        let a5Apaisada = CGSize(width: 595, height: 420)
        let origen = try crearPDF("mezcla.pdf", en: carpeta, tamanos: [a4, a4, a5Apaisada, a4])
        // La segunda, girada 90°: tiene que salir girada también en la hoja.
        let documento = try #require(PDFDocument(url: origen))
        documento.page(at: 1)?.rotation = 90
        let girado = carpeta.appendingPathComponent("girado.pdf")
        #expect(documento.write(to: girado))

        let destino = carpeta.appendingPathComponent("girado-por-hoja.pdf")
        let resultado = try Hojas.montar(girado, en: destino, opciones: OpcionesHojas(modo: .porHoja(4)))
        #expect(resultado.hojas == 1)
        let hoja = try #require(PDFDocument(url: destino)?.page(at: 0))
        let tamano = hoja.bounds(for: .mediaBox).size
        // La comprobación interna ya mira las casillas; aquí, que la girada se ve
        // girada: su texto va de arriba abajo (la selección es más alta que ancha).
        let seleccion = try #require(PDFDocument(url: destino)?.findString("Segunda", withOptions: []).first)
        let caja = seleccion.bounds(for: try #require(seleccion.pages.first))
        #expect(caja.height > caja.width)
        #expect(caja.midX > tamano.width / 2 && caja.midY > tamano.height / 2)
        // La A5 apaisada, abajo a la izquierda y entera dentro de su casilla.
        let tercera = try #require(try centro(de: "Tercera", en: destino, hoja: 0))
        #expect(tercera.x < tamano.width / 2 && tercera.y < tamano.height / 2)
    }

    @Test func montaUnFolletoConPaginasEnBlanco() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("guia.pdf", en: carpeta, tamanos: Array(repeating: a4, count: 5))
        let destino = carpeta.appendingPathComponent("guia-folleto.pdf")
        let resultado = try Hojas.montar(origen, en: destino, opciones: OpcionesHojas(modo: .folleto))
        #expect(resultado == .init(paginas: 5, hojas: 4, enBlanco: 3))
        let documento = try #require(PDFDocument(url: destino))
        let ancho = try #require(documento.page(at: 0)).bounds(for: .mediaBox).width
        // Primera cara: en blanco a la izquierda (la 8) y la 1 a la derecha.
        #expect(try #require(try centro(de: "Primera", en: destino, hoja: 0)).x > ancho / 2)
        #expect(documento.page(at: 0)?.string?.contains("Segunda") != true)
        // Última cara: la 4 y la 5 juntas, en el centro del folleto.
        #expect(try #require(try centro(de: "Cuarta", en: destino, hoja: 3)).x < ancho / 2)
        #expect(try #require(try centro(de: "Quinta", en: destino, hoja: 3)).x > ancho / 2)
    }

    @Test func losComentariosSeDibujanComoSeVen() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("nota.pdf", en: carpeta, tamanos: [a4, a4])
        let documento = try #require(PDFDocument(url: origen))
        let texto = PDFAnnotation(bounds: CGRect(x: 60, y: 400, width: 300, height: 40), forType: .freeText, withProperties: nil)
        texto.contents = "Revisado conforme"
        texto.font = NSFont(name: "Helvetica", size: 18)
        documento.page(at: 1)?.addAnnotation(texto)
        let anotado = carpeta.appendingPathComponent("anotado.pdf")
        #expect(documento.write(to: anotado))

        let destino = carpeta.appendingPathComponent("anotado-por-hoja.pdf")
        _ = try Hojas.montar(anotado, en: destino, opciones: OpcionesHojas(modo: .porHoja(2)))
        let hoja = try #require(PDFDocument(url: destino)?.page(at: 0))
        // Se ve, a la derecha, pero ya no es una anotación que se pueda editar.
        #expect(hoja.annotations.isEmpty)
        let revisado = try #require(try centro(de: "Revisado", en: destino, hoja: 0))
        #expect(revisado.x > hoja.bounds(for: .mediaBox).width / 2)
    }

    /// Recortada con nuestra herramienta: la primera palabra queda fuera y no se
    /// ve, así que la comprobación no puede contar con ella.
    @Test func unaPaginaRecortadaEnsenaSoloSuRecorte() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("entera.pdf", en: carpeta, tamanos: [a4, a4])
        let documento = try #require(PDFDocument(url: origen))
        // La 1 pierde la franja de arriba, con todo su texto; la 2, 30 puntos a la izquierda.
        documento.page(at: 0)?.setBounds(CGRect(x: 0, y: 0, width: 595, height: 700), for: .cropBox)
        documento.page(at: 1)?.setBounds(CGRect(x: 30, y: 200, width: 565, height: 642), for: .cropBox)
        let recortado = carpeta.appendingPathComponent("recortado.pdf")
        #expect(documento.write(to: recortado))
        #expect(Hojas.palabraClave(try #require(PDFDocument(url: recortado)?.page(at: 0))) == nil)

        let destino = carpeta.appendingPathComponent("recortado-por-hoja.pdf")
        let opciones = OpcionesHojas(modo: .porHoja(2))
        _ = try Hojas.montar(recortado, en: destino, opciones: opciones)
        // La palabra está donde le toca según el recorte: a (40-30) puntos del
        // borde izquierdo de la página recortada, por la escala.
        let plan = try Hojas.plan(tamanos: [CGSize(width: 595, height: 700), CGSize(width: 565, height: 642)], opciones: opciones)
        let sitio = Hojas.colocacion(CGSize(width: 565, height: 642), en: plan.casillas[1])
        let hoja = try #require(PDFDocument(url: destino)?.page(at: 0))
        let texto = try #require(hoja.string)
        let caja = try #require(hoja.selection(for: (texto as NSString).range(of: "Segunda"))).bounds(for: hoja)
        #expect(abs(caja.minX - (sitio.minX + 10 * sitio.width / 565)) < 3)
    }

    /// El texto invisible del OCR también pasa: la copia se puede buscar.
    @Test func conservaElTextoInvisibleDelOCR() throws {
        let carpeta = try carpetaTemporal()
        let origen = carpeta.appendingPathComponent("ocr.pdf")
        var caja = CGRect(origin: .zero, size: a4)
        let ctx = try #require(CGContext(origen as CFURL, mediaBox: &caja, nil))
        ctx.beginPDFPage(nil)
        ctx.fill(CGRect(x: 40, y: 700, width: 200, height: 40))
        ctx.setTextDrawingMode(.invisible)
        ctx.textPosition = CGPoint(x: 40, y: 600)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Reconocido", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 28, nil),
        ])), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        #expect(Hojas.palabraClave(try #require(PDFDocument(url: origen)?.page(at: 0))) == "Reconocido")
        let destino = carpeta.appendingPathComponent("ocr-por-hoja.pdf")
        _ = try Hojas.montar(origen, en: destino, opciones: OpcionesHojas(modo: .porHoja(4)))
        #expect(PDFDocument(url: destino)?.string?.contains("Reconocido") == true)
    }

    @Test func avisaDeLoQueNoPuedeHacer() throws {
        let carpeta = try carpetaTemporal()
        let origen = try crearPDF("x.pdf", en: carpeta, tamanos: [a4, a4])
        #expect(throws: ErrorHojas.margenDemasiadoGrande) {
            try Hojas.plan(tamanos: [a4], opciones: OpcionesHojas(modo: .porHoja(16), margen: 60))
        }
        #expect(throws: ErrorPDF.destinoEsOrigen) {
            try Hojas.montar(origen, en: origen, opciones: OpcionesHojas())
        }
        #expect(Hojas.colocacion(CGSize(width: 100, height: 200), en: CGRect(x: 0, y: 0, width: 100, height: 100))
            == CGRect(x: 25, y: 0, width: 50, height: 100))
    }
}
