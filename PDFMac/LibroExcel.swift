import Foundation

/// Una hoja del libro.
struct HojaExcel: Equatable, Sendable {
    var nombre: String
    var filas: [[ValorCelda]]
    /// Filas en negrita, desde 0.
    var negrita: Set<Int> = []
    /// La primera fila se queda a la vista al bajar.
    var fijarPrimera = false
}

/// Escribe y vuelve a leer libros .xlsx: un ZIP sin comprimir con unos pocos XML.
enum LibroExcel {
    static func escribir(_ hojas: [HojaExcel], en url: URL) throws {
        try Data(paquete(hojas)).write(to: url, options: .atomic)
        try comprobar(hojas, en: url)
    }

    // MARK: Escribir

    static func paquete(_ hojas: [HojaExcel]) throws -> Data {
        var textos: [String: Int] = [:], lista: [String] = [], usos = 0
        var formatos: [String: Int] = [:], codigos: [String] = []
        func indice(_ t: String) -> Int {
            usos += 1
            if let i = textos[t] { return i }
            textos[t] = lista.count
            lista.append(t)
            return lista.count - 1
        }
        // Estilos: 0 normal, 1 negrita, 2 fecha y, desde el 3, uno por formato de número.
        func estilo(_ f: FormatoNumero) -> Int {
            if let i = formatos[f.codigo] { return i }
            formatos[f.codigo] = codigos.count + 3
            codigos.append(f.codigo)
            return codigos.count + 2
        }

        var xmlHojas: [String] = []
        for (n, hoja) in hojas.enumerated() {
            let columnas = max(1, hoja.filas.map(\.count).max() ?? 1)
            var x = cabecera + "<worksheet xmlns=\"\(principal)\"><dimension ref=\"A1:\(referencia(max(0, hoja.filas.count - 1), columnas - 1))\"/><sheetViews><sheetView\(n == 0 ? " tabSelected=\"1\"" : "") workbookViewId=\"0\">"
            if hoja.fijarPrimera {
                x += "<pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/><selection pane=\"bottomLeft\" activeCell=\"A2\" sqref=\"A2\"/>"
            }
            x += "</sheetView></sheetViews><sheetFormatPr defaultRowHeight=\"15\"/><cols>"
            for c in 0..<columnas {
                let largo = hoja.filas.map { $0.indices.contains(c) ? ConversorValores.visible($0[c]).count : 0 }.max() ?? 0
                x += "<col min=\"\(c + 1)\" max=\"\(c + 1)\" width=\"\(min(60, max(8, largo + 3)))\" customWidth=\"1\"/>"
            }
            x += "</cols><sheetData>"
            for (f, fila) in hoja.filas.enumerated() {
                x += "<row r=\"\(f + 1)\">"
                for (c, valor) in fila.enumerated() {
                    let r = referencia(f, c)
                    switch valor {
                    case .vacio: break
                    case let .texto(t):
                        let limpio = permitido(t)
                        guard limpio.utf16.count <= 32767 else { throw ErrorTablas.textoLargo(r) }
                        x += "<c r=\"\(r)\"\(hoja.negrita.contains(f) ? " s=\"1\"" : "") t=\"s\"><v>\(indice(limpio))</v></c>"
                    case let .numero(valor, formato): x += "<c r=\"\(r)\" s=\"\(estilo(formato))\"><v>\(valor)</v></c>"
                    case let .fecha(dias): x += "<c r=\"\(r)\" s=\"2\"><v>\(dias)</v></c>"
                    }
                }
                x += "</row>"
            }
            xmlHojas.append(x + "</sheetData></worksheet>")
        }

        let nombres = nombresUnicos(hojas.map(\.nombre))
        var archivos: [(String, String)] = [
            ("[Content_Types].xml", cabecera + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(tipos)sheet.main+xml\"/>"
                + hojas.indices.map { "<Override PartName=\"/xl/worksheets/sheet\($0 + 1).xml\" ContentType=\"\(tipos)worksheet+xml\"/>" }.joined()
                + "<Override PartName=\"/xl/styles.xml\" ContentType=\"\(tipos)styles+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"\(tipos)sharedStrings+xml\"/></Types>"),
            ("_rels/.rels", cabecera + "<Relationships xmlns=\"\(paqueteRel)\"><Relationship Id=\"rId1\" Type=\"\(relacion)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", cabecera + "<workbook xmlns=\"\(principal)\" xmlns:r=\"\(relacion)\"><bookViews><workbookView/></bookViews><sheets>"
                + nombres.enumerated().map { "<sheet name=\"\(escapado($1))\" sheetId=\"\($0 + 1)\" r:id=\"rId\($0 + 1)\"/>" }.joined() + "</sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", cabecera + "<Relationships xmlns=\"\(paqueteRel)\">"
                + hojas.indices.map { "<Relationship Id=\"rId\($0 + 1)\" Type=\"\(relacion)/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>" }.joined()
                + "<Relationship Id=\"rId\(hojas.count + 1)\" Type=\"\(relacion)/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId\(hojas.count + 2)\" Type=\"\(relacion)/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"),
        ]
        for (n, x) in xmlHojas.enumerated() { archivos.append(("xl/worksheets/sheet\(n + 1).xml", x)) }
        let xf = "borderId=\"0\" fillId=\"0\""
        archivos.append(("xl/styles.xml", cabecera + "<styleSheet xmlns=\"\(principal)\">"
            + (codigos.isEmpty ? "" : "<numFmts count=\"\(codigos.count)\">" + codigos.enumerated().map { "<numFmt numFmtId=\"\(164 + $0)\" formatCode=\"\(escapado($1))\"/>" }.joined() + "</numFmts>")
            + "<fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font></fonts>"
            + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
            + "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" \(xf)/></cellStyleXfs><cellXfs count=\"\(codigos.count + 3)\">"
            + "<xf numFmtId=\"0\" fontId=\"0\" \(xf) xfId=\"0\"/><xf numFmtId=\"0\" fontId=\"1\" \(xf) xfId=\"0\" applyFont=\"1\"/><xf numFmtId=\"14\" fontId=\"0\" \(xf) xfId=\"0\" applyNumberFormat=\"1\"/>"
            + codigos.indices.map { "<xf numFmtId=\"\(164 + $0)\" fontId=\"0\" \(xf) xfId=\"0\" applyNumberFormat=\"1\"/>" }.joined()
            + "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"))
        archivos.append(("xl/sharedStrings.xml", cabecera + "<sst xmlns=\"\(principal)\" count=\"\(usos)\" uniqueCount=\"\(lista.count)\">"
            + lista.map { "<si><t xml:space=\"preserve\">\(escapado($0))</t></si>" }.joined() + "</sst>"))
        return Zip.crear(archivos.map { ($0.0, Data($0.1.utf8)) })
    }

    private static let cabecera = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let principal = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let relacion = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let paqueteRel = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let tipos = "application/vnd.openxmlformats-officedocument.spreadsheetml."

    /// «A1», «AB12»; fila y columna desde 0.
    static func referencia(_ fila: Int, _ columna: Int) -> String {
        var letras = "", c = columna + 1
        while c > 0 {
            letras = String(UnicodeScalar(UInt8(65 + (c - 1) % 26))) + letras
            c = (c - 1) / 26
        }
        return letras + String(fila + 1)
    }

    /// XML no admite los caracteres de control, y Excel no abriría el libro.
    static func permitido(_ t: String) -> String {
        String(String.UnicodeScalarView(t.unicodeScalars.filter {
            ($0.value >= 0x20 || $0 == "\t" || $0 == "\n") && $0.value != 0xFFFE && $0.value != 0xFFFF
        }))
    }

    static func escapado(_ t: String) -> String {
        t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Como los admite Excel: hasta 31 caracteres, sin `[]:*?/\` y sin repetir.
    static func nombresUnicos(_ nombres: [String]) -> [String] {
        var usados: Set<String> = []
        return nombres.map { nombre in
            var base = permitido(nombre).filter { !"[]:*?/\\\n\t".contains($0) }.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
            if base.isEmpty { base = "Hoja" }
            var salida = String(base.prefix(31)), n = 2
            while !usados.insert(salida.lowercased()).inserted {
                let cola = " (\(n))"
                salida = String(base.prefix(31 - cola.count)) + cola
                n += 1
            }
            return salida
        }
    }

    // MARK: Leer y comprobar

    /// Una casilla tal como está en el archivo.
    struct Leida: Equatable {
        var texto: String?
        var numero: Decimal?
        var formato: String
        var negrita: Bool
    }

    static func leer(_ url: URL) throws -> [(nombre: String, celdas: [String: Leida])] {
        let archivos = try leerZip(Data(contentsOf: url))
        func nodos(_ ruta: String) throws -> [NodoXML] {
            guard let datos = archivos[ruta], let n = NodoXML.leer(datos) else { throw ErrorTablas.noCoincide("«\(ruta)»") }
            return n
        }
        let textos = try nodos("xl/sharedStrings.xml").filter { $0.nombre == "t" }.map(\.texto)
        let estilos = try nodos("xl/styles.xml")
        let codigos = Dictionary(uniqueKeysWithValues: estilos.filter { $0.nombre == "numFmt" }.map { ($0.atributos["numFmtId"] ?? "", $0.atributos["formatCode"] ?? "") })
        let xfs = estilos.filter { $0.nombre == "xf" && $0.atributos["xfId"] != nil }
        return try nodos("xl/workbook.xml").filter { $0.nombre == "sheet" }.enumerated().map { n, hoja in
            var celdas: [String: Leida] = [:]
            var actual: NodoXML?
            for nodo in try nodos("xl/worksheets/sheet\(n + 1).xml") {
                if nodo.nombre == "c" { actual = nodo }
                guard nodo.nombre == "v", let c = actual, let r = c.atributos["r"], let e = Int(c.atributos["s"] ?? "0"), xfs.indices.contains(e) else { continue }
                let id = xfs[e].atributos["numFmtId"] ?? "0"
                let esTexto = c.atributos["t"] == "s"
                let i = Int(nodo.texto) ?? -1
                celdas[r] = Leida(texto: esTexto && textos.indices.contains(i) ? textos[i] : nil,
                                  numero: esTexto ? nil : Decimal(string: nodo.texto, locale: Locale(identifier: "en_US_POSIX")),
                                  formato: codigos[id] ?? id, negrita: xfs[e].atributos["fontId"] == "1")
            }
            return (hoja.atributos["name"] ?? "", celdas)
        }
    }

    private static func comprobar(_ hojas: [HojaExcel], en url: URL) throws {
        let leidas = try leer(url)
        guard leidas.map(\.nombre) == nombresUnicos(hojas.map(\.nombre)) else { throw ErrorTablas.noCoincide("el número de hojas") }
        for (hoja, leida) in zip(hojas, leidas) {
            var vistas = 0
            for (f, fila) in hoja.filas.enumerated() {
                for (c, valor) in fila.enumerated() {
                    let r = referencia(f, c), l = leida.celdas[r]
                    if l != nil { vistas += 1 }
                    let bien = switch valor {
                    case .vacio: l == nil
                    case let .texto(t): l?.texto == permitido(t)
                    case let .numero(n, formato): l?.numero == n && l?.formato == formato.codigo
                    case let .fecha(d): l?.numero == Decimal(d) && l?.formato == "14"
                    }
                    guard bien else { throw ErrorTablas.noCoincide("la celda \(r) de «\(leida.nombre)»") }
                }
            }
            guard vistas == leida.celdas.count else { throw ErrorTablas.noCoincide("el número de celdas de «\(leida.nombre)»") }
        }
    }

    private static func leerZip(_ datos: Data) throws -> [String: Data] {
        do { return try Zip.leer(datos) } catch { throw ErrorTablas.noCoincide("el archivo") }
    }
}

/// Los elementos de un XML en orden de aparición, con el texto de cada uno.
struct NodoXML {
    var nombre: String
    var atributos: [String: String]
    var texto = ""

    static func leer(_ datos: Data) -> [NodoXML]? {
        let lector = Lector(), analizador = XMLParser(data: datos)
        analizador.delegate = lector
        return analizador.parse() ? lector.nodos : nil
    }

    private final class Lector: NSObject, XMLParserDelegate {
        var nodos: [NodoXML] = []
        private var abiertos: [Int] = []
        func parser(_ parser: XMLParser, didStartElement nombre: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            abiertos.append(nodos.count)
            nodos.append(NodoXML(nombre: nombre, atributos: attributes))
        }
        func parser(_ parser: XMLParser, foundCharacters texto: String) { if let i = abiertos.last { nodos[i].texto += texto } }
        func parser(_ parser: XMLParser, didEndElement: String, namespaceURI: String?, qualifiedName: String?) { abiertos.removeLast() }
    }
}

/// El archivo no se lee entero o no coincide su suma de control.
struct ErrorZip: Error {}

/// ZIP sin comprimir, lo justo para un .xlsx o un .docx.
enum Zip {
    static func crear(_ archivos: [(nombre: String, datos: Data)]) -> Data {
        var salida = Data(), indice = Data()
        func n16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        func n32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        for (nombre, datos) in archivos {
            let titulo = Data(nombre.utf8), sitio = salida.count
            // Versión 2.0, nombres en UTF-8, sin comprimir y con fecha fija (1-1-2020).
            let comun = n16(20) + n16(0x800) + n16(0) + n16(0) + n16((40 << 9) | (1 << 5) | 1) + n32(Int(crc32(datos))) + n32(datos.count) + n32(datos.count) + n16(titulo.count) + n16(0)
            salida += n32(0x0403_4B50) + comun + titulo + datos
            indice += n32(0x0201_4B50) + n16(20) + comun + n16(0) + n16(0) + n16(0) + n32(0) + n32(sitio) + titulo
        }
        let inicio = salida.count
        salida += indice + n32(0x0605_4B50) + n16(0) + n16(0) + n16(archivos.count) + n16(archivos.count) + n32(indice.count) + n32(inicio) + n16(0)
        return salida
    }

    /// Solo lee los que escribe `crear`.
    static func leer(_ datos: Data) throws -> [String: Data] {
        let b = [UInt8](datos)
        func n(_ i: Int, _ largo: Int) -> Int { (0..<largo).reduce(0) { $0 | Int(b[i + $1]) << (8 * $1) } }
        var salida: [String: Data] = [:], i = 0
        while i + 30 <= b.count, n(i, 4) == 0x0403_4B50 {
            let largo = n(i + 18, 4), nombre = n(i + 26, 2), inicio = i + 30 + nombre + n(i + 28, 2)
            guard inicio + largo <= b.count else { throw ErrorZip() }
            let contenido = Data(b[inicio..<(inicio + largo)])
            guard Int(crc32(contenido)) == n(i + 14, 4) else { throw ErrorZip() }
            salida[String(decoding: b[(i + 30)..<(i + 30 + nombre)], as: UTF8.self)] = contenido
            i = inicio + largo
        }
        return salida
    }

    private static let tabla: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }

    static func crc32(_ datos: Data) -> UInt32 {
        ~datos.reduce(~UInt32(0)) { c, b in tabla[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
    }
}
