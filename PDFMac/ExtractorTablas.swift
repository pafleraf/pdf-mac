import CoreGraphics
import Foundation

/// Errores de «Extraer tablas», con el texto que ve el usuario.
enum ErrorTablas: LocalizedError, Equatable {
    case sinTablas(String)
    case textoLargo(String)
    case noSeEscribe(String)
    case noCoincide(String)

    var errorDescription: String? {
        switch self {
        case let .sinTablas(nombre):
            "No se han encontrado tablas en «\(nombre)». Las que no tienen líneas de separación no siempre se reconocen."
        case let .textoLargo(celda): "La celda \(celda) tiene más texto del que admite Excel (32.767 caracteres)."
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        case let .noCoincide(celda): "Al comprobar el archivo guardado no coincide \(celda). No se ha guardado."
        }
    }
}

/// El trozo de una tabla que hay en una página.
struct PiezaTabla: Identifiable, Equatable, Sendable {
    let id: UUID
    /// Desde 0.
    var pagina: Int
    /// Normalizado (0…1) en la página ya derecha, con el origen abajo.
    var marco: CGRect
    /// Grados que hay que girar la página para verla derecha.
    var giro = 0
    var celdas: [[String]]
    var dudosas: Set<CeldaMD>
    /// El texto sale del reconocimiento y puede tener errores.
    var reconocida: Bool
    /// Es la continuación de la pieza anterior, que acaba en la página de antes.
    var sigue = false
    /// Su primera fila repite la cabecera de la anterior.
    var repiteCabecera = false
    /// Casillas que cubre una celda combinada, y cuál es esa celda.
    var cubiertas: [CeldaMD: CeldaMD] = [:]
    /// Las letras de cada celda con su estilo, si salen del texto del PDF.
    var letras: [[[CaracterMD]]] = []
    /// Lo que ocupa cada columna a lo ancho; vacío si no se sabe.
    var anchos: [CGFloat] = []

    init(id: UUID = UUID(), pagina: Int, marco: CGRect, celdas: [[String]], dudosas: Set<CeldaMD> = [], reconocida: Bool = false) {
        self.id = id
        self.pagina = pagina
        self.marco = marco
        self.celdas = celdas
        self.dudosas = dudosas
        self.reconocida = reconocida
    }
}

/// Una tabla entera, que puede venir de varias páginas. Las celdas siguen en
/// sus piezas, así que unir o separar no pierde lo que se haya corregido.
struct TablaExtraida: Identifiable, Equatable, Sendable {
    struct Fila: Equatable, Sendable {
        var pieza: Int
        var fila: Int
    }

    let id: UUID
    var piezas: [Int]
    var filas: [Fila]
}

enum ExtractorTablas {
    static func extraer(_ url: URL, progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) async throws -> [PiezaTabla] {
        let (paginas, _, giros) = try await ConversorMarkdown.leerPaginas(url, progreso: progreso)
        var salida = piezas(paginas)
        for i in salida.indices { salida[i].giro = giros[salida[i].pagina] }
        guard !salida.isEmpty else { throw ErrorTablas.sinTablas(url.lastPathComponent) }
        return salida
    }

    static func piezas(_ paginas: [[BloqueMD]]) -> [PiezaTabla] {
        // Los encabezados y pies que se repiten no cuentan como texto entre dos tablas.
        var sinRepetidos = paginas
        Escritor.quitarRepetidos(&sinRepetidos)
        var salida: [PiezaTabla] = []
        for (numero, bloques) in paginas.enumerated() {
            for b in bloques {
                guard let t = b.tabla, var pieza = limpia(t, pagina: numero, marco: b.marco, reconocida: b.reconocido) else { continue }
                if let anterior = salida.last, anterior.pagina == numero - 1,
                   !sinRepetidos[numero - 1].contains(where: { $0.tabla == nil && $0.marco.midY < anterior.marco.minY && $0.marco.midY > 0.08 }),
                   !sinRepetidos[numero].contains(where: { $0.marco != b.marco && $0.marco.midY > b.marco.maxY && $0.marco.midY < 0.92 }) {
                    (pieza.sigue, pieza.repiteCabecera) = continua(anterior, pieza)
                }
                salida.append(pieza)
            }
        }
        quitarColumnasVacias(&salida)
        return salida
    }

    /// Una columna solo sobra si está vacía en todas las páginas de la tabla: si
    /// se quitara página a página, las continuaciones no cuadrarían.
    private static func quitarColumnasVacias(_ piezas: inout [PiezaTabla]) {
        for t in tablas(piezas, unir: true) {
            let usadas = piezas[t.piezas[0]].celdas[0].indices.filter { c in
                t.piezas.contains { p in
                    piezas[p].celdas.contains { !$0[c].isEmpty } || piezas[p].dudosas.contains { $0.columna == c }
                }
            }
            for p in t.piezas {
                piezas[p].celdas = piezas[p].celdas.map { fila in usadas.map { fila[$0] } }
                piezas[p].letras = piezas[p].letras.map { fila in usadas.map { fila[$0] } }
                if !piezas[p].anchos.isEmpty { piezas[p].anchos = usadas.map { piezas[p].anchos[$0] } }
                piezas[p].cubiertas = trasladadas(piezas[p].cubiertas) { d in usadas.firstIndex(of: d.columna).map { CeldaMD(fila: d.fila, columna: $0) } }
                piezas[p].dudosas = Set(piezas[p].dudosas.compactMap { d in
                    usadas.firstIndex(of: d.columna).map { CeldaMD(fila: d.fila, columna: $0) }
                })
            }
        }
    }

    /// Las mismas combinaciones cuando se quitan filas o columnas.
    private static func trasladadas(_ cubiertas: [CeldaMD: CeldaMD], _ sitio: (CeldaMD) -> CeldaMD?) -> [CeldaMD: CeldaMD] {
        var salida: [CeldaMD: CeldaMD] = [:]
        for (tapada, principal) in cubiertas {
            if let a = sitio(tapada), let b = sitio(principal) { salida[a] = b }
        }
        return salida
    }

    /// Sin las filas vacías del todo.
    private static func limpia(_ t: TablaMD, pagina: Int, marco: CGRect, reconocida: Bool) -> PiezaTabla? {
        func llena(_ f: Int, _ c: Int) -> Bool { !t.celdas[f][c].isEmpty || t.dudosas.contains(CeldaMD(fila: f, columna: c)) }
        let columnas = (t.celdas.map(\.count).max() ?? 0)
        let filas = t.celdas.indices.filter { f in t.celdas[f].indices.contains { llena(f, $0) } }
        guard !filas.isEmpty else { return nil }
        var pieza = PiezaTabla(pagina: pagina, marco: marco, celdas: filas.map { f in (0..<columnas).map { t.celdas[f].indices.contains($0) ? t.celdas[f][$0] : "" } },
                               reconocida: reconocida)
        for d in t.dudosas {
            if let f = filas.firstIndex(of: d.fila) { pieza.dudosas.insert(CeldaMD(fila: f, columna: d.columna)) }
        }
        pieza.cubiertas = trasladadas(t.cubiertas) { d in filas.firstIndex(of: d.fila).map { CeldaMD(fila: $0, columna: d.columna) } }
        if t.letras.count == t.celdas.count, t.letras.allSatisfy({ $0.count == columnas }) { pieza.letras = filas.map { t.letras[$0] } }
        if t.cortesX.count == columnas - 1 {
            let bordes = [marco.minX] + t.cortesX + [marco.maxX]
            pieza.anchos = zip(bordes.dropFirst(), bordes).map { max(0.005, $0 - $1) }
        }
        return pieza
    }

    /// Si `b`, la primera de su página, sigue a `a`, y si repite su cabecera.
    static func continua(_ a: PiezaTabla, _ b: PiezaTabla) -> (sigue: Bool, repite: Bool) {
        guard a.celdas[0].count == b.celdas[0].count, a.marco.minY < 0.25,
              abs(a.marco.minX - b.marco.minX) < 0.03, abs(a.marco.maxX - b.marco.maxX) < 0.03 else { return (false, false) }
        if parecidas(a.celdas[0], b.celdas[0]) { return (true, true) }
        // Otra cabecera, encima de columnas que en la anterior llevan números: es otra tabla.
        let deA = ConversorValores.convertir(a.celdas)
        if deA.cabecera, ConversorValores.convertir(b.celdas).cabecera {
            for c in a.celdas[0].indices where !b.celdas[0][c].isEmpty {
                let valores = deA.valores.dropFirst().map { $0[c] }.filter { $0 != .vacio }
                if !valores.isEmpty, valores.count(where: \.esTexto) * 2 < valores.count { return (false, false) }
            }
        }
        return (true, false)
    }

    /// Iguales salvo mayúsculas, signos y algún error de lectura («N.º» y «N.°»).
    static func parecidas(_ a: [String], _ b: [String]) -> Bool {
        func llano(_ fila: [String]) -> [Character] {
            Array(fila.joined(separator: " ").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        }
        let x = llano(a), y = llano(b)
        guard !x.isEmpty, x.contains(where: \.isLetter) else { return false }
        return x.difference(from: y).count * 10 <= x.count + y.count
    }

    /// Las tablas, con las partidas en varias páginas unidas si `unir`.
    static func tablas(_ piezas: [PiezaTabla], unir: Bool) -> [TablaExtraida] {
        var salida: [TablaExtraida] = []
        for (n, p) in piezas.enumerated() {
            let junta = unir && p.sigue && !salida.isEmpty
            let filas = p.celdas.indices.dropFirst(junta && p.repiteCabecera ? 1 : 0).map { TablaExtraida.Fila(pieza: n, fila: $0) }
            if junta {
                salida[salida.count - 1].piezas.append(n)
                salida[salida.count - 1].filas += filas
            } else {
                salida.append(TablaExtraida(id: p.id, piezas: [n], filas: filas))
            }
        }
        return salida
    }
}

// MARK: - Números y fechas

/// Lo que se guarda en una casilla de Excel.
enum ValorCelda: Equatable, Sendable {
    case vacio
    case texto(String)
    case numero(Decimal, FormatoNumero)
    /// Días desde el 30-12-1899, como los cuenta Excel.
    case fecha(Int)

    var esTexto: Bool { if case .texto = self { true } else { false } }
}

/// Cómo se ve el número, para que en Excel quede como en el PDF.
struct FormatoNumero: Hashable, Sendable {
    var decimales = 0
    var miles = false
    var antes = ""
    var despues = ""

    var esPorcentaje: Bool { despues.hasSuffix("%") }

    var codigo: String {
        let base = (miles ? "#,##0" : "0") + (decimales > 0 ? "." + String(repeating: "0", count: decimales) : "")
        if esPorcentaje { return base + (despues.hasPrefix(" ") ? "\\ %" : "%") }
        func literal(_ s: String) -> String { s.isEmpty ? "" : "\"\(s)\"" }
        return literal(antes) + base + literal(despues)
    }
}

/// Decide qué celdas son números o fechas. Lo que se estropearía al convertirlo
/// (códigos con ceros delante, teléfonos, números muy largos) se queda como texto.
enum ConversorValores {
    enum Decimales: String, CaseIterable, Identifiable, Sendable {
        case automatico = "Automático"
        case coma = "1.234,56"
        case punto = "1,234.56"
        var id: Self { self }
    }

    struct Resultado: Equatable, Sendable {
        var valores: [[ValorCelda]]
        /// La primera fila son los títulos de las columnas.
        var cabecera: Bool
        /// Cifras como «1.234», que podrían ser mil doscientos o uno con decimales,
        /// en columnas donde nada lo aclara.
        var ambiguas = 0
        /// Fechas como «03/04/2026», sin nada que diga si va antes el día o el mes.
        var fechasDudosas = 0
    }

    /// Lo que se puede leer en una celda sin mirar las demás.
    struct Leida {
        var cifra: Cifra?
        var separador: Character?
        var ambigua = false
        /// Su valor según el separador decimal.
        var numeros: [Character: ValorCelda] = [:]
        var esFecha = false
        var orden: Orden?
        /// Los días según el orden, si es una fecha que existe.
        var dias: [Orden: Int] = [:]

        init(_ texto: String) {
            guard texto.contains(where: \.isNumber) else { return }
            cifra = Cifra(texto)
            if let cifra {
                separador = cifra.separadorSeguro
                ambigua = cifra.ambigua
                for s: Character in [",", "."] { numeros[s] = cifra.valor(decimal: s) }
            } else if let partes = partesFecha(texto) {
                esFecha = true
                orden = ordenSeguro(partes)
                for o in orden.map({ [$0] }) ?? [.diaMes, .mesDia] { dias[o] = ConversorValores.dias(partes, orden: o) }
            }
        }
    }

    /// Recuerda lo leído. Al corregir una celda se convierte otra vez la tabla
    /// entera, y con cientos de filas releerla a cada letra se notaba al escribir.
    final class Memoria {
        private var leidas: [String: Leida] = [:]

        func leer(_ texto: String) -> Leida {
            if let l = leidas[texto] { return l }
            let l = Leida(texto)
            leidas[texto] = l
            return l
        }
    }

    static func convertir(_ filas: [[String]], decimales: Decimales = .automatico, activo: Bool = true, memoria: Memoria = Memoria()) -> Resultado {
        let limpias = filas.map { $0.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        let columnas = limpias.map(\.count).max() ?? 0
        let cabecera = tieneCabecera(limpias, memoria)
        guard activo else {
            return Resultado(valores: limpias.map { $0.map { $0.isEmpty ? .vacio : .texto($0) } }, cabecera: cabecera)
        }
        let leidas = limpias.map { $0.map(memoria.leer) }
        func columna(_ c: Int) -> [String] { limpias.compactMap { $0.indices.contains(c) ? $0[c] : nil } }
        let pruebasNumeros = (0..<columnas).map { c in Set(leidas.compactMap { $0.indices.contains(c) ? $0[c].separador : nil }) }
        let pruebasFechas = (0..<columnas).map { c in Set(leidas.compactMap { $0.indices.contains(c) ? $0[c].orden : nil }) }
        let deTabla = pruebasNumeros.reduce(into: Set()) { $0.formUnion($1) }
        let fechasTabla = pruebasFechas.reduce(into: Set()) { $0.formUnion($1) }

        var r = Resultado(valores: limpias.map { $0.map { $0.isEmpty ? .vacio : .texto($0) } }, cabecera: cabecera)
        for c in 0..<columnas {
            // Un solo código con ceros delante basta para tratar así toda la columna.
            let codigos = columna(c).contains { $0.count > 1 && $0.first == "0" && $0.allSatisfy(\.isNumber) }
            for f in limpias.indices.dropFirst(r.cabecera ? 1 : 0) where limpias[f].indices.contains(c) {
                let texto = limpias[f][c], leida = leidas[f][c]
                if leida.cifra != nil {
                    if codigos, texto.allSatisfy(\.isNumber) { continue }
                    var separador: Character?
                    switch decimales {
                    case .coma: separador = ","
                    case .punto: separador = "."
                    case .automatico:
                        separador = leida.separador
                        if separador == nil, leida.ambigua {
                            if pruebasNumeros[c].count == 1 { separador = pruebasNumeros[c].first }
                            else if pruebasNumeros[c].isEmpty {
                                separador = deTabla.count == 1 ? deTabla.first : ","
                                r.ambiguas += 1
                            } else { continue }
                        }
                    }
                    if let valor = leida.numeros[separador ?? ","] { r.valores[f][c] = valor }
                } else if leida.esFecha {
                    let orden = leida.orden ?? (pruebasFechas[c].count == 1 ? pruebasFechas[c].first
                        : pruebasFechas[c].isEmpty && fechasTabla.count == 1 ? fechasTabla.first : nil)
                    if let orden, let dias = leida.dias[orden] { r.valores[f][c] = .fecha(dias) } else { r.fechasDudosas += 1 }
                }
            }
        }
        return r
    }

    /// La primera fila son títulos si ninguna de sus celdas es un número o una
    /// fecha. Los años sueltos («2025», «2026») sí pueden ser títulos.
    private static func tieneCabecera(_ filas: [[String]], _ memoria: Memoria) -> Bool {
        guard filas.count > 1, let primera = filas.first, primera.contains(where: { $0.contains(where: \.isLetter) }) else { return false }
        return primera.allSatisfy { t in
            if t.count == 4, let n = Int(t), (1900...2100).contains(n) { return true }
            let leida = memoria.leer(t)
            return leida.cifra == nil && !leida.esFecha
        }
    }

    // MARK: Fechas

    enum Orden: Hashable { case diaMes, mesDia, ano }

    private static func partesFecha(_ t: String) -> [Int]? {
        guard t.wholeMatch(of: /\d{1,2}([\/.\-])\d{1,2}\1\d{4}/) != nil || t.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return nil }
        return t.split { !$0.isNumber }.compactMap { Int($0) }
    }

    /// `nil` si no se sabe qué va antes.
    private static func ordenSeguro(_ p: [Int]) -> Orden? {
        if p[0] > 999 { return .ano }
        if p[0] > 12, p[1] <= 12 { return .diaMes }
        if p[1] > 12, p[0] <= 12 { return .mesDia }
        // El mismo día y mes se lee igual de las dos formas.
        return nil
    }

    static func dias(_ p: [Int], orden: Orden) -> Int? {
        let (a, m, d) = switch orden {
        case .diaMes: (p[2], p[1], p[0])
        case .mesDia: (p[2], p[0], p[1])
        case .ano: (p[0], p[1], p[2])
        }
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = TimeZone(identifier: "UTC")!
        let partes = DateComponents(year: a, month: m, day: d)
        guard let fecha = calendario.date(from: partes), calendario.dateComponents([.year, .month, .day], from: fecha) == partes,
              let cero = calendario.date(from: DateComponents(year: 1899, month: 12, day: 30)),
              let n = calendario.dateComponents([.day], from: cero, to: fecha).day else { return nil }
        // Excel cree que 1900 fue bisiesto: antes de marzo de 1900 no coincide.
        return n > 60 ? n : nil
    }

    static func fecha(_ dias: Int) -> String {
        let f = Date(timeIntervalSince1970: Double(dias - 25569) * 86400)
        return f.formatted(Date.VerbatimFormatStyle(format: "\(day: .twoDigits)/\(month: .twoDigits)/\(year: .defaultDigits)",
                                                    timeZone: TimeZone(identifier: "UTC")!, calendar: Calendar(identifier: .gregorian)))
    }

    /// Como se verá en un Excel en español.
    static func visible(_ v: ValorCelda) -> String {
        switch v {
        case .vacio: return ""
        case let .texto(t): return t
        case let .fecha(d): return fecha(d)
        case let .numero(n, f):
            let valor = f.esPorcentaje ? n * 100 : n
            let cifras = valor.formatted(.number.locale(Locale(identifier: "es_ES")).grouping(.never).precision(.fractionLength(f.decimales)))
            guard f.miles else { return f.antes + cifras + f.despues }
            let signo = cifras.hasPrefix("-") ? "-" : ""
            let partes = cifras.dropFirst(signo.count).split(separator: ",")
            var entera = ""
            for (i, c) in partes[0].enumerated() {
                if i > 0, (partes[0].count - i) % 3 == 0 { entera.append(".") }
                entera.append(c)
            }
            return signo + f.antes + entera + (partes.count > 1 ? "," + partes[1] : "") + f.despues
        }
    }
}

/// Un texto con forma de número: signo, cifras con sus separadores y, si los
/// lleva, el símbolo de moneda o el tanto por ciento.
struct Cifra {
    private let negativo: Bool
    private let cuerpo: String
    private let antes: String
    private let despues: String

    init?(_ texto: String) {
        let t = texto.replacing(/[\u{00A0}\u{202F}\u{2009}]/, with: " ")
        guard let m = t.wholeMatch(of: /([-−]?)([€$£]?) ?([-−]?)(\d[\d., ]*?)( ?(?:%|€|\$|£|EUR|USD))?/) else { return nil }
        guard m.1.isEmpty || m.3.isEmpty, m.2.isEmpty || m.5 == nil else { return nil }
        negativo = !m.1.isEmpty || !m.3.isEmpty
        antes = String(m.2)
        cuerpo = String(m.4)
        despues = m.5.map(String.init) ?? ""
        let cifras = cuerpo.filter(\.isNumber)
        // Teléfonos y códigos largos: como números perderían cifras o el formato.
        if antes.isEmpty, despues.isEmpty {
            if cifras.count == 9, "6789".contains(cifras.first!), !cuerpo.contains(where: { $0 == "." || $0 == "," }) { return nil }
            if cuerpo.count > 11, cuerpo == cifras { return nil }
        }
        guard cifras.count <= 15, leer(decimal: ",") != nil || leer(decimal: ".") != nil else { return nil }
    }

    /// El separador decimal, si solo se puede leer de una manera.
    var separadorSeguro: Character? {
        guard cuerpo.contains(where: { $0 == "." || $0 == "," }) else { return nil }
        switch (leer(decimal: ","), leer(decimal: ".")) {
        case (.some, nil): return ","
        case (nil, .some): return "."
        default: return nil
        }
    }

    /// «1.234» o «1,234».
    var ambigua: Bool { separadorSeguro == nil && cuerpo.contains { $0 == "." || $0 == "," } }

    func valor(decimal: Character) -> ValorCelda? {
        guard let l = leer(decimal: decimal) ?? leer(decimal: decimal == "," ? "." : ",") else { return nil }
        var n = l.valor
        if despues.hasSuffix("%") { n /= 100 }
        if negativo { n.negate() }
        return .numero(n, FormatoNumero(decimales: l.decimales, miles: l.miles, antes: antes, despues: despues))
    }

    private func leer(decimal: Character) -> (valor: Decimal, decimales: Int, miles: Bool)? {
        let miles: Character = decimal == "," ? "." : ","
        let partes = cuerpo.split(separator: decimal, omittingEmptySubsequences: false)
        guard partes.count <= 2, partes.count == 1 || (!partes[1].isEmpty && partes[1].allSatisfy(\.isNumber)) else { return nil }
        var entera = String(partes[0]), agrupada = false
        for separador in [miles, " "] where entera.contains(separador) {
            let grupos = entera.split(separator: separador, omittingEmptySubsequences: false)
            guard (1...3).contains(grupos[0].count), grupos[0].first != "0", grupos.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            entera = grupos.joined()
            agrupada = true
        }
        // «007» o «00,5» no son números.
        guard !entera.isEmpty, entera.allSatisfy(\.isNumber), entera.count == 1 || entera.first != "0" else { return nil }
        let decimales = partes.count > 1 ? String(partes[1]) : ""
        guard let valor = Decimal(string: entera + (decimales.isEmpty ? "" : "." + decimales), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return (valor, decimales.count, agrupada)
    }
}
