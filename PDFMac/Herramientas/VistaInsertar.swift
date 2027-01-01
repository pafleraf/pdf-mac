import PDFKit
import SwiftUI

/// Mete páginas en blanco o de otro PDF, o intercala dos PDF escaneados por una cara.
struct VistaInsertar: View {
    private enum Modo: Hashable { case insertar, intercalar }

    /// Una página del resultado, con identidad propia: la misma se puede insertar dos veces.
    private struct Pieza: Identifiable, Hashable {
        let id = UUID()
        let hoja: Hoja
        let nueva: Bool
    }

    /// El PDF del que se van a elegir páginas.
    private struct Eleccion: Identifiable {
        let id = UUID()
        let url: URL
        let documento: PDFDocument
    }

    private struct Cara {
        let url: URL
        let documento: PDFDocument
    }

    @State private var modo = Modo.insertar
    @State private var estado = EstadoTarea.listo
    @Environment(ControlSalida.self) private var control

    // Insertar
    @State private var origen: URL?
    /// Los PDF abiertos, para las miniaturas.
    @State private var documentos: [URL: PDFDocument] = [:]
    @State private var sesion = Self.nuevaSesion([])
    @State private var pendiente: Salida?
    @State private var seleccion: Set<Pieza.ID> = []
    /// Dónde se inserta: cuántas páginas quedan delante.
    @State private var hueco = 0
    @State private var eligiendoBlancas = false
    @State private var cuantasBlancas = 1
    @State private var eleccion: Eleccion?

    // Intercalar
    @State private var anversos: Cara?
    @State private var reversos: Cara?
    @State private var alReves = true

    private let columnas = [GridItem(.adaptive(minimum: 160, maximum: 200), spacing: 0)]

    private static func nuevaSesion(_ piezas: [Pieza]) -> SesionEdicion<[Pieza]> {
        SesionEdicion(piezas) { $0.map(\.hoja) == $1.map(\.hoja) }
    }

    private var piezas: [Pieza] { sesion.actual }
    private var nuevas: Int { piezas.count(where: \.nueva) }
    private var sePuedeGuardar: Bool { origen != nil && nuevas > 0 && estado != .trabajando }
    private var quitables: Set<Pieza.ID> { Set(piezas.filter { $0.nueva && seleccion.contains($0.id) }.map(\.id)) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Modo", selection: $modo) {
                Text("Insertar páginas").tag(Modo.insertar)
                Text("Intercalar anversos y reversos").tag(Modo.intercalar)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(estado == .trabajando)
            .padding(.vertical, 10)
            Divider()
            if modo == .insertar { insertar } else { intercalar }
            barraInferior
        }
        .dropDestination(for: URL.self) { urls, _ in
            soltar(soloPDF(urls))
            return true
        }
        .preguntaSinGuardar($pendiente, guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        .navigationTitle("Insertar páginas")
        .navigationSubtitle(modo == .insertar ? origen?.lastPathComponent ?? "" : "")
        .accionPrincipal("Guardar como…", atajo: KeyboardShortcut("s"),
                         desactivada: modo == .insertar ? !sePuedeGuardar : mezcla.isEmpty || estado == .trabajando) {
            Task {
                if modo == .insertar { await control.guardar(guardarCopia) } else { await guardarMezcla() }
            }
        }
        .toolbar { if modo == .insertar { barra } }
        .onDeleteCommand { if modo == .insertar { quitar(quitables) } }
        .onChange(of: modo) { if estado != .trabajando { estado = .listo } }
        .onChange(of: alReves) { estado = .listo }
        .sheet(item: $eleccion) { elegido in
            HojaRango(nombre: elegido.url.lastPathComponent, total: elegido.documento.pageCount, donde: textoHueco) { numeros in
                documentos[elegido.url] = elegido.documento
                meter(numeros.map { .pagina(elegido.url, $0) })
            }
        }
    }

    // MARK: Insertar

    @ViewBuilder
    private var insertar: some View {
        if origen != nil {
            ScrollView {
                LazyVGrid(columns: columnas, spacing: 18) {
                    ForEach(Array(piezas.enumerated()), id: \.element.id) { i, pieza in
                        HStack(spacing: 0) {
                            BotonHueco(elegido: hueco == i, ayuda: i == 0 ? "Insertar al principio" : "Insertar entre la \(i) y la \(i + 1)") { elegirHueco(i) }
                            celda(pieza, posicion: i)
                        }
                    }
                    HStack(spacing: 0) {
                        BotonHueco(elegido: hueco == piezas.count, ayuda: "Insertar al final") { elegirHueco(piezas.count) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(20)
            }
            .background(.background.secondary)
            .disabled(estado == .trabajando)
        } else {
            ZonaSoltar(texto: "Elige el PDF en el que quieres insertar páginas") { abrir(Dialogos.elegirPDF(varios: false).first) }
        }
    }

    private func celda(_ pieza: Pieza, posicion: Int) -> some View {
        CeldaHoja(hoja: pieza.hoja, documento: documento(pieza.hoja), texto: etiqueta(pieza, posicion: posicion),
                  nueva: pieza.nueva, elegida: seleccion.contains(pieza.id))
            .contentShape(Rectangle())
            .onTapGesture { tocar(pieza, posicion: posicion) }
            .accessibilityAddTraits(seleccion.contains(pieza.id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { tocar(pieza, posicion: posicion) }
            .contextMenu {
                Button("Insertar antes") { elegirHueco(posicion) }
                Button("Insertar después") { elegirHueco(posicion + 1) }
                if pieza.nueva {
                    Divider()
                    Button("Quitar", role: .destructive) { quitar(seleccion.contains(pieza.id) ? quitables : [pieza.id]) }
                }
            }
    }

    private func etiqueta(_ pieza: Pieza, posicion: Int) -> String {
        guard pieza.nueva else { return "\(posicion + 1)" }
        switch pieza.hoja {
        case .blanca: return "\(posicion + 1) · en blanco"
        case let .pagina(url, n): return "\(posicion + 1) · \(url.nombreSinExtension), pág. \(n)"
        }
    }

    private func documento(_ hoja: Hoja) -> PDFDocument? {
        if case let .pagina(url, _) = hoja { documentos[url] } else { nil }
    }

    @ToolbarContentBuilder
    private var barra: some ToolbarContent {
        ToolbarItemGroup {
            Button("Abrir…", systemImage: "folder") { abrir(Dialogos.elegirPDF(varios: false).first) }
                .disabled(estado == .trabajando)
            if origen != nil {
                Button("En blanco", systemImage: "doc.badge.plus") { eligiendoBlancas = true }
                    .help("Insertar páginas en blanco")
                    .disabled(estado == .trabajando)
                    .popover(isPresented: $eligiendoBlancas, arrowEdge: .bottom) { panelBlancas }
                Button("De otro PDF…", systemImage: "doc.on.doc") { elegirOtro(Dialogos.elegirPDF(varios: false).first) }
                    .help("Insertar páginas de otro PDF")
                    .disabled(estado == .trabajando)
                Button("Quitar", systemImage: "trash") { quitar(quitables) }
                    .help("Quitar las páginas insertadas que estén seleccionadas")
                    .disabled(quitables.isEmpty || estado == .trabajando)
                BotonesHistorial(sesion: sesion, activos: estado != .trabajando) { volver { $0.deshacer() } } rehacer: { volver { $0.rehacer() } }
            }
        }
    }

    private var panelBlancas: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("Páginas en blanco: \(cuantasBlancas)", value: $cuantasBlancas, in: 1...100).monospacedDigit()
            Text("\(textoHueco), con el tamaño de la página de al lado.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Insertar") {
                    eligiendoBlancas = false
                    meter(Array(repeating: .blanca(tamanoVecina), count: cuantasBlancas))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var textoHueco: String {
        hueco == 0 ? "Al principio" : hueco >= piezas.count ? "Al final" : "Entre la página \(hueco) y la \(hueco + 1)"
    }

    /// El de la página de delante o, al principio, el de la primera.
    private var tamanoVecina: CGSize {
        switch piezas[max(0, hueco - 1)].hoja {
        case let .blanca(tamano): tamano
        case let .pagina(url, n): documentos[url]?.page(at: n - 1).map(TamanoPagina.tamanoVisible) ?? CGSize(width: 595, height: 842)
        }
    }

    // MARK: Intercalar

    private var mezcla: [Hoja] {
        guard let a = anversos, let b = reversos else { return [] }
        return InsertarPaginas.intercalar(a.url, paginas: a.documento.pageCount, con: b.url, paginas: b.documento.pageCount, alReves: alReves)
    }

    private var intercalar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                fila("Anversos (la cara de delante)", $anversos)
                fila("Reversos (la cara de detrás)", $reversos)
                Toggle(isOn: $alReves) {
                    Text("Los reversos están al revés")
                    Text("Es lo que pasa si escaneas todas las caras de delante, das la vuelta al taco y escaneas las de detrás.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let a = anversos?.documento.pageCount, let b = reversos?.documento.pageCount, a != b {
                    Label("\(a) de delante y \(b) de detrás: no son las mismas. Las que sobran van al final, pero si falta una hoja las demás pueden quedar mal emparejadas.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(20)
            .disabled(estado == .trabajando)
            Divider()
            if mezcla.isEmpty {
                ContentUnavailableView("Elige los dos PDF", systemImage: "rectangle.stack.badge.plus",
                                       description: Text("Aquí verás las páginas ya alternadas."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columnas, spacing: 18) {
                        ForEach(Array(mezcla.enumerated()), id: \.offset) { i, hoja in
                            if case let .pagina(url, n) = hoja {
                                let delante = url == anversos?.url
                                CeldaHoja(hoja: hoja, documento: delante ? anversos?.documento : reversos?.documento,
                                          texto: "\(i + 1) · \(delante ? "anverso" : "reverso") \(n)", nueva: !delante, elegida: false)
                            }
                        }
                    }
                    .padding(20)
                }
                .background(.background.secondary)
            }
        }
    }

    private func fila(_ titulo: String, _ cara: Binding<Cara?>) -> some View {
        LabeledContent(titulo) {
            HStack {
                if let c = cara.wrappedValue {
                    Text("\(c.url.lastPathComponent) · \(paginas(c.documento.pageCount))").lineLimit(1).truncationMode(.middle)
                }
                Button(cara.wrappedValue == nil ? "Elegir…" : "Cambiar…") { poner(Dialogos.elegirPDF(varios: false).first, en: cara) }
            }
        }
    }

    private func poner(_ url: URL?, en cara: Binding<Cara?>) {
        guard let url else { return }
        do {
            cara.wrappedValue = Cara(url: url, documento: try OperacionesPDF.abrir(url))
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    // MARK: Barra inferior

    private var barraInferior: some View {
        BarraEstado {
            AvisoTarea(estado: estado)
        } acciones: {
            if modo == .insertar, origen != nil {
                Text("\(paginas(piezas.count))\(nuevas == 0 ? "" : nuevas == 1 ? ", 1 nueva" : ", \(nuevas) nuevas") · Insertar: \(textoHueco.prefix(1).lowercased() + textoHueco.dropFirst())")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else if modo == .intercalar, !mezcla.isEmpty {
                Text(paginas(mezcla.count)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Acciones

    private func soltar(_ urls: [URL]) {
        guard estado != .trabajando, let primero = urls.first else { return }
        if modo == .insertar {
            // Con un PDF ya abierto, el que se suelta es el que se inserta.
            if origen == nil { abrir(primero) } else { elegirOtro(primero) }
        } else if urls.count > 1 {
            poner(urls[0], en: $anversos)
            poner(urls[1], en: $reversos)
        } else {
            poner(primero, en: anversos == nil ? $anversos : $reversos)
        }
    }

    private func elegirHueco(_ i: Int) {
        hueco = i
        seleccion = []
    }

    /// Lo siguiente que se inserte va detrás de la página pulsada.
    private func tocar(_ pieza: Pieza, posicion: Int) {
        let teclas = NSEvent.modifierFlags
        if teclas.contains(.command) {
            if seleccion.remove(pieza.id) == nil { seleccion.insert(pieza.id) }
        } else if teclas.contains(.shift), let ancla = piezas.firstIndex(where: { seleccion.contains($0.id) }) {
            seleccion = Set(piezas[min(ancla, posicion)...max(ancla, posicion)].map(\.id))
        } else {
            seleccion = [pieza.id]
        }
        hueco = posicion + 1
    }

    private func meter(_ hojas: [Hoja]) {
        let puestas = hojas.map { Pieza(hoja: $0, nueva: true) }
        sesion.cambiar { $0.insert(contentsOf: puestas, at: hueco) }
        hueco += puestas.count
        seleccion = Set(puestas.map(\.id))
        estado = .listo
    }

    private func quitar(_ ids: Set<Pieza.ID>) {
        guard !ids.isEmpty, estado != .trabajando else { return }
        let antes = piezas.prefix(hueco).count { ids.contains($0.id) }
        sesion.cambiar { $0.removeAll { ids.contains($0.id) } }
        hueco -= antes
        seleccion = []
    }

    private func volver(_ cambio: (inout SesionEdicion<[Pieza]>) -> Void) {
        cambio(&sesion)
        seleccion.formIntersection(piezas.map(\.id))
        hueco = min(hueco, piezas.count)
    }

    private func elegirOtro(_ url: URL?) {
        guard let url else { return }
        do {
            eleccion = Eleccion(url: url, documento: try OperacionesPDF.abrir(url))
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func abrir(_ url: URL?) {
        guard let url, estado != .trabajando else { return }
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        do {
            let documento = try OperacionesPDF.abrir(url)
            documentos = [url: documento]
            origen = url
            sesion = Self.nuevaSesion((1...documento.pageCount).map { Pieza(hoja: .pagina(url, $0), nueva: false) })
            seleccion = []
            hueco = documento.pageCount
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, sePuedeGuardar else { return false }
        let puestas = piezas
        guard await guardar(puestas.map(\.hoja), principal: origen, sufijo: "con-paginas") else { return false }
        sesion.seHaGuardado(puestas)
        return true
    }

    private func guardarMezcla() async {
        guard let anversos, !mezcla.isEmpty, estado != .trabajando else { return }
        _ = await control.guardar { await guardar(mezcla, principal: anversos.url, sufijo: "intercalado") }
    }

    private func guardar(_ hojas: [Hoja], principal: URL, sufijo: String) async -> Bool {
        guard let destino = Dialogos.guardarPDF(nombre: "\(principal.nombreSinExtension)-\(sufijo).pdf",
                                                en: principal.deletingLastPathComponent()) else { return false }
        estado = .trabajando
        do {
            let avisos = try await Task.detached { try await InsertarPaginas.guardar(hojas, principal: principal, en: destino) }.value
            let mensaje = "Guardado «\(destino.lastPathComponent)» con \(paginas(hojas.count))"
            estado = avisos.isEmpty ? .hecho(mensaje: mensaje, archivos: [destino])
                : .hechoConAviso(mensaje: "\(mensaje). \(avisos.comoFrase)", archivos: [destino])
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}

/// El sitio entre dos páginas. El elegido queda marcado.
private struct BotonHueco: View {
    let elegido: Bool
    let ayuda: String
    let elegir: () -> Void
    @State private var encima = false

    var body: some View {
        Button(action: elegir) {
            ZStack {
                Capsule().fill(Color.accentColor).frame(width: 3).opacity(elegido ? 1 : encima ? 0.4 : 0)
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(.white, Color.accentColor)
                    .opacity(elegido || encima ? 1 : 0)
            }
            .frame(width: 20, height: 162)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { encima = $0 }
        .help(ayuda)
        .accessibilityLabel(ayuda)
        .accessibilityAddTraits(elegido ? .isSelected : [])
    }
}

/// MiniaturaPagina con su número y, si es nueva, de dónde viene.
private struct CeldaHoja: View {
    let hoja: Hoja
    let documento: PDFDocument?
    let texto: String
    let nueva: Bool
    let elegida: Bool

    var body: some View {
        VStack(spacing: 6) {
            Group {
                switch hoja {
                case let .blanca(tamano):
                    Rectangle()
                        .fill(.white)
                        .aspectRatio(tamano.width / max(1, tamano.height), contentMode: .fit)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                case let .pagina(_, n):
                    MiniaturaPagina(documento: documento, indice: n - 1)
                }
            }
            .frame(width: 120, height: 150)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(elegida ? Color.accentColor.opacity(0.18) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(elegida ? Color.accentColor : .clear, lineWidth: 2))
            Text(texto)
                .font(.caption)
                .foregroundStyle(nueva ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 132)
                .help(texto)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Página \(texto)")
    }
}

/// Pregunta qué páginas del otro PDF se insertan.
private struct HojaRango: View {
    let nombre: String
    let total: Int
    let donde: String
    let insertar: ([Int]) -> Void
    @State private var todas = true
    @State private var rango = ""
    @Environment(\.dismiss) private var cerrar

    private var elegidas: Result<[Int], Rangos.Error> {
        if todas { return .success(Array(1...total)) }
        do throws(Rangos.Error) {
            return .success(try Rangos.interpretar(rango, total: total).flatMap(Array.init))
        } catch {
            return .failure(error)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Insertar páginas de «\(nombre)»").font(.headline).lineLimit(2)
            Picker("Páginas", selection: $todas) {
                Text("Todas (\(total))").tag(true)
                Text("Solo estas:").tag(false)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            TextField("Páginas", text: $rango, prompt: Text("Por ejemplo: 1-3, 5"))
                .textFieldStyle(.roundedBorder)
                .onChange(of: rango) { if !rango.isEmpty { todas = false } }
            Group {
                if case let .failure(error) = elegidas, !rango.isEmpty {
                    Text(error.localizedDescription).foregroundStyle(.red)
                } else if case let .success(numeros) = elegidas {
                    Text("\(donde): \(paginas(numeros.count)).").foregroundStyle(.secondary)
                } else {
                    Text("Escribe las páginas que quieres.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { cerrar() }.keyboardShortcut(.cancelAction)
                Button("Insertar") {
                    guard case let .success(numeros) = elegidas else { return }
                    insertar(numeros)
                    cerrar()
                }
                .keyboardShortcut(.defaultAction)
                .disabled((try? elegidas.get()) == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
