import SwiftUI

/// Panel lateral de Comprimir: qué tiene el PDF y cuánto daría cada perfil.
struct PanelAnalisis: View {
    let url: URL?
    let personalizados: AjustesPersonalizados

    @State private var analisis: AnalisisPDF?
    @State private var error: String?
    @State private var medidas: [MedidaPerfil] = []
    @State private var midiendo: Task<Void, Never>?
    /// Para que una prueba cancelada no borre el estado de la siguiente.
    @State private var idPrueba = UUID()

    var body: some View {
        Group {
            if let url {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(url.lastPathComponent).font(.headline).lineLimit(2)
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        } else if let analisis {
                            datos(analisis)
                            Divider()
                            observaciones(analisis)
                            Divider()
                            prueba
                        } else {
                            ProgressView("Analizando…").frame(maxWidth: .infinity)
                        }
                    }
                    .padding()
                }
            } else {
                Text("Elige un archivo de la lista para ver qué contiene.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) { await analizar() }
        .onChange(of: url) { cancelarPrueba() }
        .onChange(of: personalizados) { cancelarPrueba() }
        .onDisappear { cancelarPrueba() }
    }

    // MARK: Secciones

    private func datos(_ a: AnalisisPDF) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            fila("Tamaño", a.tamano.formatted(.byteCount(style: .file)))
            fila("Páginas", "\(a.paginas)")
            fila("Versión", "PDF \(a.version)")
            fila("Imágenes", a.imagenes.isEmpty ? "ninguna"
                 : "\(a.imagenes.count) · \(a.bytesImagenes.formatted(.byteCount(style: .file)))")
            if let ppp = a.pppMaxima { fila("Resolución máx.", "\(Int(ppp.rounded())) ppp") }
            fila("Fuentes", a.fuentes.isEmpty ? "ninguna"
                 : "\(a.fuentes.count)" + (a.fuentesSinIncrustar.isEmpty ? ", todas incrustadas" : ", \(a.fuentesSinIncrustar.count) sin incrustar"))
        }
        .font(.callout)
    }

    private func fila(_ etiqueta: String, _ valor: String) -> some View {
        GridRow {
            Text(etiqueta).foregroundStyle(.secondary)
            Text(valor).monospacedDigit()
        }
    }

    private func observaciones(_ a: AnalisisPDF) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(AnalisisTexto.observaciones(a), id: \.self) { linea in
                Text(linea).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var prueba: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("¿Cuánto ocuparía?").font(.headline)
                Spacer()
                if midiendo != nil {
                    ProgressView().controlSize(.small)
                    Button("Parar") { cancelarPrueba() }
                } else {
                    Button(medidas.isEmpty ? "Probar perfiles" : "Repetir", action: probar)
                }
            }
            if medidas.isEmpty && midiendo == nil {
                Text("Comprime el archivo con cada perfil sin guardar nada y muestra el tamaño real.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(medidas, id: \.nombre) { medida in
                HStack {
                    Text(medida.nombre)
                    Spacer()
                    if let error = medida.error {
                        Text("Error").foregroundStyle(.red).help(error)
                    } else if medida.mereceLaPena {
                        Text(medida.comprimido.formatted(.byteCount(style: .file))).monospacedDigit()
                        Text("−\(medida.reduccion.formatted(.percent.precision(.fractionLength(0))))")
                            .foregroundStyle(.green).monospacedDigit()
                    } else {
                        Text("no se reduce").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }
        }
    }

    // MARK: Acciones

    private func analizar() async {
        analisis = nil
        error = nil
        medidas = []
        guard let url else { return }
        do {
            let resultado = try await enSegundoPlano { try Analizador.analizar(url) }
            try Task.checkCancellation()
            analisis = resultado
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func probar() {
        guard let url else { return }
        let perfiles: [(String, any AjustesGhostscript)] =
            PerfilCompresion.allCases.map { ($0.nombre, $0) } + [("Personalizado", personalizados)]
        medidas = []
        let id = UUID()
        idPrueba = id
        midiendo = Task {
            let resultado = try? await Compresor.probar(url, perfiles: perfiles)
            guard idPrueba == id else { return }
            if let resultado, !Task.isCancelled { medidas = resultado }
            midiendo = nil
        }
    }

    private func cancelarPrueba() {
        idPrueba = UUID()
        midiendo?.cancel()
        midiendo = nil
        medidas = []
    }
}
