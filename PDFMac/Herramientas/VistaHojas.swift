import SwiftUI

/// Varias páginas por hoja o un folleto para doblar.
struct VistaHojas: View {
    private struct Clave: Equatable, Sendable {
        let opciones: OpcionesHojas
        let hoja: Int
    }

    @State private var origen: URL?
    @State private var total = 0
    @State private var opciones = OpcionesHojas()
    /// La hoja que enseña la vista previa, desde 1.
    @State private var hoja = 1

    private var esFolleto: Bool { opciones.modo == .folleto }

    /// En el folleto las páginas van siempre una junto a otra.
    private var actuales: OpcionesHojas {
        var o = opciones
        if esFolleto { o.orientacion = .automatica }
        return o
    }

    private var hojas: Int { Hojas.numeroDeHojas(paginas: total, modo: opciones.modo) }

    var body: some View {
        let actuales = actuales
        let visible = min(hoja, max(1, hojas))
        VistaSello(
            titulo: "Varias páginas por hoja", textoBoton: esFolleto ? "Crear folleto" : "Juntar páginas",
            sufijo: esFolleto ? "folleto" : "por-hoja",
            origen: $origen, total: $total, clave: Clave(opciones: actuales, hoja: visible),
            previa: { try Hojas.vistaPrevia($0, opciones: actuales, hoja: visible - 1) },
            aplicar: { origen, destino in
                let r = try Hojas.montar(origen, en: destino, opciones: actuales)
                let cuenta = actuales.modo == .folleto ? Self.textoFolleto(caras: r.hojas) : Self.textoHojas(r.hojas)
                return "Guardado «\(destino.lastPathComponent)»: \(paginas(r.paginas)) en \(cuenta)"
            }
        ) {
            Section {
                Picker("Páginas por hoja", selection: $opciones.modo) {
                    ForEach(ModoHojas.cantidades, id: \.self) { Text("\($0)").tag(ModoHojas.porHoja($0)) }
                    Divider()
                    Text("Folleto para doblar").tag(ModoHojas.folleto)
                }
                Picker("Papel", selection: $opciones.tamano) {
                    ForEach(TamanoHoja.allCases) { Text($0.nombre).tag($0) }
                }
                if !esFolleto {
                    Picker("Orientación", selection: $opciones.orientacion) {
                        ForEach(OrientacionHoja.allCases) { Text($0.nombre).tag($0) }
                    }
                    Picker("Orden", selection: $opciones.orden) {
                        ForEach(OrdenHojas.allCases) { Text($0.nombre).tag($0) }
                    }
                }
                LabeledContent("Margen") {
                    HStack {
                        Slider(value: $opciones.margen, in: 0...20, step: 1)
                        Text("\(Int(opciones.margen)) mm")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Toggle("Borde fino alrededor de cada página", isOn: $opciones.borde)
            }
            Section {
                LabeledContent("Resultado", value: "\(paginas(total)) → \(esFolleto ? Self.textoFolleto(caras: hojas) : Self.textoHojas(hojas))")
                if hojas > 1 {
                    Stepper("Vista previa: \(esFolleto ? "cara" : "hoja") \(visible) de \(hojas)",
                            value: Binding(get: { visible }, set: { hoja = $0 }), in: 1...hojas)
                }
                if esFolleto {
                    Text("Imprímelo por las dos caras, girando por el borde corto, y dobla las hojas juntas por la mitad. Si las páginas no son múltiplo de cuatro, quedan en blanco las últimas.\(opciones.tamano == .original ? " El papel mide el doble de ancho que una página." : "")")
                        .foregroundStyle(.secondary)
                }
                Text("Las notas y los campos rellenos se dibujan como se ven. En la copia ya no se pueden editar, y los enlaces y marcadores no funcionan.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .onChange(of: origen) { hoja = 1 }
        .onChange(of: opciones.modo) { hoja = 1 }
    }

    private nonisolated static func textoHojas(_ n: Int) -> String { n == 1 ? "1 hoja" : "\(n) hojas" }

    private nonisolated static func textoFolleto(caras: Int) -> String {
        "\(caras) caras (\(caras == 2 ? "1 hoja" : "\(caras / 2) hojas") de papel)"
    }
}
