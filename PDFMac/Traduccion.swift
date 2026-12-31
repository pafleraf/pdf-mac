import Foundation
import NaturalLanguage

/// Errores de «Traducir PDF», con el texto que ve el usuario.
enum ErrorTraduccion: LocalizedError, Equatable {
    case sinQpdf
    /// Con el motivo, si es el mismo en todas las páginas.
    case nadaQueTraducir(String, MotivoIntacta?)
    case mismoIdioma
    case sinIdioma(String)
    case faltaDescargar
    case fallo(String)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Para traducir hace falta qpdf. Instálalo con Homebrew: brew install qpdf"
        case let .nadaQueTraducir(nombre, motivo):
            switch motivo {
            case .escaneada: "«\(nombre)» es un escaneo con texto reconocido: de momento solo se traducen los PDF con texto propio."
            case .tumbada: "El texto de «\(nombre)» va tumbado. Ponlo derecho con «Rotar páginas» y vuelve a probar."
            case .ilegible: "«\(nombre)» no dice qué letras son las que dibuja, así que no se pueden traducir."
            default: "«\(nombre)» no tiene texto que se pueda traducir en esas páginas. Si es un escaneo, de momento no se puede."
            }
        case .mismoIdioma: "El idioma de origen y el de destino son el mismo."
        case let .sinIdioma(par): "El traductor de Apple no puede pasar de \(par)."
        case .faltaDescargar: "Faltan por descargar los idiomas para este modo de traducción."
        case let .fallo(motivo): "No se ha podido traducir: \(motivo)"
        }
    }
}

enum Traduccion {
    /// Quita el texto de las páginas pedidas en una copia dentro de `carpeta` y
    /// lo devuelve por bloques. El original no se toca.
    static func preparar(_ origen: URL, paginas: [Int], en carpeta: URL, motor: MotorQpdf? = MotorQpdf.localizar(),
                         progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) async throws -> DocumentoEnBloques {
        guard let motor else { throw ErrorTraduccion.sinQpdf }
        let d = try await LecturaBloques.leer(origen, paginas: paginas, en: carpeta, motor: motor, progreso: progreso)
        guard d.bloques.contains(where: \.traducible) else {
            try? FileManager.default.removeItem(at: d.sinTexto)
            let motivos = Set(d.intactas.values)
            throw ErrorTraduccion.nadaQueTraducir(origen.lastPathComponent, d.intactas.count == paginas.count && motivos.count == 1 ? motivos.first : nil)
        }
        return d
    }

    /// El idioma del texto, si se reconoce.
    static func idioma(deTexto texto: String) -> Locale.Language? {
        let r = NLLanguageRecognizer()
        r.processString(texto)
        return r.dominantLanguage.map { Locale.Language(identifier: $0.rawValue) }
    }
}
