import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Diálogos del sistema para abrir y guardar. Sin sandbox, basta con los paneles de AppKit.
@MainActor
enum Dialogos {
    static func elegirPDF(varios: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = varios
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func elegirImagenes() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Documentos de Word, Excel, PowerPoint u OpenDocument (los que admite `ConversorOffice`).
    static func elegirOffice() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ConversorOffice.extensiones.keys.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func elegirHTML() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func guardarPDF(nombre: String, en carpeta: URL?) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = nombre
        panel.canCreateDirectories = true
        if let carpeta { panel.directoryURL = carpeta }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func elegirCarpeta(en carpeta: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Guardar aquí"
        if let carpeta { panel.directoryURL = carpeta }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func mostrarEnFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

/// Ejecuta una operación pesada fuera del hilo principal.
func enSegundoPlano<T: Sendable>(_ trabajo: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated) { try trabajo() }.value
}

/// Se queda solo con los PDF de lo que se suelta en la ventana.
func soloPDF(_ urls: [URL]) -> [URL] {
    urls.filter { (try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .pdf) ?? ($0.pathExtension.lowercased() == "pdf") }
}

/// Se queda con las imágenes (JPEG, PNG, HEIC, TIFF…) de lo que se suelta.
func soloImagenes(_ urls: [URL]) -> [URL] {
    urls.filter { (try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .image) ?? false }
}

/// Estado de una operación, común a todas las herramientas.
enum EstadoTarea: Equatable {
    case listo
    case trabajando
    case hecho(mensaje: String, archivos: [URL])
    /// Se guardó, pero con algo que conviene saber.
    case hechoConAviso(mensaje: String, archivos: [URL])
    case fallo(String)
}

/// Franja inferior con el resultado de la última operación.
struct AvisoTarea: View {
    let estado: EstadoTarea

    var body: some View {
        switch estado {
        case .listo:
            EmptyView()
        case .trabajando:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Trabajando…")
            }
        case let .hecho(mensaje, archivos):
            HStack {
                Label(mensaje, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                if !archivos.isEmpty {
                    Button("Mostrar en el Finder") { Dialogos.mostrarEnFinder(archivos) }
                }
            }
        case let .hechoConAviso(mensaje, archivos):
            HStack {
                Label(mensaje, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                Spacer()
                if !archivos.isEmpty {
                    Button("Mostrar en el Finder") { Dialogos.mostrarEnFinder(archivos) }
                }
            }
        case let .fallo(mensaje):
            Label(mensaje, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
    }
}

/// Franja inferior de cada herramienta: el progreso o el resultado a la
/// izquierda y, a la derecha, lo que se puede hacer con él. Sin nada que
/// contar no ocupa sitio.
struct BarraEstado<Informacion: View, Acciones: View>: View {
    @ViewBuilder let informacion: Informacion
    @ViewBuilder let acciones: Acciones

    init(@ViewBuilder informacion: () -> Informacion, @ViewBuilder acciones: () -> Acciones) {
        self.informacion = informacion()
        self.acciones = acciones()
    }

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: informacion) { textos in
                Group(subviews: acciones) { botones in
                    if !(textos.isEmpty && botones.isEmpty) {
                        Divider()
                        HStack {
                            textos
                            Spacer(minLength: 12)
                            botones
                        }
                        .padding(12)
                    }
                }
            }
        }
    }
}

extension BarraEstado where Acciones == EmptyView {
    init(@ViewBuilder informacion: () -> Informacion) {
        self.init(informacion: informacion) { EmptyView() }
    }
}

extension View {
    /// La acción de la herramienta: arriba a la derecha y destacada, siempre a
    /// la vista aunque la ventana sea estrecha. Va antes del `.toolbar` de la
    /// herramienta: los iconos que se añaden después quedan a su izquierda.
    func accionPrincipal(_ titulo: String, atajo: KeyboardShortcut = .defaultAction, desactivada: Bool,
                         accion: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button(titulo, action: accion)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(atajo)
                    .disabled(desactivada)
            }
            .visibilityPriority(.high)
        }
    }
}

/// Zona vacía donde soltar archivos o pulsar para elegirlos.
struct ZonaSoltar: View {
    let texto: String
    let elegir: () -> Void

    var body: some View {
        Button(action: elegir) {
            VStack(spacing: 12) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(texto).font(.title3)
                Text("Pulsa para elegir o arrastra aquí").foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(EstiloZona())
        .padding(20)
    }
}

/// Borde discontinuo con las esquinas de la ventana; se tiñe al pasar el ratón.
private struct EstiloZona: ButtonStyle {
    @State private var encima = false
    @Environment(\.isEnabled) private var activa

    private let forma = ConcentricRectangle(corners: .concentric(minimum: 16), isUniform: true)

    func makeBody(configuration: Configuration) -> some View {
        let resaltada = activa && (encima || configuration.isPressed)
        configuration.label
            .background(resaltada ? AnyShapeStyle(.tint.opacity(configuration.isPressed ? 0.12 : 0.06)) : AnyShapeStyle(.clear), in: forma)
            .overlay {
                forma.stroke(resaltada ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary),
                             style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
            }
            .contentShape(forma)
            .opacity(activa ? 1 : 0.6)
            .onHover { encima = $0 }
            .animation(.easeOut(duration: 0.15), value: resaltada)
    }
}

extension URL {
    var nombreSinExtension: String { deletingPathExtension().lastPathComponent }
}

/// «1 página», «3 páginas».
func paginas(_ n: Int) -> String { n == 1 ? "1 página" : "\(n) páginas" }
