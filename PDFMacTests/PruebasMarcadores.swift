import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-marcadores-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Cinco páginas ficticias (la 2 girada 90° y recortada, la 3 girada 270°) y un índice con de todo.
private func crearConIndice(_ nombre: String = "indice.pdf", conIndice: Bool = true, en carpeta: URL) throws -> URL {
    var objetos: [Int: String] = [
        1: "<</Type/Catalog/Pages 2 0 R/Lang(es)" + (conIndice ? "/Outlines 20 0 R/Names<</Dests<</Names[(anexo)<</D[7 0 R/XYZ 0 700 null]>>]>>>>>>" : ">>"),
        2: "<</Type/Pages/Kids[3 0 R 4 0 R 5 0 R 6 0 R 7 0 R]/Count 5/MediaBox[0 0 612 792]/Resources<</Font<</F1 8 0 R>>>>>>",
        3: "<</Type/Page/Parent 2 0 R/Contents 9 0 R/Annots[<</Type/Annot/Subtype/Link/Rect[10 10 50 50]/Dest[5 0 R/Fit]>>]>>",
        4: "<</Type/Page/Parent 2 0 R/Rotate 90/CropBox[0 100 500 700]/Contents 9 0 R>>",
        5: "<</Type/Page/Parent 2 0 R/Rotate 270/Contents 9 0 R>>",
        6: "<</Type/Page/Parent 2 0 R/Contents 9 0 R>>", 7: "<</Type/Page/Parent 2 0 R/Contents 9 0 R>>",
        8: "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        9: "<</Length 44>>\nstream\nBT /F1 24 Tf 90 600 Td (Texto de prueba) Tj ET\nendstream",
    ]
    if conIndice {
        objetos.merge([
            20: "<</Type/Outlines/First 21 0 R/Last 26 0 R/Count 5>>",
            // Con color y negrita, y dos apartados.
            21: "<</Title(Uno)/Parent 20 0 R/Next 24 0 R/First 22 0 R/Last 23 0 R/Count 2/C[1 0 0]/F 2/Dest[3 0 R/FitH 640]>>",
            22: "<</Title(Uno  A)/Parent 21 0 R/Next 23 0 R/A<</S/GoTo/D[4 0 R/XYZ 72 500 1.5]>>>>",
            23: "<</Title<FEFF00C10072006200F3006C0020D83DDC1F>/Parent 21 0 R/Prev 22 0 R/Dest(anexo)>>",
            // Cerrado: su apartado no se ve al abrir.
            24: "<</Title(Dos)/Parent 20 0 R/Prev 21 0 R/Next 26 0 R/First 25 0 R/Last 25 0 R/Count -1/Dest[2/Fit]>>",
            25: "<</Title(Web)/Parent 24 0 R/A<</S/URI/URI(https://example.org/a)>>>>",
            26: "<</Title(Fuera)/Parent 20 0 R/Prev 24 0 R/A<</S/GoToR/F(otro.pdf)/D[0/Fit]>>>>",
        ]) { $1 }
    }
    var texto = "%PDF-1.7\n", sitios: [Int: Int] = [:]
    let ultimo = objetos.keys.max()!
    for n in objetos.keys.sorted() {
        sitios[n] = texto.utf8.count
        texto += "\(n) 0 obj\n\(objetos[n]!)\nendobj\n"
    }
    let tabla = texto.utf8.count
    texto += "xref\n0 \(ultimo + 1)\n0000000000 65535 f \n"
    for n in 1...ultimo { texto += sitios[n].map { String(format: "%010d 00000 n \n", $0) } ?? "0000000000 65535 f \n" }
    texto += "trailer\n<</Size \(ultimo + 1)/Root 1 0 R>>\nstartxref\n\(tabla)\n%%EOF\n"
    let url = carpeta.appendingPathComponent(nombre)
    try Data(texto.utf8).write(to: url)
    return url
}

/// Cambia un trozo del PDF por otro igual de largo, para no mover nada.
private func cambiar(_ a: String, por b: String, en url: URL) throws {
    let texto = try String(contentsOf: url, encoding: .utf8)
    try #require(a.utf8.count == b.utf8.count && texto.contains(a))
    try Data(texto.replacingOccurrences(of: a, with: b).utf8).write(to: url)
}

/// «Uno/Uno A/·Dos»: cada punto es un nivel.
private func esquema(_ m: [Marcador]) -> String { m.map { String(repeating: "·", count: $0.nivel) + $0.titulo }.joined(separator: " ") }

private func lista(_ texto: String) -> [Marcador] {
    texto.split(separator: " ").map { t in
        let nivel = t.prefix { $0 == "·" }.count
        return Marcador(titulo: String(t.dropFirst(nivel)), nivel: nivel, destino: .pagina(0, altura: nil))
    }
}

private func objetos(_ url: URL) async throws -> Objetos {
    try await Limpieza.objetos(de: url, motor: try #require(MotorQpdf.localizar()))
}

/// Un documento con título, apartados y texto normal, y el mismo encabezado en
/// todas las páginas. Con `escaneado`, las páginas son imágenes.
private func crearGuia(en carpeta: URL, escaneado: Bool = false) throws -> URL {
    let url = carpeta.appendingPathComponent(escaneado ? "escaneo.pdf" : "guia.pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let pdf = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    let paginas: [[(String, CGFloat)]] = [
        [("Guía de acogida", 30), ("Horarios", 20), ("cuerpo", 12)],
        [("Visitas", 20), ("cuerpo", 12), ("cuerpo", 12)],
        [("Normas de la planta", 30), ("cuerpo", 12), ("Teléfonos", 20), ("cuerpo", 12)],
    ]
    let cuerpo = ["Este es un documento inventado para probar la aplicación de escritorio,",
                  "con varias líneas seguidas que forman un párrafo de texto normal y que",
                  "sirven para que el tamaño más frecuente sea el del cuerpo del documento."]
    for contenido in paginas {
        pdf.beginPDFPage(nil)
        let ctx: CGContext
        if escaneado {
            ctx = try #require(CGContext(data: nil, width: 1785, height: 2526, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 1785, height: 2526))
            ctx.scaleBy(x: 3, y: 3)
        } else {
            ctx = pdf
        }
        func escribir(_ texto: String, _ tamano: CGFloat, y: CGFloat) {
            let fuente = CTFontCreateWithName("Helvetica" as CFString, tamano, nil)
            ctx.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): fuente,
            ])), ctx)
        }
        escribir("Hospital inventado", 9, y: 810)
        var y: CGFloat = 730
        for (texto, tamano) in contenido {
            for linea in texto == "cuerpo" ? cuerpo : [texto] {
                escribir(linea, tamano, y: y)
                y -= tamano * 1.4
            }
            y -= 30
        }
        if escaneado { pdf.draw(try #require(ctx.makeImage()), in: caja) }
        pdf.endPDFPage()
    }
    pdf.closePDF()
    return url
}

@Suite("Editar marcadores") struct PruebasEditarMarcadores {

    // MARK: Editar la lista

    @Test func mueveMeteYSacaConLoQueLlevaDentro() {
        var m = lista("A ·a1 ·a2 B ·b1 C")
        m.subir(3)
        #expect(esquema(m) == "B ·b1 A ·a1 ·a2 C")
        m.bajar(0)
        #expect(esquema(m) == "A ·a1 ·a2 B ·b1 C")
        m.meter(3)
        #expect(esquema(m) == "A ·a1 ·a2 ·B ··b1 C")
        // Sacar uno del medio no se lleva a los siguientes.
        m.sacar(1)
        #expect(esquema(m) == "A ·a2 ·B ··b1 a1 C")
        m.borrar(2)
        #expect(esquema(m) == "A ·a2 a1 C")
        m.anadir(lista("N")[0], despuesDe: 0)
        #expect(esquema(m) == "A ·a2 N a1 C")
        m.anadir(lista("Z")[0], despuesDe: nil)
        #expect(esquema(m) == "A ·a2 N a1 C Z")
        #expect(!m.puedeSubir(0) && !m.puedeMeter(1) && !m.puedeSacar(0) && !m.puedeBajar(5) && m.puedeSacar(1))
    }

    @Test func arrastraTomandoElNivelDelSitio() {
        var m = lista("A ·a1 ·a2 B ·b1 C")
        m.mover(3, a: 1)
        #expect(esquema(m) == "A ·B ··b1 ·a1 ·a2 C")
        m.mover(1, a: 6)
        #expect(esquema(m) == "A ·a1 ·a2 C ·B ··b1")
        // Soltarlo dentro de sí mismo no hace nada.
        m.mover(0, a: 2)
        #expect(esquema(m) == "A ·a1 ·a2 C ·B ··b1")
    }

    /// Dos mil cambios al azar (siempre los mismos): nunca se pierde un marcador
    /// ni queda un hueco en los niveles.
    @Test func ningunCambioRompeElArbol() {
        var azar: UInt64 = 7
        func siguiente(_ n: Int) -> Int {
            azar = azar &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((azar >> 33) % UInt64(n))
        }
        var m = lista("A ·a1 ··x ·a2 B ·b1 C D ·d1 ··y ··z")
        let ids = Set(m.map(\.id))
        for _ in 0..<2000 {
            let i = siguiente(m.count)
            switch siguiente(5) {
            case 0: m.subir(i)
            case 1: m.bajar(i)
            case 2: m.meter(i)
            case 3: m.sacar(i)
            default: m.mover(i, a: siguiente(m.count + 1))
            }
            #expect(Set(m.map(\.id)) == ids && m.count == ids.count)
            #expect(m[0].nivel == 0 && zip(m, m.dropFirst()).allSatisfy { $1.nivel >= 0 && $1.nivel <= $0.nivel + 1 })
        }
    }

    // MARK: Leer y guardar

    @Test func leeElIndiceQueYaHay() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let d = try await Marcadores.leer(crearConIndice(en: carpeta))
        #expect(esquema(d.marcadores) == "Uno ·Uno  A ·Árból 🐟 Dos ·Web Fuera")
        #expect(d.marcadores.map(\.pagina) == [0, 1, 4, 2, nil, nil])
        #expect(d.marcadores[4].destino == .propio(pagina: nil, accion: "https://example.org/a"))
        #expect(d.marcadores.map(\.abierto) == [true, true, true, false, true, true])
        #expect(d.paginas == 5 && !d.firmado)
        #expect(try await Marcadores.leer(crearConIndice("sin.pdf", conIndice: false, en: carpeta)).marcadores.isEmpty)
    }

    @Test func guardaLosCambiosYRespetaElResto() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearConIndice(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        var m = try await Marcadores.leer(origen).marcadores
        m[1].titulo = "Años (1ª parte) — 日本 🎉"
        m[3].destino = .pagina(3, altura: nil)
        m.subir(5)
        m.anadir(Marcador(titulo: "  Nuevo\n apartado ", destino: .pagina(1, altura: nil)), despuesDe: 1)
        m.append(Marcador(titulo: "Giro", destino: .pagina(2, altura: 0.5)))
        try await Marcadores.guardar(m, de: origen, en: destino)

        let o = try await objetos(destino), paginas = o.paginas()
        let l = try await Marcadores.leer(destino)
        #expect(esquema(l.marcadores) == "Uno ·Años (1ª parte) — 日本 🎉 ·Nuevo apartado ·Árból 🐟 Fuera Dos ·Web Giro")
        #expect(l.marcadores.map(\.pagina) == [0, 1, 1, 4, nil, 3, nil, 2])
        func d(_ i: Int) -> [String: Any] { l.marcadores[i].origen.flatMap(o.diccionarioPropio) ?? [:] }
        func numeros(_ v: Any?) -> [Double] { (o.lista(v) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue } }
        // Lo que no se ha tocado sigue igual: color, estilo, destino exacto y acciones.
        #expect(numeros(d(0)["/C"]) == [1, 0, 0] && (d(0)["/F"] as? NSNumber)?.intValue == 2)
        #expect(o.lista(d(0)["/Dest"])?[1] as? String == "/FitH")
        #expect(numeros(o.diccionario(d(1)["/A"])?["/D"]) == [72, 500, 1.5])
        #expect(o.texto(d(3)["/Dest"]) == "anexo")
        #expect(o.texto(o.diccionario(d(6)["/A"])?["/URI"]) == "https://example.org/a")
        #expect(o.diccionario(d(4)["/A"])?["/S"] as? String == "/GoToR")
        // Destinos nuevos: la esquina de arriba a la izquierda tal como se ve.
        // Girada 90° y recortada, es la de abajo a la izquierda del papel.
        #expect(numeros(d(2)["/Dest"]) == [0, 100])
        #expect(numeros(d(5)["/Dest"]) == [0, 792])
        #expect(o.lista(d(5)["/Dest"])?.first as? String == String(paginas[3].dropFirst(4)))
        // Girada 270°, a media altura: el borde derecho del papel, a media anchura.
        #expect(numeros(d(7)["/Dest"]) == [306, 792])
        // Cuentas: 5 a la vista en el primer nivel y sus abiertos; «Dos» sigue cerrado.
        #expect((o.diccionario(o.catalogo?["/Outlines"])?["/Count"] as? NSNumber)?.intValue == 7)
        #expect((d(5)["/Count"] as? NSNumber)?.intValue == -1)
        #expect(o.catalogo?["/PageMode"] as? String == "/UseOutlines")
        #expect(o.texto(o.catalogo?["/Lang"]) == "es")

        // Y PDFKit, que no usa nada de lo anterior, ve lo mismo.
        let pdf = try #require(PDFDocument(url: destino)), raiz = try #require(pdf.outlineRoot)
        #expect((0..<raiz.numberOfChildren).map { raiz.child(at: $0)?.label } == ["Uno", "Fuera", "Dos", "Giro"])
        let nuevo = try #require(raiz.child(at: 0)?.child(at: 1))
        #expect(nuevo.label == "Nuevo apartado")
        #expect(nuevo.destination?.page.map(pdf.index) == 1)
    }

    /// Al llevar a otra página uno que tenía una acción, la acción se quita: si
    /// quedaran las dos cosas, cada lector iría a un sitio.
    @Test func cambiaElDestinoDeLosQueTienenAccion() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearConIndice(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        var m = try await Marcadores.leer(origen).marcadores
        for i in [1, 2, 4, 5] { m[i].destino = .pagina(3, altura: nil) }
        try await Marcadores.guardar(m, de: origen, en: destino)
        // qpdf renumera los objetos al guardar: se buscan en el índice guardado.
        let o = try await objetos(destino), l = try await Marcadores.leer(destino).marcadores
        for i in [1, 2, 4, 5] {
            let d = try #require(l[i].origen.flatMap(o.diccionarioPropio))
            #expect(d["/A"] == nil && o.lista(d["/Dest"]) != nil)
        }
        let pdf = try #require(PDFDocument(url: destino)), raiz = try #require(pdf.outlineRoot)
        for nodo in [raiz.child(at: 0)?.child(at: 0), raiz.child(at: 0)?.child(at: 1), raiz.child(at: 1)?.child(at: 0), raiz.child(at: 2)] {
            #expect(nodo?.destination?.page.map(pdf.index) == 3)
        }
    }

    /// Un índice roto que vuelve al principio se lee una sola vez y se guarda arreglado.
    @Test(.timeLimit(.minutes(1))) func unIndiceQueDaVueltasNoSeAtasca() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearConIndice(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        try cambiar("/Prev 24 0 R/A", por: "/Next 21 0 R/A", en: origen)
        let m = try await Marcadores.leer(origen).marcadores
        #expect(m.count == 6)
        try await Marcadores.guardar(m, de: origen, en: destino)
        let o = try await objetos(destino), l = try await Marcadores.leer(destino).marcadores
        let ultimo = try #require(l.last?.origen.flatMap(o.diccionarioPropio))
        #expect(l.count == 6 && ultimo["/Next"] == nil)
    }

    @Test func avisaDeLaFirmaDigital() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearConIndice(en: carpeta)
        try cambiar("/Subtype/Link/Rect[10 10 50 50]/Dest[5 0 R/Fit]", por: "/Subtype/Widget/FT/Sig/V<<>>/Rect[0 0 9 9]     ", en: origen)
        let d = try await Marcadores.leer(origen)
        #expect(d.firmado && d.marcadores.count == 6)
    }

    @Test func creaElIndiceYLoQuita() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearConIndice(conIndice: false, en: carpeta)
        let con = carpeta.appendingPathComponent("con.pdf"), sin = carpeta.appendingPathComponent("sin.pdf")
        try await Marcadores.guardar(lista("A ·a1 B"), de: origen, en: con)
        #expect(esquema(try await Marcadores.leer(con).marcadores) == "A ·a1 B")
        try await Marcadores.guardar([], de: con, en: sin)
        let o = try await objetos(sin)
        #expect(o.catalogo?["/Outlines"] == nil && o.catalogo?["/PageMode"] == nil)
        // Los objetos del índice tampoco se quedan dentro.
        #expect(!o.tabla.keys.contains { o.texto(o.diccionarioPropio($0)?["/Title"]) == "a1" })
    }

    @Test func avisaYNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearConIndice(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        await #expect(throws: ErrorMarcadores.sinQpdf) { try await Marcadores.guardar([], de: origen, en: destino, motor: nil) }
        await #expect(throws: ErrorPDF.paginaFueraDeRango(9, total: 5)) {
            try await Marcadores.guardar([Marcador(titulo: "x", destino: .pagina(8, altura: nil))], de: origen, en: destino)
        }
        await #expect(throws: (any Error).self) { try await Marcadores.guardar([], de: origen, en: origen) }
        await #expect(throws: ErrorMarcadores.sinTitulos) { try await Marcadores.proponer(origen) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["indice.pdf"])
    }

    // MARK: Proponer

    @Test(arguments: [false, true]) func proponeElIndiceConLosTitulos(escaneado: Bool) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try crearGuia(en: carpeta, escaneado: escaneado)
        let m = try await Marcadores.proponer(origen)
        #expect(m.map { String(repeating: "·", count: $0.nivel) + $0.titulo }
            == ["Guía de acogida", "·Horarios", "·Visitas", "Normas de la planta", "·Teléfonos"])
        #expect(m.map(\.pagina) == [0, 0, 1, 2, 2])
        // Cada uno, a la altura de su título: arriba el primero y más abajo el segundo.
        guard case let .pagina(_, a?) = m[0].destino, case let .pagina(_, b?) = m[1].destino else { Issue.record("sin altura"); return }
        #expect(a > 0.88 && a < 0.94 && b > 0.78 && b < a - 0.03)
        let destino = carpeta.appendingPathComponent("s.pdf")
        try await Marcadores.guardar(m, de: origen, en: destino)
        #expect(PDFDocument(url: destino)?.outlineRoot?.numberOfChildren == 2)
    }

    @Test func elBorradorNoDejaHuecosEnLosNiveles() {
        func titulo(_ n: Int, _ t: String) -> BloqueMD { BloqueMD(tipo: .encabezado(n), plano: t, marco: CGRect(x: 0, y: 0.5, width: 1, height: 0.1)) }
        let m = Marcadores.borrador([[titulo(3, "p"), titulo(1, "A"), titulo(3, "a1")], [titulo(2, "a2"), titulo(3, "12"), titulo(1, "B")]])
        #expect(esquema(m) == "p A ·a1 ·a2 B")
    }
}
