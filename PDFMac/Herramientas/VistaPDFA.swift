import SwiftUI

struct VistaPDFA: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var estado = EstadoTarea.listo
    @State private var paso: ConversorPDFA.Paso?
    @State private var tarea: Task<Void, Never>?

    private let hayGhostscript = MotorGhostscript.localizar() != nil
    private let hayVeraPDF = MotorVeraPDF.localizar() != nil

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                Form {
                    Section {
                        LabeledContent("Archivo") {
                            HStack {
                                Text("\(origen.lastPathComponent) · \(paginas(total))")
                                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                                    .disabled(estado == .trabajando)
                            }
                        }
                        Text("Se guarda una copia en PDF/A-2b con «-pdfa» junto al original.")
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Text("PDF/A es la versión de PDF pensada para guardar documentos durante años: lleva dentro las fuentes y el perfil de color, y no depende de nada externo.")
                        Text("Las fotos JPEG se conservan tal cual y el resto de imágenes se guardan sin pérdida, así que el archivo puede ocupar más que el original.")
                        if hayVeraPDF {
                            Text("El resultado se valida con veraPDF, el validador de referencia.")
                        } else {
                            Text("veraPDF no está instalado: el resultado no se podrá validar. Instálalo con «brew install verapdf».")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres convertir a PDF/A") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                if !hayGhostscript {
                    Label(ErrorPDFA.faltaGhostscript.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if estado == .trabajando {
                    ProgressView().controlSize(.small)
                    Text(textoPaso)
                } else {
                    AvisoTarea(estado: estado)
                }
            } acciones: {
                if estado == .trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Convertir a PDF/A")
        .accionPrincipal("Convertir a PDF/A", desactivada: origen == nil || !hayGhostscript || estado == .trabajando, accion: convertir)
    }

    private var textoPaso: String {
        switch paso {
        case .preparando, nil: "Preparando el texto…"
        case .convirtiendo: "Convirtiendo…"
        case .validando: "Validando con veraPDF…"
        case .comprobando: "Comprobando páginas y texto…"
        }
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
            origen = url
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func convertir() {
        guard let origen else { return }
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-pdfa")
        paso = nil
        estado = .trabajando
        tarea = Task {
            do {
                let r = try await ConversorPDFA.convertir(origen, en: destino) { nuevo in
                    Task { @MainActor in paso = nuevo }
                }
                // El texto ya lo compara el conversor.
                let avisos = await Perdidas.avisos(original: origen, copia: r.destino, texto: false)
                estado = Self.estado(de: r, avisos: avisos)
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            paso = nil
            tarea = nil
        }
    }

    static func estado(de r: ResultadoPDFA, avisos: [String] = []) -> EstadoTarea {
        let tamano = ByteCountFormatter.string(fromByteCount: r.tamanoNuevo, countStyle: .file)
        var mensaje = "Guardado «\(r.destino.lastPathComponent)» (\(tamano))"
        mensaje += r.validado ? ": cumple PDF/A-2b según veraPDF" : ", sin validar"
        if r.coloresConvertidos && r.validado { mensaje += ". Los colores se han pasado a RGB" }
        if !avisos.isEmpty { mensaje += ". Atención: " + avisos.joined(separator: "; ") }
        guard r.caracteresPerdidos > 0 else {
            return r.validado && avisos.isEmpty ? .hecho(mensaje: mensaje, archivos: [r.destino])
                              : .hechoConAviso(mensaje: mensaje, archivos: [r.destino])
        }
        let porcentaje = Double(r.caracteresPerdidos) / Double(max(r.caracteresOriginal, 1))
        mensaje += (avisos.isEmpty ? ". Atención: " : "; ") + "se han perdido \(r.caracteresPerdidos) de \(r.caracteresOriginal) caracteres de texto"
            + " (\(porcentaje.formatted(.percent.precision(.fractionLength(0...1))))); conserva el original"
        return .hechoConAviso(mensaje: mensaje, archivos: [r.destino])
    }
}
