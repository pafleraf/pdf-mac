import CoreGraphics
import Foundation
import PDFKit

/// Lo que ha pasado con el texto de una página al intentar quitarlo.
enum TextoQuitado: Equatable, Sendable {
    case quitado
    /// No dibuja ningún texto (una foto, un escaneo, una página en blanco).
    case sinTexto
    /// Lleva texto invisible, como el que deja el OCR encima de un escaneo.
    case escaneada
    /// Usa el texto como recorte de un fondo o repite un grupo en posturas distintas.
    case noSePuede
}

/// Lo que el PDF escribe de una vez: una orden, o varias seguidas sin mover el
/// cursor. Es lo mínimo que se puede quitar sin descolocar lo que va detrás.
struct Escrito: Equatable, Sendable {
    /// Dónde empieza su línea de base, en puntos de la página tal como se ve.
    var inicio: CGPoint
    var tamano: CGFloat
}

/// Quita el texto de las páginas de un PDF sin tocar fondos, líneas ni imágenes.
///
/// Se borran del contenido solo las órdenes que escriben letras; el resto queda
/// byte a byte. Los grupos (Form XObject) se copian para cada página, porque
/// otra página que no se toca puede usar el mismo. El texto que en pantalla no
/// se lee en horizontal se queda como está.
enum QuitarTexto {
    /// Escribe en `destino` una copia sin el texto de `paginas` y dice, para
    /// cada una, qué ha pasado. Las que no salen `.quitado` quedan intactas.
    /// Con `solo` se quitan nada más esos escritos de cada página.
    static func quitar(_ origen: URL, paginas: [Int], solo: [Int: Set<Int>]? = nil, en destino: URL, motor: MotorQpdf) async throws -> [Int: TextoQuitado] {
        let documento = try OperacionesPDF.abrir(origen)
        let objetos = try await Limpieza.objetos(de: origen, motor: motor)
        let claves = objetos.paginas()
        guard claves.count == documento.pageCount else {
            throw ErrorPDF.verificacionFallida(esperadas: documento.pageCount, obtenidas: claves.count)
        }
        var flujos: Set<String> = []
        for p in paginas { reunir(claves[p], objetos: objetos, en: &flujos) }
        let datos = try await leerFlujos(flujos, de: origen, motor: motor)

        var numero = objetos.tabla.keys.compactMap { $0.hasPrefix("obj:") ? Objetos.numero(String($0.dropFirst(4))) : nil }.max() ?? 0
        var cambios: [String: Any] = [:]
        var estados: [Int: TextoQuitado] = [:]
        for p in paginas {
            try Task.checkCancellation()
            guard var pagina = objetos.diccionarioPropio(claves[p]) else { continue }
            let trabajo = Trabajo(objetos: objetos, datos: datos, giro: documento.page(at: p)?.rotation ?? 0, numero: numero)
            if let solo { trabajo.elegidos = solo[p] ?? [] }
            let recursos = heredado("/Resources", de: pagina, objetos: objetos)
            let (contenido, nuevos) = trabajo.procesar(trabajo.contenido(pagina), recursos: recursos, estado: .init(), profundidad: 0)
            estados[p] = trabajo.resultado
            guard trabajo.resultado == .quitado else { continue }
            numero = trabajo.numero + 1
            cambios.merge(trabajo.nuevos) { $1 }
            cambios["obj:\(numero) 0 R"] = Trabajo.flujo([:], contenido)
            pagina["/Contents"] = "\(numero) 0 R"
            if let nuevos { pagina["/Resources"] = nuevos }
            cambios[claves[p]] = ["value": pagina]
        }

        guard !cambios.isEmpty else {
            try Data(contentsOf: origen).write(to: destino)
            return estados
        }
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("texto-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        try JSONSerialization.data(withJSONObject: ["qpdf": [objetos.cabecera, cambios]], options: .withoutEscapingSlashes).write(to: json)
        let (codigo, salida) = try await motor.ejecutar(argumentos: [origen.path, "--update-from-json=\(json.path)", destino.path])
        guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: destino.path) else {
            throw ErrorLimpieza.qpdfFallo(Limpieza.ultimaLinea(salida))
        }
        return estados
    }

    /// Los escritos de una página, en el orden en que los numera `quitar`.
    static func escritos(_ origen: URL, pagina: Int, motor: MotorQpdf) async throws -> [Escrito] {
        let documento = try OperacionesPDF.abrir(origen)
        guard let hoja = documento.page(at: pagina) else { throw ErrorPDF.paginaFueraDeRango(pagina + 1, total: documento.pageCount) }
        let objetos = try await Limpieza.objetos(de: origen, motor: motor)
        let claves = objetos.paginas()
        guard claves.indices.contains(pagina), let propia = objetos.diccionarioPropio(claves[pagina]) else { return [] }
        var flujos: Set<String> = []
        reunir(claves[pagina], objetos: objetos, en: &flujos)
        let trabajo = Trabajo(objetos: objetos, datos: try await leerFlujos(flujos, de: origen, motor: motor), giro: hoja.rotation, numero: 0)
        _ = trabajo.procesar(trabajo.contenido(propia), recursos: heredado("/Resources", de: propia, objetos: objetos), estado: .init(), profundidad: 0)
        // De la página a como se ve.
        let m = hoja.transform(for: .cropBox), vista = hoja.bounds(for: .cropBox).applying(m).standardized
        let mover = m.concatenating(CGAffineTransform(translationX: -vista.minX, y: -vista.minY))
        return trabajo.escritos.map { Escrito(inicio: $0.inicio.applying(mover), tamano: $0.tamano) }
    }

    // MARK: Leer los flujos

    /// Los flujos con órdenes de dibujo de una página: su contenido y sus grupos.
    private static func reunir(_ clave: String, objetos: Objetos, en flujos: inout Set<String>) {
        guard let pagina = objetos.diccionarioPropio(clave) else { return }
        for r in contenidos(pagina, objetos) { flujos.insert(r) }
        func grupos(_ recursos: [String: Any]?) {
            for (_, valor) in objetos.diccionario(recursos?["/XObject"]) ?? [:] {
                guard let r = valor as? String, let clave = Objetos.clave(r), let d = objetos.diccionarioPropio(clave),
                      objetos.resolver(d["/Subtype"]) as? String == "/Form", flujos.insert(clave).inserted else { continue }
                grupos(objetos.diccionario(d["/Resources"]))
            }
        }
        grupos(heredado("/Resources", de: pagina, objetos: objetos))
    }

    static func contenidos(_ pagina: [String: Any], _ objetos: Objetos) -> [String] {
        guard let valor = pagina["/Contents"] else { return [] }
        if let r = valor as? String, let clave = Objetos.clave(r), objetos.esStream(clave) { return [clave] }
        return (objetos.lista(valor) ?? []).compactMap { ($0 as? String).flatMap(Objetos.clave) }
    }

    static func heredado(_ nombre: String, de pagina: [String: Any], objetos: Objetos) -> [String: Any]? {
        var nodo: [String: Any]? = pagina
        for _ in 0..<50 {
            guard let actual = nodo else { return nil }
            if let valor = objetos.diccionario(actual[nombre]) { return valor }
            nodo = objetos.diccionario(actual["/Parent"])
        }
        return nil
    }

    private static func leerFlujos(_ claves: Set<String>, de url: URL, motor: MotorQpdf) async throws -> [String: [UInt8]] {
        guard !claves.isEmpty else { return [:] }
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("flujos-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        let pedidos = claves.sorted().map { clave in
            let partes = clave.dropFirst(4).split(separator: " ")
            return "--json-object=\(partes[0]),\(partes[1])"
        }
        let (codigo, salida) = try await motor.ejecutar(argumentos: ["--json-output", "--json-stream-data=inline", "--decode-level=generalized"]
            + pedidos + [url.path, json.path])
        guard codigo == 0 || codigo == 3, let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any],
              let partes = raiz["qpdf"] as? [Any], let tabla = partes.last as? [String: Any]
        else { throw ErrorLimpieza.qpdfFallo(Limpieza.ultimaLinea(salida)) }
        var leidos: [String: [UInt8]] = [:]
        for clave in claves {
            guard let flujo = (tabla[clave] as? [String: Any])?["stream"] as? [String: Any], let texto = flujo["data"] as? String,
                  let datos = Data(base64Encoded: texto) else { continue }
            // Si sigue comprimido, qpdf no ha sabido abrirlo.
            if let dic = flujo["dict"] as? [String: Any], dic["/Filter"] != nil { continue }
            leidos[clave] = [UInt8](datos)
        }
        return leidos
    }

    // MARK: Una página

    private struct Estado {
        var ctm = CGAffineTransform.identity
        var modo = 0
        var tamano = 0.0, salto = 0.0
    }

    private final class Trabajo {
        let objetos: Objetos
        let datos: [String: [UInt8]]
        let giro: Int
        var numero: Int
        var nuevos: [String: Any] = [:]
        /// Los escritos que se quitan; sin elegir, todos.
        var elegidos: Set<Int>?
        private(set) var escritos: [Escrito] = []
        private var quitados = 0
        private var invisible = false
        private var imposible = false
        private var activos: Set<String> = []

        init(objetos: Objetos, datos: [String: [UInt8]], giro: Int, numero: Int) {
            (self.objetos, self.datos, self.giro, self.numero) = (objetos, datos, giro, numero)
        }

        var resultado: TextoQuitado {
            if imposible { return .noSePuede }
            if invisible { return .escaneada }
            return quitados > 0 ? .quitado : .sinTexto
        }

        static func flujo(_ dic: [String: Any], _ datos: [UInt8]) -> [String: Any] {
            var dic = dic
            for sobra in ["/Filter", "/DecodeParms", "/Length"] { dic.removeValue(forKey: sobra) }
            return ["stream": ["dict": dic, "data": Data(datos).base64EncodedString()]]
        }

        /// Los trozos del contenido se unen: una orden puede tener sus datos en
        /// uno y el operador en el siguiente.
        func contenido(_ pagina: [String: Any]) -> [UInt8] {
            var todo: [UInt8] = []
            for clave in QuitarTexto.contenidos(pagina, objetos) {
                guard let trozo = datos[clave] else { imposible = true; continue }
                todo += trozo + [10]
            }
            return todo
        }

        /// ¿Se lee en horizontal en la página tal como se ve?
        private func derecho(_ m: CGAffineTransform) -> Bool {
            let largo = hypot(m.a, m.b)
            guard largo > 0 else { return true }
            let angulo = CGFloat(giro) * .pi / 180
            return (m.a * cos(angulo) + m.b * sin(angulo)) / largo > 0.99
        }

        /// El contenido sin el texto y, si alguno de sus grupos ha cambiado, los recursos nuevos.
        func procesar(_ bytes: [UInt8], recursos: [String: Any]?, estado inicial: Estado, profundidad: Int) -> ([UInt8], [String: Any]?) {
            var salida: [UInt8] = []
            salida.reserveCapacity(bytes.count)
            var copiado = 0
            var estado = inicial, pila: [Estado] = [], matriz = CGAffineTransform.identity
            var cambiados: [String: Any] = [:], hechos: [String: [UInt8]] = [:]
            let grupos = objetos.diccionario(recursos?["/XObject"]) ?? [:]
            // Dónde empieza el renglón, y si ya se ha escrito algo desde que se movió el cursor.
            var renglon = CGAffineTransform.identity, seguido = false
            func bajar(_ x: Double, _ y: Double) {
                renglon = CGAffineTransform(translationX: x, y: y).concatenating(renglon)
                seguido = false
            }

            func cortar(_ rango: Range<Int>, por nuevo: [UInt8]) {
                salida += bytes[copiado..<rango.lowerBound]
                salida += [32] + nuevo + [32]
                copiado = rango.upperBound
            }

            OrdenesPDF.recorrer(bytes) { orden in
                let n = orden.numeros
                switch orden.nombre {
                case "q": pila.append(estado)
                case "Q": if let anterior = pila.popLast() { estado = anterior }
                case "cm" where n.count == 6:
                    estado.ctm = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(estado.ctm)
                case "BT": (matriz, renglon, seguido) = (.identity, .identity, false)
                case "Tf" where n.count == 1: estado.tamano = n[0]
                case "TL" where n.count == 1: estado.salto = n[0]
                case "Td" where n.count == 2: bajar(n[0], n[1])
                case "TD" where n.count == 2:
                    estado.salto = -n[1]
                    bajar(n[0], n[1])
                case "T*": bajar(0, -estado.salto)
                case "Tm" where n.count == 6:
                    matriz = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: 0, ty: 0)
                    renglon = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
                    seguido = false
                case "Tr" where n.count == 1: estado.modo = Int(n[0])
                case "Tj", "TJ", "'", "\"":
                    if orden.nombre == "'" || orden.nombre == "\"" { bajar(0, -estado.salto) }
                    if estado.modo == 3 { if orden.conLetras { invisible = true }; return }
                    if estado.modo > 3 { imposible = true; return }
                    guard derecho(matriz.concatenating(estado.ctm)) else { return }
                    if !seguido {
                        let m = renglon.concatenating(estado.ctm)
                        escritos.append(Escrito(inicio: CGPoint(x: m.tx, y: m.ty), tamano: abs(estado.tamano) * hypot(m.c, m.d)))
                        seguido = true
                    }
                    if let elegidos, !elegidos.contains(escritos.count - 1) { return }
                    if orden.conLetras { quitados += 1 }
                    // Las que además cambian de línea o de separación lo siguen haciendo.
                    switch orden.nombre {
                    case "'": cortar(orden.rango, por: Array("T*".utf8))
                    case "\"" where n.count >= 2: cortar(orden.rango, por: Array("\(n[0]) Tw \(n[1]) Tc T*".utf8))
                    default: cortar(orden.rango, por: [])
                    }
                case "Do":
                    guard let nombre = orden.nombres.last, let referencia = grupos[nombre] as? String, let clave = Objetos.clave(referencia),
                          let dic = objetos.diccionarioPropio(clave), objetos.resolver(dic["/Subtype"]) as? String == "/Form",
                          profundidad < 12, !activos.contains(clave) else { return }
                    guard let interior = datos[clave] else { imposible = true; return }
                    var dentro = estado
                    if let m = objetos.lista(dic["/Matrix"])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), m.count == 6 {
                        dentro.ctm = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]).concatenating(estado.ctm)
                    }
                    let propios = objetos.diccionario(dic["/Resources"])
                    activos.insert(clave)
                    let (limpio, recursosNuevos) = procesar(interior, recursos: propios ?? recursos, estado: dentro, profundidad: profundidad + 1)
                    activos.remove(clave)
                    if let anterior = hechos[nombre] {
                        if anterior != limpio { imposible = true }
                        return
                    }
                    hechos[nombre] = limpio
                    guard limpio != interior || recursosNuevos != nil else { return }
                    var copia = dic
                    if let recursosNuevos { copia["/Resources"] = recursosNuevos }
                    numero += 1
                    nuevos["obj:\(numero) 0 R"] = Self.flujo(copia, limpio)
                    cambiados[nombre] = "\(numero) 0 R"
                default: break
                }
            }
            salida += bytes[copiado...]
            guard !cambiados.isEmpty else { return (salida, nil) }
            var copia = recursos ?? [:]
            copia["/XObject"] = grupos.merging(cambiados) { $1 }
            return (salida, copia)
        }
    }
}

/// Una orden del contenido de una página, con sus datos delante.
struct OrdenPDF {
    var nombre: String
    var numeros: [Double]
    var nombres: [String]
    /// Alguna de sus cadenas tiene algo más que espacios.
    var conLetras: Bool
    /// Del primer dato al final del operador.
    var rango: Range<Int>
}

/// Recorre las órdenes de un contenido diciendo dónde está cada una. Quartz
/// también las lee, pero no da su posición, que hace falta para borrarlas.
enum OrdenesPDF {
    private static func blanco(_ b: UInt8) -> Bool { b == 32 || (9...13).contains(b) && b != 11 || b == 0 }
    private static func separador(_ b: UInt8) -> Bool { "()<>[]{}/%".utf8.contains(b) }

    static func recorrer(_ b: [UInt8], _ hacer: (OrdenPDF) -> Void) {
        var i = 0, inicio: Int?
        var numeros: [Double] = [], nombres: [String] = [], letras = false
        var lista = 0

        func palabra() -> String {
            let desde = i
            while i < b.count, !blanco(b[i]), !separador(b[i]) { i += 1 }
            return String(decoding: b[desde..<i], as: UTF8.self)
        }

        while i < b.count {
            let c = b[i]
            if blanco(c) { i += 1; continue }
            if c == UInt8(ascii: "%") {
                while i < b.count, b[i] != 10, b[i] != 13 { i += 1 }
                continue
            }
            if inicio == nil { inicio = i }
            switch c {
            case UInt8(ascii: "("):
                var nivel = 0
                repeat {
                    switch b[i] {
                    case UInt8(ascii: "\\"): i += 1; letras = true
                    case UInt8(ascii: "("): nivel += 1; if nivel > 1 { letras = true }
                    case UInt8(ascii: ")"): nivel -= 1
                    case let x: if !blanco(x) { letras = true }
                    }
                    i += 1
                } while i < b.count && nivel > 0
            case UInt8(ascii: "<"):
                i += 1
                if i < b.count, b[i] == c { i += 1; continue }
                var hex: [UInt8] = []
                while i < b.count, b[i] != UInt8(ascii: ">") { if !blanco(b[i]) { hex.append(b[i]) }; i += 1 }
                i += 1
                // Con códigos de dos letras no se sabe cuál es el espacio: cuenta como texto.
                if !hex.isEmpty, hex != Array("20".utf8) { letras = true }
            case UInt8(ascii: "["): lista += 1; i += 1
            case UInt8(ascii: "]"): lista -= 1; i += 1
            case UInt8(ascii: ">"), UInt8(ascii: ")"), UInt8(ascii: "{"), UInt8(ascii: "}"): i += 1
            case UInt8(ascii: "/"):
                i += 1
                nombres.append("/" + descifrar(palabra()))
            default:
                let desde = i
                let texto = palabra()
                if let primero = texto.utf8.first, (48...57).contains(primero) || "+-.".utf8.contains(primero) {
                    if lista == 0 { numeros.append(Double(texto) ?? 0) }
                    continue
                }
                if ["true", "false", "null"].contains(texto) { continue }
                if texto == "ID" {
                    // Una imagen dentro del contenido: sus bytes pueden parecer órdenes.
                    i = finDeImagen(b, desde: i)
                } else {
                    hacer(OrdenPDF(nombre: texto, numeros: numeros, nombres: nombres, conLetras: letras, rango: (inicio ?? desde)..<i))
                }
                (inicio, numeros, nombres, letras, lista) = (nil, [], [], false, 0)
            }
        }
    }

    /// Los nombres pueden llevar `#20` y parecidos; qpdf los da ya descifrados.
    private static func descifrar(_ nombre: String) -> String {
        guard nombre.contains("#") else { return nombre }
        var salida: [UInt8] = [], b = Array(nombre.utf8)[...]
        while let c = b.popFirst() {
            if c == UInt8(ascii: "#"), b.count >= 2, let v = UInt8(String(decoding: b.prefix(2), as: UTF8.self), radix: 16) {
                salida.append(v)
                b = b.dropFirst(2)
            } else {
                salida.append(c)
            }
        }
        return String(decoding: salida, as: UTF8.self)
    }

    /// Detrás del «EI» que cierra la imagen: el que va suelto y seguido de texto normal.
    private static func finDeImagen(_ b: [UInt8], desde: Int) -> Int {
        var i = desde + 1
        while i + 1 < b.count {
            if b[i] == UInt8(ascii: "E"), b[i + 1] == UInt8(ascii: "I"), blanco(b[i - 1]), i + 2 >= b.count || blanco(b[i + 2]) {
                let resto = b[(i + 2)..<min(b.count, i + 22)]
                if resto.allSatisfy({ (32...126).contains($0) || $0 == 9 || $0 == 10 || $0 == 13 }) { return i + 2 }
            }
            i += 1
        }
        return b.count
    }
}
