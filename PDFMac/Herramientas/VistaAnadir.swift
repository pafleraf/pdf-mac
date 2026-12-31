import PDFKit
import SwiftUI

/// Añadir texto: escribir, marcar casillas o poner imágenes, recuadros y
/// flechas en cualquier sitio de la página, y guardar una copia.
struct VistaAnadir: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var pagina = 0
    @State private var sesion = Self.nuevaSesion()
    @State private var seleccion: UUID?
    @State private var editando: UUID?
    /// nil: elegir y mover lo que ya está puesto.
    @State private var herramienta: Anadido.Clase? = .texto
    /// Cómo salen las cosas nuevas.
    @State private var estilo = Anadido(clase: .texto, pagina: 0, marco: .zero)
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control
    /// Cambia cada vez que se abre un PDF, para volver a dibujar la página aunque sea el mismo.
    @State private var apertura = 0
    @State private var estado = EstadoTarea.listo

    // Página.
    @State private var imagen: CGImage?
    @State private var visible = CGSize(width: 1, height: 1)
    @State private var errorPagina: String?
    /// Las imágenes ya leídas, para no decodificarlas en cada dibujo.
    @State private var imagenes: [UUID: CGImage] = [:]
    @State private var arrastre: Arrastre?
    @FocusState private var paginaActiva: Bool
    @FocusState private var escribiendo: Bool

    private enum Esquina { case arribaIzquierda, arribaDerecha, abajoIzquierda, abajoDerecha }

    private enum Arrastre {
        case mover(UUID, inicio: CGRect, yaElegido: Bool, movido: Bool)
        case esquina(UUID, inicio: Anadido, Esquina)
        case extremo(UUID, inicio: Anadido, final: Bool)
        case dibujar(UUID)
        case colocar
        case nada
    }

    private struct ClavePagina: Equatable { let url: URL; let pagina: Int; let apertura: Int }

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    panel(origen)
                        .frame(minWidth: 280, idealWidth: 310, maxWidth: 380)
                    zonaPagina(origen)
                        .frame(minWidth: 360)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF en el que quieres escribir") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                AvisoTarea(estado: estado)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = soloPDF(urls).first else { return false }
            abrir(url)
            return true
        }
        .preguntaSinGuardar($pendiente, guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        .navigationTitle("Añadir texto")
        .accionPrincipal("Guardar copia", atajo: KeyboardShortcut("s", modifiers: .command), desactivada: !sePuedeGuardar) { Task { await control.guardar(guardarCopia) } }
        .toolbar {
            ToolbarItemGroup {
                // Mientras se escribe, ⌘Z deshace lo tecleado en el propio texto.
                BotonesHistorial(sesion: sesion, activos: origen != nil && editando == nil) { volver { $0.deshacer() } } rehacer: { volver { $0.rehacer() } }
            }
        }
    }

    /// Un texto vacío a medio poner no cuenta como cambio.
    private static func nuevaSesion() -> SesionEdicion<[Anadido]> {
        SesionEdicion([]) { utiles($0) == utiles($1) }
    }

    private static func utiles(_ lista: [Anadido]) -> [Anadido] { lista.filter { !($0.clase == .texto && $0.texto.isEmpty) } }

    /// Lo que hay puesto. Antes de cambiarlo hay que llamar a `sesion.apuntar`.
    private var anadidos: [Anadido] {
        get { sesion.actual }
        nonmutating set { sesion.actual = newValue }
    }

    private var utiles: [Anadido] { Self.utiles(anadidos) }
    private var sePuedeGuardar: Bool { origen != nil && !utiles.isEmpty && estado != .trabajando }
    private var seleccionado: Anadido? { anadidos.first { $0.id == seleccion } }

    // MARK: Panel

    private func panel(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(paginas(total))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }.disabled(estado == .trabajando)
                    }
                }
            }
            Section("Qué poner") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                    botonHerramienta(nil, nombre: "Elegir y mover", simbolo: "cursorarrow")
                    ForEach(Anadido.Clase.allCases) { botonHerramienta($0, nombre: $0.nombre, simbolo: $0.simbolo) }
                }
                Text(ayuda).font(.callout).foregroundStyle(.secondary)
            }
            estiloSeccion
            Section("Añadido (\(utiles.count))") {
                if utiles.isEmpty {
                    Text("Nada todavía.").foregroundStyle(.secondary)
                } else {
                    ForEach(utiles) { a in
                        Button {
                            terminarEdicion()
                            pagina = a.pagina
                            seleccion = a.id
                            herramienta = nil
                        } label: {
                            HStack {
                                Image(systemName: a.clase.simbolo).frame(width: 18)
                                Text(descripcion(a)).lineLimit(1)
                                Spacer()
                                Text("pág. \(a.pagina + 1)").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                        .background(a.id == seleccion ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 4))
                    }
                }
                Button("Borrar lo elegido", role: .destructive, action: borrarSeleccion)
                    .disabled(seleccion == nil)
            }
            if anadidos.contains(where: { $0.clase == .tapar }) {
                Section {
                    Label("«Tapar en blanco» solo lo oculta: lo de debajo sigue en el archivo y se puede copiar. Para quitar datos de verdad, usa Censurar PDF.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func botonHerramienta(_ clase: Anadido.Clase?, nombre: String, simbolo: String) -> some View {
        Button {
            terminarEdicion()
            herramienta = clase
            if clase != nil { seleccion = nil }
        } label: {
            Label(nombre, systemImage: simbolo)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .background(herramienta == clase ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.08),
                            in: .rect(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var ayuda: String {
        switch herramienta {
        case nil: "Haz clic en algo para elegirlo; arrástralo para moverlo y tira de sus esquinas para cambiar el tamaño. Un segundo clic en un texto lo edita."
        case .texto: "Haz clic donde quieras escribir. Return hace otra línea; Esc o un clic fuera termina."
        case .si, .no: "Haz clic en cada casilla que quieras marcar."
        case .imagen: "Haz clic donde quieras la imagen y elígela."
        case .recuadro, .tapar: "Arrastra para dibujar el rectángulo."
        case .linea, .flecha: "Arrastra desde donde empieza hasta donde acaba."
        }
    }

    /// Lo que se puede cambiar de lo elegido o, si no hay nada elegido, de lo nuevo.
    @ViewBuilder private var estiloSeccion: some View {
        let clase = seleccionado?.clase ?? herramienta ?? .texto
        if clase != .imagen && clase != .tapar {
            Section(seleccionado == nil ? "Estilo de lo nuevo" : "Estilo de lo elegido") {
                Picker("Color", selection: valor(\.color)) {
                    ForEach(Anadido.Color.allCases) { Text($0.nombre).tag($0) }
                }
                .pickerStyle(.segmented)
                if clase == .texto {
                    LabeledContent("Tamaño") {
                        HStack {
                            Slider(value: valor(\.tamano), in: Anadidos.tamanos, step: 1)
                            Text("\(Int(seleccionado?.tamano ?? estilo.tamano)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                    }
                    Toggle("Negrita", isOn: valor(\.negrita))
                }
                if clase == .recuadro || clase.esLinea {
                    Picker("Grosor", selection: valor(\.grosor)) {
                        ForEach(Anadido.Grosor.allCases) { Text($0.nombre).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    /// Lee de lo elegido (o del estilo) y escribe en los dos.
    private func valor<T: Equatable>(_ clave: WritableKeyPath<Anadido, T>) -> Binding<T> {
        Binding {
            seleccionado?[keyPath: clave] ?? estilo[keyPath: clave]
        } set: { nuevo in
            estilo[keyPath: clave] = nuevo
            guard let i = anadidos.firstIndex(where: { $0.id == seleccion }), anadidos[i][keyPath: clave] != nuevo else { return }
            // Arrastrar el deslizador del tamaño es un solo cambio.
            sesion.apuntar((clave as AnyKeyPath) == \Anadido.tamano ? "tamano-\(anadidos[i].id)" : nil)
            anadidos[i][keyPath: clave] = nuevo
            anadidos[i] = Anadidos.ajustado(anadidos[i])
        }
    }

    private func descripcion(_ a: Anadido) -> String {
        guard a.clase == .texto else { return a.clase.nombre }
        return "«\(a.texto.replacingOccurrences(of: "\n", with: " "))»"
    }

    // MARK: Página

    private func zonaPagina(_ origen: URL) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { cambiarPagina(pagina - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(pagina == 0)
                Text("Página \(pagina + 1) de \(max(total, 1))").monospacedDigit()
                Button { cambiarPagina(pagina + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(pagina >= total - 1)
            }
            .padding(8)
            Group {
                if let imagen {
                    Image(decorative: imagen, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .overlay { capa }
                        .shadow(radius: 2)
                } else if let errorPagina {
                    Text(errorPagina).foregroundStyle(.orange).multilineTextAlignment(.center)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding([.horizontal, .bottom], 16)
        }
        .background(.background.secondary)
        .task(id: ClavePagina(url: origen, pagina: pagina, apertura: apertura)) { await cargarPagina(origen, pagina) }
    }

    private func cargarPagina(_ url: URL, _ indice: Int) async {
        do {
            let (nueva, tamano) = try await enSegundoPlano {
                guard let pagina = PDFDocument(url: url)?.page(at: indice) else { throw ErrorPDF.sinPaginas }
                return (try Conversiones.renderizar(pagina, numero: indice + 1, ppp: 144), Recorte.tamanoVisible(pagina))
            }
            guard !Task.isCancelled else { return }
            imagen = nueva
            visible = tamano
            errorPagina = nil
        } catch {
            guard !Task.isCancelled else { return }
            imagen = nil
            errorPagina = error.localizedDescription
        }
    }

    /// Ocupa justo la imagen de la página: sus coordenadas, por la escala, son las de la página.
    private var capa: some View {
        GeometryReader { geo in
            let escala = geo.size.width / visible.width
            let estos = anadidos.filter { $0.pagina == pagina }
            ZStack(alignment: .topLeading) {
                Canvas { contexto, tamano in
                    contexto.withCGContext { cg in
                        cg.translateBy(x: 0, y: tamano.height)
                        cg.scaleBy(x: escala, y: -escala)
                        for a in estos where a.id != editando {
                            Anadidos.dibujar(a, en: cg, alto: visible.height, imagen: imagenes[a.id])
                        }
                    }
                }
                if let elegido = estos.first(where: { $0.id == seleccion }), elegido.id != editando {
                    marcaSeleccion(elegido, escala: escala)
                }
                if let i = anadidos.firstIndex(where: { $0.id == editando && $0.pagina == pagina }) {
                    editor(i, escala: escala)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { arrastrando($0, escala: escala) }
                .onEnded { soltado($0, escala: escala) })
            .focusable()
            .focusEffectDisabled()
            .focused($paginaActiva)
            // La tecla de borrar llega como orden («deleteBackward:»), no como pulsación.
            .onDeleteCommand {
                guard editando == nil, seleccion != nil else { return }
                borrarSeleccion()
            }
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                guard editando == nil, seleccion != nil else { return .ignored }
                borrarSeleccion()
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { tecla in
                guard editando == nil, seleccion != nil else { return .ignored }
                let paso: CGFloat = tecla.modifiers.contains(.shift) ? 10 : 1
                let d: CGSize = switch tecla.key {
                case .leftArrow: CGSize(width: -paso, height: 0)
                case .rightArrow: CGSize(width: paso, height: 0)
                case .upArrow: CGSize(width: 0, height: -paso)
                default: CGSize(width: 0, height: paso)
                }
                empujar(d)
                return .handled
            }
            .onKeyPress(.escape) {
                // En el texto, Esc no llega como `onExitCommand`: sube hasta aquí.
                if editando != nil {
                    terminarEdicion()
                    activarPagina()
                    return .handled
                }
                guard seleccion != nil else { return .ignored }
                seleccion = nil
                return .handled
            }
        }
    }

    private func marcaSeleccion(_ a: Anadido, escala: CGFloat) -> some View {
        let r = a.limites
        let enVista = CGRect(x: r.minX * escala, y: r.minY * escala, width: r.width * escala, height: r.height * escala)
        return ZStack(alignment: .topLeading) {
            if !a.clase.esLinea {
                Path(enVista.insetBy(dx: -3, dy: -3))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            ForEach(Array(asas(a).enumerated()), id: \.offset) { _, punto in
                Rectangle()
                    .fill(.white)
                    .stroke(Color.accentColor, lineWidth: 1.5)
                    .frame(width: 8, height: 8)
                    .position(x: punto.x * escala, y: punto.y * escala)
            }
        }
        .allowsHitTesting(false)
    }

    private func editor(_ i: Int, escala: CGFloat) -> some View {
        let a = anadidos[i]
        let r = a.limites
        let texto = Binding {
            anadidos[i].texto
        } set: { nuevo in
            guard anadidos.indices.contains(i) else { return }
            anadidos[i].texto = nuevo
            anadidos[i] = Anadidos.ajustado(anadidos[i])
        }
        let ancho = max(r.width * escala + 24, 60), alto = r.height * escala + 8
        // TextEditor deja un margen de unos 5 puntos a la izquierda.
        return TextEditor(text: texto)
            .font(.custom(a.negrita ? "Helvetica-Bold" : "Helvetica", size: a.tamano * escala))
            .foregroundStyle(Color(cgColor: a.color.cg))
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .background(Color.accentColor.opacity(0.08))
            .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
            .frame(width: ancho, height: alto)
            // Con `position` se mueve también la zona que recibe los clics (con `offset`, no).
            .position(x: r.minX * escala - 5 + ancho / 2, y: r.minY * escala - 2 + alto / 2)
            .focused($escribiendo)
            .onAppear {
                // Después de que la página haya cogido el foco por el clic.
                paginaActiva = false
                DispatchQueue.main.async { escribiendo = true }
            }
            .onExitCommand { terminarEdicion() }
    }

    // MARK: Ratón

    /// Los puntos de las asas del añadido, en la página.
    private func asas(_ a: Anadido) -> [CGPoint] {
        if a.clase.esLinea { return [a.desde, a.hasta] }
        let r = a.limites
        if a.clase == .texto { return [CGPoint(x: r.maxX, y: r.midY)] }
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    private func enPagina(_ p: CGPoint, escala: CGFloat) -> CGPoint {
        CGPoint(x: min(max(p.x / escala, 0), visible.width), y: min(max(p.y / escala, 0), visible.height))
    }

    /// Lo que hay debajo del punto, empezando por lo de encima.
    private func elementoEn(_ p: CGPoint, escala: CGFloat) -> Anadido? {
        let margen = 5 / escala
        return anadidos.last { a in
            guard a.pagina == pagina else { return false }
            if a.clase.esLinea { return distancia(p, a.desde, a.hasta) <= margen + a.grosor.puntos }
            return a.limites.insetBy(dx: -margen, dy: -margen).contains(p)
        }
    }

    private func distancia(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let largo = dx * dx + dy * dy
        let t = largo == 0 ? 0 : min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / largo, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func arrastrando(_ valor: DragGesture.Value, escala: CGFloat) {
        let p0 = enPagina(valor.startLocation, escala: escala)
        let p = enPagina(valor.location, escala: escala)
        if arrastre == nil { empezar(en: p0, escala: escala) }
        guard let arrastre else { return }
        switch arrastre {
        case let .mover(id, inicio, yaElegido, movido):
            let d = CGSize(width: p.x - p0.x, height: p.y - p0.y)
            guard movido || hypot(d.width, d.height) > 1, let i = indice(id) else { return }
            if !movido {
                sesion.apuntar()
                self.arrastre = .mover(id, inicio: inicio, yaElegido: yaElegido, movido: true)
            }
            anadidos[i].marco.origin = dentro(inicio, movido: d)
        case let .esquina(id, inicio, esquina):
            guard let i = indice(id) else { return }
            anadidos[i] = redimensionado(inicio, esquina: esquina, hasta: p)
        case let .extremo(id, inicio, final):
            guard let i = indice(id) else { return }
            var nuevo = inicio
            if final {
                nuevo.marco.size = CGSize(width: p.x - inicio.desde.x, height: p.y - inicio.desde.y)
            } else {
                nuevo.marco = CGRect(origin: p, size: CGSize(width: inicio.hasta.x - p.x, height: inicio.hasta.y - p.y))
            }
            anadidos[i] = nuevo
        case let .dibujar(id):
            guard let i = indice(id) else { return }
            anadidos[i].marco.size = CGSize(width: p.x - p0.x, height: p.y - p0.y)
        case .colocar, .nada:
            break
        }
    }

    private func empezar(en p: CGPoint, escala: CGFloat) {
        // Un clic dentro del texto que se está escribiendo es para el texto.
        if let id = editando, let a = anadidos.first(where: { $0.id == id }),
           a.limites.insetBy(dx: -4 / escala, dy: -4 / escala).contains(p) {
            arrastre = .nada
            return
        }
        terminarEdicion()
        activarPagina()
        if let h = herramienta {
            if [.recuadro, .tapar, .linea, .flecha].contains(h) {
                sesion.apuntar()
                var nuevo = estilo
                nuevo.id = UUID()
                nuevo.clase = h
                nuevo.pagina = pagina
                nuevo.marco = CGRect(origin: p, size: .zero)
                anadidos.append(nuevo)
                seleccion = nuevo.id
                arrastre = .dibujar(nuevo.id)
                return
            }
            // Con texto o marcas, un clic encima de uno igual lo elige en vez de poner otro.
            guard let encima = elementoEn(p, escala: escala), encima.clase == h || (h == .texto && encima.clase == .texto) else {
                seleccion = nil
                arrastre = .colocar
                return
            }
        }
        // Las asas de lo elegido, antes que lo de debajo.
        if let elegido = seleccionado, elegido.pagina == pagina {
            let margen = 7 / escala
            for (n, asa) in asas(elegido).enumerated() where hypot(asa.x - p.x, asa.y - p.y) <= margen {
                sesion.apuntar()
                if elegido.clase.esLinea {
                    arrastre = .extremo(elegido.id, inicio: elegido, final: n == 1)
                } else if elegido.clase == .texto {
                    arrastre = .esquina(elegido.id, inicio: elegido, .abajoDerecha)
                } else {
                    let esquinas: [Esquina] = [.arribaIzquierda, .arribaDerecha, .abajoIzquierda, .abajoDerecha]
                    arrastre = .esquina(elegido.id, inicio: elegido, esquinas[n])
                }
                return
            }
        }
        if let encima = elementoEn(p, escala: escala) {
            let yaElegido = encima.id == seleccion
            seleccion = encima.id
            arrastre = .mover(encima.id, inicio: encima.marco, yaElegido: yaElegido, movido: false)
        } else {
            seleccion = nil
            arrastre = .nada
        }
    }

    /// Da el teclado a la página. Tras un panel (abrir imagen) el foco real se pierde
    /// aunque `paginaActiva` siga en `true`, y ponerlo otra vez a `true` no cambia nada.
    private func activarPagina() {
        guard paginaActiva else {
            paginaActiva = true
            return
        }
        paginaActiva = false
        DispatchQueue.main.async { paginaActiva = true }
    }

    private func soltado(_ valor: DragGesture.Value, escala: CGFloat) {
        defer { arrastre = nil }
        let p0 = enPagina(valor.startLocation, escala: escala)
        switch arrastre {
        case .colocar:
            if let h = herramienta { crear(h, en: p0) }
        case let .mover(id, _, yaElegido, movido):
            // Un segundo clic en un texto lo edita.
            // Con la herramienta de texto, basta un clic.
            if !movido, yaElegido || herramienta == .texto, let a = anadidos.first(where: { $0.id == id }), a.clase == .texto {
                sesion.apuntar()
                editando = id
            }
        case let .dibujar(id):
            guard let i = indice(id) else { return }
            var a = anadidos[i]
            let pequeno = abs(a.marco.width) < 3 && abs(a.marco.height) < 3
            if a.clase.esLinea {
                if pequeno { a.marco.size = CGSize(width: 100, height: 0) }
            } else {
                if pequeno { a.marco.size = CGSize(width: 120, height: 40) }
                a.marco = a.marco.standardized
            }
            anadidos[i] = a
        case .esquina, .extremo, .nada, nil:
            break
        }
    }

    private func indice(_ id: UUID) -> Int? { anadidos.firstIndex { $0.id == id } }

    /// El origen tras mover `marco`, sin que se salga de la página.
    private func dentro(_ marco: CGRect, movido d: CGSize) -> CGPoint {
        let r = marco.standardized
        let dx = min(max(d.width, -r.minX), visible.width - r.maxX)
        let dy = min(max(d.height, -r.minY), visible.height - r.maxY)
        return CGPoint(x: marco.origin.x + dx, y: marco.origin.y + dy)
    }

    private func redimensionado(_ a: Anadido, esquina: Esquina, hasta p: CGPoint) -> Anadido {
        var nuevo = a
        let r = a.limites
        if a.clase == .texto {
            nuevo.anchoLibre = false
            nuevo.marco.size.width = max(a.tamano * 2, p.x - r.minX)
            return Anadidos.ajustado(nuevo)
        }
        // La esquina contraria se queda quieta.
        let fija = switch esquina {
        case .arribaIzquierda: CGPoint(x: r.maxX, y: r.maxY)
        case .arribaDerecha: CGPoint(x: r.minX, y: r.maxY)
        case .abajoIzquierda: CGPoint(x: r.maxX, y: r.minY)
        case .abajoDerecha: CGPoint(x: r.minX, y: r.minY)
        }
        var ancho = max(abs(p.x - fija.x), 4)
        var alto = max(abs(p.y - fija.y), 4)
        // Las imágenes no se deforman y las marcas siguen cuadradas.
        if a.clase == .imagen, r.height > 0 {
            let proporcion = r.width / r.height
            if ancho / alto > proporcion { alto = ancho / proporcion } else { ancho = alto * proporcion }
        } else if a.clase == .si || a.clase == .no {
            ancho = max(ancho, alto)
            alto = ancho
        }
        let x = p.x < fija.x ? fija.x - ancho : fija.x
        let y = p.y < fija.y ? fija.y - alto : fija.y
        nuevo.marco = CGRect(x: x, y: y, width: ancho, height: alto)
        return nuevo
    }

    private func crear(_ clase: Anadido.Clase, en p: CGPoint) {
        var nuevo = estilo
        nuevo.id = UUID()
        nuevo.clase = clase
        nuevo.pagina = pagina
        switch clase {
        case .texto:
            nuevo.texto = ""
            nuevo.anchoLibre = true
            // El clic cae a media altura de la primera línea.
            nuevo.marco = CGRect(x: p.x, y: p.y - nuevo.tamano * 0.6, width: 0, height: 0)
            nuevo = Anadidos.ajustado(nuevo)
            sesion.apuntar()
            anadidos.append(nuevo)
            seleccion = nuevo.id
            editando = nuevo.id
            return
        case .si, .no:
            let lado = max(10, estilo.tamano * 1.1)
            nuevo.marco = CGRect(x: p.x - lado / 2, y: p.y - lado / 2, width: lado, height: lado)
        case .imagen:
            guard let url = Dialogos.elegirImagenes().first else { return }
            do {
                let leida = try Anadidos.leerImagen(url)
                let ancho = min(160, visible.width * 0.4, leida.tamano.width)
                let alto = ancho * leida.tamano.height / max(leida.tamano.width, 1)
                nuevo.imagen = leida.datos
                nuevo.marco = CGRect(x: p.x - ancho / 2, y: p.y - alto / 2, width: ancho, height: alto)
                imagenes[nuevo.id] = Anadidos.cgImagen(leida.datos)
            } catch {
                estado = .fallo(error.localizedDescription)
                return
            }
        case .recuadro, .tapar, .linea, .flecha:
            return
        }
        nuevo.marco.origin = dentro(nuevo.marco, movido: .zero)
        sesion.apuntar()
        anadidos.append(nuevo)
        seleccion = nuevo.id
    }

    private func empujar(_ d: CGSize) {
        guard let i = anadidos.firstIndex(where: { $0.id == seleccion }) else { return }
        sesion.apuntar("flechas-\(anadidos[i].id)")
        anadidos[i].marco.origin = dentro(anadidos[i].marco, movido: d)
    }

    // MARK: Edición

    private func terminarEdicion() {
        guard let id = editando else { return }
        editando = nil
        escribiendo = false
        // Un texto que se ha quedado vacío se quita.
        if let i = indice(id), anadidos[i].texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            anadidos.remove(at: i)
            if seleccion == id { seleccion = nil }
        }
    }

    /// Deshace o rehace.
    private func volver(_ cambio: (inout SesionEdicion<[Anadido]>) -> Void) {
        cambio(&sesion)
        if let id = seleccion, indice(id) == nil { seleccion = nil }
    }

    private func borrarSeleccion() {
        guard let id = seleccion, let i = indice(id) else { return }
        sesion.apuntar()
        if editando == id { editando = nil }
        anadidos.remove(at: i)
        seleccion = nil
    }

    private func cambiarPagina(_ nueva: Int) {
        terminarEdicion()
        seleccion = nil
        pagina = min(max(nueva, 0), max(total - 1, 0))
    }

    // MARK: Abrir y guardar

    private func abrir(_ url: URL?) {
        guard let url, estado != .trabajando else { return }
        terminarEdicion()
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
            origen = url
            pagina = 0
            sesion = Self.nuevaSesion()
            imagenes = [:]
            seleccion = nil
            editando = nil
            imagen = nil
            apertura += 1
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        terminarEdicion()
        guard let origen, sePuedeGuardar else { return false }
        let lista = utiles
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-editado")
        let tapa = lista.contains { $0.clase == .tapar }
        estado = .trabajando
        do {
            try await enSegundoPlano { try Anadidos.guardar(origen, anadidos: lista, en: destino) }
            let mensaje = "Guardado «\(destino.lastPathComponent)»"
            estado = tapa
                ? .hechoConAviso(mensaje: mensaje + ". Lo tapado en blanco sigue en el archivo", archivos: [destino])
                : .hecho(mensaje: mensaje, archivos: [destino])
            sesion.seHaGuardado(lista)
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}
