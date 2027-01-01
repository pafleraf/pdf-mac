import PDFKit
import SwiftUI

/// Rejilla de miniaturas que comparten «Rotar páginas» y «Organizar páginas».
/// Los cambios se guardan como un plan y solo se aplican al guardar, en un archivo nuevo.
struct VistaPaginas: View {
    enum Modo { case rotar, organizar }

    struct Pagina: Identifiable, Hashable {
        let id = UUID()
        let original: Int
        var giro = 0
    }

    let modo: Modo

    @State private var origen: URL?
    @State private var documento: PDFDocument?
    @State private var sesion = Self.nuevaSesion([])
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control
    @State private var seleccion: Set<Pagina.ID> = []
    @State private var estado = EstadoTarea.listo

    private let columnas = [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 16)]

    /// Dos planes son iguales si dan el mismo PDF: girar cuatro veces es no girar.
    private static func nuevaSesion(_ plan: [Pagina]) -> SesionEdicion<[Pagina]> {
        SesionEdicion(plan) { resultado($0) == resultado($1) }
    }

    private static func resultado(_ plan: [Pagina]) -> [OperacionesPDF.PaginaPlan] {
        plan.map { OperacionesPDF.PaginaPlan(original: $0.original, giro: OperacionesPDF.normalizarGiro($0.giro)) }
    }

    private var paginasPlan: [Pagina] { sesion.actual }
    private var sePuedeGuardar: Bool { documento != nil && hayCambios && estado != .trabajando }

    var body: some View {
        VStack(spacing: 0) {
            contenido
            barraInferior
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .preguntaSinGuardar($pendiente, guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        .navigationTitle(modo == .rotar ? "Rotar páginas" : "Organizar páginas")
        .navigationSubtitle(origen?.lastPathComponent ?? "")
        .accionPrincipal("Guardar como…", atajo: KeyboardShortcut("s"),
                         desactivada: !sePuedeGuardar) { Task { await control.guardar(guardarCopia) } }
        .toolbar { barra }
        .onDeleteCommand {
            if modo == .organizar { borrarSeleccion() }
        }
    }

    @ViewBuilder
    private var contenido: some View {
        if documento != nil {
            ScrollView {
                LazyVGrid(columns: columnas, spacing: 18) {
                    ForEach(paginasPlan) { pagina in
                        celda(pagina)
                    }
                }
                .padding(20)
            }
            .background(.background.secondary)
            .onTapGesture { seleccion = [] }
        } else {
            ZonaSoltar(texto: "Elige un PDF") { abrir(Dialogos.elegirPDF(varios: false).first) }
        }
    }

    private var barraInferior: some View {
        BarraEstado {
            AvisoTarea(estado: estado)
        } acciones: {
            if documento != nil {
                Text(textoSeleccion).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Barra de herramientas

    @ToolbarContentBuilder
    private var barra: some ToolbarContent {
        ToolbarItemGroup {
            Button("Abrir…", systemImage: "folder") { abrir(Dialogos.elegirPDF(varios: false).first) }
                .disabled(estado == .trabajando)
            if documento != nil {
                Button("Girar a la izquierda", systemImage: "rotate.left") { girar(-90) }
                    .keyboardShortcut("l", modifiers: .command)
                Button("Girar a la derecha", systemImage: "rotate.right") { girar(90) }
                    .keyboardShortcut("r", modifiers: .command)
                if modo == .organizar {
                    Button("Mover antes", systemImage: "arrow.left") { mover(-1) }
                        .disabled(seleccion.isEmpty)
                    Button("Mover después", systemImage: "arrow.right") { mover(1) }
                        .disabled(seleccion.isEmpty)
                    Button("Borrar", systemImage: "trash", action: borrarSeleccion)
                        .disabled(seleccion.isEmpty || seleccion.count == paginasPlan.count)
                }
                Button("Volver al principio", systemImage: "arrow.counterclockwise") {
                    sesion.cambiar { $0 = original }
                    seleccion = []
                }
                .disabled(!hayCambios)
                .help("Deja las páginas como estaban al abrir el PDF")
                BotonesHistorial(sesion: sesion) { volver { $0.deshacer() } } rehacer: { volver { $0.rehacer() } }
            }
        }
    }

    // MARK: Celda

    private func celda(_ pagina: Pagina) -> some View {
        let elegida = seleccion.contains(pagina.id)
        let posicion = paginasPlan.firstIndex(of: pagina) ?? 0
        return VStack(spacing: 6) {
            MiniaturaPagina(documento: documento, indice: pagina.original - 1)
                .rotationEffect(.degrees(Double(pagina.giro)))
                // Tumbada, la página es más ancha que el marco: se encoge para que quepa.
                .scaleEffect(OperacionesPDF.normalizarGiro(pagina.giro) % 180 == 0 ? 1 : 0.8)
                .animation(.snappy, value: pagina.giro)
                .frame(width: 130, height: 150)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(elegida ? Color.accentColor.opacity(0.18) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(elegida ? Color.accentColor : .clear, lineWidth: 2))
            Text(etiqueta(pagina, posicion: posicion))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
        .onTapGesture { tocar(pagina) }
        .contextMenu { menu(pagina) }
        .modifier(Reordenable(activo: modo == .organizar, pagina: pagina, paginas: Binding { paginasPlan } set: { nuevo in sesion.cambiar { $0 = nuevo } }))
    }

    @ViewBuilder
    private func menu(_ pagina: Pagina) -> some View {
        Button("Girar a la izquierda") { girar(-90, en: [pagina.id]) }
        Button("Girar a la derecha") { girar(90, en: [pagina.id]) }
        if modo == .organizar {
            Divider()
            Button("Duplicar") {
                guard let i = paginasPlan.firstIndex(of: pagina) else { return }
                sesion.cambiar { $0.insert(Pagina(original: pagina.original, giro: pagina.giro), at: i + 1) }
            }
            Button("Borrar", role: .destructive) {
                guard paginasPlan.count > 1 else { return }
                sesion.cambiar { $0.removeAll { $0.id == pagina.id } }
                seleccion.remove(pagina.id)
            }
        }
    }

    private func etiqueta(_ pagina: Pagina, posicion: Int) -> String {
        var texto = "\(posicion + 1)"
        if modo == .organizar && pagina.original != posicion + 1 { texto += " (era \(pagina.original))" }
        if pagina.giro != 0 { texto += " · \(OperacionesPDF.normalizarGiro(pagina.giro))°" }
        return texto
    }

    // MARK: Acciones

    private var hayCambios: Bool {
        paginasPlan.map(\.original) != Array(1...max(1, documento?.pageCount ?? 1))
            || paginasPlan.contains { OperacionesPDF.normalizarGiro($0.giro) != 0 }
    }

    private var textoSeleccion: String {
        seleccion.isEmpty
            ? (modo == .rotar ? "Sin selección: se gira todo" : paginas(paginasPlan.count))
            : "\(seleccion.count) seleccionadas"
    }

    private func tocar(_ pagina: Pagina) {
        let modificadores = NSEvent.modifierFlags
        if modificadores.contains(.command) {
            if seleccion.contains(pagina.id) { seleccion.remove(pagina.id) } else { seleccion.insert(pagina.id) }
        } else if modificadores.contains(.shift), let ancla = paginasPlan.firstIndex(where: { seleccion.contains($0.id) }),
                  let destino = paginasPlan.firstIndex(of: pagina) {
            seleccion = Set(paginasPlan[min(ancla, destino)...max(ancla, destino)].map(\.id))
        } else {
            seleccion = [pagina.id]
        }
    }

    /// Sin selección, gira todas.
    private func girar(_ grados: Int, en ids: Set<Pagina.ID>? = nil) {
        let objetivo = ids ?? (seleccion.isEmpty ? Set(paginasPlan.map(\.id)) : seleccion)
        sesion.cambiar { plan in
            for i in plan.indices where objetivo.contains(plan[i].id) {
                // Se acumula sin normalizar para que la animación gire en el sentido pedido.
                plan[i].giro += grados
            }
        }
    }

    private func mover(_ paso: Int) {
        let indices = paginasPlan.indices.filter { seleccion.contains(paginasPlan[$0].id) }
        guard let primero = indices.first, let ultimo = indices.last else { return }
        if paso < 0, primero > 0 {
            sesion.cambiar { for i in indices { $0.swapAt(i, i - 1) } }
        } else if paso > 0, ultimo < paginasPlan.count - 1 {
            sesion.cambiar { for i in indices.reversed() { $0.swapAt(i, i + 1) } }
        }
    }

    private func borrarSeleccion() {
        guard !seleccion.isEmpty, seleccion.count < paginasPlan.count else { return }
        sesion.cambiar { $0.removeAll { seleccion.contains($0.id) } }
        seleccion = []
    }

    /// Las páginas como estaban al abrir el PDF.
    private var original: [Pagina] { (1...max(1, documento?.pageCount ?? 1)).map { Pagina(original: $0) } }

    private func volver(_ cambio: (inout SesionEdicion<[Pagina]>) -> Void) {
        cambio(&sesion)
        seleccion.formIntersection(paginasPlan.map(\.id))
    }

    private func abrir(_ url: URL?) {
        guard let url, estado != .trabajando else { return }
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        do {
            documento = try OperacionesPDF.abrir(url)
            origen = url
            sesion = Self.nuevaSesion(original)
            seleccion = []
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, sePuedeGuardar else { return false }
        let sufijo = modo == .rotar ? "girado" : "organizado"
        guard let destino = Dialogos.guardarPDF(nombre: "\(origen.nombreSinExtension)-\(sufijo).pdf",
                                                en: origen.deletingLastPathComponent()) else { return false }
        let puestas = paginasPlan, plan = Self.resultado(puestas)
        estado = .trabajando
        do {
            let total = try await enSegundoPlano { try OperacionesPDF.aplicar(plan, a: origen, en: destino) }
            sesion.seHaGuardado(puestas)
            estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)» con \(paginas(total))", archivos: [destino])
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}

/// Arrastrar una miniatura y soltarla sobre otra para reordenar (solo en Organizar).
/// La página arrastrada ocupa el sitio de la de destino.
private struct Reordenable: ViewModifier {
    let activo: Bool
    let pagina: VistaPaginas.Pagina
    @Binding var paginas: [VistaPaginas.Pagina]
    @State private var encima = false

    func body(content: Content) -> some View {
        if activo {
            content
                .draggable(pagina.id.uuidString)
                .overlay(alignment: .leading) {
                    if encima {
                        Capsule().fill(Color.accentColor).frame(width: 4).padding(.vertical, 8).offset(x: -10)
                    }
                }
                .dropDestination(for: String.self) { ids, _ in
                    guard let texto = ids.first, let id = UUID(uuidString: texto), id != pagina.id,
                          let desde = paginas.firstIndex(where: { $0.id == id }),
                          let hasta = paginas.firstIndex(of: pagina) else { return false }
                    withAnimation(.snappy) {
                        paginas.move(fromOffsets: [desde], toOffset: hasta > desde ? hasta + 1 : hasta)
                    }
                    return true
                } isTargeted: { encima = $0 }
        } else {
            content
        }
    }
}

/// MiniaturaPagina de una página, generada al aparecer en pantalla.
struct MiniaturaPagina: View {
    private struct Clave: Hashable {
        let documento: ObjectIdentifier?
        let indice: Int
    }

    let documento: PDFDocument?
    let indice: Int
    @State private var imagen: NSImage?

    var body: some View {
        Group {
            if let imagen {
                Image(nsImage: imagen)
                    .resizable()
                    .scaledToFit()
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: Clave(documento: documento.map(ObjectIdentifier.init), indice: indice)) {
            guard let pagina = documento?.page(at: indice) else { return }
            imagen = pagina.thumbnail(of: CGSize(width: 260, height: 300), for: .cropBox)
        }
    }
}
