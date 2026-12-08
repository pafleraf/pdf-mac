import SwiftUI

/// Office a PDF: una lista de documentos y un PDF por cada uno, junto al original.
struct VistaOfficeAPDF: View {
    @State private var archivos: [URL] = []
    @State private var estado = EstadoTarea.listo
    @State private var hechos = 0
    @State private var tarea: Task<Void, Never>?

    private let hayLibreOffice = MotorLibreOffice.localizar() != nil

    var body: some View {
        VStack(spacing: 0) {
            if archivos.isEmpty {
                ZonaSoltar(texto: "Elige documentos de Word, Excel o PowerPoint") { anadir(Dialogos.elegirOffice()) }
            } else {
                Form {
                    Section {
                        ForEach(archivos, id: \.self) { url in
                            HStack {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button {
                                    archivos.removeAll { $0 == url }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .disabled(estado == .trabajando)
                                .help("Quitar de la lista")
                            }
                        }
                        Button("Añadir…") { anadir(Dialogos.elegirOffice()) }
                            .disabled(estado == .trabajando)
                    } header: {
                        Text(archivos.count == 1 ? "1 documento" : "\(archivos.count) documentos")
                    } footer: {
                        Text("Cada documento se guarda como PDF junto al original, con el mismo nombre.")
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Text("La conversión la hace LibreOffice en este Mac; los documentos no salen de él.")
                        Text("Si el documento usa fuentes que no están en este Mac, se sustituyen por otras parecidas y el texto puede moverse un poco.")
                        Text("Las hojas de cálculo se reparten en páginas según su configuración de impresión: una hoja ancha puede salir en varias páginas.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            }
            Divider()
            HStack {
                if !hayLibreOffice {
                    Label(ErrorOffice.faltaLibreOffice.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                } else if estado == .trabajando {
                    ProgressView().controlSize(.small)
                    Text("Convirtiendo \(min(hechos + 1, archivos.count)) de \(archivos.count)…")
                } else {
                    AvisoTarea(estado: estado)
                }
                Spacer()
                if estado == .trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
                Button("Convertir a PDF", action: convertir)
                    .keyboardShortcut(.defaultAction)
                    .disabled(archivos.isEmpty || !hayLibreOffice || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            anadir(urls)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Office a PDF")
    }

    private func anadir(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let validos = urls.filter(ConversorOffice.admitido)
        let nuevos = validos.filter { !archivos.contains($0) }
        archivos.append(contentsOf: nuevos)
        if validos.count < urls.count {
            let otros = urls.count - validos.count
            estado = .fallo(otros == 1 ? "Se ha dejado fuera 1 archivo que no es de Office."
                                       : "Se han dejado fuera \(otros) archivos que no son de Office.")
        } else {
            estado = .listo
        }
    }

    private func convertir() {
        let origenes = archivos
        hechos = 0
        estado = .trabajando
        tarea = Task {
            do {
                let resultados = try await ConversorOffice.convertir(origenes) { n in
                    Task { @MainActor in hechos = n }
                }
                estado = Self.estado(de: resultados)
            } catch is CancellationError {
                estado = .fallo("Cancelado. Los PDF ya creados se quedan; el que estaba a medias, no.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }

    static func estado(de resultados: [ResultadoOffice]) -> EstadoTarea {
        let creados = resultados.compactMap(\.destino)
        let fallos = resultados.compactMap(\.error)
        guard !creados.isEmpty else {
            return .fallo(fallos.count == 1 ? fallos[0] : "No se ha podido convertir ninguno. " + fallos.joined(separator: " "))
        }
        let mensaje = creados.count == 1 ? "Guardado «\(creados[0].lastPathComponent)»" : "\(creados.count) PDF guardados"
        guard !fallos.isEmpty else { return .hecho(mensaje: mensaje, archivos: creados) }
        return .hechoConAviso(mensaje: mensaje + ". " + fallos.joined(separator: " "), archivos: creados)
    }
}
