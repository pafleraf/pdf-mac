import PDFKit
import SwiftUI

/// Comparar: dos versiones lado a lado, con los cambios marcados y en una lista.
struct VistaComparar: View {
    @State private var antes: URL?
    @State private var despues: URL?
    @State private var resultado: ResultadoComparacion?
    @State private var seleccion: Int?
    @State private var estado = EstadoTarea.listo
    @State private var progreso = ""
    @State private var tarea: Task<Void, Never>?

    private var trabajando: Bool { estado == .trabajando }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ranura("Original", url: antes) { antes = $0 }
                Button {
                    swap(&antes, &despues)
                    resultado = nil
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .help("Intercambiar")
                .disabled(trabajando || (antes == nil && despues == nil))
                ranura("Versión nueva", url: despues) { despues = $0 }
            }
            .padding(12)
            Divider()
            if let resultado, let antes, let despues {
                HSplitView {
                    ListaCambios(resultado: resultado, seleccion: $seleccion)
                        .frame(minWidth: 240, idealWidth: 300, maxWidth: 420)
                    HStack(spacing: 1) {
                        columna("Original", url: antes, resultado: resultado, lado: .antes)
                        columna("Versión nueva", url: despues, resultado: resultado, lado: .despues)
                    }
                    .background(.separator)
                }
            } else {
                ZonaSoltar(texto: antes == nil || despues == nil
                    ? "Elige los dos PDF: primero el original y después la versión nueva"
                    : "Pulsa «Comparar»") { elegir() }
                    .disabled(trabajando)
            }
            Divider()
            HStack {
                if trabajando {
                    ProgressView().controlSize(.small)
                    Text(progreso.isEmpty ? "Trabajando…" : progreso)
                } else {
                    AvisoTarea(estado: estado)
                }
                Spacer()
                if trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
                Button("Guardar informe…", action: guardarInforme)
                    .disabled(resultado == nil || trabajando)
                Button("Comparar", action: comparar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(antes == nil || despues == nil || trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            colocar(soloPDF(urls))
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Comparar PDF")
    }

    private func ranura(_ titulo: String, url: URL?, poner: @escaping (URL) -> Void) -> some View {
        HStack {
            Text(titulo).foregroundStyle(.secondary)
            Text(url?.lastPathComponent ?? "Sin elegir")
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(url == nil ? .tertiary : .primary)
            Spacer()
            Button(url == nil ? "Elegir…" : "Cambiar…") {
                if let elegido = Dialogos.elegirPDF(varios: false).first {
                    poner(elegido)
                    resultado = nil
                    estado = .listo
                }
            }
            .disabled(trabajando)
        }
        .frame(maxWidth: .infinity)
    }

    private enum Lado { case antes, despues }

    private func columna(_ titulo: String, url: URL, resultado: ResultadoComparacion, lado: Lado) -> some View {
        let elegido = resultado.cambios.first { $0.id == seleccion }
        return VStack(spacing: 0) {
            Text(titulo).font(.headline).padding(6)
            VisorComparado(
                url: url,
                marcos: resultado.cambios.map { (id: $0.id, marcos: lado == .antes ? $0.marcosAntes : $0.marcosDespues) },
                color: lado == .antes ? .systemRed : .systemGreen,
                seleccion: seleccion,
                ancla: elegido.flatMap { lado == .antes ? $0.anclaAntes : $0.anclaDespues }
            )
        }
        .background(.background)
    }

    /// Del panel: con dos, original y nueva por orden; con uno, el hueco libre.
    private func elegir() {
        colocar(Dialogos.elegirPDF(varios: true))
    }

    private func colocar(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count >= 2 {
            antes = urls[0]
            despues = urls[1]
        } else if antes == nil {
            antes = urls[0]
        } else {
            despues = urls[0]
        }
        resultado = nil
        estado = .listo
    }

    private func comparar() {
        guard let antes, let despues else { return }
        estado = .trabajando
        progreso = ""
        seleccion = nil
        tarea = Task {
            do {
                let r = try await Comparador.comparar(antes, con: despues) { fase, hechas, total in
                    Task { @MainActor in progreso = total > 1 ? "\(fase): página \(hechas) de \(total)…" : "\(fase)…" }
                }
                resultado = r
                seleccion = r.cambios.first?.id
                if r.sinDiferencias {
                    estado = .hecho(mensaje: "No hay diferencias en el texto", archivos: [])
                } else {
                    let mensaje = r.cambios.count == 1 ? "1 cambio" : "\(r.cambios.count) cambios"
                    estado = r.reconocidas > 0
                        ? .hechoConAviso(mensaje: "\(mensaje). \(paginas(r.reconocidas)) se han leído como escaneo: algún cambio puede ser un error de lectura", archivos: [])
                        : .hecho(mensaje: mensaje, archivos: [])
                }
            } catch is CancellationError {
                estado = .fallo("Cancelado.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }

    private func guardarInforme() {
        guard let resultado, let antes, let despues,
              let destino = Dialogos.guardarPDF(nombre: "Comparación \(antes.nombreSinExtension) y \(despues.nombreSinExtension).pdf",
                                                en: despues.deletingLastPathComponent())
        else { return }
        estado = .trabajando
        progreso = "Creando el informe…"
        Task {
            do {
                try await enSegundoPlano { try Comparador.informe(resultado, antes: antes, despues: despues, en: destino) }
                estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)»", archivos: [destino])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}

// MARK: - Lista

private struct ListaCambios: View {
    let resultado: ResultadoComparacion
    @Binding var seleccion: Int?

    var body: some View {
        if resultado.sinDiferencias {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(.green)
                Text("No hay diferencias en el texto")
                Text("\(resultado.palabrasAntes) palabras en las dos versiones").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(resultado.cambios, selection: $seleccion) { cambio in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(cambio.id). \(cambio.nombreTipo) · \(cambio.textoPaginas)").font(.headline)
                    if !cambio.antes.isEmpty {
                        Text(cambio.antes).strikethrough().foregroundStyle(.red).lineLimit(3)
                    }
                    if !cambio.despues.isEmpty {
                        Text(cambio.despues).foregroundStyle(.green).lineLimit(3)
                    }
                }
                .padding(.vertical, 2)
                .tag(cambio.id)
            }
        }
    }
}

// MARK: - Visor

/// Un PDFView con los cambios pintados encima. Los marcos son de la página
/// como se ve; las notas de PDFKit van en el espacio de la página.
private struct VisorComparado: NSViewRepresentable {
    let url: URL
    let marcos: [(id: Int, marcos: [MarcoPagina])]
    let color: NSColor
    let seleccion: Int?
    let ancla: MarcoPagina?

    final class Coordinador {
        var url: URL?
        var notas: [PDFAnnotation] = []
        var pintado: [Int: [MarcoPagina]] = [:]
        var seleccion: Int?
    }

    func makeCoordinator() -> Coordinador { Coordinador() }

    func makeNSView(context: Context) -> PDFView {
        let vista = PDFView()
        vista.autoScales = true
        vista.displayMode = .singlePageContinuous
        vista.backgroundColor = .windowBackgroundColor
        return vista
    }

    func updateNSView(_ vista: PDFView, context: Context) {
        let c = context.coordinator
        if c.url != url {
            vista.document = PDFDocument(url: url)
            c.url = url
            c.notas = []
            c.pintado = [:]
            c.seleccion = nil
        }
        guard let documento = vista.document else { return }
        let actuales = Dictionary(marcos.map { ($0.id, $0.marcos) }, uniquingKeysWith: { a, _ in a })
        let cambiaSeleccion = c.seleccion != seleccion
        if actuales != c.pintado || cambiaSeleccion {
            for nota in c.notas { nota.page?.removeAnnotation(nota) }
            c.notas = []
            for (id, lista) in actuales {
                let elegido = id == seleccion
                for marco in lista {
                    guard let pagina = documento.page(at: marco.pagina) else { continue }
                    let enPagina = marco.rect.applying(pagina.transform(for: .cropBox).inverted())
                    let nota = PDFAnnotation(bounds: enPagina, forType: .square, withProperties: nil)
                    nota.interiorColor = color.withAlphaComponent(elegido ? 0.4 : 0.22)
                    nota.color = elegido ? .systemOrange : .clear
                    let borde = PDFBorder()
                    borde.lineWidth = elegido ? 2 : 0
                    nota.border = borde
                    nota.isReadOnly = true
                    pagina.addAnnotation(nota)
                    c.notas.append(nota)
                }
            }
            c.pintado = actuales
        }
        if cambiaSeleccion {
            c.seleccion = seleccion
            if let ancla, let pagina = documento.page(at: ancla.pagina) {
                let enPagina = ancla.rect.applying(pagina.transform(for: .cropBox).inverted())
                vista.go(to: enPagina.insetBy(dx: -60, dy: -120), on: pagina)
            }
        }
    }
}
