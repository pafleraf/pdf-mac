import PDFKit
import SwiftUI

/// Extraer imágenes: sacar las imágenes que lleva el PDF tal como están guardadas.
struct VistaExtraerImagenes: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var textoPaginas = ""
    @AppStorage("extraerSaltarPequenas") private var saltarPequenas = true
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                Form {
                    Section {
                        LabeledContent("Archivo") {
                            HStack {
                                Text("\(origen.lastPathComponent) · \(paginas(total))").lineLimit(1).truncationMode(.middle)
                                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                                    .disabled(estado == .trabajando)
                            }
                        }
                        TextField("Páginas", text: $textoPaginas, prompt: Text("Todas (o por ejemplo: 1-3, 5)"))
                        if case let .failure(error) = indices {
                            Text(error.localizedDescription).foregroundStyle(.orange)
                        }
                        Toggle("Saltar imágenes pequeñas", isOn: $saltarPequenas)
                        Text("Las de menos de \(OpcionesExtraer().minimo) píxeles de lado: logotipos, iconos y viñetas.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Section {
                        Text("Se guardan en una carpeta nueva junto al original, «\(origen.nombreSinExtension)-imagenes», con su resolución original. No son capturas de las páginas: para eso está «PDF a imagen».")
                        Text("Las fotos en JPEG salen tal cual, sin perder calidad. Las demás se guardan en PNG, con su transparencia. Una imagen que se repite en varias páginas, como un logotipo, sale una sola vez.")
                        Text("Algunas imágenes están guardadas en trozos o más grandes de lo que se ve en la página: salen como están guardadas.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF del que quieres sacar las imágenes") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                AvisoTarea(estado: estado)
                Spacer()
                if estado == .trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
                Button("Extraer imágenes", action: extraer)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || !paginasValidas || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Extraer imágenes")
    }

    /// Páginas elegidas, desde 0; `nil` son todas.
    private var indices: Result<[Int]?, Rangos.Error> {
        if textoPaginas.trimmingCharacters(in: .whitespaces).isEmpty { return .success(nil) }
        return Result { () throws(Rangos.Error) in
            try Rangos.interpretar(textoPaginas, total: total).flatMap { Array($0) }.map { $0 - 1 }
        }
    }

    /// Ojo: `try? indices.get()` no sirve, porque aplana el opcional y «todas» (`nil`) parecería un error.
    private var paginasValidas: Bool {
        if case .success = indices { return true }
        return false
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.abrir(url).pageCount
            origen = url
            textoPaginas = ""
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func extraer() {
        guard let origen, case let .success(paginas) = indices else { return }
        let opciones = OpcionesExtraer(paginas: paginas, minimo: saltarPequenas ? OpcionesExtraer().minimo : 0)
        estado = .trabajando
        tarea = Task {
            let trabajo = Task.detached(priority: .userInitiated) {
                try ExtractorImagenes.extraer(origen, opciones: opciones, en: origen.deletingLastPathComponent())
            }
            do {
                let r = try await withTaskCancellationHandler { try await trabajo.value } onCancel: { trabajo.cancel() }
                estado = Self.estado(de: r)
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }

    static func estado(de r: ResultadoExtraer) -> EstadoTarea {
        let n = r.archivos.count
        var mensaje = "\(n == 1 ? "Guardada 1 imagen" : "Guardadas \(n) imágenes") en «\(r.carpeta.lastPathComponent)»"
        if r.repetidas > 0 {
            mensaje += r.repetidas == 1 ? ". 1 repetida no se guarda dos veces" : ". \(r.repetidas) repetidas no se guardan dos veces"
        }
        if r.pequenas > 0 {
            mensaje += r.pequenas == 1 ? ". Se ha saltado 1 pequeña" : ". Se han saltado \(r.pequenas) pequeñas"
        }
        if r.noLeidas > 0 {
            mensaje += r.noLeidas == 1 ? ". 1 imagen está en un formato que no se puede leer"
                                       : ". \(r.noLeidas) imágenes están en un formato que no se puede leer"
            return .hechoConAviso(mensaje: mensaje, archivos: [r.carpeta])
        }
        return .hecho(mensaje: mensaje, archivos: [r.carpeta])
    }
}
