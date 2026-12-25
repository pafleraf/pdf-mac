import Foundation

/// Añade objetos al final de un PDF sin tocar un solo byte de lo que ya había.
/// Es la única forma de que las firmas anteriores sigan valiendo: PDFKit y qpdf
/// escriben el archivo entero de nuevo.
struct ActualizacionPDF {
    let original: Data
    let objetos: Objetos
    /// Los que cambian o se añaden: «12 0» → lo que va entre `obj` y `endobj`.
    private var nuevos: [(numero: Int, generacion: Int, cuerpo: Data)] = []
    private var siguiente: Int
    private let indiceAnterior: Int
    private let indiceEsTabla: Bool

    init(_ url: URL, motor: MotorQpdf) async throws {
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("firmar-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        let (codigo, salida) = try await motor.ejecutar(argumentos: ["--json-output", "--json-stream-data=none", url.path, json.path])
        // Si qpdf ha tenido que rehacer el índice, sus números no son los del archivo.
        guard codigo == 0 || codigo == 3, !salida.contains("reconstruct"),
              let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any],
              let partes = raiz["qpdf"] as? [Any], partes.count == 2,
              let cabecera = partes[0] as? [String: Any], let tabla = partes[1] as? [String: Any]
        else { throw ErrorFirmaDigital.danado(url.lastPathComponent) }
        objetos = Objetos(cabecera: cabecera, tabla: tabla)
        original = try Data(contentsOf: url, options: .mappedIfSafe)
        guard objetos.trailer["/Encrypt"] == nil else { throw ErrorFirmaDigital.protegido(url.lastPathComponent) }

        guard original.starts(with: Data("%PDF-".utf8)),
              let marca = original.range(of: Data("startxref".utf8), options: .backwards),
              let indice = Int(String(decoding: original[marca.upperBound...].prefix(40), as: UTF8.self).split(whereSeparator: \.isWhitespace).first ?? ""),
              original.indices.contains(indice),
              let primero = original[indice...].first(where: { ![0, 9, 10, 12, 13, 32].contains($0) })
        else { throw ErrorFirmaDigital.danado(url.lastPathComponent) }
        indiceAnterior = indice
        // El índice nuevo tiene que ser de la misma clase que el que había.
        indiceEsTabla = primero == UInt8(ascii: "x")
        let mayor = tabla.keys.compactMap { $0.hasPrefix("obj:") ? Objetos.numero(String($0.dropFirst(4))) : nil }.max() ?? 0
        siguiente = max(mayor + 1, (cabecera["maxobjectid"] as? Int ?? 0) + 1, objetos.trailer["/Size"] as? Int ?? 0)
    }

    /// Reserva un número para un objeto nuevo y devuelve su referencia.
    mutating func reservar() -> String {
        defer { siguiente += 1 }
        return "\(siguiente) 0 R"
    }

    mutating func poner(_ referencia: String, _ cuerpo: Data) {
        let n = referencia.split(separator: " ").compactMap { Int($0) }
        guard n.count == 2 else { return }
        nuevos.removeAll { $0.numero == n[0] }
        nuevos.append((n[0], n[1], cuerpo))
    }

    mutating func poner(_ referencia: String, _ valor: Any) { poner(referencia, Data(Self.escribir(valor).utf8)) }

    mutating func poner(_ referencia: String, stream: Data, _ diccionario: [String: Any]) {
        var d = diccionario
        d["/Length"] = stream.count
        poner(referencia, Data((Self.escribir(d) + "\nstream\n").utf8) + stream + Data("\nendstream".utf8))
    }

    /// El archivo original con lo nuevo detrás, y dónde empieza cada objeto añadido.
    func montar() -> (datos: Data, sitios: [Int: Int]) {
        var salida = original
        if let ultimo = salida.last, ultimo != 10, ultimo != 13 { salida.append(10) }
        var sitios: [Int: Int] = [:], entradas: [(numero: Int, generacion: Int)] = []
        for o in nuevos.sorted(by: { $0.numero < $1.numero }) {
            sitios[o.numero] = salida.count
            entradas.append((o.numero, o.generacion))
            salida.append(Data("\(o.numero) \(o.generacion) obj\n".utf8) + o.cuerpo + Data("\nendobj\n".utf8))
        }
        var trailer: [String: Any] = ["/Prev": indiceAnterior]
        for clave in ["/Root", "/Info"] { trailer[clave] = objetos.trailer[clave] }
        let sello = "b:" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        trailer["/ID"] = [(objetos.trailer["/ID"] as? [Any])?.first ?? sello, sello]
        let indice = salida.count
        if indiceEsTabla {
            trailer["/Size"] = siguiente
            var tabla = "xref\n"
            for tramo in Self.tramos(entradas.map(\.numero)) {
                tabla += "\(tramo.lowerBound) \(tramo.count)\n"
                for n in tramo {
                    let g = entradas.first { $0.numero == n }?.generacion ?? 0
                    tabla += Self.ceros(sitios[n] ?? 0, 10) + " " + Self.ceros(g, 5) + " n\r\n"
                }
            }
            salida.append(Data((tabla + "trailer\n" + Self.escribir(trailer) + "\n").utf8))
        } else {
            // El índice es un objeto más, y se apunta a sí mismo.
            entradas.append((siguiente, 0))
            trailer["/Size"] = siguiente + 1
            trailer["/Type"] = "/XRef"
            trailer["/W"] = [1, 5, 2]
            trailer["/Index"] = Self.tramos(entradas.map(\.numero)).flatMap { [$0.lowerBound, $0.count] }
            var filas = Data()
            for e in entradas {
                let sitio = sitios[e.numero] ?? indice
                filas.append(1)
                for i in stride(from: 32, through: 0, by: -8) { filas.append(UInt8(sitio >> i & 0xFF)) }
                filas.append(contentsOf: [UInt8(e.generacion >> 8 & 0xFF), UInt8(e.generacion & 0xFF)])
            }
            trailer["/Length"] = filas.count
            salida.append(Data("\(siguiente) 0 obj\n\(Self.escribir(trailer))\nstream\n".utf8) + filas + Data("\nendstream\nendobj\n".utf8))
        }
        salida.append(Data("startxref\n\(indice)\n%%EOF\n".utf8))
        return (salida, sitios)
    }

    private static func ceros(_ n: Int, _ ancho: Int) -> String {
        let t = String(n)
        return String(repeating: "0", count: max(0, ancho - t.count)) + t
    }

    /// [3, 4, 5, 9] → 3...5, 9...9
    private static func tramos(_ numeros: [Int]) -> [ClosedRange<Int>] {
        numeros.reduce(into: []) { salida, n in
            if let ultimo = salida.last, ultimo.upperBound + 1 == n {
                salida[salida.count - 1] = ultimo.lowerBound...n
            } else {
                salida.append(n...n)
            }
        }
    }

    // MARK: Escribir valores

    /// Un valor del JSON de qpdf, en la sintaxis del PDF.
    static func escribir(_ valor: Any) -> String {
        switch valor {
        case let d as [String: Any]:
            return "<<" + d.keys.sorted().map { "\(nombre($0)) \(escribir(d[$0]!))" }.joined(separator: " ") + ">>"
        case let l as [Any]:
            return "[" + l.map(escribir).joined(separator: " ") + "]"
        case let t as String:
            if t.hasPrefix("/") || t.hasPrefix("n:/") { return nombre(t) }
            if t.hasPrefix("u:") { return cadena(String(t.dropFirst(2))) }
            if t.hasPrefix("b:") { return "<\(t.dropFirst(2))>" }
            return Objetos.esReferencia(t) ? t : cadena(t)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return numero(n.doubleValue)
        default:
            return "null"
        }
    }

    static func numero(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int(n)) }
        var t = String(format: "%.6f", n)
        while t.hasSuffix("0") { t.removeLast() }
        return t.hasSuffix(".") ? String(t.dropLast()) : t
    }

    /// ASCII tal cual; lo demás, en UTF-16. Todo en hexadecimal, para no tener que escapar nada.
    static func cadena(_ texto: String) -> String {
        let bytes = texto.allSatisfy(\.isASCII) ? Array(texto.utf8) : [0xFE, 0xFF] + texto.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        return "<" + bytes.map(hex).joined() + ">"
    }

    static func hex(_ b: UInt8) -> String { (b < 16 ? "0" : "") + String(b, radix: 16) }

    private static func nombre(_ t: String) -> String {
        // «n:/…» ya viene en la sintaxis del PDF.
        if t.hasPrefix("n:") { return String(t.dropFirst(2)) }
        return "/" + t.dropFirst().utf8.map { b in
            b > 32 && b < 127 && !"#/()<>[]{}%".utf8.contains(b) ? String(UnicodeScalar(b)) : "#" + hex(b)
        }.joined()
    }
}
