import CoreGraphics
import Foundation

/// Lo que se hace con los campos en la pantalla, sin tocar el PDF.
enum EdicionCampos {
    enum Alineacion: String, CaseIterable, Identifiable, Sendable {
        case izquierda, derecha, arriba, abajo, mismoTamano, repartirVertical, repartirHorizontal
        var id: Self { self }
        var nombre: String {
            switch self {
            case .izquierda: "Por la izquierda"
            case .derecha: "Por la derecha"
            case .arriba: "Por arriba"
            case .abajo: "Por abajo"
            case .mismoTamano: "Igualar tamaño"
            case .repartirVertical: "Repartir en vertical"
            case .repartirHorizontal: "Repartir en horizontal"
            }
        }
        /// Repartir necesita al menos uno entre los extremos.
        var minimo: Int { self == .repartirVertical || self == .repartirHorizontal ? 3 : 2 }
    }

    static let minimo: CGFloat = 6

    /// Alinea los elegidos. Para igualar el tamaño manda el primero, según se lee.
    static func alinear(_ campos: [CampoNuevo], _ ids: Set<UUID>, _ como: Alineacion) -> [CampoNuevo] {
        let elegidos = CreadorFormularios.enOrden(campos.filter { ids.contains($0.id) })
        guard elegidos.count >= como.minimo, let primero = elegidos.first, Set(elegidos.map(\.pagina)).count == 1 else { return campos }
        var marcos = Dictionary(uniqueKeysWithValues: elegidos.map { ($0.id, $0.marco) })
        switch como {
        case .izquierda: let x = elegidos.map(\.marco.minX).min()!; for c in elegidos { marcos[c.id]!.origin.x = x }
        case .derecha: let x = elegidos.map(\.marco.maxX).max()!; for c in elegidos { marcos[c.id]!.origin.x = x - c.marco.width }
        case .arriba: let y = elegidos.map(\.marco.minY).min()!; for c in elegidos { marcos[c.id]!.origin.y = y }
        case .abajo: let y = elegidos.map(\.marco.maxY).max()!; for c in elegidos { marcos[c.id]!.origin.y = y - c.marco.height }
        case .mismoTamano:
            // Una casilla no se estira hasta ser un texto.
            for c in elegidos where c.clase.esBoton == primero.clase.esBoton { marcos[c.id]!.size = primero.marco.size }
        case .repartirVertical, .repartirHorizontal:
            let vertical = como == .repartirVertical
            let lista = elegidos.sorted { vertical ? $0.marco.minY < $1.marco.minY : $0.marco.minX < $1.marco.minX }
            func inicio(_ c: CampoNuevo) -> CGFloat { vertical ? c.marco.minY : c.marco.minX }
            func largo(_ c: CampoNuevo) -> CGFloat { vertical ? c.marco.height : c.marco.width }
            let ultimo = lista.last!, libre = inicio(ultimo) - inicio(lista[0]) - lista.dropLast().map(largo).reduce(0, +)
            var sitio = inicio(lista[0])
            for c in lista {
                if vertical { marcos[c.id]!.origin.y = sitio } else { marcos[c.id]!.origin.x = sitio }
                sitio += largo(c) + libre / CGFloat(lista.count - 1)
            }
        }
        return campos.map { c in
            var c = c
            if let m = marcos[c.id] { c.marco = m }
            return c
        }
    }

    /// Copias de los elegidos, un poco desplazadas. Una opción suelta sigue en su
    /// grupo; si se copia el grupo entero, sale otro grupo.
    static func duplicar(_ campos: [CampoNuevo], _ ids: Set<UUID>, en visible: CGSize) -> [CampoNuevo] {
        var grupos: [UUID: (id: UUID, nombre: String)] = [:], nombres = Set(campos.map(\.nombre)), nuevos: [CampoNuevo] = []
        for c in campos where ids.contains(c.id) {
            var n = c
            n.id = UUID()
            n.referencia = nil
            n.escrito = false
            n.marco.origin = dentro(n.marco.offsetBy(dx: 12, dy: 12), en: visible).origin
            let grupo = campos.filter { $0.grupo == c.grupo }
            if c.clase == .opcion, grupo.count < 2 || !grupo.allSatisfy({ ids.contains($0.id) }) {
                n.opcion = libre(c.opcion, (campos + nuevos).filter { $0.grupo == c.grupo }.map(\.opcion))
            } else {
                if grupos[c.grupo] == nil {
                    let nombre = libre(c.nombre, Array(nombres))
                    nombres.insert(nombre)
                    grupos[c.grupo] = (UUID(), nombre)
                }
                n.grupo = grupos[c.grupo]!.id
                n.nombre = grupos[c.grupo]!.nombre
            }
            nuevos.append(n)
        }
        return nuevos
    }

    /// El mismo campo en las demás páginas: lo que se escriba en una sale en todas.
    static func repetir(_ campo: CampoNuevo, _ campos: [CampoNuevo], paginas: [CGSize]) -> [CampoNuevo] {
        guard campo.clase != .opcion else { return [] }
        let ya = Set(campos.filter { $0.grupo == campo.grupo }.map(\.pagina))
        return paginas.indices.filter { !ya.contains($0) }.map { i in
            var n = campo
            n.id = UUID()
            n.referencia = nil
            n.pagina = i
            n.marco = dentro(campo.marco, en: paginas[i])
            return n
        }
    }

    /// «Texto», «Texto 2», «Texto 3»…
    static func libre(_ nombre: String, _ usados: [String]) -> String {
        guard usados.contains(nombre) else { return nombre }
        let base = nombre.replacingOccurrences(of: #" \d+$"#, with: "", options: .regularExpression)
        var n = 2
        while usados.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    static func dentro(_ marco: CGRect, en visible: CGSize) -> CGRect {
        let an = min(marco.width, visible.width), al = min(marco.height, visible.height)
        return CGRect(x: min(max(marco.minX, 0), visible.width - an), y: min(max(marco.minY, 0), visible.height - al), width: an, height: al)
    }

    /// Mueve los elegidos a la vez, sin que ninguno se salga.
    static func mover(_ marcos: [UUID: CGRect], _ d: CGSize, en visible: CGSize) -> [UUID: CGRect] {
        guard let x0 = marcos.values.map(\.minX).min(), let x1 = marcos.values.map(\.maxX).max(),
              let y0 = marcos.values.map(\.minY).min(), let y1 = marcos.values.map(\.maxY).max() else { return marcos }
        let dx = max(min(d.width, visible.width - x1), -x0), dy = max(min(d.height, visible.height - y1), -y0)
        return marcos.mapValues { $0.offsetBy(dx: dx, dy: dy) }
    }

    /// Lo que conviene arreglar antes de dar el formulario por bueno.
    static func avisos(_ campos: [CampoNuevo], giradas: Set<Int> = []) -> [String] {
        var salida: [String] = []
        let grupos = Dictionary(grouping: campos, by: \.grupo).values.sorted { $0[0].nombre < $1[0].nombre }
        for g in grupos {
            let c = g[0]
            if c.clase == .lista, c.elementos.isEmpty { salida.append("La lista «\(c.nombre)» no tiene nada que elegir.") }
            if c.clase == .opcion, g.count == 1 { salida.append("El grupo «\(c.nombre)» solo tiene una opción.") }
            if c.clase == .opcion, Set(g.map(\.opcion)).count < g.count { salida.append("En el grupo «\(c.nombre)» hay dos opciones que se llaman igual.") }
        }
        if campos.contains(where: { !$0.clase.esBoton && giradas.contains($0.pagina) }) {
            salida.append("Hay textos en una página girada. En Vista Previa y en esta app se ven tumbados al escribir. En la copia que guarda «Rellenar formularios» quedan derechos.")
        }
        if grupos.contains(where: { $0.contains(where: \.escrito) }) {
            salida.append("Hay campos ya rellenados. Si cambias uno, en la copia saldrá vacío.")
        }
        return salida
    }
}
