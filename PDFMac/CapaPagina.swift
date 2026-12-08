import CoreGraphics
import Foundation
import ObjectiveC
import PDFKit

/// Documento cuyas páginas admiten una capa dibujada encima del contenido
/// (texto del OCR, marca de agua, números de página…).
///
/// Cómo: el documento crea sus páginas como `PaginaConCapa` (por su delegado)
/// y esa subclase dibuja la capa después del contenido. PDFKit usa ese dibujo
/// al guardar, de modo que el contenido original no se toca: las imágenes
/// salen con los mismos bytes y se conservan título, marcadores y enlaces.
///
/// No es `Sendable`: se crea, se usa y se guarda dentro de una misma función.
final class DocumentoConCapas {
    let documento: PDFDocument
    /// El delegado de `PDFDocument` es débil: aquí se retiene mientras viva el documento.
    private let delegado = DelegadoCapas()

    init(_ url: URL) throws(ErrorPDF) {
        // Comprueba que se abre y que no tiene contraseña.
        _ = try OperacionesPDF.abrir(url)
        // Se abre otra vez para poner el delegado antes de pedir ninguna página.
        guard let documento = PDFDocument(url: url) else { throw .noSeAbre(url.lastPathComponent) }
        documento.delegate = delegado
        self.documento = documento
    }

    var numeroDePaginas: Int { documento.pageCount }

    func pagina(_ indice: Int) -> PaginaConCapa? {
        documento.page(at: indice) as? PaginaConCapa
    }

    /// Guarda con la capa. PDFKit dibuja cada página en su propio espacio,
    /// sin aplicar el giro, así que las páginas tienen que saber que se está guardando.
    func guardar(en destino: URL) throws(ErrorPDF) {
        let paginas = (0..<documento.pageCount).compactMap(pagina)
        for pagina in paginas { pagina.capa.escribiendo = true }
        defer { for pagina in paginas { pagina.capa.escribiendo = false } }
        try OperacionesPDF.guardar(documento, en: destino)
    }
}

private final class DelegadoCapas: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { PaginaConCapa.self }
}

/// Estado de cada página. Va como objeto asociado porque PDFKit crea las
/// páginas con un inicializador propio que no ejecuta los de Swift: una
/// propiedad almacenada en la subclase quedaría sin inicializar.
final class CapaPagina: NSObject {
    /// Cada dibujo recibe un contexto en el espacio de pantalla de la caja de
    /// recorte: puntos, origen abajo a la izquierda, con el giro ya aplicado
    /// (lo que se ve derecho en pantalla, se dibuja derecho).
    var dibujos: [(CGContext) -> Void] = []
    /// De la pantalla de la caja de recorte al espacio de la página.
    var aPagina = CGAffineTransform.identity
    var escribiendo = false
}

private nonisolated(unsafe) var claveCapa: UInt8 = 0

final class PaginaConCapa: PDFPage {
    var capa: CapaPagina {
        if let capa = objc_getAssociatedObject(self, &claveCapa) as? CapaPagina { return capa }
        let nueva = CapaPagina()
        objc_setAssociatedObject(self, &claveCapa, nueva, .OBJC_ASSOCIATION_RETAIN)
        return nueva
    }

    /// Tamaño de la página tal como se ve (caja de recorte, con el giro).
    var tamanoVisible: CGSize {
        let caja = bounds(for: .cropBox)
        return rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
    }

    /// Añade un dibujo a la capa (ver `CapaPagina.dibujos`).
    func anadir(_ dibujo: @escaping (CGContext) -> Void) {
        // Se calcula ahora: mientras PDFKit guarda, la página dice no tener giro.
        capa.aPagina = transform(for: .cropBox).inverted()
        capa.dibujos.append(dibujo)
    }

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        super.draw(with: box, to: context)
        let capa = capa
        guard !capa.dibujos.isEmpty else { return }
        context.saveGState()
        if capa.escribiendo {
            // Al guardar, el contexto es el espacio de la página menos el origen de la caja.
            let caja = bounds(for: box)
            context.translateBy(x: -caja.minX, y: -caja.minY)
        } else {
            context.concatenate(transform(for: box))
        }
        context.concatenate(capa.aPagina)
        for dibujo in capa.dibujos {
            context.saveGState()
            dibujo(context)
            context.restoreGState()
        }
        context.restoreGState()
    }
}
