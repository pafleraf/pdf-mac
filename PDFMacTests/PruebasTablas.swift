import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-tablas-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func visto(_ filas: [[String]], _ d: ConversorValores.Decimales = .automatico) -> [[String]] {
    ConversorValores.convertir(filas, decimales: d).valores.map { $0.map { v in
        switch v {
        case .vacio: "·"
        case let .texto(t): "«\(t)»"
        case let .numero(n, _): "\(n)"
        case let .fecha(d): "f\(d)"
        }
    } }
}
private func columna(_ celdas: [String], _ d: ConversorValores.Decimales = .automatico) -> [String] {
    visto([["Título"]] + celdas.map { [$0] }, d).dropFirst().map { $0[0] }
}

private func pieza(_ celdas: [[String]], pagina: Int, y: ClosedRange<CGFloat>, x: ClosedRange<CGFloat> = 0.1...0.9) -> BloqueMD {
    Montador.bloque(TablaMD(celdas: celdas), marco: CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound), reconocida: false)
}
private func parrafo(_ t: String, y: CGFloat) -> BloqueMD {
    BloqueMD(tipo: .parrafo, texto: t, plano: t, marco: CGRect(x: 0.1, y: y, width: 0.6, height: 0.02))
}

/// Inventario ficticio con líneas en tres páginas (la cabecera se repite) y,
/// detrás, una tabla con la cabecera combinada.
private let inventario: [[String]] = [["Artículo", "Código", "Cantidad", "Importe"]]
    + (1...40).map { ["Material inventado \($0)", String(format: "%05d", $0 * 37), "\($0)", "\($0 * 31),\($0 % 10)5 €"] }
private let combinada: [[String]] = [["Centro", "Primer semestre", "", "Segundo semestre", ""], ["", "Altas", "Bajas", "Altas", "Bajas"],
                                     ["Norte", "12", "3", "15", "4"], ["Sur", "8", "1", "9", "2"]]

/// `giro`: la página se ve tumbada esos grados.
private func crearPDF(en carpeta: URL, escaneado: Bool, giro: Int = 0) throws -> URL {
    let url = carpeta.appendingPathComponent(escaneado ? "escaneo.pdf" : "inventario.pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let pdf = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
    func pagina(_ dibujar: (CGContext) throws -> Void) throws {
        pdf.beginPDFPage(nil)
        if escaneado {
            let ctx = try #require(CGContext(data: nil, width: 1653, height: 2339, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 1653, height: 2339))
            ctx.scaleBy(x: 1653 / 595, y: 2339 / 842)
            try dibujar(ctx)
            pdf.draw(try #require(ctx.makeImage()), in: caja)
        } else {
            try dibujar(pdf)
        }
        pdf.endPDFPage()
    }
    func texto(_ t: String, x: CGFloat, y: CGFloat, _ ctx: CGContext) {
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 11, nil),
        ])), ctx)
    }
    /// `cubre` da cuántas columnas ocupa una celda.
    func tabla(_ filas: [[String]], desde arriba: CGFloat, anchos: [CGFloat], cubre: (Int, Int) -> Int = { _, _ in 1 }, _ ctx: CGContext) {
        for (f, fila) in filas.enumerated() {
            var x: CGFloat = 60, c = 0
            while c < fila.count {
                let n = cubre(f, c), ancho = anchos[c..<(c + n)].reduce(0, +), y = arriba - CGFloat(f + 1) * 26
                ctx.setStrokeColor(gray: 0, alpha: 1)
                ctx.setLineWidth(0.7)
                ctx.stroke(CGRect(x: x, y: y, width: ancho, height: 26))
                texto(fila[c], x: n > 1 ? x + 25 : x + 6, y: y + 9, ctx)
                x += ancho
                c += n
            }
        }
    }
    let anchos: [CGFloat] = [190, 90, 90, 100]
    try pagina { ctx in
        texto("Inventario ficticio", x: 60, y: 790, ctx)
        tabla([inventario[0]] + inventario[1...27], desde: 770, anchos: anchos, ctx)
    }
    try pagina { ctx in
        tabla([inventario[0]] + inventario[28...40], desde: 800, anchos: anchos, ctx)
        texto("Resumen por centros, también inventado.", x: 60, y: 380, ctx)
        tabla(combinada, desde: 350, anchos: [110, 80, 80, 80, 80], cubre: { f, c in f == 0 && (c == 1 || c == 3) ? 2 : 1 }, ctx)
    }
    pdf.closePDF()
    if giro != 0 {
        let documento = try #require(PDFDocument(url: url))
        for i in 0..<documento.pageCount { documento.page(at: i)?.rotation = giro }
        try #require(documento.write(to: url))
    }
    return url
}

@Suite("Extraer tablas") struct PruebasTablas {

    // MARK: Números y fechas

    @Test func distingueNumerosDeTextos() {
        #expect(columna(["1.234,56", "12", "-5", "−3,5", "1.234.567", "0,08", "12 345,5"]) == ["1234.56", "12", "-5", "-3.5", "1234567", "0.08", "12345.5"])
        #expect(columna(["12 %", "4,5%", "-1 %", "35 €", "1.250,00 €", "$5", "-7 EUR"]) == ["0.12", "0.045", "-0.01", "35", "1250", "5", "-7"])
        let textos = ["612345678", "912 345 678", "+34 600", "123456789012", "1-3", "1/2", "<5", "(12)", "12 kg", "—", "1.23.4", "=2+2", "3,", "1.2345,6"]
        #expect(columna(textos) == textos.map { "«\($0)»" })
        // Un código con ceros delante hace que lo sea toda la columna.
        #expect(columna(["00123", "45678", "007"]) == ["«00123»", "«45678»", "«007»"])
        #expect(columna(["", "7"]) == ["·", "7"])
    }

    @Test func decideElSeparadorConLaColumna() {
        // Solo: se lee como en español y se avisa.
        let solo = ConversorValores.convertir([["Total"], ["1.234"]])
        #expect(solo.valores[1][0] == .numero(1234, FormatoNumero(miles: true)) && solo.ambiguas == 1)
        // Con una vecina que lo aclara, sin aviso.
        #expect(columna(["1.234", "12.5"]) == ["1.234", "12.5"])
        #expect(columna(["1.234", "12,5"]) == ["1234", "12.5"])
        #expect(columna(["1,234", "0.5"]) == ["1234", "0.5"])
        #expect(ConversorValores.convertir([["T"], ["1.005"], ["0.998"]]).ambiguas == 0)
        // Si la columna se contradice, lo dudoso no se toca.
        #expect(columna(["12.5", "12,5", "1.234"]) == ["12.5", "12.5", "«1.234»"])
        // Lo que se elige a mano manda, menos donde no se puede leer así.
        #expect(columna(["1.234", "12,5"], .punto) == ["1.234", "12.5"])
        // Otra columna ayuda si la propia no dice nada, pero se avisa.
        let otra = ConversorValores.convertir([["A", "B"], ["1.234", "10.5"]])
        #expect(otra.valores[1][0] == .numero(Decimal(string: "1.234")!, FormatoNumero(decimales: 3)) && otra.ambiguas == 1)
    }

    @Test func soloConvierteLasFechasClaras() {
        #expect(columna(["24/12/2026", "03/04/2026"]) == ["f46380", "f46115"])
        #expect(columna(["12/24/2026", "03/04/2026"]) == ["f46380", "f46085"])
        #expect(columna(["2026-04-03", "31.12.1999"]) == ["f46115", "f36525"])
        #expect(columna(["31/02/2026", "24/12/26", "01/01/1900"]) == ["«31/02/2026»", "«24/12/26»", "«01/01/1900»"])
        let sola = ConversorValores.convertir([["Fecha"], ["03/04/2026"]])
        #expect(sola.valores[1][0] == .texto("03/04/2026") && sola.fechasDudosas == 1)
        #expect(ConversorValores.fecha(46380) == "24/12/2026")
    }

    @Test func cabeceraYVistaComoEnElPDF() {
        #expect(ConversorValores.convertir([["Mes", "2025"], ["Enero", "3"]]).cabecera)
        #expect(!ConversorValores.convertir([["Enero", "3"], ["Febrero", "4"]]).cabecera)
        #expect(!ConversorValores.convertir([["Solo", "una"]]).cabecera)
        for t in ["1.234,50 €", "21 %", "4,5%", "-1.234.567", "0,08", "$5", "12345"] {
            #expect(ConversorValores.visible(ConversorValores.convertir([["T"], [t], ["0,1"]]).valores[1][0]) == t)
        }
        #expect(columna(["1", "a"]) == ["1", "«a»"])
        #expect(ConversorValores.convertir([["T"], ["1"]], activo: false).valores[1][0] == .texto("1"))
    }

    // MARK: Unir páginas

    @Test func uneLasQueSiguenEnOtraPagina() {
        let a = [["N.º", "Nombre", "Precio"], ["1", "Uno", "3,5"]], b = [["N.°", "NOMBRE", "Precio"], ["", "", ""], ["2", "Dos", "4,5"]]
        let paginas = [[parrafo("Antes", y: 0.9), pieza(a, pagina: 0, y: 0.1...0.8)], [pieza(b, pagina: 1, y: 0.1...0.95)],
                       [pieza([["3", "Tres", "5,5"]], pagina: 2, y: 0.8...0.95), parrafo("Después", y: 0.5)]]
        var piezas = ExtractorTablas.piezas(paginas)
        #expect(piezas.map(\.sigue) == [false, true, true] && piezas.map(\.repiteCabecera) == [false, true, false])
        // Corregir una celda se conserva al separar y al volver a unir.
        piezas[1].celdas[1][1] = "Dos corregido"
        let unida = ExtractorTablas.tablas(piezas, unir: true)
        #expect(unida.count == 1 && unida[0].filas.map { piezas[$0.pieza].celdas[$0.fila][1] } == ["Nombre", "Uno", "Dos corregido", "Tres"])
        #expect(ExtractorTablas.tablas(piezas, unir: false).map(\.filas.count) == [2, 2, 1])
    }

    @Test func unaColumnaVaciaEnUnaPaginaNoRompeLaUnion() {
        // «Notas» solo tiene texto en la primera página y «Lote», solo en la segunda.
        // La última columna está vacía en las dos y sobra.
        let a = [["Nombre", "Lote", "Precio", "Notas", ""], ["Uno", "", "3,5", "frágil", ""]]
        let b = [["Dos", "7", "4,5", "", ""], ["Tres", "", "5,5", "", ""]]
        var sinTitulo = a
        sinTitulo[0][1] = ""
        for primera in [a, sinTitulo] {
            let piezas = ExtractorTablas.piezas([[pieza(primera, pagina: 0, y: 0.1...0.8)], [pieza(b, pagina: 1, y: 0.5...0.95)]])
            #expect(piezas.map(\.sigue) == [false, true])
            #expect(piezas.map(\.celdas) == [primera.map { Array($0.prefix(4)) }, b.map { Array($0.prefix(4)) }])
        }
    }

    @Test func noUneTablasDistintas() {
        let a = [["Nombre", "Cantidad", "Precio"], ["Uno", "3", "3,5"]]
        func siguen(_ b: [[String]], y: ClosedRange<CGFloat> = 0.1...0.8, x: ClosedRange<CGFloat> = 0.1...0.9, entre: [BloqueMD] = [], antes: [BloqueMD] = []) -> Bool {
            ExtractorTablas.piezas([[pieza(a, pagina: 0, y: y)] + entre, antes + [pieza(b, pagina: 1, y: 0.5...0.95, x: x)]])[1].sigue
        }
        let sigue = [["Dos", "4", "4,5"]]
        #expect(siguen(sigue))
        #expect(!siguen([["Centro", "Ciudad", "Teléfono"], ["Norte", "Inventada", "—"]]))
        #expect(!siguen([["Dos", "4"]]))
        #expect(!siguen(sigue, x: 0.3...0.9))
        #expect(!siguen(sigue, y: 0.5...0.8))
        #expect(!siguen(sigue, entre: [parrafo("Otro apartado", y: 0.09)]))
        // El número de página no estorba; un título encima de la segunda, sí.
        #expect(siguen(sigue, entre: [parrafo("3", y: 0.03)]))
        #expect(!ExtractorTablas.piezas([[pieza(a, pagina: 0, y: 0.1...0.8)], [parrafo("Título", y: 0.85), pieza(sigue, pagina: 1, y: 0.5...0.8)]])[1].sigue)
    }

    // MARK: Guardar

    private func muestra(_ nombre: String = "Tabla 1") -> TablaParaGuardar {
        TablaParaGuardar(nombre: nombre, paginas: "pág. 1", contenido: ConversorValores.convertir([
            ["Artículo", "Código", "Precio", "IVA", "Fecha"],
            ["Señal <a> & \"b\" 🐟", "00123", "1.234,50 €", "21 %", "24/12/2026"],
            ["=SUMA(A1)", "00124", "0,08 €", "4 %", "03/01/2026"],
            ["Control\u{1}; punto", "", "-5,00 €", "", "—"],
        ]))
    }

    @Test func escribeUnExcelQueSeVuelveALeer() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = carpeta.appendingPathComponent("informe.pdf")
        let url = try #require(try GuardarTablas.guardar([muestra(), muestra("Tabla 2")], formato: .hojas, junto: origen).first)
        #expect(url.lastPathComponent == "informe-tablas.xlsx")
        let hojas = try LibroExcel.leer(url)
        #expect(hojas.map(\.nombre) == ["Tabla 1 (pág. 1)", "Tabla 2 (pág. 1)"])
        let c = hojas[1].celdas
        #expect(c["A1"]?.negrita == true && c["A2"]?.negrita == false && c["A2"]?.texto == "Señal <a> & \"b\" 🐟")
        #expect(c["A3"]?.texto == "=SUMA(A1)" && c["B2"]?.texto == "00123" && c["B4"] == nil && c["A4"]?.texto == "Control; punto")
        #expect(c["C2"]?.numero == Decimal(string: "1234.5") && c["C2"]?.formato == "#,##0.00\" €\"")
        #expect(c["D2"]?.numero == Decimal(string: "0.21") && c["D2"]?.formato == "0\\ %" && c["E2"]?.numero == 46380)
        // La segunda vez no se pisa la primera, y todas en una hoja van seguidas.
        let otra = try #require(try GuardarTablas.guardar([muestra(), muestra("Tabla 2")], formato: .juntas, junto: origen).first)
        #expect(otra != url)
        let una = try LibroExcel.leer(otra)
        #expect(una.count == 1 && una[0].celdas["A1"]?.texto == "Tabla 1 (pág. 1)" && una[0].celdas["A6"] == nil && una[0].celdas["A7"]?.texto == "Tabla 2 (pág. 1)")
        // Un programa ajeno da por bueno el ZIP.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-tqq", url.path]
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }

    @Test func comprobarDetectaUnaCeldaCambiada() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let url = carpeta.appendingPathComponent("a.xlsx")
        try LibroExcel.escribir([HojaExcel(nombre: "A", filas: [[.texto("Dosis")]])], en: url)
        // Con un byte distinto no cuadra la suma de control.
        var datos = try Data(contentsOf: url)
        let sitio = try #require(datos.range(of: Data("Dosis".utf8)))
        datos[sitio.lowerBound] = UInt8(ascii: "P")
        try datos.write(to: url)
        #expect(throws: ErrorTablas.self) { try LibroExcel.leer(url) }
        #expect(throws: ErrorTablas.textoLargo("B1")) { try LibroExcel.paquete([HojaExcel(nombre: "A", filas: [[.vacio, .texto(String(repeating: "a", count: 40000))]])]) }
    }

    @Test func nombresDeHojaYReferencias() {
        #expect(LibroExcel.nombresUnicos(["Tabla: 1/2", "tabla 12", "", String(repeating: "x", count: 40), String(repeating: "X", count: 40)])
            == ["Tabla 12", "tabla 12 (2)", "Hoja", String(repeating: "x", count: 31), String(repeating: "X", count: 27) + " (2)"])
        #expect([0, 25, 26, 701, 702].map { LibroExcel.referencia(0, $0) } == ["A1", "Z1", "AA1", "ZZ1", "AAA1"])
    }

    @Test func escribeCSVParaExcelEnEspanol() throws {
        let datos = GuardarTablas.csv(muestra().contenido.valores)
        #expect(datos.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        let lineas = String(decoding: datos.dropFirst(3), as: UTF8.self).components(separatedBy: "\r\n")
        #expect(lineas[0] == "Artículo;Código;Precio;IVA;Fecha")
        #expect(lineas[1] == "\"Señal <a> & \"\"b\"\" 🐟\";00123;1234,50 €;21 %;24/12/2026")
        #expect(lineas[2] == "'=SUMA(A1);00124;0,08 €;4 %;03/01/2026")
        #expect(lineas[3] == "\"Control\u{1}; punto\";;-5,00 €;;—")
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let hechos = try GuardarTablas.guardar([muestra(), muestra("Tabla 2")], formato: .csv, junto: carpeta.appendingPathComponent("informe.pdf"))
        #expect(hechos.map(\.lastPathComponent) == ["informe-tabla-1.csv", "informe-tabla-2.csv"])
    }

    // MARK: De principio a fin

    @Test(arguments: [false, true]) func sacaLasTablasDelPDF(escaneado: Bool) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let piezas = try await ExtractorTablas.extraer(crearPDF(en: carpeta, escaneado: escaneado))
        let tablas = ExtractorTablas.tablas(piezas, unir: true).map { t in t.filas.map { piezas[$0.pieza].celdas[$0.fila] } }
        #expect(tablas.count == 2)
        #expect(piezas.allSatisfy { $0.reconocida == escaneado })
        // En el escaneo se admite fallar una tilde en el nombre, pero ni una cifra.
        let obtenido = tablas.first ?? []
        #expect(obtenido.count == inventario.count)
        for (o, e) in zip(obtenido, inventario) {
            #expect(Array(o.dropFirst()) == Array(e.dropFirst()))
            #expect(o[0].folding(options: .diacriticInsensitive, locale: nil) == e[0].folding(options: .diacriticInsensitive, locale: nil))
        }
        #expect(tablas.last == combinada)
        #expect(escaneado || piezas.allSatisfy(\.dudosas.isEmpty))
    }

    @Test(arguments: [(90, false), (180, false), (270, false), (90, true), (180, true), (270, true)])
    func enderezaLasPaginasTumbadas(giro: Int, escaneado: Bool) async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let piezas = try await ExtractorTablas.extraer(crearPDF(en: carpeta, escaneado: escaneado, giro: giro))
        let tablas = ExtractorTablas.tablas(piezas, unir: true).map { t in t.filas.map { piezas[$0.pieza].celdas[$0.fila] } }
        #expect(piezas.allSatisfy { ($0.giro + giro) % 360 == 0 })
        #expect(tablas.count == 2)
        #expect(tablas.first?.map { Array($0.dropFirst()) } == inventario.map { Array($0.dropFirst()) })
        #expect(tablas.last == combinada)
    }

    @Test func corregirEnUnaTablaLargaNoEsLento() {
        var filas = [["Artículo", "Código", "Fecha", "Importe"]]
            + (1...900).map { ["Pieza \($0)", String(format: "%05d", $0), "\($0 % 28 + 1)/03/2026", "\($0 * 7),50 €"] }
        let memoria = ConversorValores.Memoria()
        #expect(ConversorValores.convertir(filas, memoria: memoria) == ConversorValores.convertir(filas))
        let tiempo = ContinuousClock().measure {
            for n in 0..<5 {
                filas[1][3] = "\(n),25 €"
                _ = ConversorValores.convertir(filas, memoria: memoria)
            }
        }
        #expect(ConversorValores.convertir(filas, memoria: memoria) == ConversorValores.convertir(filas))
        // Sin memoria eran más de 5 s. El margen es para cuando hay otras pruebas a la vez.
        #expect(tiempo < .seconds(2))
    }

    @Test func posturaNecesitaMayoria() {
        #expect(Postura.giro(10, 1) == 0)
        #expect(Postura.giro(-10, 1) == 180)
        #expect(Postura.giro(1, 10) == 90)
        #expect(Postura.giro(1, -10) == 270)
        #expect(Postura.giro(5, 5) == nil)
        // Una línea normal y un sello corto en vertical: la página está derecha.
        func letras(_ n: Int, dx: CGFloat, dy: CGFloat) -> [CaracterMD] {
            (0..<n).map { CaracterMD(letra: "a", indice: $0, centro: CGPoint(x: 0.1 + dx * CGFloat($0), y: 0.2 + dy * CGFloat($0)),
                                     tamano: 10, negrita: false, cursiva: false, enlace: nil, extremos: 0...1) }
        }
        let tamano = CGSize(width: 600, height: 800)
        #expect(Postura.giro(CapaTexto(caracteres: letras(50, dx: 0.01, dy: 0) + letras(12, dx: 0, dy: 0.01), tamano: tamano)) == 0)
        #expect(Postura.giro(CapaTexto(caracteres: letras(50, dx: 0, dy: 0.01), tamano: tamano)) == 90)
    }

    @Test func rellenaSoloSiSeRepiteIgual() {
        #expect(Rescate.repetido(["333"], veces: 3) == "3")
        #expect(Rescate.repetido(["3", "3", "3"], veces: 3) == "3")
        #expect(Rescate.repetido(["12", "1212"], veces: 3) == "12")
        #expect(Rescate.repetido(["De", "pie", "De", "pie", "De", "pie"], veces: 3) == "De pie")
        #expect(Rescate.repetido(["3", "8", "3"], veces: 3) == nil)
        #expect(Rescate.repetido([], veces: 3) == nil)
    }

    @Test func avisaSiNoHayTablas() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let url = carpeta.appendingPathComponent("blanco.pdf")
        var caja = CGRect(x: 0, y: 0, width: 300, height: 300)
        let pdf = try #require(CGContext(url as CFURL, mediaBox: &caja, nil))
        pdf.beginPDFPage(nil); pdf.endPDFPage(); pdf.closePDF()
        await #expect(throws: ErrorTablas.sinTablas("blanco.pdf")) { try await ExtractorTablas.extraer(url) }
    }
}
