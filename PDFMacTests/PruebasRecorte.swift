import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasRecorte-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func texto(_ cadena: String, en punto: CGPoint, _ ctx: CGContext) {
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
    let atribuido = NSAttributedString(string: cadena, attributes: [.font: fuente])
    ctx.textPosition = punto
    CTLineDraw(CTLineCreateWithAttributedString(atribuido), ctx)
}

/// Páginas de 600 × 800 puntos sin girar. Cada una lleva un cuadrado rojo
/// arriba a la izquierda, «Dentro» en el centro y «Fuera» abajo a la
/// izquierda. Las de `blancas` van vacías; `giros` gira la página indicada.
private func pdf(paginas n: Int = 1, blancas: Set<Int> = [], giros: [Int: Int] = [:],
                 dibujo: ((CGContext) -> Void)? = nil, en carpeta: URL, nombre: String = "origen.pdf") throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    var caja = CGRect(x: 0, y: 0, width: 600, height: 800)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    for i in 0..<n {
        ctx.beginPDFPage(nil)
        if !blancas.contains(i) {
            if let dibujo {
                dibujo(ctx)
            } else {
                ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 700, width: 100, height: 100))
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                texto("Dentro", en: CGPoint(x: 270, y: 400), ctx)
                texto("Fuera", en: CGPoint(x: 20, y: 20), ctx)
            }
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    if !giros.isEmpty {
        let documento = try #require(PDFDocument(url: url))
        for (i, grados) in giros { documento.page(at: i)?.rotation = grados }
        #expect(documento.write(to: url))
    }
    return url
}

private func caja(_ url: URL, _ i: Int = 0) throws -> CGRect {
    try #require(PDFDocument(url: url)?.page(at: i)).bounds(for: .cropBox)
}

/// Texto que queda dentro de la caja de recorte.
private func textoVisible(_ url: URL, _ i: Int = 0) throws -> String {
    let pagina = try #require(PDFDocument(url: url)?.page(at: i))
    return pagina.selection(for: pagina.bounds(for: .cropBox))?.string ?? ""
}

private func rojos(_ url: URL) throws -> Int {
    let pagina = try #require(PDFDocument(url: url)?.page(at: 0))
    let rep = NSBitmapImageRep(cgImage: try Conversiones.renderizar(pagina, numero: 1, ppp: 36))
    var cuenta = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            if let c = rep.colorAt(x: x, y: y), c.redComponent > 0.8, c.greenComponent < 0.3 { cuenta += 1 }
        }
    }
    return cuenta
}

private func cerca(_ a: CGRect, _ b: CGRect, _ tolerancia: CGFloat = 0.5) -> Bool {
    abs(a.minX - b.minX) <= tolerancia && abs(a.minY - b.minY) <= tolerancia
        && abs(a.width - b.width) <= tolerancia && abs(a.height - b.height) <= tolerancia
}

@Suite(.serialized) struct PruebasRecorte {
    @Test func losMargenesSiguenElGiro() {
        let caja = CGRect(x: 0, y: 0, width: 600, height: 800)
        let m = Margenes(arriba: 10, abajo: 20, izquierda: 30, derecha: 40)
        #expect(Recorte.cajaNueva(caja, rotacion: 0, margenes: m) == CGRect(x: 30, y: 20, width: 530, height: 770))
        #expect(Recorte.cajaNueva(caja, rotacion: 90, margenes: m) == CGRect(x: 10, y: 30, width: 570, height: 730))
        #expect(Recorte.cajaNueva(caja, rotacion: 180, margenes: m) == CGRect(x: 40, y: 10, width: 530, height: 770))
        #expect(Recorte.cajaNueva(caja, rotacion: 270, margenes: m) == CGRect(x: 20, y: 40, width: 570, height: 730))
        #expect(Recorte.cajaNueva(caja, rotacion: -90, margenes: m) == Recorte.cajaNueva(caja, rotacion: 270, margenes: m))
    }

    @Test func margenesDesdeUnRecuadro() {
        let m = Margenes(dejando: CGRect(x: 50, y: 100, width: 400, height: 500), en: CGSize(width: 600, height: 800))
        #expect(m == Margenes(arriba: 100, abajo: 200, izquierda: 50, derecha: 150))
        #expect(m.zona(en: CGSize(width: 600, height: 800)) == CGRect(x: 50, y: 100, width: 400, height: 500))
        // Lo que se sale de la página no cuenta.
        let fuera = Margenes(dejando: CGRect(x: -20, y: -20, width: 200, height: 200), en: CGSize(width: 600, height: 800))
        #expect(fuera == Margenes(arriba: 0, abajo: 620, izquierda: 0, derecha: 420))
    }

    @Test func recortaConMargenesYElTextoDeFueraQuedaFuera() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try pdf(en: carpeta)
        #expect(try textoVisible(origen).contains("Fuera"))
        let destino = carpeta.appendingPathComponent("recortado.pdf")
        let r = try Recorte.recortar(origen, modo: .margenes(Margenes(abajo: 100, izquierda: 10)), en: destino)
        #expect(r == ResultadoRecorte(recortadas: 1, enBlanco: 0))
        #expect(try caja(destino) == CGRect(x: 10, y: 100, width: 590, height: 700))
        let visible = try textoVisible(destino)
        #expect(visible.contains("Dentro"))
        #expect(!visible.contains("Fuera"))
        // El original no se toca.
        #expect(try caja(origen) == CGRect(x: 0, y: 0, width: 600, height: 800))
        let ocultos = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).filter { $0.hasPrefix(".") }
        #expect(ocultos.isEmpty)
    }

    /// El cuadrado rojo está arriba a la izquierda sin girar. Girada, se ve en
    /// otra esquina: al dejar solo esa esquina tiene que seguir viéndose.
    @Test(arguments: [(0, true, false), (90, false, false), (180, false, true), (270, true, true)])
    func enPaginasGiradasSeRecortaLoQueSeVe(giro: Int, izquierda: Bool, abajo: Bool) throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try pdf(giros: [0: giro], en: carpeta)
        let visible = giro % 180 == 0 ? CGSize(width: 600, height: 800) : CGSize(width: 800, height: 600)
        let mitadX = visible.width / 2, mitadY = visible.height / 2
        let esquina = Margenes(arriba: abajo ? mitadY : 0, abajo: abajo ? 0 : mitadY,
                               izquierda: izquierda ? 0 : mitadX, derecha: izquierda ? mitadX : 0)
        let opuesta = Margenes(arriba: esquina.abajo, abajo: esquina.arriba,
                               izquierda: esquina.derecha, derecha: esquina.izquierda)
        let con = carpeta.appendingPathComponent("con.pdf")
        let sin = carpeta.appendingPathComponent("sin.pdf")
        try Recorte.recortar(origen, modo: .margenes(esquina), en: con)
        try Recorte.recortar(origen, modo: .margenes(opuesta), en: sin)
        #expect(try rojos(con) > 100)
        #expect(try rojos(sin) == 0)
        let tamano = try #require(PDFDocument(url: con)?.page(at: 0)).bounds(for: .cropBox).size
        #expect(tamano.width * tamano.height == mitadX * mitadY)
    }

    @Test func elAutomaticoSeAjustaAlContenido() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try pdf(paginas: 2, blancas: [1], dibujo: { ctx in
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 200, y: 300, width: 100, height: 50))
        }, en: carpeta)
        let destino = carpeta.appendingPathComponent("auto.pdf")
        let r = try Recorte.recortar(origen, modo: .automatico(borde: 10), en: destino)
        #expect(r == ResultadoRecorte(recortadas: 1, enBlanco: 1))
        #expect(cerca(try caja(destino, 0), CGRect(x: 190, y: 290, width: 120, height: 70), 1.5))
        // La página en blanco se queda como estaba.
        #expect(try caja(destino, 1) == CGRect(x: 0, y: 0, width: 600, height: 800))
    }

    @Test func elAutomaticoNoDejaPaginasDiminutas() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try pdf(dibujo: { ctx in
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 300, y: 400, width: 2, height: 2))
        }, en: carpeta)
        let destino = carpeta.appendingPathComponent("punto.pdf")
        try Recorte.recortar(origen, modo: .automatico(borde: 0), en: destino)
        let c = try caja(destino)
        #expect(c.width >= Recorte.minimo - 0.5 && c.height >= Recorte.minimo - 0.5)
        #expect(c.contains(CGPoint(x: 301, y: 401)))
    }

    @Test func soloLasPaginasElegidas() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try pdf(paginas: 4, en: carpeta)
        let destino = carpeta.appendingPathComponent("algunas.pdf")
        let r = try Recorte.recortar(origen, modo: .margenes(Margenes(arriba: 50)), paginas: [1, 3], en: destino)
        #expect(r.recortadas == 2)
        let entera = CGRect(x: 0, y: 0, width: 600, height: 800)
        let recortada = CGRect(x: 0, y: 0, width: 600, height: 750)
        #expect(try [0, 1, 2, 3].map { try caja(destino, $0) } == [entera, recortada, entera, recortada])
    }

    @Test func loQueNoSePuedeRecortarNoDejaNada() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try pdf(paginas: 2, en: carpeta)
        let blanco = try pdf(blancas: [0], en: carpeta, nombre: "blanco.pdf")
        let destino = carpeta.appendingPathComponent("nada.pdf")
        #expect(throws: ErrorRecorte.nadaQueRecortar) {
            try Recorte.recortar(origen, modo: .margenes(.cero), en: destino)
        }
        #expect(throws: ErrorRecorte.sinEspacio(pagina: 1)) {
            try Recorte.recortar(origen, modo: .margenes(Margenes(izquierda: 300, derecha: 290)), en: destino)
        }
        #expect(throws: ErrorRecorte.todasEnBlanco) {
            try Recorte.recortar(blanco, modo: .automatico(borde: 10), en: destino)
        }
        #expect(throws: ErrorPDF.paginaFueraDeRango(5, total: 2)) {
            try Recorte.recortar(origen, modo: .margenes(Margenes(arriba: 10)), paginas: [4], en: destino)
        }
        #expect(throws: ErrorPDF.destinoEsOrigen) {
            try Recorte.recortar(origen, modo: .margenes(Margenes(arriba: 10)), en: origen)
        }
        #expect(!FileManager.default.fileExists(atPath: destino.path))
    }
}
