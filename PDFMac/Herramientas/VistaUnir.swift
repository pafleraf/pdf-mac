import SwiftUI

struct VistaUnir: View {
    private struct Entrada: Identifiable, Hashable {
        let id = UUID()
        let url: URL
        let paginas: Int
    }

    @State private var entradas: [Entrada] = []
    @State private var seleccion: Set<Entrada.ID> = []
    @State private var estado = EstadoTarea.listo

    var body: some View {
        VStack(spacing: 0) {
            if entradas.isEmpty {
                ZonaSoltar(texto: "Elige los PDF que quieres unir") { anadir(Dialogos.elegirPDF(varios: true)) }
            } else {
                List(selection: $seleccion) {
                    ForEach(entradas) { entrada in
                        HStack {
                            Image(systemName: "doc.richtext").foregroundStyle(.secondary)
                            Text(entrada.url.lastPathComponent)
                            Spacer()
                            Text(paginas(entrada.paginas)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.vertical, 2)
                    }
                    .onMove { entradas.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { entradas.remove(atOffsets: $0) }
                }
                .onDeleteCommand(perform: quitarSeleccion)
            }
            Divider()
            barraInferior
        }
        .dropDestination(for: URL.self) { urls, _ in
            anadir(soloPDF(urls))
            return true
        }
        .navigationTitle("Unir PDF")
        .toolbar {
            ToolbarItemGroup {
                Button("Añadir", systemImage: "plus") { anadir(Dialogos.elegirPDF(varios: true)) }
                Button("Quitar", systemImage: "minus", action: quitarSeleccion)
                    .disabled(seleccion.isEmpty)
            }
        }
    }

    private var barraInferior: some View {
        HStack {
            AvisoTarea(estado: estado)
            Spacer()
            if !entradas.isEmpty {
                Text("\(entradas.count) archivos · \(paginas(entradas.reduce(0) { $0 + $1.paginas }))")
                    .foregroundStyle(.secondary)
            }
            Button("Unir PDF", action: unir)
                .keyboardShortcut(.defaultAction)
                .disabled(entradas.count < 2 || estado == .trabajando)
        }
        .padding(12)
    }

    private func anadir(_ urls: [URL]) {
        var errores: [String] = []
        for url in urls {
            do {
                entradas.append(Entrada(url: url, paginas: try OperacionesPDF.numeroDePaginas(url)))
            } catch {
                errores.append(error.localizedDescription)
            }
        }
        estado = errores.isEmpty ? .listo : .fallo(errores.joined(separator: "\n"))
    }

    private func quitarSeleccion() {
        entradas.removeAll { seleccion.contains($0.id) }
        seleccion = []
    }

    private func unir() {
        let origenes = entradas.map(\.url)
        let carpeta = origenes.first?.deletingLastPathComponent()
        guard let destino = Dialogos.guardarPDF(nombre: "Unido.pdf", en: carpeta) else { return }
        estado = .trabajando
        Task {
            do {
                let total = try await enSegundoPlano { try OperacionesPDF.unir(origenes, en: destino) }
                estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)» con \(paginas(total))", archivos: [destino])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}
