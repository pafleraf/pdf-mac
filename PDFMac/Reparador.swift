import CoreGraphics
import Foundation
import PDFKit

/// Errores de la reparación, con el texto que ve el usuario.
enum ErrorReparar: LocalizedError, Equatable {
    case sinProgramas
    case noEsPDF(String)
    case protegido(String)
    case irrecuperable(String)

    var errorDescription: String? {
        switch self {
        case .sinProgramas:
            "Para reparar hace falta qpdf o Ghostscript. Instálalos con «brew install qpdf ghostscript»."
        case let .noEsPDF(nombre): "«\(nombre)» no es un PDF: no hay nada que reparar."
        case let .protegido(nombre):
            "«\(nombre)» está protegido con contraseña. Quítasela antes con «Proteger con contraseña»."
        case let .irrecuperable(nombre): "No se ha podido recuperar ninguna página de «\(nombre)»."
        }
    }
}

struct ResultadoReparacion: Sendable, Equatable {
    enum Metodo: Sendable, Equatable { case qpdf, ghostscript }

    var metodo: Metodo
    var paginas: Int
    /// Páginas sin nada dibujado: su contenido se perdió (o ya eran blancas).
    var enBlanco: Int
    /// qpdf no encontró nada raro: la copia es el mismo PDF reescrito.
    var sinDanos: Bool
    /// Páginas que el original abría con PDFKit, o `nil` si no se abría.
    var paginasAntes: Int?
}

/// Recupera lo que se pueda de un PDF dañado.
///
/// Primero qpdf, que rehace la tabla de objetos y conserva el documento tal
/// cual (marcadores, formularios, metadatos). Si falla o avisa de daños, se
/// prueba también Ghostscript, que lee el archivo como puede y lo vuelve a
/// escribir entero: recupera más (por ejemplo, un archivo cortado), pero puede
/// perder formularios y cambiar cómo van las fuentes. Gana el que recupere más
/// páginas; si empatan, qpdf.
enum Reparador {
    @discardableResult
    static func reparar(
        _ origen: URL, en destino: URL,
        qpdf: MotorQpdf? = MotorQpdf.localizar(),
        ghostscript: MotorGhostscript? = MotorGhostscript.localizar()
    ) async throws -> ResultadoReparacion {
        let nombre = origen.lastPathComponent
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        guard qpdf != nil || ghostscript != nil else { throw ErrorReparar.sinProgramas }
        guard parecePDF(origen) else { throw ErrorReparar.noEsPDF(nombre) }
        let antes = PDFDocument(url: origen)
        if antes?.isLocked == true { throw ErrorReparar.protegido(nombre) }
        let paginasAntes = antes.map(\.pageCount)

        let carpeta = destino.deletingLastPathComponent()
        let conQpdf = carpeta.appendingPathComponent(".\(UUID().uuidString)-qpdf.pdf")
        let conGS = carpeta.appendingPathComponent(".\(UUID().uuidString)-gs.pdf")
        defer {
            try? FileManager.default.removeItem(at: conQpdf)
            try? FileManager.default.removeItem(at: conGS)
        }

        var candidatos: [(metodo: ResultadoReparacion.Metodo, url: URL, paginas: Int, conContenido: Int)] = []
        var sinDanos = false
        if let qpdf {
            // 0: bien; 3: escrito con avisos (lo reparado); 2: no pudo.
            let (codigo, salida) = try await qpdf.ejecutar(argumentos: [origen.path, conQpdf.path])
            if salida.localizedCaseInsensitiveContains("invalid password") { throw ErrorReparar.protegido(nombre) }
            if codigo == 0 || codigo == 3, let (paginas, conContenido) = recuento(conQpdf) {
                candidatos.append((.qpdf, conQpdf, paginas, conContenido))
                sinDanos = codigo == 0 && !salida.contains("WARNING")
            }
        }
        if !sinDanos, let ghostscript {
            try Task.checkCancellation()
            do {
                _ = try await ghostscript.ejecutar([
                    "-q", "-dNOPAUSE", "-dBATCH", "-dSAFER", "-sDEVICE=pdfwrite",
                    "-dAutoRotatePages=/None", "-sOutputFile=\(conGS.path)", origen.path,
                ])
                // Con un código distinto de 0 Ghostscript puede dejar igualmente
                // un PDF (de una página en blanco): solo vale si terminó bien.
                if let (paginas, conContenido) = recuento(conGS) {
                    candidatos.append((.ghostscript, conGS, paginas, conContenido))
                }
            } catch is ErrorGhostscript {
            }
        }
        try Task.checkCancellation()
        // Cuenta antes lo que se ve que el número de páginas. `max` se queda
        // con el primero de los empatados: qpdf.
        guard let mejor = candidatos.max(by: { ($0.conContenido, $0.paginas) < ($1.conContenido, $1.paginas) }) else {
            throw ErrorReparar.irrecuperable(nombre)
        }
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: mejor.url)
            } else {
                try FileManager.default.moveItem(at: mejor.url, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return ResultadoReparacion(metodo: mejor.metodo, paginas: mejor.paginas, enBlanco: mejor.paginas - mejor.conContenido,
                                   sinDanos: mejor.metodo == .qpdf && sinDanos, paginasAntes: paginasAntes)
    }

    /// Lleva la cabecera «%PDF-» en el primer kilobyte (los lectores la
    /// buscan ahí, aunque no esté justo al principio).
    static func parecePDF(_ url: URL) -> Bool {
        guard let archivo = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? archivo.close() }
        let inicio = (try? archivo.read(upToCount: 1024)) ?? Data()
        return inicio.range(of: Data("%PDF-".utf8)) != nil
    }

    /// Páginas del resultado y cuántas tienen algo dibujado, o `nil` si no
    /// se abre o todas salen en blanco (Ghostscript convierte un PDF vacío en
    /// una página en blanco sin dar error).
    private static func recuento(_ url: URL) -> (paginas: Int, conContenido: Int)? {
        guard let documento = PDFDocument(url: url), !documento.isLocked, documento.pageCount > 0 else { return nil }
        let conContenido = (0..<documento.pageCount).filter { indice in
            guard let pagina = documento.page(at: indice) else { return false }
            return autoreleasepool { tieneContenido(pagina, numero: indice + 1) }
        }.count
        return conContenido > 0 ? (documento.pageCount, conContenido) : nil
    }

    /// Algún píxel no blanco al dibujar la página en pequeño.
    private static func tieneContenido(_ pagina: PDFPage, numero: Int) -> Bool {
        if let texto = pagina.string, !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let imagen = try? Conversiones.renderizar(pagina, numero: numero, ppp: 18),
              let espacio = CGColorSpace(name: CGColorSpace.sRGB),
              let contexto = CGContext(data: nil, width: imagen.width, height: imagen.height, bitsPerComponent: 8,
                                       bytesPerRow: imagen.width * 4, space: espacio,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let datos = contexto.data
        else { return false }
        contexto.draw(imagen, in: CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height))
        let bytes = datos.bindMemory(to: UInt8.self, capacity: imagen.width * imagen.height * 4)
        for i in stride(from: 0, to: imagen.width * imagen.height * 4, by: 4)
        where bytes[i] < 245 || bytes[i + 1] < 245 || bytes[i + 2] < 245 {
            return true
        }
        return false
    }
}
