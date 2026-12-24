import Foundation
import Testing
@testable import PDF_Mac

@Suite struct PruebasCategorias {
    @Test func todosMuestraLasVeintiochoEnSuOrden() {
        #expect(Herramienta.lista(nil) == Herramienta.allCases)
        #expect(Herramienta.lista(nil).count == 29)
    }

    @Test func cadaCategoriaTieneLasSuyas() {
        #expect(Herramienta.lista(.ordenar) == [.unir, .dividir, .rotar, .organizar, .hojas])
        #expect(Herramienta.lista(.optimizar) == [.comprimir, .reparar, .ocr])
        #expect(Herramienta.lista(.convertir) == [.pdfAImagen, .extraerImagenes, .imagenAPDF, .officeAPDF, .htmlAPDF, .pdfAMarkdown, .tablas, .pdfAWord, .pdfA])
        #expect(Herramienta.lista(.seguridad) == [.proteger, .firmar, .censurar, .limpiar])
        #expect(Herramienta.lista(.editar) == [.marcaDeAgua, .numerar, .recortar, .tamano, .marcadores, .rellenar, .anadirTexto])
        #expect(Herramienta.lista(.revisar) == [.comparar])
        #expect(Categoria.allCases.map(\.nombre) == ["Ordenar PDF", "Optimizar PDF", "Convertir PDF", "Seguridad PDF", "Editar PDF", "Revisar PDF"])
    }

    @Test func cadaHerramientaEstaEnSuCategoriaYSoloEnEsa() {
        for herramienta in Herramienta.allCases {
            let dondeSale = Categoria.allCases.filter { Herramienta.lista($0).contains(herramienta) }
            #expect(dondeSale == [herramienta.categoria])
        }
        #expect(Categoria.allCases.allSatisfy { !Herramienta.lista($0).isEmpty })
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
