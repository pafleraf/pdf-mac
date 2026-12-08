import ImageIO
import SwiftUI

struct VistaImagenAPDF: View {
    private struct Entrada: Identifiable, Hashable {
        let id = UUID()
        let url: URL
    }

    @State private var entradas: [Entrada] = []
    @State private var seleccion: Set<Entrada.ID> = []
    @State private var estado = EstadoTarea.listo
    @State private var opciones = Conversiones.OpcionesPagina()
    @State private var cancelacion: Cancelacion?

    var body: some View {
        VStack(spacing: 0) {
            if entradas.isEmpty {
                ZonaSoltar(texto: "Elige las imágenes que quieres pasar a PDF") { anadir(Dialogos.elegirImagenes()) }
            } else {
                HSplitView {
                    lista.frame(minWidth: 260)
                    ajustes.frame(minWidth: 240, idealWidth: 280, maxWidth: 320)
                }
            }
            Divider()
            barraInferior
        }
        .dropDestination(for: URL.self) { urls, _ in
            anadir(soloImagenes(urls))
            return true
        }
        .navigationTitle("Imagen a PDF")
        .toolbar {
            ToolbarItemGroup {
                Button("Añadir", systemImage: "plus") { anadir(Dialogos.elegirImagenes()) }
                Button("Quitar", systemImage: "minus", action: quitarSeleccion)
                    .disabled(seleccion.isEmpty)
            }
        }
    }

    private var lista: some View {
        List(selection: $seleccion) {
            ForEach(entradas) { entrada in
                HStack {
                    Miniatura(url: entrada.url)
                    Text(entrada.url.lastPathComponent)
                }
                .padding(.vertical, 2)
            }
            .onMove { entradas.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { entradas.remove(atOffsets: $0) }
        }
        .onDeleteCommand(perform: quitarSeleccion)
    }

    private var ajustes: some View {
        Form {
            Picker("Tamaño de página", selection: $opciones.tamano) {
                ForEach(Conversiones.TamanoPagina.allCases) { Text($0.nombre).tag($0) }
            }
            Picker("Margen", selection: $opciones.margen) {
                ForEach(Conversiones.Margen.allCases) { Text($0.nombre).tag($0) }
            }
            Text(explicacion)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
    }

    private var explicacion: String {
        let comun = "Los JPEG y PNG entran sin recomprimir; las fotos HEIC se pasan a JPEG."
        return opciones.tamano == .ajustado
            ? "Cada página mide lo que la imagen. \(comun)"
            : "La página se pone apaisada si la imagen lo es, y la imagen se reduce si no cabe. \(comun)"
    }

    private var barraInferior: some View {
        HStack {
            AvisoTarea(estado: estado)
            Spacer()
            if !entradas.isEmpty {
                Text(entradas.count == 1 ? "1 imagen" : "\(entradas.count) imágenes").foregroundStyle(.secondary)
            }
            if let cancelacion, estado == .trabajando {
                Button("Cancelar") { cancelacion.cancelar() }
            }
            Button("Crear PDF", action: crear)
                .keyboardShortcut(.defaultAction)
                .disabled(entradas.isEmpty || estado == .trabajando)
        }
        .padding(12)
    }

    private func anadir(_ urls: [URL]) {
        entradas.append(contentsOf: urls.map { Entrada(url: $0) })
        estado = .listo
    }

    private func quitarSeleccion() {
        entradas.removeAll { seleccion.contains($0.id) }
        seleccion = []
    }

    private func crear() {
        let origenes = entradas.map(\.url)
        guard let primera = origenes.first else { return }
        let nombre = origenes.count == 1 ? "\(primera.nombreSinExtension).pdf" : "Imágenes.pdf"
        guard let destino = Dialogos.guardarPDF(nombre: nombre, en: primera.deletingLastPathComponent()) else { return }
        let opciones = opciones
        let senal = Cancelacion()
        cancelacion = senal
        estado = .trabajando
        Task {
            do {
                let total = try await enSegundoPlano {
                    try Conversiones.imagenesAPDF(origenes, opciones: opciones, en: destino, cancelacion: senal)
                }
                estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)» con \(paginas(total))", archivos: [destino])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            cancelacion = nil
        }
    }
}

/// Miniatura pequeña leída con ImageIO: no carga la foto entera y respeta la orientación.
private struct Miniatura: View {
    let url: URL
    @State private var imagen: CGImage?

    var body: some View {
        Group {
            if let imagen {
                Image(decorative: imagen, scale: 2).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 36, height: 36)
        .task(id: url) {
            let url = url
            imagen = try? await enSegundoPlano { Miniatura.leer(url) }
        }
    }

    nonisolated static func leer(_ url: URL) -> CGImage? {
        guard let fuente = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(fuente, CGImageSourceGetPrimaryImageIndex(fuente), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 72,
        ] as CFDictionary)
    }
}
