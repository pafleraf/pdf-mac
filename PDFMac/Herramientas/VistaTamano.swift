import SwiftUI

/// Llevar todas las páginas al mismo papel sin deformar lo que tienen.
struct VistaTamano: View {
    private struct Clave: Equatable, Sendable {
        let opciones: OpcionesTamano
        let pagina: Int
    }

    @State private var origen: URL?
    @State private var total = 0
    @State private var opciones = OpcionesTamano()
    @State private var documento: TamanoPagina.Documento?
    /// La página que enseña la vista previa, desde 1.
    @State private var pagina = 1

    var body: some View {
        let actuales = opciones
        let visible = min(pagina, max(1, total))
        VistaSello(
            titulo: "Cambiar tamaño de página", textoBoton: "Cambiar tamaño", sufijo: actuales.papel.sufijo,
            origen: $origen, total: $total, clave: Clave(opciones: actuales, pagina: visible),
            previa: { try TamanoPagina.vistaPrevia($0, opciones: actuales, pagina: visible - 1) },
            aplicar: { origen, destino in
                let r = try await TamanoPagina.cambiar(origen, en: destino, opciones: actuales)
                return "Guardado «\(destino.lastPathComponent)»: " + (r.cambiadas == 1 ? "1 página cambiada" : "\(r.cambiadas) páginas cambiadas")
            }
        ) {
            Section {
                if let documento { LabeledContent("Ahora", value: TamanoPagina.resumen(documento.tamanos)) }
                Picker("Papel", selection: $opciones.papel) {
                    ForEach(Papel.allCases) { Text($0.nombre).tag($0) }
                }
                if opciones.papel == .medida {
                    medida("Ancho", $opciones.ancho)
                    medida("Alto", $opciones.alto)
                }
                Picker("Orientación", selection: $opciones.orientacion) {
                    ForEach(OpcionesTamano.Orientacion.allCases) { Text($0.nombre).tag($0) }
                }
                Picker("Contenido", selection: $opciones.contenido) {
                    ForEach(OpcionesTamano.Contenido.allCases) { Text($0.nombre).tag($0) }
                }
                LabeledContent("Margen") {
                    HStack {
                        Slider(value: $opciones.margen, in: 0...30, step: 1)
                        Text("\(Int(opciones.margen)) mm")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }
            Section {
                if let documento, let encajes = try? TamanoPagina.encajes(documento.tamanos, opciones: actuales) {
                    LabeledContent("Resultado", value: Self.resultado(encajes))
                    if let aviso = Self.avisoCortadas(encajes) {
                        Label(aviso, systemImage: "scissors").foregroundStyle(.orange)
                    }
                }
                if total > 1 {
                    Stepper("Vista previa: página \(visible) de \(total)", value: Binding(get: { visible }, set: { pagina = $0 }), in: 1...total)
                }
                if documento?.firmado == true {
                    Label("Este PDF lleva una firma digital. En la copia dejará de ser válida.", systemImage: "signature")
                        .foregroundStyle(.orange)
                }
                Text("El contenido se centra sin deformarse. El texto, los enlaces, los marcadores, las notas y los formularios se conservan.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .task(id: origen) {
            pagina = 1
            documento = nil
            guard let origen else { return }
            let leido = try? await enSegundoPlano { try TamanoPagina.leer(origen) }
            if !Task.isCancelled { documento = leido }
        }
    }

    private func medida(_ nombre: String, _ valor: Binding<Double>) -> some View {
        LabeledContent(nombre) {
            HStack {
                TextField(nombre, value: valor, format: .number.precision(.fractionLength(0...1)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Text("mm")
            }
        }
    }

    private static func resultado(_ encajes: [Encaje]) -> String {
        let cambian = encajes.count(where: \.cambia)
        if cambian == 0 { return "Ninguna página cambia" }
        if cambian == encajes.count { return cambian == 1 ? "Cambia la página" : "Cambian las \(cambian) páginas" }
        return "\(cambian == 1 ? "Cambia 1 página" : "Cambian \(cambian) páginas") de \(encajes.count)"
    }

    private static func avisoCortadas(_ encajes: [Encaje]) -> String? {
        let cortadas = encajes.indices.filter { encajes[$0].seCorta }.map { "\($0 + 1)" }
        guard let ultima = cortadas.last else { return nil }
        if cortadas.count == 1 { return "La página \(ultima) no cabe a su tamaño: se cortará." }
        if cortadas.count > 8 { return "\(cortadas.count) páginas no caben a su tamaño: se cortarán." }
        return "Las páginas \(cortadas.dropLast().joined(separator: ", ")) y \(ultima) no caben a su tamaño: se cortarán."
    }
}
