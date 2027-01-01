import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func conCarpeta(_ trabajo: (URL) async throws -> Void) async throws {
    let c = FileManager.default.temporaryDirectory.appendingPathComponent("insertar-prueba-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: c) }
    try await trabajo(c)
}

/// Un PDF escrito a mano. Cada página dice «<letra> <n>», tiene un campo «nombre<n>» con
/// ese valor si `campos`, y la primera enlaza con la última. El índice lleva a cada página.
private func crear(_ letra: String, _ n: Int, en carpeta: URL, campos: Bool = false, etiquetas: Bool = false,
                   extraPagina: String = "", catalogo: String = "") throws -> URL {
    let p = { (i: Int) in 10 + i * 5 }
    var objetos: [Int: String] = [:]
    let paginas = (0..<n).map { "\(p($0)) 0 R" }.joined(separator: " ")
    var raiz = "/Type/Catalog/Pages 2 0 R/Outlines 4 0 R" + catalogo
    if campos { raiz += "/AcroForm<</Fields[\((0..<n).map { "\(p($0) + 2) 0 R" }.joined(separator: " "))]/DR<</Font<</F 3 0 R>>>>/DA(/F 12 Tf 0 g)>>" }
    if etiquetas { raiz += "/MarkInfo<</Marked true>>/StructTreeRoot 5 0 R" }
    objetos[1] = "<<\(raiz)>>"
    objetos[2] = "<</Type/Pages/Count \(n)/Kids[\(paginas)]/MediaBox[0 0 300 400]>>"
    objetos[3] = "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>"
    objetos[4] = "<</Type/Outlines/First \(p(0) + 4) 0 R/Last \(p(n - 1) + 4) 0 R/Count \(n)>>"
    objetos[5] = "<</Type/StructTreeRoot/ParentTree<</Nums[]>>>>"
    for i in 0..<n {
        let texto = "BT /F 20 Tf 40 200 Td (\(letra) \(i + 1)) Tj ET"
        var notas = campos ? "\(p(i) + 2) 0 R " : ""
        if i == 0 { notas += "\(p(i) + 3) 0 R" }
        objetos[p(i)] = "<</Type/Page/Parent 2 0 R/Resources<</Font<</F 3 0 R>>>>/Contents \(p(i) + 1) 0 R/Annots[\(notas)]\(etiquetas ? "/StructParents \(i)" : "")\(extraPagina)>>"
        objetos[p(i) + 1] = "<</Length \(texto.utf8.count)>>\nstream\n\(texto)\nendstream"
        if campos {
            objetos[p(i) + 2] = "<</Type/Annot/Subtype/Widget/FT/Tx/T(nombre\(i + 1))/V(\(letra)\(i + 1))/Rect[40 300 200 320]/F 4/P \(p(i)) 0 R/DA(/F 12 Tf 0 g)>>"
        }
        if i == 0 {
            objetos[p(i) + 3] = "<</Type/Annot/Subtype/Link/Rect[40 100 100 120]/Dest[\(p(n - 1)) 0 R/Fit]\(etiquetas ? "/StructParent 90" : "")>>"
        }
        objetos[p(i) + 4] = "<</Title(\(letra) \(i + 1))/Parent 4 0 R/Dest[\(p(i)) 0 R/Fit]"
            + (i > 0 ? "/Prev \(p(i - 1) + 4) 0 R" : "") + (i + 1 < n ? "/Next \(p(i + 1) + 4) 0 R" : "") + ">>"
    }
    var datos = Data("%PDF-1.7\n".utf8), tabla: [Int: Int] = [:]
    for (k, v) in objetos.sorted(by: { $0.key < $1.key }) {
        tabla[k] = datos.count
        datos += Data("\(k) 0 obj\n\(v)\nendobj\n".utf8)
    }
    let fin = datos.count, tope = objetos.keys.max()! + 1
    datos += Data("xref\n0 1\n0000000000 65535 f \n".utf8)
    for (k, sitio) in tabla.sorted(by: { $0.key < $1.key }) { datos += Data("\(k) 1\n\(String(format: "%010d", sitio)) 00000 n \n".utf8) }
    datos += Data("trailer\n<</Size \(tope)/Root 1 0 R>>\nstartxref\n\(fin)\n%%EOF\n".utf8)
    let url = carpeta.appendingPathComponent("\(letra).pdf")
    try datos.write(to: url)
    return url
}

private func textos(_ url: URL) throws -> [String] {
    let d = try #require(PDFDocument(url: url))
    return (0..<d.pageCount).map { (d.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

private func hojas(_ url: URL, _ n: ClosedRange<Int>) -> [Hoja] { n.map { .pagina(url, $0) } }

@Suite struct PruebasInsertar {
    private let a = URL(fileURLWithPath: "/x/a.pdf"), b = URL(fileURLWithPath: "/x/b.pdf")

    // MARK: El orden

    @Test func intercalaEnOrdenYAlReves() {
        #expect(InsertarPaginas.intercalar(a, paginas: 2, con: b, paginas: 2, alReves: false)
            == [.pagina(a, 1), .pagina(b, 1), .pagina(a, 2), .pagina(b, 2)])
        #expect(InsertarPaginas.intercalar(a, paginas: 2, con: b, paginas: 2, alReves: true)
            == [.pagina(a, 1), .pagina(b, 2), .pagina(a, 2), .pagina(b, 1)])
    }

    @Test func lasQueSobranVanAlFinal() {
        #expect(InsertarPaginas.intercalar(a, paginas: 3, con: b, paginas: 1, alReves: true)
            == [.pagina(a, 1), .pagina(b, 1), .pagina(a, 2), .pagina(a, 3)])
        #expect(InsertarPaginas.intercalar(a, paginas: 1, con: b, paginas: 3, alReves: false)
            == [.pagina(a, 1), .pagina(b, 1), .pagina(b, 2), .pagina(b, 3)])
    }

    @Test func losArgumentosJuntanLasSeguidas() {
        let t = CGSize(width: 300, height: 400), blanca = URL(fileURLWithPath: "/x/0.pdf")
        let lista = hojas(a, 1...3) + [.blanca(t), .blanca(t)] + [.pagina(b, 5), .pagina(b, 2)] + hojas(a, 4...4)
        #expect(InsertarPaginas.argumentos(lista, principal: a, blancas: [t: blanca])
            == [".", "1-3", "/x/0.pdf", "1,1", "/x/b.pdf", "5,2", ".", "4"])
    }

    // MARK: Guardar

    @Test func insertaConservandoMarcadoresYEnlaces() async throws {
        try await conCarpeta { c in
            let a = try crear("A", 3, en: c), b = try crear("B", 2, en: c), s = c.appendingPathComponent("s.pdf")
            let avisos = try await InsertarPaginas.guardar(hojas(a, 1...1) + hojas(b, 1...2) + hojas(a, 2...3), principal: a, en: s)
            #expect(avisos.isEmpty)
            #expect(try textos(s) == ["A 1", "B 1", "B 2", "A 2", "A 3"])
            let d = try #require(PDFDocument(url: s)), indice = try #require(d.outlineRoot)
            let marcas = try (0..<indice.numberOfChildren).map { i in
                let m = try #require(indice.child(at: i))
                return "\(m.label ?? "")→\(d.index(for: try #require(m.destination?.page)))"
            }
            #expect(marcas == ["A 1→0", "A 2→3", "A 3→4"])
            func enlace(_ n: Int) -> Int? { d.page(at: n)?.annotations.first { $0.type == "Link" }?.destination?.page.map(d.index) }
            #expect(enlace(0) == 4)
            #expect(enlace(1) == 2)
        }
    }

    /// Un enlace a una página que no se inserta deja de llevar a ningún sitio, y esa página no viaja escondida.
    @Test func loQueNoSeInsertaNoViaja() async throws {
        try await conCarpeta { c in
            let a = try crear("A", 2, en: c), b = try crear("B", 3, en: c, campos: true), s = c.appendingPathComponent("s.pdf")
            _ = try await InsertarPaginas.guardar(hojas(a, 1...2) + hojas(b, 1...1), principal: a, en: s)
            let motor = try #require(MotorQpdf.localizar())
            let o = try await Limpieza.objetos(de: s, motor: motor)
            let valores = o.tabla.keys.compactMap { o.texto(o.diccionarioPropio($0)?["/V"]) }
            #expect(valores == ["B1"])
            let d = try #require(PDFDocument(url: s))
            #expect(d.page(at: 2)?.annotations.first { $0.type == "Link" }?.destination?.page == nil)
        }
    }

    @Test func losCamposRepetidosNoSeMezclan() async throws {
        try await conCarpeta { c in
            let a = try crear("A", 2, en: c, campos: true), b = try crear("B", 2, en: c, campos: true), s = c.appendingPathComponent("s.pdf")
            _ = try await InsertarPaginas.guardar(hojas(a, 1...1) + hojas(b, 1...2) + hojas(b, 1...1) + hojas(a, 2...2), principal: a, en: s)
            let d = try #require(PDFDocument(url: s))
            let campos = (0..<d.pageCount).flatMap { d.page(at: $0)?.annotations.filter { $0.type == "Widget" } ?? [] }
            #expect(campos.map(\.widgetStringValue) == ["A1", "B1", "B2", "B1", "A2"])
            #expect(Set(campos.compactMap(\.fieldName)).count == 5)
        }
    }

    @Test(arguments: [("", 300.0, 400.0), ("/Rotate 90", 400.0, 300.0), ("/CropBox[0 150 200 250]", 200.0, 100.0), ("/UserUnit 2", 600.0, 800.0)])
    func lasBlancasMidenComoLaDeAlLado(extra: String, ancho: Double, alto: Double) async throws {
        try await conCarpeta { c in
            let a = try crear("A", 1, en: c, extraPagina: extra), s = c.appendingPathComponent("s.pdf")
            let t = TamanoPagina.tamanoVisible(try #require(PDFDocument(url: a)?.page(at: 0)))
            #expect(t == CGSize(width: ancho, height: alto))
            _ = try await InsertarPaginas.guardar([.blanca(t)] + hojas(a, 1...1) + [.blanca(t)], principal: a, en: s)
            #expect(try textos(s) == ["", "A 1", ""])
            let d = try #require(PDFDocument(url: s))
            #expect((0..<3).allSatisfy { TamanoPagina.tamanoVisible(d.page(at: $0)!) == t })
        }
    }

    @Test func quitaLasEtiquetasDeLasInsertadas() async throws {
        try await conCarpeta { c in
            let a = try crear("A", 2, en: c, etiquetas: true), b = try crear("B", 2, en: c, etiquetas: true), s = c.appendingPathComponent("s.pdf")
            _ = try await InsertarPaginas.guardar(hojas(a, 1...1) + hojas(b, 1...2) + hojas(a, 2...2), principal: a, en: s)
            let motor = try #require(MotorQpdf.localizar())
            let o = try await Limpieza.objetos(de: s, motor: motor)
            let paginas = o.paginas().compactMap(o.diccionarioPropio)
            #expect(paginas.map { $0["/StructParents"] as? Int } == [0, nil, nil, 1])
            let enlaces = paginas.compactMap { o.diccionario(o.lista($0["/Annots"])?.first) }
            #expect(enlaces.map { $0["/StructParent"] as? Int } == [90, nil])
            #expect(try FileManager.default.contentsOfDirectory(atPath: c.path).sorted() == ["A.pdf", "B.pdf", "s.pdf"])
        }
    }

    @Test func limitesYAvisos() async throws {
        try await conCarpeta { c in
            let a = try crear("A", 1, en: c, etiquetas: true), b = try crear("B", 1, en: c, etiquetas: true)
            let motor = try #require(MotorQpdf.localizar())
            func limitar(_ url: URL) async throws -> URL {
                let salida = c.appendingPathComponent(url.nombreSinExtension + "-lim.pdf")
                let (codigo, _) = try await motor.ejecutar(argumentos: ["--encrypt", "", "prueba", "256", "--print=none", "--", url.path, salida.path])
                #expect(codigo == 0)
                return salida
            }
            let al = try await limitar(a), bl = try await limitar(b)
            // El principal conserva los suyos, también al quitar etiquetas.
            let s = c.appendingPathComponent("s.pdf")
            #expect(try await InsertarPaginas.guardar(hojas(al, 1...1) + hojas(b, 1...1), principal: al, en: s).isEmpty)
            let d = try #require(PDFDocument(url: s))
            #expect(d.isEncrypted && !d.isLocked && !d.allowsPrinting)
            // Los del insertado se pierden, y se dice.
            let s2 = c.appendingPathComponent("s2.pdf")
            #expect(try await InsertarPaginas.guardar(hojas(a, 1...1) + hojas(bl, 1...1), principal: a, en: s2)
                == ["los límites de «B-lim.pdf» no pasan a la copia"])
            let capas = try crear("C", 1, en: c, catalogo: "/OCProperties<</OCGs[]/D<<>>>>")
            #expect(try await InsertarPaginas.guardar(hojas(a, 1...1) + hojas(capas, 1...1), principal: a, en: s2)
                == ["«C.pdf» tiene capas: las que estén ocultas pueden verse"])
            let firmado = try crear("D", 1, en: c, catalogo: "/Prueba<</ByteRange[0 1 2 3]>>")
            #expect(try await InsertarPaginas.guardar(hojas(a, 1...1) + hojas(firmado, 1...1), principal: a, en: s2)
                == ["la firma digital de «D.pdf» no vale en la copia"])
        }
    }

    @Test func rechazaLoQueNoSePuede() async throws {
        try await conCarpeta { c in
            let a = try crear("A", 2, en: c), b = try crear("B", 1, en: c), s = c.appendingPathComponent("s.pdf")
            let bien = hojas(a, 1...2) + hojas(b, 1...1)
            await #expect(throws: ErrorInsertar.sinQpdf) { try await InsertarPaginas.guardar(bien, principal: a, en: s, motor: nil) }
            await #expect(throws: ErrorPDF.sinPaginas) { try await InsertarPaginas.guardar([], principal: a, en: s) }
            await #expect(throws: ErrorPDF.paginaFueraDeRango(2, total: 1)) { try await InsertarPaginas.guardar(hojas(b, 2...2), principal: a, en: s) }
            // Ni el principal ni el insertado se sobrescriben.
            for origen in [a, b] {
                let antes = try Data(contentsOf: origen)
                await #expect(throws: ErrorPDF.destinoEsOrigen) { try await InsertarPaginas.guardar(bien, principal: a, en: origen) }
                #expect(try Data(contentsOf: origen) == antes)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: c.path).sorted() == ["A.pdf", "B.pdf"])
        }
    }

    /// Insertar el propio PDF dentro de sí mismo, y un nombre con espacios y tildes.
    @Test func elMismoPDFYNombresRaros() async throws {
        try await conCarpeta { c in
            let a = c.appendingPathComponent("Informe año 1, ñ.pdf")
            try FileManager.default.moveItem(at: try crear("A", 2, en: c), to: a)
            let s = c.appendingPathComponent("s.pdf")
            _ = try await InsertarPaginas.guardar(hojas(a, 1...2) + hojas(a, 1...1), principal: a, en: s)
            #expect(try textos(s) == ["A 1", "A 2", "A 1"])
        }
    }
}
