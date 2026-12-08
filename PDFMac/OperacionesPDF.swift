import Foundation
import PDFKit

/// Errores que se le muestran tal cual al usuario.
enum ErrorPDF: LocalizedError, Equatable {
    case noSeAbre(String)
    case protegido(String)
    case sinPaginas
    case paginaFueraDeRango(Int, total: Int)
    case giroNoValido(Int)
    case noSeEscribe(String)
    case verificacionFallida(esperadas: Int, obtenidas: Int)
    case destinoEsOrigen

    var errorDescription: String? {
        switch self {
        case let .noSeAbre(nombre): "No se puede abrir «\(nombre)». Puede que esté dañado o que no sea un PDF."
        case let .protegido(nombre): "«\(nombre)» está protegido con contraseña. Quítasela antes con «Proteger con contraseña»."
        case .sinPaginas: "El resultado no tendría ninguna página."
        case let .paginaFueraDeRango(pagina, total): "La página \(pagina) no existe: el documento tiene \(total)."
        case let .giroNoValido(grados): "Solo se puede girar en múltiplos de 90° (se pidió \(grados)°)."
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        case let .verificacionFallida(esperadas, obtenidas):
            "El archivo guardado no es correcto: debería tener \(esperadas) páginas y tiene \(obtenidas). No se ha guardado."
        case .destinoEsOrigen: "Elige otro nombre: no se sobrescribe el PDF original."
        }
    }
}

/// Operaciones con PDFKit. Reciben y devuelven URL y tipos de valor, de modo que
/// los `PDFDocument` (que no son `Sendable`) nunca salen de cada función y todo
/// puede ejecutarse fuera del hilo principal.
enum OperacionesPDF {

    // MARK: Lectura

    static func abrir(_ url: URL) throws(ErrorPDF) -> PDFDocument {
        guard let documento = PDFDocument(url: url) else {
            throw .noSeAbre(url.lastPathComponent)
        }
        if documento.isLocked {
            throw .protegido(url.lastPathComponent)
        }
        guard documento.pageCount > 0 else { throw .noSeAbre(url.lastPathComponent) }
        return documento
    }

    static func numeroDePaginas(_ url: URL) throws(ErrorPDF) -> Int {
        try abrir(url).pageCount
    }

    // MARK: Unir

    /// Junta los PDF en el orden dado. El título del resultado es el nombre del archivo.
    @discardableResult
    static func unir(_ origenes: [URL], en destino: URL) throws(ErrorPDF) -> Int {
        guard !origenes.isEmpty else { throw .sinPaginas }
        try comprobarDestino(destino, origenes: origenes)
        let resultado = PDFDocument()
        for url in origenes {
            let documento = try abrir(url)
            for indice in 0..<documento.pageCount {
                guard let pagina = documento.page(at: indice)?.copy() as? PDFPage else { continue }
                resultado.insert(pagina, at: resultado.pageCount)
            }
        }
        resultado.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: destino.deletingPathExtension().lastPathComponent,
        ]
        try guardar(resultado, en: destino)
        return resultado.pageCount
    }

    // MARK: Dividir

    /// Crea un archivo por cada grupo de páginas (números de página desde 1).
    /// Los nombres son `<base>-<n>.pdf` dentro de `carpeta`, sin pisar archivos existentes.
    static func dividir(_ origen: URL, grupos: [[Int]], carpeta: URL, nombreBase: String) throws(ErrorPDF) -> [URL] {
        let documento = try abrir(origen)
        let total = documento.pageCount
        guard !grupos.isEmpty, grupos.allSatisfy({ !$0.isEmpty }) else { throw .sinPaginas }
        for pagina in grupos.joined() where !(1...total).contains(pagina) {
            throw .paginaFueraDeRango(pagina, total: total)
        }
        let titulo = documento.documentAttributes?[PDFDocumentAttribute.titleAttribute]
        var creados: [URL] = []
        for (numero, grupo) in grupos.enumerated() {
            let parte = PDFDocument()
            for pagina in grupo {
                guard let copia = documento.page(at: pagina - 1)?.copy() as? PDFPage else { continue }
                parte.insert(copia, at: parte.pageCount)
            }
            if let titulo { parte.documentAttributes = [PDFDocumentAttribute.titleAttribute: titulo] }
            let destino = nombreLibre(en: carpeta, base: "\(nombreBase)-\(numero + 1)")
            do {
                try guardar(parte, en: destino)
            } catch {
                // Si falla a mitad, no se dejan archivos sueltos.
                for url in creados { try? FileManager.default.removeItem(at: url) }
                throw error
            }
            creados.append(destino)
        }
        return creados
    }

    // MARK: Rotar y organizar

    /// Una página del resultado: qué página del original (desde 1) y cuánto girarla.
    struct PaginaPlan: Hashable, Sendable {
        var original: Int
        var giro: Int = 0
    }

    /// Reescribe el documento según el plan: sirve para reordenar, borrar
    /// (omitiendo páginas) y girar. Se trabaja sobre el propio documento abierto
    /// para conservar título, marcadores y formularios.
    @discardableResult
    static func aplicar(_ plan: [PaginaPlan], a origen: URL, en destino: URL) throws(ErrorPDF) -> Int {
        guard !plan.isEmpty else { throw .sinPaginas }
        try comprobarDestino(destino, origenes: [origen])
        let documento = try abrir(origen)
        let total = documento.pageCount
        var paginas: [PDFPage] = []
        for paso in plan {
            guard (1...total).contains(paso.original) else { throw .paginaFueraDeRango(paso.original, total: total) }
            guard paso.giro % 90 == 0 else { throw .giroNoValido(paso.giro) }
            guard let pagina = documento.page(at: paso.original - 1) else { continue }
            // Una página repetida en el plan necesita su propia copia.
            let usada = paginas.contains { $0 === pagina }
            let final = usada ? (pagina.copy() as? PDFPage ?? pagina) : pagina
            final.rotation = normalizarGiro(final.rotation + paso.giro)
            paginas.append(final)
        }
        // No se vacía el documento: quitar una página borra los marcadores que
        // apuntan a ella. Solo se quitan las eliminadas y el resto se intercambia.
        for indice in stride(from: documento.pageCount - 1, through: 0, by: -1) {
            if let pagina = documento.page(at: indice), !paginas.contains(where: { $0 === pagina }) {
                documento.removePage(at: indice)
            }
        }
        // Primero se ordenan las páginas que ya están en el documento.
        // `exchangePage` falla con páginas recién insertadas, por eso las copias van después.
        let presentes = paginas.filter { documento.index(for: $0) != NSNotFound }
        for (destino, pagina) in presentes.enumerated() {
            let actual = documento.index(for: pagina)
            if actual != destino { documento.exchangePage(at: actual, withPageAt: destino) }
        }
        // Luego cada copia entra directamente en su posición final.
        for (destino, pagina) in paginas.enumerated() where documento.index(for: pagina) == NSNotFound {
            documento.insert(pagina, at: destino)
        }
        try guardar(documento, en: destino)
        return documento.pageCount
    }

    static func normalizarGiro(_ grados: Int) -> Int {
        ((grados % 360) + 360) % 360
    }

    // MARK: Escritura segura

    /// Escribe en un temporal junto al destino, lo vuelve a abrir, comprueba el
    /// número de páginas y solo entonces lo coloca en su sitio.
    static func guardar(_ documento: PDFDocument, en destino: URL) throws(ErrorPDF) {
        let esperadas = documento.pageCount
        guard esperadas > 0 else { throw .sinPaginas }
        let carpeta = destino.deletingLastPathComponent()
        let temporal = carpeta.appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }
        guard documento.write(to: temporal) else { throw .noSeEscribe(destino.lastPathComponent) }
        let obtenidas = PDFDocument(url: temporal)?.pageCount ?? 0
        guard obtenidas == esperadas else { throw .verificacionFallida(esperadas: esperadas, obtenidas: obtenidas) }
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw .noSeEscribe(destino.lastPathComponent)
        }
    }

    static func comprobarDestino(_ destino: URL, origenes: [URL]) throws(ErrorPDF) {
        let destino = destino.standardizedFileURL.resolvingSymlinksInPath()
        if origenes.contains(where: { $0.standardizedFileURL.resolvingSymlinksInPath() == destino }) {
            throw .destinoEsOrigen
        }
    }

    /// `base.pdf`, y si existe `base (2).pdf`, `base (3).pdf`…
    static func nombreLibre(en carpeta: URL, base: String) -> URL {
        var candidato = carpeta.appendingPathComponent("\(base).pdf")
        var n = 2
        while FileManager.default.fileExists(atPath: candidato.path) {
            candidato = carpeta.appendingPathComponent("\(base) (\(n)).pdf")
            n += 1
        }
        return candidato
    }
}
