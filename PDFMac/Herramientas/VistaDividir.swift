import SwiftUI

struct VistaDividir: View {
    enum Modo: String, CaseIterable, Identifiable {
        case cadaPagina = "Cada página por separado"
        case rangos = "Un archivo por rango"
        case bloques = "Cada cierto número de páginas"
        case extraer = "Extraer páginas a un solo archivo"
        var id: Self { self }
    }

    @State private var origen: URL?
    @State private var total = 0
    @State private var modo = Modo.rangos
    @State private var textoRangos = ""
    @State private var tamanoBloque = 2
    @State private var estado = EstadoTarea.listo

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                Form {
                    Section {
                        LabeledContent("Archivo") {
                            HStack {
                                Text("\(origen.lastPathComponent) · \(paginas(total))")
                                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                            }
                        }
                    }
                    Section {
                        Picker("Cómo dividir", selection: $modo) {
                            ForEach(Modo.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.radioGroup)
                        switch modo {
                        case .rangos, .extraer:
                            TextField("Páginas", text: $textoRangos, prompt: Text("Por ejemplo: 1-3, 5, 8-"))
                        case .bloques:
                            Stepper("Páginas por archivo: \(tamanoBloque)", value: $tamanoBloque, in: 1...max(1, total))
                        case .cadaPagina:
                            EmptyView()
                        }
                    }
                    Section {
                        switch grupos {
                        case let .success(grupos):
                            Text(resumen(grupos)).foregroundStyle(.secondary)
                        case let .failure(error):
                            Text(error.localizedDescription).foregroundStyle(.orange)
                        }
                    }
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres dividir") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                AvisoTarea(estado: estado)
                Spacer()
                Button("Dividir PDF", action: dividir)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || (try? grupos.get()) == nil || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .navigationTitle("Dividir PDF")
    }

    /// Páginas (desde 1) de cada archivo que se va a crear.
    private var grupos: Result<[[Int]], Rangos.Error> {
        switch modo {
        case .cadaPagina:
            return .success((1...max(1, total)).map { [$0] })
        case .bloques:
            return .success(Rangos.bloques(de: tamanoBloque, total: total).map { Array($0) })
        case .rangos:
            return Result { () throws(Rangos.Error) in try Rangos.interpretar(textoRangos, total: total).map { Array($0) } }
        case .extraer:
            return Result { () throws(Rangos.Error) in [try Rangos.interpretar(textoRangos, total: total).flatMap { Array($0) }] }
        }
    }

    private func resumen(_ grupos: [[Int]]) -> String {
        grupos.count == 1
            ? "Se creará 1 archivo con \(paginas(grupos[0].count))."
            : "Se crearán \(grupos.count) archivos."
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
            origen = url
            tamanoBloque = min(tamanoBloque, total)
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func dividir() {
        guard let origen, let grupos = try? grupos.get(),
              let carpeta = Dialogos.elegirCarpeta(en: origen.deletingLastPathComponent()) else { return }
        let base = origen.nombreSinExtension
        estado = .trabajando
        Task {
            do {
                let creados = try await enSegundoPlano {
                    try OperacionesPDF.dividir(origen, grupos: grupos, carpeta: carpeta, nombreBase: base)
                }
                let mensaje = creados.count == 1 ? "Creado «\(creados[0].lastPathComponent)»" : "Creados \(creados.count) archivos"
                estado = .hecho(mensaje: mensaje, archivos: creados)
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}
