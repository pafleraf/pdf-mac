import SwiftUI

struct VistaPrincipal: View {
    /// Para que la app sepa de esta ventana al salir.
    var alAbrir: (ControlSalida) -> Void = { _ in }
    @State private var control = ControlSalida()
    @State private var estadoMotor = "Buscando Ghostscript…"
    @State private var ruta: [Herramienta] = []
    @State private var busqueda = ""
    @State private var columnas = NavigationSplitViewVisibility.all
    /// Cómo estaba la barra lateral al entrar en una herramienta, para dejarla igual al volver.
    @State private var columnasAntes: NavigationSplitViewVisibility?
    /// Categoría elegida en la barra lateral; vacío es «Todos». Se recuerda entre aperturas.
    @AppStorage("categoriaElegida") private var elegida = ""

    private var categoria: Categoria? { Categoria(rawValue: elegida) }
    private var buscando: Bool { !busqueda.trimmingCharacters(in: .whitespaces).isEmpty }
    /// La búsqueda mira en todas las categorías.
    private var visibles: [Herramienta] { buscando ? Herramienta.buscar(busqueda) : Herramienta.lista(categoria) }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnas) {
            barraLateral
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
                // Con ella abierta, algunas herramientas no caben en una ventana estrecha. Se sale con «Atrás».
                .toolbar(removing: ruta.isEmpty ? nil : .sidebarToggle)
        } detail: {
            NavigationStack(path: $ruta) {
                inicio
                    .navigationDestination(for: Herramienta.self) { herramienta in
                        switch herramienta {
                        case .comprimir: VistaComprimir()
                        case .reparar: VistaReparar()
                        case .unir: VistaUnir()
                        case .dividir: VistaDividir()
                        case .rotar: VistaPaginas(modo: .rotar)
                        case .organizar: VistaPaginas(modo: .organizar)
                        case .insertar: VistaInsertar()
                        case .hojas: VistaHojas()
                        case .pdfAImagen: VistaPDFAImagen()
                        case .extraerImagenes: VistaExtraerImagenes()
                        case .imagenAPDF: VistaImagenAPDF()
                        case .officeAPDF: VistaOfficeAPDF()
                        case .htmlAPDF: VistaHTMLAPDF()
                        case .pdfAMarkdown: VistaPDFAMarkdown()
                        case .tablas: VistaTablas()
                        case .pdfAWord: VistaPDFAWord()
                        case .traducir: VistaTraducir()
                        case .censurar: VistaCensurar()
                        case .limpiar: VistaLimpiar()
                        case .ocr: VistaOCR()
                        case .lotes: VistaLotes()
                        case .marcaDeAgua: VistaMarcaDeAgua()
                        case .numerar: VistaNumerar()
                        case .recortar: VistaRecortar()
                        case .tamano: VistaTamano()
                        case .mejorarEscaneos: VistaEscaneos()
                        case .marcadores: VistaMarcadores()
                        case .rellenar: VistaRellenar()
                        case .crearFormulario: VistaCrearFormulario()
                        case .editarTexto: VistaEditarTexto()
                        case .anadirTexto: VistaAnadir()
                        case .proteger: VistaContrasena()
                        case .pdfA: VistaPDFA()
                        case .comparar: VistaComparar()
                        case .anotar: VistaAnotar()
                        case .firmar: VistaFirmar()
                        case .certificado: VistaCertificado()
                        }
                    }
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .background(VigilarVentana(control: control))
        .environment(control)
        .onAppear { alAbrir(control) }
        .onChange(of: ruta.isEmpty) { _, enInicio in
            // Dentro de una herramienta el sitio es para el PDF.
            withAnimation {
                if enInicio {
                    columnas = columnasAntes ?? columnas
                    columnasAntes = nil
                } else {
                    columnasAntes = columnas
                    columnas = .detailOnly
                }
            }
        }
        .task { await comprobarMotor() }
    }

    // MARK: Barra lateral

    private var barraLateral: some View {
        // Buscando no hay ninguna marcada, y así un clic en cualquiera lleva a ella.
        List(selection: Binding<String?> { buscando ? nil : elegida } set: { nueva in
            // Con la barra oculta (dentro de una herramienta) el cambio no viene de un clic: no se sale de ella.
            guard let nueva, ruta.isEmpty || columnas != .detailOnly else { return }
            control.salir {
                elegida = nueva
                busqueda = ""
                ruta = []
            }
        }) {
            Label("Todos", systemImage: "tray.full").tag("")
            Section("Categorías") {
                ForEach(Categoria.allCases) { Label($0.nombre, systemImage: $0.simbolo).tag($0.rawValue) }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(InfoApp.textoVersion)
                Text(estadoMotor)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: Herramientas

    private var inicio: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16)], spacing: 16) {
                ForEach(visibles) { herramienta in
                    Button { ruta.append(herramienta) } label: {
                        TarjetaHerramienta(herramienta: herramienta)
                    }
                    .buttonStyle(EstiloTarjeta())
                    .disabled(!herramienta.disponible)
                }
            }
            .padding(20)
        }
        .overlay {
            if visibles.isEmpty { ContentUnavailableView.search(text: busqueda) }
        }
        .navigationTitle(buscando ? "Resultados" : categoria?.nombre ?? "Todos")
        .navigationSubtitle(visibles.count == 1 ? "1 herramienta" : "\(visibles.count) herramientas")
        .searchable(text: $busqueda, prompt: "Buscar herramienta")
        // Return abre la primera.
        .onSubmit(of: .search) {
            if buscando, let primera = visibles.first { ruta.append(primera) }
        }
    }

    private func comprobarMotor() async {
        guard let motor = MotorGhostscript.localizar() else {
            estadoMotor = "Ghostscript no encontrado: instala con «brew install ghostscript»"
            return
        }
        do {
            estadoMotor = "Ghostscript \(try await motor.version())"
        } catch {
            estadoMotor = "Ghostscript no responde"
        }
    }
}

/// Versión de la app, leída de su configuración (`MARKETING_VERSION` en project.yml).
enum InfoApp {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    static var textoVersion: String { "Versión \(version) · en desarrollo" }
}

private struct TarjetaHerramienta: View {
    let herramienta: Herramienta

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: herramienta.simbolo)
                .font(.title)
                .foregroundStyle(.tint)
                // Los símbolos no miden lo mismo: así los nombres quedan a la misma altura.
                .frame(height: 30, alignment: .leading)
                .accessibilityHidden(true)
            Text(herramienta.nombre)
                .font(.headline)
            Text(herramienta.descripcion)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(16)
    }
}

/// Fondo de las tarjetas. Van en la capa del contenido, así que no llevan cristal.
private struct EstiloTarjeta: ButtonStyle {
    @State private var encima = false
    @Environment(\.isEnabled) private var activa

    private let forma = RoundedRectangle(cornerRadius: 16)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.quaternary.opacity(configuration.isPressed ? 1 : encima ? 0.75 : 0.4), in: forma)
            .contentShape(forma)
            .contentShape(.focusEffect, forma)
            .opacity(activa ? 1 : 0.6)
            .onHover { encima = $0 }
            .animation(.easeOut(duration: 0.12), value: encima)
    }
}

#Preview {
    VistaPrincipal()
}
