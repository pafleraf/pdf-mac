import Foundation
import Testing
@testable import PDF_Mac

@Suite struct PruebasCategorias {
    @Test func todosMuestraLasDieciseisEnSuOrden() {
        #expect(Herramienta.lista(nil) == Herramienta.allCases)
        #expect(Herramienta.lista(nil).count == 16)
    }

    @Test func cadaCategoriaTieneLasSuyas() {
        #expect(Herramienta.lista(.ordenar) == [.unir, .dividir, .rotar, .organizar])
        #expect(Herramienta.lista(.optimizar) == [.comprimir, .ocr])
        #expect(Herramienta.lista(.convertir) == [.pdfAImagen, .imagenAPDF, .officeAPDF, .pdfAMarkdown, .pdfA])
        #expect(Herramienta.lista(.seguridad) == [.proteger, .firmar, .censurar])
        #expect(Categoria.allCases.map(\.nombre) == ["Ordenar PDF", "Optimizar PDF", "Convertir PDF", "Seguridad PDF"])
    }

    @Test func lasSinCategoriaSoloEstanEnTodos() {
        let sinCategoria = Herramienta.allCases.filter { $0.categoria == nil }
        #expect(sinCategoria == [.marcaDeAgua, .numerar])
        for herramienta in sinCategoria {
            #expect(Categoria.allCases.allSatisfy { !Herramienta.lista($0).contains(herramienta) })
        }
    }

    /// Lo que se ve abajo a la derecha sale de la configuración de la app.
    @Test func laVersionEsLaDeLaConfiguracion() throws {
        let configurada = try #require(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        #expect(InfoApp.version == configurada)
        #expect(configurada.split(separator: ".").count == 3)
        #expect(configurada.split(separator: ".").allSatisfy { Int($0) != nil })
        #expect(InfoApp.textoVersion == "Versión \(configurada) · en desarrollo")
    }
}
