import AppKit
import SwiftUI

/// PDF a Markdown: una lista de PDF a la izquierda y, a la derecha, la vista
/// previa del Markdown del que esté elegido, con «Copiar».
struct VistaPDFAMarkdown: View {
    /// Lo que se sabe de cada PDF de la lista.
    enum Estado: Equatable {
        case pendiente
        case hecho(markdown: String, destino: URL, aviso: String?)
        case fallo(String)
    }

    @State private var archivos: [URL] = []
    @State private var estados: [URL: Estado] = [:]
    @State private var elegido: URL?
    @State private var estado = EstadoTarea.listo
    @State private var avance: (archivo: Int, pagina: Int, paginas: Int)?
    @State private var tarea: Task<Void, Never>?
    @State private var copiado = false
    @AppStorage("markdownQuitarRepetidos") private var quitarRepetidos = true

    /// Más que esto se recorta en la vista previa (el archivo y «Copiar» llevan todo).
    static let limiteVistaPrevia = 150_000

    var body: some View {
        VStack(spacing: 0) {
            if archivos.isEmpty {
                ZonaSoltar(texto: "Elige uno o varios PDF") { anadir(Dialogos.elegirPDF(varios: true)) }
            } else {
                HSplitView {
                    lista.frame(minWidth: 240, idealWidth: 280, maxWidth: 400)
                    vistaPrevia.frame(minWidth: 360, maxWidth: .infinity)
                }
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
                Button("Convertir a Markdown", action: convertir)
                    .keyboardShortcut(.defaultAction)
                    .disabled(archivos.isEmpty || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            anadir(soloPDF(urls))
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("PDF a Markdown")
    }

    // MARK: Lista

    private var lista: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: $elegido) {
                Section(archivos.count == 1 ? "1 PDF" : "\(archivos.count) PDF") {
                    ForEach(archivos, id: \.self) { url in
                        HStack {
                            icono(estados[url] ?? .pendiente)
                            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button {
                                quitar(url)
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(estado == .trabajando)
                            .help("Quitar de la lista")
                        }
                        .tag(url)
                    }
                }
            }
            .listStyle(.sidebar)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Button("Añadir…") { anadir(Dialogos.elegirPDF(varios: true)) }
                    .disabled(estado == .trabajando)
                Toggle("Quitar encabezados y pies de página repetidos", isOn: $quitarRepetidos)
                    .disabled(estado == .trabajando)
                Text("Cada PDF se guarda como .md junto al original. Las imágenes no se incluyen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func icono(_ estado: Estado) -> some View {
        switch estado {
        case .pendiente: Image(systemName: "doc").foregroundStyle(.secondary)
        case let .hecho(_, _, aviso): Image(systemName: aviso == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(aviso == nil ? .green : .orange)
        case .fallo: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    // MARK: Vista previa

    @ViewBuilder
    private var vistaPrevia: some View {
        switch elegido.flatMap({ estados[$0] }) ?? .pendiente {
        case .pendiente:
            VStack(spacing: 10) {
                Image(systemName: "number.square").font(.system(size: 40)).foregroundStyle(.tertiary)
                Text("Pulsa «Convertir a Markdown» para ver aquí el resultado.")
                    .foregroundStyle(.secondary)
                Text("Los títulos, las listas, las tablas y los enlaces se mantienen. La primera vez puede tardar un minuto mientras el sistema prepara el análisis.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        case let .fallo(mensaje):
            Label(mensaje, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
        case let .hecho(markdown, destino, aviso):
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "doc.plaintext")
                    Text(destino.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if copiado {
                        Label("Copiado", systemImage: "checkmark").foregroundStyle(.green)
                    }
                    Button("Copiar") { copiar(markdown) }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .help("Copia todo el Markdown (⇧⌘C)")
                    Button("Mostrar en el Finder") { Dialogos.mostrarEnFinder([destino]) }
                }
                .padding(10)
                if let aviso {
                    Label(aviso, systemImage: "exclamationmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                }
                Divider()
                ScrollView {
                    Text(Self.recortar(markdown))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    static func recortar(_ markdown: String) -> String {
        guard markdown.count > limiteVistaPrevia else { return markdown }
        return String(markdown.prefix(limiteVistaPrevia))
            + "\n\n[Vista previa recortada. El archivo y «Copiar» tienen el texto completo.]"
    }

    private func copiar(_ markdown: String) {
        let portapapeles = NSPasteboard.general
        portapapeles.clearContents()
        portapapeles.setString(markdown, forType: .string)
        copiado = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiado = false
        }
    }

    // MARK: Acciones

    private var textoAvance: String {
        guard let avance else { return "Preparando…" }
        let total = archivos.count
        let prefijo = total > 1 ? "Archivo \(avance.archivo) de \(total) · " : ""
        if avance.pagina == 0 {
            return prefijo + "analizando… (la primera vez puede tardar un minuto)"
        }
        return prefijo + "página \(min(avance.pagina + 1, avance.paginas)) de \(avance.paginas)…"
    }

    private func anadir(_ urls: [URL]) {
        let nuevos = urls.filter { !archivos.contains($0) }
        guard !nuevos.isEmpty else { return }
        archivos.append(contentsOf: nuevos)
        for url in nuevos { estados[url] = .pendiente }
        if elegido == nil { elegido = nuevos.first }
        estado = .listo
    }

    private func quitar(_ url: URL) {
        archivos.removeAll { $0 == url }
        estados[url] = nil
        if elegido == url { elegido = archivos.first }
    }

    private func convertir() {
        let origenes = archivos
        let quitar = quitarRepetidos
        for url in origenes { estados[url] = .pendiente }
        estado = .trabajando
        avance = nil
        tarea = Task {
            var creados: [URL] = []
            var fallos = 0
            for (n, origen) in origenes.enumerated() {
                avance = (n + 1, 0, 0)
                do {
                    let resultado = try await ConversorMarkdown.convertir(origen, quitarRepetidos: quitar) { hechas, total in
                        Task { @MainActor in avance = (n + 1, hechas, total) }
                    }
                    try Task.checkCancellation()
                    let destino = try ConversorMarkdown.guardar(resultado.markdown, junto: origen)
                    estados[origen] = .hecho(markdown: resultado.markdown, destino: destino, aviso: Self.aviso(resultado))
                    creados.append(destino)
                    if elegido == nil || n == 0 { elegido = origen }
                } catch is CancellationError {
                    break
                } catch {
                    estados[origen] = .fallo(error.localizedDescription)
                    fallos += 1
                }
            }
            estado = Self.estado(creados: creados, fallos: fallos, cancelado: Task.isCancelled)
            avance = nil
            tarea = nil
        }
    }

    static func aviso(_ resultado: ResultadoMarkdown) -> String? {
        guard resultado.reconocidas > 0 else { return nil }
        if resultado.reconocidas == resultado.paginas {
            return "El PDF no tiene texto seleccionable: el texto sale del reconocimiento y puede tener algún error."
        }
        return "\(resultado.reconocidas) de \(resultado.paginas) páginas no tienen texto seleccionable: su texto sale del reconocimiento y puede tener algún error."
    }

    static func estado(creados: [URL], fallos: Int, cancelado: Bool) -> EstadoTarea {
        if cancelado {
            return creados.isEmpty ? .fallo("Cancelado. No se ha guardado nada.")
                : .hechoConAviso(mensaje: "Cancelado. Los .md ya creados se quedan.", archivos: creados)
        }
        guard !creados.isEmpty else {
            return .fallo(fallos == 1 ? "No se ha podido convertir." : "No se ha podido convertir ninguno.")
        }
        let mensaje = creados.count == 1 ? "Guardado «\(creados[0].lastPathComponent)»" : "\(creados.count) archivos .md guardados"
        guard fallos > 0 else { return .hecho(mensaje: mensaje, archivos: creados) }
        return .hechoConAviso(mensaje: mensaje + (fallos == 1 ? ". 1 no se ha podido convertir." : ". \(fallos) no se han podido convertir."),
                              archivos: creados)
    }
}
