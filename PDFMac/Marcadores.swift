import CoreGraphics
import Foundation
import PDFKit

/// Errores de «Editar marcadores», con el texto que ve el usuario.
enum ErrorMarcadores: LocalizedError, Equatable {
    case sinQpdf
    case sinTitulos
    case qpdfFallo(String)
    case noCoincide(String)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Falta qpdf, el programa que guarda los marcadores. Instálalo desde la Terminal con: brew install qpdf"
        case .sinTitulos: "No se han encontrado títulos en este PDF. Puedes añadir los marcadores a mano."
        case let .qpdfFallo(detalle): "qpdf no ha podido guardar los marcadores: \(detalle)"
        case let .noCoincide(que): "Al comprobar el archivo guardado no coincide \(que). No se ha guardado."
        }
    }
}

/// Un marcador del índice. El árbol se guarda como una lista con niveles: lo
/// que cuelga de un marcador son los que le siguen con un nivel mayor.
struct Marcador: Identifiable, Equatable, Sendable {
    enum Destino: Equatable, Sendable {
        /// El que tenía en el PDF, que se deja tal cual. `pagina` (desde 0) es
        /// `nil` si no lleva a una página; `accion` dice qué hace entonces.
        case propio(pagina: Int?, accion: String?)
        /// Uno nuevo: la página (desde 0) y la altura del título, de 0 (abajo) a
        /// 1 (arriba) en la página tal como se ve. Sin altura, arriba del todo.
        case pagina(Int, altura: CGFloat?)
    }

    let id: UUID
    var titulo: String
    var nivel: Int
    var destino: Destino
    /// Sus apartados se ven al abrir el PDF.
    var abierto: Bool
    /// Su objeto en el PDF de partida («obj:12 0 R»), si ya existía.
    var origen: String?

    init(id: UUID = UUID(), titulo: String, nivel: Int = 0, destino: Destino, abierto: Bool = true, origen: String? = nil) {
        self.id = id
        self.titulo = titulo
        self.nivel = nivel
        self.destino = destino
        self.abierto = abierto
        self.origen = origen
    }

    /// Desde 0; `nil` si no lleva a una página del documento.
    var pagina: Int? {
        switch destino {
        case let .propio(pagina, _): pagina
        case let .pagina(pagina, _): pagina
        }
    }

    /// El título que se guarda: en una línea y nunca vacío.
    var tituloLimpio: String {
        let limpio = titulo.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return limpio.isEmpty ? "Sin título" : limpio
    }
}

// MARK: - Edición

/// Los cambios que se pueden hacer en el índice. Ninguno deja huecos: el
/// primero va siempre en el nivel 0 y cada uno baja como mucho un nivel
/// respecto al anterior.
extension Array where Element == Marcador {
    /// El marcador `i` y todo lo que lleva dentro.
    func rama(_ i: Int) -> Range<Int> {
        var fin = i + 1
        while fin < count, self[fin].nivel > self[i].nivel { fin += 1 }
        return i..<fin
    }

    func indice(_ id: UUID?) -> Int? { firstIndex { $0.id == id } }

    /// El hermano de antes o el de después, si hay.
    private func hermano(_ i: Int, despues: Bool) -> Int? {
        if despues {
            let j = rama(i).upperBound
            return j < count && self[j].nivel == self[i].nivel ? j : nil
        }
        var j = i - 1
        while j >= 0, self[j].nivel > self[i].nivel { j -= 1 }
        return j >= 0 && self[j].nivel == self[i].nivel ? j : nil
    }

    func puedeSubir(_ i: Int) -> Bool { hermano(i, despues: false) != nil }
    func puedeBajar(_ i: Int) -> Bool { hermano(i, despues: true) != nil }
    func puedeMeter(_ i: Int) -> Bool { puedeSubir(i) }
    func puedeSacar(_ i: Int) -> Bool { self[i].nivel > 0 }

    /// Cambia de sitio con el hermano de antes, cada uno con lo suyo.
    mutating func subir(_ i: Int) {
        guard let j = hermano(i, despues: false) else { return }
        let rama = rama(i), bloque = Array(self[rama])
        removeSubrange(rama)
        insert(contentsOf: bloque, at: j)
    }

    mutating func bajar(_ i: Int) {
        if let j = hermano(i, despues: true) { subir(j) }
    }

    /// Pasa a ser un apartado del hermano de antes.
    mutating func meter(_ i: Int) {
        guard puedeMeter(i) else { return }
        for j in rama(i) { self[j].nivel += 1 }
    }

    /// Sale del capítulo en el que está y queda justo detrás de él.
    mutating func sacar(_ i: Int) {
        guard puedeSacar(i) else { return }
        var padre = i - 1
        while self[padre].nivel >= self[i].nivel { padre -= 1 }
        let fin = rama(padre).upperBound, rama = rama(i)
        var bloque = Array(self[rama])
        for j in bloque.indices { bloque[j].nivel -= 1 }
        insert(contentsOf: bloque, at: fin)
        removeSubrange(rama)
    }

    mutating func borrar(_ i: Int) { removeSubrange(rama(i)) }

    /// Arrastrar: el marcador y lo que lleva dentro, delante del que ocupaba
    /// `destino`, y en su mismo nivel.
    mutating func mover(_ i: Int, a destino: Int) {
        let rama = rama(i)
        guard destino < rama.lowerBound || destino > rama.upperBound else { return }
        let nivel = destino < count ? self[destino].nivel : Swift.min(self[i].nivel, self[count - 1].nivel + 1)
        var bloque = Array(self[rama])
        let salto = nivel - bloque[0].nivel
        for j in bloque.indices { bloque[j].nivel += salto }
        if destino > rama.upperBound {
            insert(contentsOf: bloque, at: destino)
            removeSubrange(rama)
        } else {
            removeSubrange(rama)
            insert(contentsOf: bloque, at: destino)
        }
    }

    /// Detrás de `i` y de lo que lleva dentro, en su mismo nivel; al final si no hay ninguno elegido.
    mutating func anadir(_ nuevo: Marcador, despuesDe i: Int?) {
        var nuevo = nuevo
        nuevo.nivel = i.map { self[$0].nivel } ?? 0
        insert(nuevo, at: i.map { rama($0).upperBound } ?? count)
    }
}

// MARK: - Leer, proponer y guardar

enum Marcadores {
    struct Documento: Equatable, Sendable {
        var marcadores: [Marcador]
        var paginas: Int
        var firmado: Bool
    }

    static func leer(_ url: URL, motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> Documento {
        guard let motor else { throw ErrorMarcadores.sinQpdf }
        let leido = try TamanoPagina.leer(url)
        let objetos = try await Limpieza.objetos(de: url, motor: motor)
        return Documento(marcadores: arbol(objetos), paginas: leido.tamanos.count, firmado: leido.firmado)
    }

    private static func arbol(_ objetos: Objetos) -> [Marcador] {
        let destinos = Destinos(objetos)
        var salida: [Marcador] = [], vistos: Set<String> = []
        func visitar(_ primero: Any?, nivel: Int) {
            var siguiente = primero
            // Un índice roto puede dar vueltas: cada objeto se lee una sola vez.
            while let clave = (siguiente as? String).flatMap(Objetos.clave), vistos.insert(clave).inserted,
                  let d = objetos.diccionarioPropio(clave) {
                let cuenta = (objetos.resolver(d["/Count"]) as? NSNumber)?.intValue ?? 1
                salida.append(Marcador(titulo: objetos.texto(d["/Title"]) ?? "", nivel: nivel, destino: destinos.de(d),
                                       abierto: cuenta > 0, origen: clave))
                if nivel < 64 { visitar(d["/First"], nivel: nivel + 1) }
                siguiente = d["/Next"]
            }
        }
        visitar(objetos.diccionario(objetos.catalogo?["/Outlines"])?["/First"], nivel: 0)
        return salida
    }

    /// Un borrador del índice con los títulos del documento, detectados como en
    /// «PDF a Markdown». Cada marcador lleva a la altura de su título.
    static func proponer(_ url: URL, progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) async throws -> [Marcador] {
        // Sin enderezar: el destino de cada marcador va en la página tal como se ve.
        var (paginas, _, _) = try await ConversorMarkdown.leerPaginas(url, enderezar: false, progreso: progreso)
        Escritor.quitarRepetidos(&paginas)
        Escritor.asignarEncabezados(&paginas)
        let marcadores = borrador(paginas)
        guard !marcadores.isEmpty else { throw ErrorMarcadores.sinTitulos }
        return marcadores
    }

    static func borrador(_ paginas: [[BloqueMD]]) -> [Marcador] {
        var salida: [Marcador] = [], abiertos: [Int] = []
        for (numero, bloques) in paginas.enumerated() {
            for b in bloques {
                guard case let .encabezado(nivel) = b.tipo, b.plano.contains(where: \.isLetter) else { continue }
                while let ultimo = abiertos.last, ultimo >= nivel { abiertos.removeLast() }
                let m = Marcador(titulo: b.plano, nivel: abiertos.count, destino: .pagina(numero, altura: min(1, b.marco.maxY + 0.01)),
                                 abierto: abiertos.isEmpty)
                abiertos.append(nivel)
                salida.append(m)
                salida[salida.count - 1].titulo = m.tituloLimpio
            }
        }
        return salida
    }

    static func guardar(_ marcadores: [Marcador], de origen: URL, en destino: URL,
                        motor: MotorQpdf? = MotorQpdf.localizar()) async throws {
        guard let motor else { throw ErrorMarcadores.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try OperacionesPDF.abrir(origen)
        for m in marcadores {
            if case let .pagina(n, _) = m.destino, !(0..<documento.pageCount).contains(n) {
                throw ErrorPDF.paginaFueraDeRango(n + 1, total: documento.pageCount)
            }
        }
        let objetos = try await Limpieza.objetos(de: origen, motor: motor)
        let parche = try cambios(marcadores, objetos: objetos, documento: documento)

        let id = UUID().uuidString
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("marcadores-\(id).json")
        let temporal = destino.deletingLastPathComponent().appendingPathComponent(".\(id).pdf")
        defer { for url in [json, temporal] { try? FileManager.default.removeItem(at: url) } }
        try JSONSerialization.data(withJSONObject: ["qpdf": parche]).write(to: json)
        let (codigo, salida) = try await motor.ejecutar(argumentos: [origen.path, "--update-from-json=\(json.path)", temporal.path])
        guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: temporal.path) else {
            throw ErrorMarcadores.qpdfFallo(Limpieza.ultimaLinea(salida))
        }
        try await comprobar(temporal, marcadores: marcadores, original: documento, motor: motor)
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
    }

    /// La cabecera y los objetos que cambian, para `--update-from-json`: el
    /// catálogo, la raíz del índice y cada marcador. Los que ya existían
    /// conservan su objeto, con su color, su estilo y su destino.
    private static func cambios(_ marcadores: [Marcador], objetos: Objetos, documento: PDFDocument) throws -> [Any] {
        guard let claveCatalogo = objetos.claveCatalogo, var catalogo = objetos.catalogo else {
            throw ErrorMarcadores.qpdfFallo("el PDF no tiene catálogo")
        }
        var cabecera = objetos.cabecera, cambios: [String: Any] = [:]
        var numero = objetos.tabla.keys.compactMap { $0.hasPrefix("obj:") ? Objetos.numero(String($0.dropFirst(4))) : nil }.max() ?? 0
        func nueva() -> String {
            numero += 1
            return "\(numero) 0 R"
        }

        if marcadores.isEmpty {
            catalogo.removeValue(forKey: "/Outlines")
            if catalogo["/PageMode"] as? String == "/UseOutlines" { catalogo.removeValue(forKey: "/PageMode") }
            cambios[claveCatalogo] = ["value": catalogo]
            return [cabecera, cambios]
        }

        let paginas = objetos.paginas()
        guard paginas.count == documento.pageCount else {
            throw ErrorPDF.verificacionFallida(esperadas: documento.pageCount, obtenidas: paginas.count)
        }
        let anterior = catalogo["/Outlines"]
        let raiz = (anterior as? String).flatMap { Objetos.clave($0) == nil ? nil : $0 } ?? nueva()
        var usados: Set<String> = []
        let referencias = marcadores.map { m -> String in
            guard let clave = m.origen, objetos.diccionarioPropio(clave) != nil, usados.insert(clave).inserted else { return nueva() }
            return String(clave.dropFirst(4))
        }

        /// Pone `/First`, `/Last` y `/Count` y devuelve cuántos se ven dentro.
        func enlazar(_ hijos: [Int], en d: inout [String: Any], abierto: Bool, visibles: Int) {
            for sobra in ["/First", "/Last", "/Count"] { d.removeValue(forKey: sobra) }
            guard let primero = hijos.first, let ultimo = hijos.last else { return }
            d["/First"] = referencias[primero]
            d["/Last"] = referencias[ultimo]
            d["/Count"] = abierto ? visibles : -visibles
        }
        func escribir(_ rango: Range<Int>, padre: String) throws -> (hijos: [Int], visibles: Int) {
            var hijos: [Int] = [], i = rango.lowerBound
            while i < rango.upperBound {
                hijos.append(i)
                i = marcadores.rama(i).upperBound
            }
            var visibles = hijos.count
            for (n, i) in hijos.enumerated() {
                let m = marcadores[i], rama = marcadores.rama(i)
                let dentro = try escribir(rama.lowerBound + 1..<rama.upperBound, padre: referencias[i])
                if m.abierto { visibles += dentro.visibles }
                var d = m.origen.flatMap(objetos.diccionarioPropio) ?? [:]
                if objetos.texto(d["/Title"]) != m.titulo { d["/Title"] = "u:" + m.tituloLimpio }
                if case let .pagina(numero, altura) = m.destino {
                    for sobra in ["/A", "/SE"] { d.removeValue(forKey: sobra) }
                    d["/Dest"] = destino(paginas[numero], altura: altura, pagina: documento.page(at: numero))
                }
                d["/Parent"] = padre
                for sobra in ["/Prev", "/Next"] { d.removeValue(forKey: sobra) }
                if n > 0 { d["/Prev"] = referencias[hijos[n - 1]] }
                if n + 1 < hijos.count { d["/Next"] = referencias[hijos[n + 1]] }
                enlazar(dentro.hijos, en: &d, abierto: m.abierto, visibles: dentro.visibles)
                cambios["obj:\(referencias[i])"] = ["value": d]
            }
            return (hijos, visibles)
        }
        let todos = try escribir(marcadores.indices, padre: raiz)
        var d = objetos.diccionario(anterior) ?? ["/Type": "/Outlines"]
        enlazar(todos.hijos, en: &d, abierto: true, visibles: todos.visibles)
        cambios["obj:\(raiz)"] = ["value": d]
        catalogo["/Outlines"] = raiz
        catalogo["/PageMode"] = "/UseOutlines"
        cambios[claveCatalogo] = ["value": catalogo]
        cabecera["maxobjectid"] = numero
        return [cabecera, cambios]
    }

    /// `[página /XYZ x y null]`: el borde izquierdo y la altura que se ven, en el
    /// espacio de la página (que puede estar girada o recortada), sin tocar el zoom.
    private static func destino(_ clave: String, altura: CGFloat?, pagina: PDFPage?) -> [Any] {
        let referencia = String(clave.dropFirst(4))
        guard let pagina else { return [referencia, "/Fit"] }
        let t = pagina.transform(for: .cropBox)
        let v = pagina.bounds(for: .cropBox).applying(t).standardized
        let p = CGPoint(x: v.minX, y: v.minY + (altura ?? 1) * v.height).applying(t.inverted())
        func n(_ x: CGFloat) -> NSDecimalNumber {
            NSDecimalNumber(string: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), x))
        }
        return [referencia, "/XYZ", n(p.x), n(p.y), NSNull()]
    }

    /// Títulos, niveles y páginas del índice guardado, y que las páginas sigan igual.
    private static func comprobar(_ url: URL, marcadores: [Marcador], original: PDFDocument, motor: MotorQpdf) async throws {
        let guardado = try await leer(url, motor: motor).marcadores
        guard guardado.count == marcadores.count else { throw ErrorMarcadores.noCoincide("el número de marcadores") }
        for (m, g) in zip(marcadores, guardado) where m.tituloLimpio != g.tituloLimpio || m.nivel != g.nivel || m.pagina != g.pagina {
            throw ErrorMarcadores.noCoincide("el marcador «\(m.tituloLimpio)»")
        }
        guard let despues = PDFDocument(url: url), despues.pageCount == original.pageCount else {
            throw ErrorPDF.verificacionFallida(esperadas: original.pageCount, obtenidas: PDFDocument(url: url)?.pageCount ?? 0)
        }
        for i in 0..<original.pageCount {
            guard let a = original.page(at: i), let b = despues.page(at: i) else { continue }
            if a.string != b.string || a.bounds(for: .cropBox) != b.bounds(for: .cropBox) || a.rotation != b.rotation
                || a.annotations.count != b.annotations.count {
                throw ErrorMarcadores.noCoincide("la página \(i + 1)")
            }
        }
    }
}

/// Averigua a qué página lleva un marcador, por su destino o por su acción.
private struct Destinos {
    let objetos: Objetos
    private let paginas: [String: Int]
    private let nombrados: [String: Any]

    init(_ objetos: Objetos) {
        self.objetos = objetos
        paginas = Dictionary(objetos.paginas().enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var nombrados = objetos.diccionario(objetos.catalogo?["/Dests"]) ?? [:]
        for (clave, valor) in objetos.arbolDeNombres(objetos.diccionario(objetos.catalogo?["/Names"])?["/Dests"]) { nombrados[clave] = valor }
        self.nombrados = nombrados
    }

    func de(_ d: [String: Any]) -> Marcador.Destino {
        if let destino = d["/Dest"], !(destino is NSNull) { return .propio(pagina: pagina(destino), accion: nil) }
        guard let accion = objetos.diccionario(d["/A"]) else { return .propio(pagina: nil, accion: nil) }
        switch accion["/S"] as? String {
        case "/GoTo": return .propio(pagina: pagina(accion["/D"]), accion: nil)
        case "/URI": return .propio(pagina: nil, accion: objetos.texto(accion["/URI"]) ?? "web")
        case "/GoToR", "/Launch": return .propio(pagina: nil, accion: "Abre otro archivo")
        default: return .propio(pagina: nil, accion: "Otra acción")
        }
    }

    private func pagina(_ destino: Any?, saltos: Int = 0) -> Int? {
        guard saltos < 8 else { return nil }
        let valor = objetos.resolver(destino)
        if let lista = valor as? [Any] {
            if let clave = (lista.first as? String).flatMap(Objetos.clave) { return paginas[clave] }
            // Algunos programas ponen el número de página en vez de la página.
            if let n = (lista.first as? NSNumber)?.intValue, (0..<paginas.count).contains(n) { return n }
            return nil
        }
        if let d = valor as? [String: Any] { return pagina(d["/D"], saltos: saltos + 1) }
        guard let nombre = valor as? String else { return nil }
        let encontrado = nombrados[nombre] ?? objetos.texto(nombre).flatMap { nombrados[$0] }
        return encontrado.flatMap { pagina($0, saltos: saltos + 1) }
    }
}
