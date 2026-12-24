import Foundation
import PDFKit

/// Compara una copia con su original y dice qué se ha perdido por el camino.
/// Ghostscript, por ejemplo, deja los formularios sin campos que rellenar.
enum Perdidas {
    /// Lo que se compara del original y de la copia.
    struct Ficha: Equatable {
        var paginas: Int
        var texto: String
        var campos = 0
        var enlaces = 0
        /// Notas, resaltados y demás. Sin contar las ventanitas de las notas.
        var notas = 0
        var marcadores: Bool
        var limitado: Bool
        var firmado: Bool

        init(_ url: URL) throws {
            let documento = try OperacionesPDF.abrir(url)
            paginas = documento.pageCount
            texto = documento.string ?? ""
            for i in 0..<documento.pageCount {
                for anotacion in documento.page(at: i)?.annotations ?? [] {
                    switch anotacion.type {
                    case "Widget": campos += 1
                    case "Link": enlaces += 1
                    case "Popup": break
                    default: notas += 1
                    }
                }
            }
            marcadores = (documento.outlineRoot?.numberOfChildren ?? 0) > 0
            limitado = documento.isEncrypted
            // El hueco firmado va siempre a la vista en el archivo, sin comprimir.
            firmado = (try? Data(contentsOf: url, options: .mappedIfSafe))?.range(of: Data("/ByteRange".utf8)) != nil
        }
    }

    /// Los avisos de una copia recién guardada. Se calcula fuera del hilo principal,
    /// y no falla: si no se puede comparar, eso mismo es el aviso.
    /// - Parameter texto: false si la herramienta ya avisa por su cuenta del texto perdido.
    @concurrent static func avisos(original: URL, copia: URL, texto: Bool = true) async -> [String] {
        guard let antes = try? Ficha(original), let despues = try? Ficha(copia) else {
            return ["no se ha podido comparar la copia con el original"]
        }
        return avisos(antes, despues, texto: texto ? antes.texto : "")
    }

    /// - Parameter texto: el que debería estar en la copia (con OCR hay más que en el original).
    static func avisos(_ antes: Ficha, _ despues: Ficha, texto: String, notas: Bool = true, marcadores: Bool = true) -> [String] {
        var avisos: [String] = []
        let faltan = TextoPDF.perdidos(original: texto, resultado: despues.texto)
        if faltan > 0 { avisos.append((faltan == 1 ? "falta 1" : "faltan \(faltan)") + " de \(TextoPDF.normalizado(texto).count) caracteres de texto") }
        if despues.campos < antes.campos { avisos.append("el formulario ya no se puede rellenar en la copia") }
        if despues.enlaces < antes.enlaces { avisos.append("se han perdido enlaces (\(despues.enlaces) de \(antes.enlaces))") }
        if notas, despues.notas < antes.notas { avisos.append("se han perdido notas o resaltados") }
        if marcadores, antes.marcadores, !despues.marcadores { avisos.append("se han perdido los marcadores") }
        if antes.firmado { avisos.append("la firma digital deja de valer en la copia") }
        if antes.limitado, !despues.limitado { avisos.append("la copia ya no lleva la contraseña de permisos") }
        return avisos
    }
}

extension [String] {
    /// ["comprimido", "sin datos ocultos"] → «Comprimido, sin datos ocultos».
    var comoFrase: String {
        let texto = joined(separator: ", ")
        return texto.prefix(1).uppercased() + texto.dropFirst()
    }
}
