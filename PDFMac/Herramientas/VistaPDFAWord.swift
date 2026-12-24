import AppKit
import QuickLookUI
import SwiftUI

/// PDF a Word: una lista de PDF a la izquierda y, a la derecha, el documento
/// ya guardado del que esté elegido, tal como lo enseña Vista Rápida.
struct VistaPDFAWord: View {
    /// Lo que se sabe de cada PDF de la lista.
    enum Estado: Equatable {
        case pendiente
        case hecho(destino: URL, detalle: String, aviso: String?)
        case fallo(String)
    }

    @State private var archivos: [URL] = []
    @State private var estados: [URL: Estado] = [:]
    @State private var elegido: URL?
    @State private var estado = EstadoTarea.listo
    @State private var avance: (archivo: Int, pagina: Int, paginas: Int)?
    @State private var tarea: Task<Void, Never>?
    @AppStorage("wordQuitarRepetidos") private var quitarRepetidos = true
    @AppStorage("wordRespetarPaginas") private var respetarPaginas = false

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
                Button("Convertir a Word", action: convertir)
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
        .navigationTitle("PDF a Word")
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
                Toggle("Empezar hoja nueva con cada página del PDF", isOn: $respetarPaginas)
                    .disabled(estado == .trabajando)
                    .help("Sin marcar, el texto va seguido y se unen las frases y tablas partidas entre dos páginas")
                Text("Cada PDF se guarda como .docx junto al original, que no cambia.")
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
                Image(systemName: "doc.richtext").font(.system(size: 40)).foregroundStyle(.tertiary)
                Text("Pulsa «Convertir a Word» para ver aquí el resultado.")
                    .foregroundStyle(.secondary)
                Text("Es un documento pensado para editar: se mantienen los títulos, las listas, las tablas y las imágenes, pero no el diseño exacto de la página. La primera vez puede tardar un minuto mientras el sistema prepara el análisis.")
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
        case let .hecho(destino, detalle, aviso):
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "doc.richtext")
                    Text(destino.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(detalle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button("Abrir") { NSWorkspace.shared.open(destino) }
                        .help("Abre el documento con tu programa de Word")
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
                VistaRapida(url: destino)
            }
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
        let opciones = OpcionesWord(quitarRepetidos: quitarRepetidos, respetarPaginas: respetarPaginas)
        for url in origenes { estados[url] = .pendiente }
        estado = .trabajando
        avance = nil
        tarea = Task {
            var creados: [URL] = []
            var fallos = 0
            for (n, origen) in origenes.enumerated() {
                avance = (n + 1, 0, 0)
                do {
                    let resultado = try await ConversorWord.convertir(origen, opciones: opciones) { hechas, total in
                        Task { @MainActor in avance = (n + 1, hechas, total) }
                    }
                    try Task.checkCancellation()
                    let destino = try await enSegundoPlano { try ConversorWord.guardar(resultado.documento, junto: origen) }
                    estados[origen] = .hecho(destino: destino, detalle: Self.detalle(resultado.documento), aviso: resultado.aviso)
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

    /// «2 tablas, 1 imagen».
    static func detalle(_ d: DocumentoWord) -> String {
        let e = ArchivoWord.esperado(d)
        var partes: [String] = []
        if e.tablas > 0 { partes.append(e.tablas == 1 ? "1 tabla" : "\(e.tablas) tablas") }
        if e.imagenes > 0 { partes.append(e.imagenes == 1 ? "1 imagen" : "\(e.imagenes) imágenes") }
        return partes.joined(separator: ", ")
    }

    static func estado(creados: [URL], fallos: Int, cancelado: Bool) -> EstadoTarea {
        if cancelado {
            return creados.isEmpty ? .fallo("Cancelado. No se ha guardado nada.")
                : .hechoConAviso(mensaje: "Cancelado. Los .docx ya creados se quedan.", archivos: creados)
        }
        guard !creados.isEmpty else {
            return .fallo(fallos == 1 ? "No se ha podido convertir." : "No se ha podido convertir ninguno.")
        }
        let mensaje = creados.count == 1 ? "Guardado «\(creados[0].lastPathComponent)»" : "\(creados.count) archivos .docx guardados"
        guard fallos > 0 else { return .hecho(mensaje: mensaje, archivos: creados) }
        return .hechoConAviso(mensaje: mensaje + (fallos == 1 ? ". 1 no se ha podido convertir." : ". \(fallos) no se han podido convertir."),
                              archivos: creados)
    }
}

/// El documento tal como lo enseña Vista Rápida.
struct VistaRapida: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let vista = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        // Si no, se cierra sola al salir de la ventana, y cerrarla otra vez aborta la app.
        vista.shouldCloseWithWindow = false
        vista.previewItem = url as NSURL
        return vista
    }

    func updateNSView(_ vista: QLPreviewView, context: Context) {
        if (vista.previewItem as? NSURL) as URL? != url { vista.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ vista: QLPreviewView, coordinator: ()) { vista.close() }
}
