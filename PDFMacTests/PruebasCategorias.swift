import AppKit
import Foundation
import Testing
@testable import PDF_Mac

@Suite struct PruebasCategorias {
    @Test func todosMuestraLasTreintaYCuatroEnSuOrden() {
        #expect(Herramienta.lista(nil) == Herramienta.allCases)
        #expect(Herramienta.lista(nil).count == 37)
    }

    @Test func cadaCategoriaTieneLasSuyas() {
        #expect(Herramienta.lista(.ordenar) == [.unir, .dividir, .rotar, .organizar, .insertar, .hojas])
        #expect(Herramienta.lista(.optimizar) == [.comprimir, .reparar, .mejorarEscaneos, .ocr, .lotes])
        #expect(Herramienta.lista(.convertir) == [.pdfAImagen, .extraerImagenes, .imagenAPDF, .officeAPDF, .htmlAPDF, .pdfAMarkdown, .tablas, .pdfAWord, .traducir, .pdfA])
        #expect(Herramienta.lista(.seguridad) == [.proteger, .firmar, .certificado, .censurar, .limpiar])
        #expect(Herramienta.lista(.editar) == [.marcaDeAgua, .numerar, .recortar, .tamano, .marcadores, .rellenar, .crearFormulario, .editarTexto, .anadirTexto])
        #expect(Herramienta.lista(.revisar) == [.comparar, .anotar])
        #expect(Categoria.allCases.map(\.nombre) == ["Ordenar PDF", "Optimizar PDF", "Convertir PDF", "Seguridad PDF", "Editar PDF", "Revisar PDF"])
    }

    @Test func cadaHerramientaEstaEnSuCategoriaYSoloEnEsa() {
        for herramienta in Herramienta.allCases {
            let dondeSale = Categoria.allCases.filter { Herramienta.lista($0).contains(herramienta) }
            #expect(dondeSale == [herramienta.categoria])
        }
        #expect(Categoria.allCases.allSatisfy { !Herramienta.lista($0).isEmpty })
    }

    @Test func elBuscadorNoMiraTildesNiMayusculasNiPlurales() {
        #expect(Herramienta.buscar("PDF a word").first == .pdfAWord)
        #expect(Herramienta.buscar("PÁGINAS numeros") == [.numerar])
        #expect(Herramienta.buscar("contrasena").first == .proteger)
        // Las que lo llevan en el nombre van antes que las que solo lo mencionan.
        #expect(Herramienta.buscar("imagen").prefix(3) == [.pdfAImagen, .extraerImagenes, .imagenAPDF])
        // También por categoría.
        #expect(Set(Herramienta.lista(.seguridad)).isSubset(of: Herramienta.buscar("seguridad")))
        #expect(Herramienta.buscar("  ") == Herramienta.allCases)
        #expect(Herramienta.buscar("zanahoria").isEmpty)
    }

    /// Un símbolo mal escrito sale en blanco sin avisar.
    @Test func todosLosSimbolosExisten() {
        for nombre in Categoria.allCases.map(\.simbolo) + Herramienta.allCases.map(\.simbolo) {
            #expect(NSImage(systemSymbolName: nombre, accessibilityDescription: nil) != nil, "\(nombre)")
        }
    }

    /// Lo que se ve al pie de la barra lateral sale de la configuración de la app.
    @Test func laVersionEsLaDeLaConfiguracion() throws {
        let configurada = try #require(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        #expect(InfoApp.version == configurada)
        #expect(configurada.split(separator: ".").count == 3)
        #expect(configurada.split(separator: ".").allSatisfy { Int($0) != nil })
        #expect(InfoApp.textoVersion == "Versión \(configurada) · en desarrollo")
    }
}
