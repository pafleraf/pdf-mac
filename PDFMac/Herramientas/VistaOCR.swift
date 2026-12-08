import PDFKit
import SwiftUI

struct VistaOCR: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var sinTexto = 0
    @State private var estado = EstadoTarea.listo
    @State private var avance: (hechas: Int, total: Int)?
    @State private var tarea: Task<Void, Never>?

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
                        Text(resumen).foregroundStyle(sinTexto == 0 ? .orange : .secondary)
                    }
                    Section {
                        Text("Se reconoce español e inglés. El texto queda invisible encima de la imagen: el PDF se ve igual, pero se puede buscar, seleccionar y copiar.")
                        Text("Las páginas que ya tienen texto se dejan como están. Se guarda una copia con «-ocr» junto al original.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF escaneado") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                if estado == .trabajando {
                    ProgressView().controlSize(.small)
                    Text(textoAvance)
                } else {
                    AvisoTarea(estado: estado)
                }
                Spacer()
                if estado == .trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
                Button("Reconocer texto", action: reconocer)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || sinTexto == 0 || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Reconocer texto (OCR)")
    }

    private var resumen: String {
        switch sinTexto {
        case 0: "Todas las páginas tienen ya texto: no hay nada que reconocer."
        case total: total == 1 ? "La página no tiene texto: se reconocerá." : "Ninguna página tiene texto: se reconocerán todas."
        default: "Se reconocerán \(paginas(sinTexto)) sin texto; las otras \(total - sinTexto) ya lo tienen."
        }
    }

    private var textoAvance: String {
        guard let avance else {
            return "Preparando el reconocimiento… (la primera vez puede tardar un minuto)"
        }
        return "Reconociendo: página \(min(avance.hechas + 1, avance.total)) de \(avance.total)…"
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            let documento = try OperacionesPDF.abrir(url)
            total = documento.pageCount
            sinTexto = (0..<total).filter {
                (documento.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.count
            origen = url
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func reconocer() {
        guard let origen else { return }
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-ocr")
        avance = nil
        estado = .trabajando
        tarea = Task {
            do {
                let resultado = try await Reconocedor.reconocer(origen, en: destino) { hechas, total in
                    Task { @MainActor in avance = (hechas, total) }
                }
                var mensaje = "Guardado «\(destino.lastPathComponent)»: \(paginas(resultado.reconocidas)) con texto reconocido"
                if resultado.lineas == 0 { mensaje = "Guardado «\(destino.lastPathComponent)», pero no se ha encontrado texto" }
                estado = .hecho(mensaje: mensaje, archivos: [destino])
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            avance = nil
            tarea = nil
        }
    }
}
