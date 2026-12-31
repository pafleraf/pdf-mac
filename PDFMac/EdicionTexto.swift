import AppKit
import CoreGraphics
import Foundation
import PDFKit

/// Errores de «Editar texto», con lo que ve el usuario.
enum ErrorEdicionTexto: LocalizedError, Equatable {
    case sinQpdf
    case noSeSepara(pagina: Int)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Para editar texto hace falta qpdf. Instálalo con Homebrew: brew install qpdf"
        case let .noSeSepara(p): "En la página \(p) no se puede cambiar ese texto sin tocar lo de alrededor. No se ha guardado nada."
        }
    }
}

/// Cómo queda un texto después de editarlo.
struct CambioTexto: Equatable, Sendable {
    var texto: [TrozoTexto]
    var tamano: CGFloat
    var color: BloqueTexto.ColorTexto

    init(_ b: BloqueTexto) { (texto, tamano, color) = (b.texto, b.tamano, b.color) }

    var plano: String { BloqueTexto.plano(texto) }
    var negrita: Bool { !texto.isEmpty && texto.allSatisfy(\.negrita) }
    var cursiva: Bool { !texto.isEmpty && texto.allSatisfy(\.cursiva) }

    /// Cambia el texto y deja a cada letra que no se toca con su estilo. Lo
    /// nuevo toma el de la letra anterior.
    mutating func escribir(_ nuevo: String, siVacio estilo: TrozoTexto) {
        struct Letra: Equatable { var letra: Character; var negrita: Bool; var cursiva: Bool }
        let antes = texto.flatMap { t in t.texto.map { Letra(letra: $0, negrita: t.negrita, cursiva: t.cursiva) } }, letras = Array(nuevo)
        let tope = min(antes.count, letras.count)
        var a = 0, z = 0
        while a < tope, antes[a].letra == letras[a] { a += 1 }
        while z < tope - a, antes[antes.count - 1 - z].letra == letras[letras.count - 1 - z] { z += 1 }
        let modelo = a > 0 ? antes[a - 1] : antes.first ?? Letra(letra: " ", negrita: estilo.negrita, cursiva: estilo.cursiva)
        let medio = letras[a..<(letras.count - z)].map { Letra(letra: $0, negrita: modelo.negrita, cursiva: modelo.cursiva) }
        texto = (Array(antes[..<a]) + medio + Array(antes[(antes.count - z)...])).reduce(into: []) { salida, l in
            if let u = salida.last, (u.negrita, u.cursiva) == (l.negrita, l.cursiva) {
                salida[salida.count - 1].texto.append(l.letra)
            } else {
                salida.append(TrozoTexto(texto: String(l.letra), negrita: l.negrita, cursiva: l.cursiva))
            }
        }
    }

    mutating func poner(negrita: Bool? = nil, cursiva: Bool? = nil) {
        let todo = texto.map { TrozoTexto(texto: $0.texto, negrita: negrita ?? $0.negrita, cursiva: cursiva ?? $0.cursiva) }
        texto = todo.reduce(into: []) { salida, t in
            if let u = salida.last, (u.negrita, u.cursiva) == (t.negrita, t.cursiva) { salida[salida.count - 1].texto += t.texto } else { salida.append(t) }
        }
    }
}

/// Un texto de una página del PDF.
struct ClaveTexto: Hashable, Sendable {
    var pagina: Int
    var bloque: Int
}

/// Una página lista para editar. Se trabaja sobre una copia de esa página sola,
/// para que un PDF de cientos de páginas responda igual que uno corto.
struct PaginaEditable: Sendable {
    var pagina: Int
    var tamano: CGSize
    /// La página sola, tal como está.
    var suelta: URL
    /// La página sola, sin ningún texto.
    var limpia: URL
    var bloques: [BloqueTexto]
    /// Por qué no se puede editar, si no se puede.
    var intacta: MotivoIntacta?
    /// El nombre de la letra de cada texto, según el PDF.
    var letras: [Int: String]
    /// Los escritos que hay que quitar para cambiar cada texto…
    var escritos: [Int: Set<Int>]
    /// …y los textos que se van con ellos y hay que volver a escribir, él incluido.
    var companeros: [Int: Set<Int>]

    /// Lo que hay que escribir para que queden estos cambios.
    func aEscribir(_ ids: Set<Int>, _ cambios: [Int: CambioTexto]) -> [BloqueTexto] {
        let todos = ids.reduce(into: Set<Int>()) { $0.formUnion(companeros[$1] ?? [$1]) }
        return bloques.filter { todos.contains($0.id) }.map { b in cambios[b.id].map { EdicionTexto.aplicar($0, a: b) } ?? b }
    }

    func aQuitar(_ ids: Set<Int>) -> Set<Int> { ids.reduce(into: []) { $0.formUnion(escritos[$1] ?? []) } }
}

/// Cambia textos de un PDF y deja lo demás como estaba.
enum EdicionTexto {
    static func aplicar(_ c: CambioTexto, a b: BloqueTexto) -> BloqueTexto {
        var b = b
        b.interlinea *= c.tamano / b.tamano
        (b.texto, b.tamano, b.color) = (c.texto, c.tamano, c.color)
        return b
    }

    // MARK: Leer

    static func leer(_ origen: URL, pagina: Int, en carpeta: URL, motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> PaginaEditable {
        guard let motor else { throw ErrorEdicionTexto.sinQpdf }
        let suelta = carpeta.appendingPathComponent("pagina-\(UUID().uuidString).pdf")
        let (codigo, salida) = try await motor.ejecutar(argumentos: ["--empty", "--pages", origen.path, "\(pagina + 1)", "--", suelta.path])
        guard codigo == 0 || codigo == 3, let hoja = PDFDocument(url: suelta)?.page(at: 0) else { throw ErrorLimpieza.qpdfFallo(Limpieza.ultimaLinea(salida)) }
        let caja = hoja.bounds(for: .cropBox).size
        let d = try await LecturaBloques.leer(suelta, paginas: [0], en: carpeta, motor: motor) { _, _ in }
        var p = PaginaEditable(pagina: pagina, tamano: hoja.rotation % 180 == 0 ? caja : CGSize(width: caja.height, height: caja.width), suelta: suelta, limpia: d.sinTexto,
                               bloques: d.bloques, intacta: d.bloques.isEmpty ? d.intactas[0] ?? .sinTexto : d.intactas[0], letras: [:], escritos: [:], companeros: [:])
        guard p.intacta == nil, let capa = CapaTexto(hoja) else { return p }

        // De quién es cada letra: en qué texto está y en qué escrito.
        let todos = try await QuitarTexto.escritos(suelta, pagina: 0, motor: motor)
        var deEscrito: [Int: Set<Int>] = [:]
        var buscador = BuscadorFuentes(hoja)
        let vista = hoja.bounds(for: .cropBox).applying(hoja.transform(for: .cropBox)).standardized
        let aPagina = CGAffineTransform(translationX: vista.minX, y: vista.minY).concatenating(hoja.transform(for: .cropBox).inverted())
        for c in capa.caracteres where !c.letra.isWhitespace && c.centro.x >= 0 {
            let centro = CGPoint(x: c.centro.x * p.tamano.width, y: c.centro.y * p.tamano.height)
            guard let b = p.bloques.filter({ $0.marco.insetBy(dx: -0.5, dy: -0.5).contains(centro) }).min(by: { $0.marco.height < $1.marco.height }),
                  case let suyos = escritos(de: centro, en: todos), !suyos.isEmpty else { continue }
            p.escritos[b.id, default: []].formUnion(suyos)
            for e in suyos { deEscrito[e, default: []].insert(b.id) }
            if p.letras[b.id] == nil { p.letras[b.id] = buscador.tramo(en: centro.applying(aPagina))?.nombre }
        }
        // Si dos textos comparten un escrito, se quitan y se vuelven a escribir juntos.
        for b in p.bloques where p.companeros[b.id] == nil {
            var grupo: Set<Int> = [b.id], suyos: Set<Int> = [], pendientes = [b.id]
            while let i = pendientes.popLast() {
                for e in p.escritos[i] ?? [] where suyos.insert(e).inserted {
                    for otro in deEscrito[e] ?? [] where grupo.insert(otro).inserted { pendientes.append(otro) }
                }
            }
            for i in grupo { (p.companeros[i], p.escritos[i]) = (grupo, suyos) }
        }
        for i in p.bloques.indices {
            p.bloques[i].pagina = pagina
            p.bloques[i].letra = p.letras[p.bloques[i].id].flatMap(instalada)
        }
        return p
    }

    /// El escrito de una letra: el que empieza más cerca, a su izquierda y a su
    /// altura. Y los que empiezan casi en el mismo punto: hay programas que
    /// hacen la negrita escribiendo dos veces.
    private static func escritos(de c: CGPoint, en todos: [Escrito]) -> [Int] {
        let cerca = todos.indices.filter { i in
            let e = todos[i], t = max(e.tamano, 4)
            return c.y - e.inicio.y > -0.35 * t && c.y - e.inicio.y < t && c.x - e.inicio.x > -0.1 * t
        }
        guard let mejor = cerca.max(by: { todos[$0].inicio.x < todos[$1].inicio.x }).map({ todos[$0] }) else { return [] }
        let margen = 0.15 * max(mejor.tamano, 4)
        return cerca.filter { abs(todos[$0].inicio.x - mejor.inicio.x) < margen && abs(todos[$0].inicio.y - mejor.inicio.y) < margen }
    }

    /// El nombre con el que el Mac conoce una letra del PDF, si la tiene.
    static func instalada(_ nombre: String) -> String? {
        let base = nombre.split(separator: ",").first.map(String.init) ?? nombre
        let sabidos = ["Arial": "ArialMT", "TimesNewRoman": "TimesNewRomanPSMT", "TimesNewRomanPS": "TimesNewRomanPSMT", "CourierNew": "CourierNewPSMT"]
        return [sabidos[base], nombre, base].compactMap { $0 }.first { !$0.isEmpty && !$0.hasPrefix(".") && NSFont(name: $0, size: 10) != nil }
    }

    // MARK: Quitar

    /// La página sola sin los textos que se van a cambiar.
    static func base(_ p: PaginaEditable, sin ids: Set<Int>, motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> URL {
        guard let motor else { throw ErrorEdicionTexto.sinQpdf }
        guard !ids.isEmpty else { return p.suelta }
        let destino = p.suelta.deletingLastPathComponent().appendingPathComponent("base-\(UUID().uuidString).pdf")
        _ = try await QuitarTexto.quitar(p.suelta, paginas: [0], solo: [0: p.aQuitar(ids)], en: destino, motor: motor)
        return destino
    }

    /// ¿Se puede quitar este texto sin que cambie nada de alrededor?
    static func seSepara(_ p: PaginaEditable, _ id: Int, motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> Bool {
        guard p.escritos[id]?.isEmpty == false else { return false }
        let prueba = try await base(p, sin: [id], motor: motor)
        defer { try? FileManager.default.removeItem(at: prueba) }
        return try await enSegundoPlano { try limpio(p, sin: [id], antes: p.suelta, prueba, pagina: 0) }
    }

    /// Compara: donde estaban los textos quitados tiene que verse la página sin
    /// texto, y en todo lo demás, la de antes.
    private static func limpio(_ p: PaginaEditable, sin ids: Set<Int>, antes: URL, _ despues: URL, pagina: Int) throws -> Bool {
        func ver(_ url: URL, _ i: Int) throws -> CGImage {
            guard let hoja = PDFDocument(url: url)?.page(at: i) else { throw ErrorPDF.noSeAbre(url.lastPathComponent) }
            return try Conversiones.renderizar(hoja, numero: i + 1, ppp: 72)
        }
        let a = try ver(antes, pagina), l = try ver(p.limpia, 0), d = try ver(despues, pagina)
        guard a.width == d.width, a.height == d.height, l.width == d.width, l.height == d.height,
              let da = a.dataProvider?.data as Data?, let dl = l.dataProvider?.data as Data?, let dd = d.dataProvider?.data as Data? else { return false }
        let quitados = p.aEscribir(ids, [:]), suyos = Set(quitados.map(\.id))
        // 0: fuera; 1: el borde, donde pueden asomar rabillos; 2: dentro.
        var zona = [UInt8](repeating: 0, count: d.width * d.height)
        func pintar(_ r: CGRect, _ v: UInt8) {
            let caja = r.intersection(CGRect(x: 0, y: 0, width: d.width, height: d.height))
            guard !caja.isNull else { return }
            for y in Int(caja.minY)..<Int(caja.maxY.rounded(.up)) { for x in Int(caja.minX)..<Int(caja.maxX.rounded(.up)) {
                zona[(d.height - 1 - y) * d.width + x] = v
            } }
        }
        for b in quitados { pintar(b.marco.insetBy(dx: -0.3 * b.tamano - 1, dy: -0.15 * b.tamano - 1), 1) }
        for b in quitados { pintar(b.marco.insetBy(dx: 0, dy: 0.1 * b.tamano), 2) }
        let demas = p.bloques.filter { !suyos.contains($0.id) }
        for b in demas { pintar(b.marco, 1) }
        for b in demas { pintar(b.marco.insetBy(dx: 0, dy: 0.3 * b.tamano), 0) }
        var raros = 0
        dd.withUnsafeBytes { (x: UnsafeRawBufferPointer) in
            da.withUnsafeBytes { (y: UnsafeRawBufferPointer) in
                dl.withUnsafeBytes { (z: UnsafeRawBufferPointer) in
                    for f in 0..<d.height { for c in 0..<d.width {
                        let i = f * d.bytesPerRow + c * 4, v = zona[f * d.width + c]
                        guard v != 1 else { continue }
                        let otro = v == 0 ? y : z
                        if abs(Int(x[i]) - Int(otro[i])) + abs(Int(x[i + 1]) - Int(otro[i + 1])) + abs(Int(x[i + 2]) - Int(otro[i + 2])) > 24 { raros += 1 }
                    } }
                }
            }
        }
        return raros <= 2
    }

    // MARK: Guardar

    /// Guarda en `destino` una copia con los cambios. Antes comprueba, página a
    /// página, que lo que no se ha cambiado se ve igual.
    static func guardar(_ origen: URL, paginas: [PaginaEditable], cambios: [ClaveTexto: CambioTexto], en destino: URL, motor: MotorQpdf? = MotorQpdf.localizar()) async throws {
        guard let motor else { throw ErrorEdicionTexto.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let porPagina = Dictionary(grouping: cambios, by: \.key.pagina).mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.bloque, $0.value) }) }
        let tocadas = paginas.filter { porPagina[$0.pagina] != nil }
        let solo = Dictionary(uniqueKeysWithValues: tocadas.map { ($0.pagina, $0.aQuitar(Set(porPagina[$0.pagina]!.keys))) })
        let copia = FileManager.default.temporaryDirectory.appendingPathComponent("editado-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: copia) }
        let estados = try await QuitarTexto.quitar(origen, paginas: solo.keys.sorted(), solo: solo, en: copia, motor: motor)
        try await enSegundoPlano {
            for p in tocadas {
                guard estados[p.pagina] == .quitado, try limpio(p, sin: Set(porPagina[p.pagina]!.keys), antes: origen, copia, pagina: p.pagina) else {
                    throw ErrorEdicionTexto.noSeSepara(pagina: p.pagina + 1)
                }
            }
        }
        let bloques = tocadas.flatMap { $0.aEscribir(Set(porPagina[$0.pagina]!.keys), porPagina[$0.pagina]!) }
        try await ponerEncima(bloques, a: copia, en: destino, motor: motor)
    }

    /// Escribe los textos en un PDF aparte y los añade a sus páginas como un
    /// grupo. PDFKit también sabría guardarlo, pero redacta de nuevo todas las
    /// páginas, y qpdf (`--overlay`) se equivoca en las giradas y recortadas.
    private static func ponerEncima(_ bloques: [BloqueTexto], a copia: URL, en destino: URL, motor: MotorQpdf) async throws {
        let porPagina = Dictionary(grouping: bloques.filter { !BloqueTexto.plano($0.texto).allSatisfy(\.isWhitespace) }, by: \.pagina)
        let cuales = porPagina.keys.sorted()
        guard !cuales.isEmpty else { return try FileManager.default.copyItem(at: copia, to: destino) }
        let capa = FileManager.default.temporaryDirectory.appendingPathComponent("capa-\(UUID().uuidString).pdf")
        let json = capa.appendingPathExtension("json")
        defer { for u in [capa, json] { try? FileManager.default.removeItem(at: u) } }

        let documento = try OperacionesPDF.abrir(copia)
        guard let ctx = CGContext(capa as CFURL, mediaBox: nil, nil) else { throw ErrorPDF.noSeEscribe(destino.lastPathComponent) }
        /// De la página como se ve a sus coordenadas.
        var matrices: [CGAffineTransform] = [], papeles: [CGSize] = []
        for i in cuales {
            guard let hoja = documento.page(at: i) else { throw ErrorPDF.paginaFueraDeRango(i + 1, total: documento.pageCount) }
            let m = hoja.transform(for: .cropBox), vista = hoja.bounds(for: .cropBox).applying(m).standardized
            matrices.append(CGAffineTransform(translationX: vista.minX, y: vista.minY).concatenating(m.inverted()))
            papeles.append(vista.size)
            var papel = CGRect(origin: .zero, size: vista.size)
            ctx.beginPDFPage([kCGPDFContextMediaBox as String: Data(bytes: &papel, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            for b in porPagina[i]! { Escritura.dibujar(Escritura.componer(b, minima: 1), en: ctx) }
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let objetos = try await Limpieza.objetos(de: copia, motor: motor), paginas = objetos.paginas()
        let numero = objetos.tabla.keys.compactMap { $0.hasPrefix("obj:") ? Objetos.numero(String($0.dropFirst(4))) : nil }.max() ?? 0
        let (codigoCapa, salidaCapa) = try await motor.ejecutar(argumentos: ["--json-output", "--json-stream-data=inline", "--decode-level=generalized", capa.path, json.path])
        guard codigoCapa == 0 || codigoCapa == 3, let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any],
              let partes = raiz["qpdf"] as? [Any], let tabla = partes.last as? [String: Any] else { throw ErrorLimpieza.qpdfFallo(Limpieza.ultimaLinea(salidaCapa)) }
        let suya = Objetos(cabecera: [:], tabla: tabla), hojas = suya.paginas()
        guard hojas.count == cuales.count, cuales.allSatisfy(paginas.indices.contains) else { throw ErrorPDF.verificacionFallida(esperadas: cuales.count, obtenidas: hojas.count) }

        // Lo de la capa pasa a la copia con números nuevos.
        func pasar(_ v: Any) -> Any {
            switch v {
            case let t as String: Objetos.esReferencia(t) ? Objetos.numero(t).map { "\($0 + numero) 0 R" } ?? t : t
            case let l as [Any]: l.map(pasar)
            case let d as [String: Any]: d.mapValues(pasar)
            default: v
            }
        }
        var cambios: [String: Any] = [:], ultimo = numero
        for (clave, valor) in tabla where clave.hasPrefix("obj:") {
            guard let n = Objetos.numero(String(clave.dropFirst(4))), let objeto = valor as? [String: Any] else { continue }
            ultimo = max(ultimo, n + numero)
            // Las páginas y el catálogo de la capa no hacen falta.
            if let tipo = suya.diccionarioPropio(clave)?["/Type"] as? String, ["/Page", "/Pages", "/Catalog"].contains(tipo) { continue }
            if let flujo = objeto["stream"] as? [String: Any], let datos = flujo["data"] {
                cambios["obj:\(n + numero) 0 R"] = ["stream": ["data": datos, "dict": pasar(flujo["dict"] ?? [:])]]
            } else if let valor = objeto["value"] {
                cambios["obj:\(n + numero) 0 R"] = ["value": pasar(valor)]
            }
        }
        func nuevo(_ dic: [String: Any], _ datos: Data) -> String {
            ultimo += 1
            cambios["obj:\(ultimo) 0 R"] = ["stream": ["dict": dic, "data": datos.base64EncodedString()]]
            return "\(ultimo) 0 R"
        }
        let abrir = nuevo([:], Data("q\n".utf8))
        for (k, i) in cuales.enumerated() {
            guard let hoja = suya.diccionarioPropio(hojas[k]), var pagina = objetos.diccionarioPropio(paginas[i]) else { continue }
            var dibujo = Data()
            for c in QuitarTexto.contenidos(hoja, suya) {
                if let f = (tabla[c] as? [String: Any])?["stream"] as? [String: Any], let t = f["data"] as? String, let d = Data(base64Encoded: t) { dibujo += d + Data("\n".utf8) }
            }
            let m = matrices[k]
            let grupo = nuevo(["/Type": "/XObject", "/Subtype": "/Form", "/BBox": [0, 0, papeles[k].width, papeles[k].height],
                               "/Matrix": [m.a, m.b, m.c, m.d, m.tx, m.ty], "/Resources": pasar(suya.diccionario(hoja["/Resources"]) ?? [:])], dibujo)
            var recursos = QuitarTexto.heredado("/Resources", de: pagina, objetos: objetos) ?? [:]
            var grupos = objetos.diccionario(recursos["/XObject"]) ?? [:]
            var nombre = "/TextoEditado", n = 1
            while grupos[nombre] != nil { (nombre, n) = ("/TextoEditado\(n)", n + 1) }
            grupos[nombre] = grupo
            recursos["/XObject"] = grupos
            pagina["/Resources"] = recursos
            pagina["/Contents"] = [abrir] + QuitarTexto.contenidos(pagina, objetos).map { String($0.dropFirst(4)) } + [nuevo([:], Data("\nQ q \(nombre) Do Q\n".utf8))]
            cambios[paginas[i]] = ["value": pagina]
        }
        try JSONSerialization.data(withJSONObject: ["qpdf": [objetos.cabecera, cambios]], options: .withoutEscapingSlashes).write(to: json)
        let (codigo, salida) = try await motor.ejecutar(argumentos: [copia.path, "--update-from-json=\(json.path)", destino.path])
        guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: destino.path) else { throw ErrorLimpieza.qpdfFallo(Limpieza.ultimaLinea(salida)) }

        // Lo guardado tiene que verse como en la app.
        do {
            let mala = try await enSegundoPlano { () -> Int? in
                let esperado = try DocumentoConCapas(copia)
                Escritura.preparar(esperado, bloques: bloques, minima: 1)
                guard let base = PDFDocument(url: copia), let hecho = PDFDocument(url: destino), hecho.pageCount == esperado.numeroDePaginas else { return cuales[0] }
                return try cuales.first { i in
                    guard let a = esperado.pagina(i), let b = hecho.page(at: i), let c = base.page(at: i) else { return true }
                    return try !parecidas(Conversiones.renderizar(a, numero: i + 1, ppp: 72), Conversiones.renderizar(b, numero: i + 1, ppp: 72),
                                          sin: Conversiones.renderizar(c, numero: i + 1, ppp: 72))
                }
            }
            if let mala { throw ErrorEdicionTexto.noSeSepara(pagina: mala + 1) }
        } catch {
            try? FileManager.default.removeItem(at: destino)
            throw error
        }
    }

    /// Iguales salvo el borde de las letras: cada punto se parece a alguno de los
    /// que tiene al lado en la otra. Se perdona un poco según cuánto se ha
    /// escrito, que es lo que cambia respecto a la página `sin` los textos.
    private static func parecidas(_ a: CGImage, _ b: CGImage, sin c: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height, a.bytesPerRow == b.bytesPerRow, a.bytesPerRow == c.bytesPerRow, a.height == c.height,
              let da = a.dataProvider?.data as Data?, let db = b.dataProvider?.data as Data?, let dc = c.dataProvider?.data as Data? else { return false }
        return da.withUnsafeBytes { (x: UnsafeRawBufferPointer) in
            db.withUnsafeBytes { (y: UnsafeRawBufferPointer) in
                dc.withUnsafeBytes { (z: UnsafeRawBufferPointer) in
                    func lejos(_ u: UnsafeRawBufferPointer, _ i: Int, _ v: UnsafeRawBufferPointer, _ j: Int) -> Bool {
                        abs(Int(u[i]) - Int(v[j])) > 60 || abs(Int(u[i + 1]) - Int(v[j + 1])) > 60 || abs(Int(u[i + 2]) - Int(v[j + 2])) > 60
                    }
                    var raros = 0, escritos = 0
                    for f in 1..<max(a.height - 1, 1) { for c in 1..<max(a.width - 1, 1) {
                        let i = f * a.bytesPerRow + c * 4
                        if lejos(x, i, z, i) { escritos += 1 }
                        guard lejos(x, i, y, i) else { continue }
                        if !(-1...1).contains(where: { df in (-1...1).contains { !lejos(x, i, y, i + df * a.bytesPerRow + $0 * 4) } }) { raros += 1 }
                    } }
                    return raros <= 6 + escritos / 20
                }
            }
        }
    }
}
