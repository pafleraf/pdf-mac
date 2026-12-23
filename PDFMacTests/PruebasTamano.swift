import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-tamano-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func flujo(_ diccionario: String, _ datos: String) -> String {
    "<<\(diccionario)/Length \(datos.utf8.count)>>\nstream\n\(datos)\nendstream"
}

/// Un PDF escrito a mano; `objetos[1]` es el catálogo.
private func escribirPDF(_ objetos: [Int: String], en url: URL) throws {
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
    try Data(texto.utf8).write(to: url)
}

/// Seis páginas ficticias, cada una con lo suyo:
/// 1 Carta con todo heredado, enlaces, nota y campo · 2 girada 90°, con el
/// origen movido y recorte · 3 girada 270°, con un patrón dentro de un dibujo ·
/// 4 con `/UserUnit` · 5 ya en A4 · 6 girada 180° por herencia.
/// Las tramas van comprimidas y la 1, la 2, la 5 y la 6 comparten las mismas.
private func crearVariado(en carpeta: URL) async throws -> URL {
    func dibujo(_ palabra: String) -> String {
        "BT /F1 24 Tf 90 600 Td (\(palabra) pagina) Tj ET 2 w 60 160 400 480 re S /Pattern cs /P1 scn 100 400 300 150 re f /P2 scn 100 200 300 150 re f"
    }
    let degradado = "<</Type/Pattern/PatternType 2/Shading<</ShadingType 2/ColorSpace/DeviceRGB/Coords[100 0 400 0]/Function<</FunctionType 2/Domain[0 1]/C0[1 0 0]/C1[0 0 1]/N 1>>>>>>"
    let trama = flujo("/Type/Pattern/PatternType 1/PaintType 1/TilingType 1/BBox[0 0 30 30]/XStep 30/YStep 30/Resources<<>>/Matrix[1 0 0 1 7 3]",
                      "0 0.6 0 rg 0 0 15 15 re f")
    let objetos: [Int: String] = [
        1: "<</Type/Catalog/Pages 2 0 R/Outlines 30 0 R/Names<</Dests<</Names[(nombrado)[3 0 R/FitR 10 20 110 220]]>>>>/AcroForm<</Fields[23 0 R]/DA(/F1 12 Tf 0 g)/DR<</Font<</F1 10 0 R>>>>>>>>",
        2: "<</Type/Pages/Kids[3 0 R 4 0 R 5 0 R 6 0 R 7 0 R 8 0 R]/Count 6/MediaBox[0 0 612 792]/Resources 9 0 R>>",
        3: "<</Type/Page/Parent 2 0 R/Contents 11 0 R/Annots[20 0 R 21 0 R 22 0 R 23 0 R<</Type/Annot/Subtype/Link/Rect[300 100 400 120]/Border[0 0 4]/Dest[4 0 R/XYZ 100 500 null]>>]>>",
        4: "<</Type/Page/Parent 2 0 R/Rotate 90/MediaBox[-50 20 562 812]/CropBox[0 100 500 700]/Contents[12 0 R 13 0 R]/Annots[22 0 R]>>",
        5: "<</Type/Page/Parent 2 0 R/Rotate 270/Contents 14 0 R/Resources<</Font<</F1 10 0 R>>/XObject<</X1 17 0 R>>>>>>",
        6: "<</Type/Page/Parent 2 0 R/UserUnit 2/MediaBox[0 0 300 400]/Contents 15 0 R>>",
        7: "<</Type/Page/Parent 2 0 R/MediaBox[0 0 595.28 841.89]/Contents 16 0 R>>",
        8: "<</Type/Pages/Parent 2 0 R/Kids[24 0 R]/Count 1/Rotate 180/MediaBox[0 0 500 700]>>",
        9: "<</Font<</F1 10 0 R>>/Pattern<</P1 18 0 R/P2 19 0 R>>>>",
        10: "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        11: flujo("", dibujo("Primera")), 12: flujo("", "q"), 13: flujo("", dibujo("Segunda") + " Q"),
        14: "[25 0 R]",
        15: flujo("", "BT /F1 12 Tf 40 340 Td (Cuarta pagina) Tj ET 20 20 260 300 re S"),
        16: flujo("", dibujo("Quinta")),
        17: flujo("/Type/XObject/Subtype/Form/BBox[0 0 612 792]/Resources 9 0 R", dibujo("dentro")),
        18: degradado, 19: trama,
        20: "<</Type/Annot/Subtype/Link/Rect[90 590 250 625]/BS<</W 2>>/A<</S/GoTo/D[5 0 R/XYZ 72 700 1.5]>>>>",
        21: "<</Type/Annot/Subtype/Link/Rect[90 100 250 125]/Dest[7 0 R/XYZ 72 700 0]>>",
        22: "<</Type/Annot/Subtype/Highlight/C[1 1 0]/Rect[90 595 200 625]/QuadPoints[90 625 200 625 90 595 200 595]/Contents(Nota de prueba)>>",
        23: "<</Type/Annot/Subtype/Widget/FT/Tx/T(nombre)/V(Ficticio)/Rect[420 650 560 680]/P 3 0 R>>",
        24: "<</Type/Page/Parent 8 0 R/Contents 26 0 R>>",
        25: flujo("", "BT /F1 24 Tf 90 700 Td (Tercera pagina) Tj ET /X1 Do"),
        26: flujo("", dibujo("Sexta")),
        30: "<</Type/Outlines/First 31 0 R/Last 32 0 R/Count 2>>",
        31: "<</Title(Uno)/Parent 30 0 R/Next 32 0 R/Dest[3 0 R/FitH 640]>>",
        32: "<</Title(Dos)/Parent 30 0 R/Prev 31 0 R/Dest[24 0 R/Fit]>>",
    ]
    let crudo = carpeta.appendingPathComponent("crudo.pdf"), url = carpeta.appendingPathComponent("variado.pdf")
    try escribirPDF(objetos, en: crudo)
    // Comprimido, como los PDF de verdad.
    let motor = try #require(MotorQpdf.localizar())
    let (codigo, salida) = try await motor.ejecutar(argumentos: ["--compress-streams=y", "--object-streams=generate", crudo.path, url.path])
    try #require(codigo == 0, "\(salida)")
    return url
}

/// La página guardada, con las mismas medidas que `TamanoPagina.vistaPrevia`.
private func imagen(_ url: URL, pagina i: Int, como otra: CGImage) throws -> CGImage {
    let pagina = try #require(PDFDocument(url: url)?.page(at: i))
    let t = Hojas.tamanoVisible(pagina)
    let ctx = try #require(CGContext(data: nil, width: otra.width, height: otra.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: otra.width, height: otra.height))
    ctx.scaleBy(x: CGFloat(otra.width) / t.width, y: CGFloat(otra.height) / t.height)
    pagina.draw(with: .cropBox, to: ctx)
    return try #require(ctx.makeImage())
}

/// Parte de la imagen (en tanto por uno) que cambia de color a simple vista.
/// Se reducen antes para que no cuenten los bordes de las letras.
private func diferencia(_ a: CGImage, _ b: CGImage) throws -> Double {
    func puntos(_ i: CGImage) throws -> [UInt8] {
        let ctx = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.interpolationQuality = .high
        ctx.draw(i, in: CGRect(x: 0, y: 0, width: 200, height: 200))
        return Array(UnsafeRawBufferPointer(start: ctx.data, count: 160_000))
    }
    let x = try puntos(a), y = try puntos(b)
    let distintos = stride(from: 0, to: x.count, by: 4).count { i in (0..<3).contains { abs(Int(x[i + $0]) - Int(y[i + $0])) > 60 } }
    return Double(distintos) / 40_000
}

private func objetos(_ url: URL) async throws -> Objetos {
    try await Limpieza.objetos(de: url, motor: try #require(MotorQpdf.localizar()))
}

private func casi(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.01 } }

@Suite("Cambiar tamaño de página") struct PruebasTamano {

    @Test func calculaElEncajeDeCadaPagina() throws {
        let a4 = CGSize(width: 595.28, height: 841.89), carta = CGSize(width: 612, height: 792), a3 = CGSize(width: 1190.55, height: 841.89)
        let e = try TamanoPagina.encajes([a4, carta, a3, CGSize(width: 595, height: 842)], opciones: OpcionesTamano())
        #expect(e.map(\.cambia) == [false, true, true, false])
        // Carta: manda el ancho y sobra alto, repartido.
        #expect(abs(e[1].escala - 595.28 / 612) < 1e-6)
        #expect(abs(e[1].sitio.midY - 841.89 / 2) < 1e-6)
        // Una apaisada sigue apaisada, salvo que se pida otra cosa.
        #expect(e[2].hoja == CGSize(width: 841.89, height: 595.28))
        #expect(try TamanoPagina.encajes([a3], opciones: OpcionesTamano(orientacion: .vertical))[0].hoja.width == 595.28)

        let a5 = try #require(Papel.a5.tamano)
        #expect(try TamanoPagina.encajes([a5], opciones: OpcionesTamano(contenido: .reducir))[0].escala == 1)
        #expect(try TamanoPagina.encajes([a5], opciones: OpcionesTamano())[0].escala > 1.4)
        let cortada = try TamanoPagina.encajes([a3], opciones: OpcionesTamano(contenido: .igual))[0]
        #expect(cortada.escala == 1 && cortada.seCorta)
        // Con margen, también cambia una página que ya es A4.
        let margen = try TamanoPagina.encajes([a4], opciones: OpcionesTamano(margen: 10))[0]
        #expect(margen.cambia && margen.sitio.minX > 28)
        #expect(throws: ErrorTamano.medidaNoValida) { try TamanoPagina.encajes([a4], opciones: OpcionesTamano(papel: .medida, ancho: 5)) }
        #expect(throws: ErrorTamano.medidaNoValida) { try TamanoPagina.encajes([a4], opciones: OpcionesTamano(papel: .medida, ancho: 50, margen: 25)) }
    }

    @Test func resumeLosTamanos() throws {
        let a4 = try #require(Papel.a4.tamano)
        #expect(TamanoPagina.resumen([a4]) == "1 A4")
        #expect(TamanoPagina.resumen([CGSize(width: 612, height: 792), a4, a4, CGSize(width: 842, height: 595), CGSize(width: 510.24, height: 708.66)])
            == "2 A4, 1 Carta, 1 A4 horizontal y 1 de 180 × 250 mm")
    }

    /// Lo guardado se ve igual que el original puesto en su sitio: texto, líneas,
    /// degradados y tramas, en páginas giradas, recortadas y con lo heredado.
    @Test(arguments: [OpcionesTamano(), OpcionesTamano(papel: .a5, orientacion: .vertical, margen: 10), OpcionesTamano(papel: .a3, contenido: .igual)])
    func lasPaginasSeVenIgual(_ opciones: OpcionesTamano) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try await crearVariado(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        let r = try await TamanoPagina.cambiar(origen, en: destino, opciones: opciones)
        #expect(r.total == 6)
        #expect(r.cambiadas == (opciones == OpcionesTamano() ? 5 : 6))
        for i in 0..<6 {
            let esperada = try TamanoPagina.vistaPrevia(origen, opciones: opciones, pagina: i)
            let d = try diferencia(esperada, imagen(destino, pagina: i, como: esperada))
            // Hasta un 0,35 % por el suavizado de los bordes (un punto de ancho); sin
            // mover las tramas pasa de largo del 1 %.
            #expect(d < 0.01, "página \(i + 1): \(d)")
        }
    }

    @Test func losDestinosSiguenApuntandoAlMismoSitio() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try await crearVariado(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        _ = try await TamanoPagina.cambiar(origen, en: destino, opciones: OpcionesTamano())
        let o = try await objetos(destino), paginas = o.paginas()
        func numeros(_ v: Any?) -> [Double] { (o.lista(v) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue } }
        func pagina(_ v: Any?) -> Int? { (o.lista(v)?.first as? String).flatMap(Objetos.clave).flatMap(paginas.firstIndex) }
        let notas = try #require(o.lista(o.diccionarioPropio(paginas[0])?["/Annots"])).map { o.diccionario($0) ?? [:] }
        #expect(notas.count == 5)

        // Página 1: Carta en A4, s = 595,28 / 612.
        let s = 595.28 / 612, y = (841.89 - 792 * s) / 2
        // A la 3, girada: su papel sin girar es A4 horizontal y se ve vertical.
        let d3 = o.diccionario(notas[0]["/A"])?["/D"]
        #expect(pagina(d3) == 2)
        let hoja3 = numeros(o.diccionarioPropio(paginas[2])?["/MediaBox"])
        let s3 = min(hoja3[2] / 612, hoja3[3] / 792)
        #expect(casi(numeros(d3), [72 * s3 + (hoja3[2] - 612 * s3) / 2, 700 * s3 + (hoja3[3] - 792 * s3) / 2, 1.5]))
        // A la 5, que no cambia: igual que estaba.
        #expect(pagina(notas[1]["/Dest"]) == 4)
        #expect(casi(numeros(notas[1]["/Dest"]), [72, 700, 0]))
        // Lo que no tenía número sigue sin él.
        #expect(o.lista(notas[4]["/Dest"])?.last is NSNull)
        // Marcadores y destino con nombre.
        let uno = o.diccionario(o.diccionario(o.catalogo?["/Outlines"])?["/First"])
        #expect(casi(numeros(uno?["/Dest"]), [640 * s + y]))
        let nombrado = o.arbolDeNombres(o.diccionario(o.catalogo?["/Names"])?["/Dests"]).first
        #expect(casi(numeros(nombrado?.valor), [10 * s, 20 * s + y, 110 * s, 220 * s + y]))
        #expect(PDFDocument(url: destino)?.outlineRoot?.numberOfChildren == 2)
    }

    @Test func lasNotasYLosCamposSeMuevenConLaPagina() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try await crearVariado(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        _ = try await TamanoPagina.cambiar(origen, en: destino, opciones: OpcionesTamano())
        let o = try await objetos(destino), paginas = o.paginas()
        func lista(_ i: Int) -> [[String: Any]] { (o.lista(o.diccionarioPropio(paginas[i])?["/Annots"]) ?? []).map { o.diccionario($0) ?? [:] } }
        func numeros(_ v: Any?) -> [Double] { (o.lista(v) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue } }
        let s = 595.28 / 612, y = (841.89 - 792 * s) / 2
        let notas = lista(0)
        #expect(casi(numeros(notas[2]["/Rect"]), [90 * s, 595 * s + y, 200 * s, 625 * s + y]))
        #expect(casi(numeros(notas[2]["/QuadPoints"]), [90 * s, 625 * s + y, 200 * s, 625 * s + y, 90 * s, 595 * s + y, 200 * s, 595 * s + y]))
        #expect(casi([(o.diccionario(notas[0]["/BS"])?["/W"] as? NSNumber)?.doubleValue ?? 0], [2 * s]))
        #expect(casi(numeros(notas[4]["/Border"]), [0, 0, 4 * s]))
        // La letra del campo venía del formulario.
        #expect(o.texto(notas[3]["/DA"]) == "/F1 \(NSDecimalNumber(string: String(format: "%.5f", 12 * s)).stringValue) Tf 0 g")
        #expect(PDFDocument(url: destino)?.page(at: 0)?.annotations.contains { $0.widgetStringValue == "Ficticio" } == true)
        // La misma nota en dos páginas: cada una con la suya.
        #expect(lista(1).count == 1)
        #expect(numeros(lista(1)[0]["/Rect"]) != numeros(notas[2]["/Rect"]))
    }

    @Test func detectaLaFirmaDigital() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        for (nombre, valor, firmado) in [("firmado", "/V<</Type/Sig/Filter/Adobe.PPKLite/Contents<00>>>", true), ("sin", "", false)] {
            let url = carpeta.appendingPathComponent("\(nombre).pdf")
            try escribirPDF([
                1: "<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[4 0 R]>>>>", 2: "<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 612 792]>>",
                3: "<</Type/Page/Parent 2 0 R/Annots[5 0 R]>>", 4: "<</FT/Sig/T(firma)/Kids[5 0 R]\(valor)>>",
                5: "<</Type/Annot/Subtype/Widget/Parent 4 0 R/Rect[50 50 150 90]>>",
            ], en: url)
            #expect(try TamanoPagina.leer(url).firmado == firmado)
        }
    }

    @Test func avisaYNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try await crearVariado(en: carpeta), destino = carpeta.appendingPathComponent("s.pdf")
        await #expect(throws: ErrorTamano.sinQpdf) { try await TamanoPagina.cambiar(origen, en: destino, opciones: OpcionesTamano(), motor: nil) }
        _ = try await TamanoPagina.cambiar(origen, en: destino, opciones: OpcionesTamano())
        let otro = carpeta.appendingPathComponent("otro.pdf")
        await #expect(throws: ErrorTamano.nadaQueCambiar) { try await TamanoPagina.cambiar(destino, en: otro, opciones: OpcionesTamano()) }
        await #expect(throws: (any Error).self) { try await TamanoPagina.cambiar(origen, en: origen, opciones: OpcionesTamano()) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path).sorted() == ["crudo.pdf", "s.pdf", "variado.pdf"])
    }
}
