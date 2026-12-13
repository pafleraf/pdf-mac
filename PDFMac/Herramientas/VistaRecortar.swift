import PDFKit
import SwiftUI

/// Recortar: un recuadro dibujado sobre la página, o quitar los márgenes en blanco.
struct VistaRecortar: View {
    enum ModoVista: String, CaseIterable, Identifiable {
        case recuadro, automatico
        var id: Self { self }
        var nombre: String { self == .recuadro ? "Con un recuadro" : "Quitar márgenes en blanco" }
    }

    @State private var origen: URL?
    @State private var total = 0
    @State private var pagina = 0
    @State private var modo = ModoVista.recuadro
    @State private var margenes = Margenes.cero
    @AppStorage("recorteBorde") private var bordeMilimetros = 3.0
    @State private var todas = true
    @State private var rango = ""
    @State private var estado = EstadoTarea.listo

    private var borde: CGFloat { CGFloat(bordeMilimetros) * Margenes.puntosPorMilimetro }

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    ajustes(origen)
                        .frame(minWidth: 340, idealWidth: 380)
                    PaginaParaRecortar(url: origen, pagina: pagina, automatico: modo == .automatico,
                                       borde: borde, margenes: $margenes)
                        .frame(minWidth: 300)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres recortar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                AvisoTarea(estado: estado)
                Spacer()
                Button("Recortar", action: recortar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || estado == .trabajando || (modo == .recuadro && margenes.esCero))
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .navigationTitle("Recortar PDF")
    }

    private func ajustes(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(paginas(total))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                    }
                }
                Stepper("Ver la página \(pagina + 1) de \(max(1, total))", value: $pagina, in: 0...max(0, total - 1))
            }
            Section {
                Picker("Cómo", selection: $modo) {
                    ForEach(ModoVista.allCases) { Text($0.nombre).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if modo == .recuadro {
                    Text("Dibuja un recuadro sobre la página o arrastra sus bordes. Se quitan los mismos márgenes en todas las páginas elegidas.")
                        .font(.callout).foregroundStyle(.secondary)
                    campo("Arriba", \.arriba)
                    campo("Abajo", \.abajo)
                    campo("Izquierda", \.izquierda)
                    campo("Derecha", \.derecha)
                    Button("Quitar el recuadro") { margenes = .cero }
                        .disabled(margenes.esCero)
                } else {
                    Text("Cada página se ajusta a lo que tiene escrito o dibujado. Las páginas en blanco se quedan como están.")
                        .font(.callout).foregroundStyle(.secondary)
                    Stepper(value: $bordeMilimetros, in: 0...20, step: 1) {
                        Text("Dejar \(Int(bordeMilimetros)) mm alrededor")
                    }
                }
            }
            Section("Páginas") {
                Picker("Recortar", selection: $todas) {
                    Text("Todas").tag(true)
                    Text("Solo estas").tag(false)
                }
                .pickerStyle(.segmented)
                if !todas {
                    TextField("Páginas", text: $rango, prompt: Text("1-3, 5, 8-"))
                }
            }
            Section {
                Text("Lo de fuera se oculta, pero sigue dentro del archivo. Para eliminar datos de verdad, usa «Censurar PDF».")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Un margen en milímetros.
    private func campo(_ titulo: String, _ clave: WritableKeyPath<Margenes, CGFloat>) -> some View {
        let enMilimetros = Binding<Double>(
            get: { (margenes[keyPath: clave] / Margenes.puntosPorMilimetro * 10).rounded() / 10 },
            set: { margenes[keyPath: clave] = max(0, CGFloat($0)) * Margenes.puntosPorMilimetro }
        )
        return LabeledContent(titulo) {
            HStack(spacing: 4) {
                TextField(titulo, value: enMilimetros, format: .number.precision(.fractionLength(0...1)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text("mm").foregroundStyle(.secondary)
            }
        }
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
            origen = url
            pagina = 0
            margenes = .cero
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func recortar() {
        guard let origen else { return }
        let elegidas: [Int]?
        if todas {
            elegidas = nil
        } else {
            do {
                elegidas = try Rangos.interpretar(rango, total: total).flatMap { Array($0) }.map { $0 - 1 }
            } catch {
                estado = .fallo(error.localizedDescription)
                return
            }
        }
        let modoRecorte: Recorte.Modo = modo == .recuadro ? .margenes(margenes) : .automatico(borde: borde)
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-recortado")
        estado = .trabajando
        Task {
            do {
                let r = try await enSegundoPlano {
                    try Recorte.recortar(origen, modo: modoRecorte, paginas: elegidas, en: destino)
                }
                let mensaje = "Guardado «\(destino.lastPathComponent)»: " + (r.recortadas == 1 ? "1 página recortada" : "\(r.recortadas) páginas recortadas")
                if r.enBlanco > 0 {
                    let blancas = r.enBlanco == 1 ? "1 página en blanco se ha dejado como estaba" : "\(r.enBlanco) páginas en blanco se han dejado como estaban"
                    estado = .hechoConAviso(mensaje: mensaje + ". " + blancas, archivos: [destino])
                } else {
                    estado = .hecho(mensaje: mensaje, archivos: [destino])
                }
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}

// MARK: - Página con el recuadro encima

private struct PaginaParaRecortar: View {
    let url: URL
    let pagina: Int
    let automatico: Bool
    let borde: CGFloat
    @Binding var margenes: Margenes

    @State private var imagen: CGImage?
    @State private var visible = CGSize(width: 1, height: 1)
    /// Lo que dejaría el recorte automático en esta página; `nil` si está en blanco.
    @State private var zonaAutomatica: CGRect?
    @State private var error: String?
    @State private var arrastre: Arrastre?

    private struct Clave: Equatable { let url: URL; let pagina: Int; let borde: CGFloat }

    /// Qué se está arrastrando y cómo estaba el recuadro al empezar.
    private struct Arrastre {
        enum Parte { case nuevo, mover, borde(izquierda: Bool, derecha: Bool, arriba: Bool, abajo: Bool) }
        var parte: Parte
        var inicial: CGRect
    }

    var body: some View {
        Group {
            if let imagen {
                Image(decorative: imagen, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .shadow(radius: 2)
                    .overlay { capa }
            } else if let error {
                Text(error).foregroundStyle(.orange).multilineTextAlignment(.center)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(.background.secondary)
        .task(id: Clave(url: url, pagina: pagina, borde: borde)) {
            let url = url, indice = pagina, borde = borde
            do {
                let (nueva, tamano, auto) = try await enSegundoPlano {
                    guard let p = PDFDocument(url: url)?.page(at: indice) else { throw ErrorPDF.sinPaginas }
                    let tamano = Recorte.tamanoVisible(p)
                    let auto = try Recorte.margenesAutomaticos(p, numero: indice + 1, borde: borde)?.zona(en: tamano)
                    return (try Conversiones.renderizar(p, numero: indice + 1, ppp: 100), tamano, auto)
                }
                guard !Task.isCancelled else { return }
                imagen = nueva
                visible = tamano
                zonaAutomatica = auto
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                imagen = nil
                self.error = error.localizedDescription
            }
        }
    }

    /// Ocupa justo la imagen ajustada, así que sus coordenadas son las de la página.
    private var capa: some View {
        GeometryReader { geo in
            let escala = geo.size.width / visible.width
            let todo = CGRect(origin: .zero, size: geo.size)
            let zona: CGRect? = automatico ? zonaAutomatica : (margenes.esCero ? nil : margenes.zona(en: visible))
            ZStack(alignment: .topLeading) {
                if let zona {
                    let enVista = CGRect(x: zona.minX * escala, y: zona.minY * escala,
                                         width: zona.width * escala, height: zona.height * escala)
                    Path { p in
                        p.addRect(todo)
                        p.addRect(enVista)
                    }
                    .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                    Path(enVista)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: automatico ? [5, 4] : []))
                    if !automatico {
                        ForEach(Array(esquinas(enVista).enumerated()), id: \.offset) { _, punto in
                            Rectangle().fill(Color.accentColor)
                                .frame(width: 8, height: 8)
                                .position(punto)
                        }
                    }
                } else if automatico {
                    Text("Página en blanco: se queda como está")
                        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        .frame(width: geo.size.width, height: geo.size.height)
                        .foregroundStyle(.primary)
                }
            }
            // Sin recuadro el ZStack no mide nada: tiene que ocupar la página para recibir el arrastre.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(automatico ? nil : arrastrar(escala: escala))
        }
    }

    private func esquinas(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    private func arrastrar(escala: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { valor in
                let inicio = CGPoint(x: valor.startLocation.x / escala, y: valor.startLocation.y / escala)
                let ahora = CGPoint(x: valor.location.x / escala, y: valor.location.y / escala)
                if arrastre == nil { arrastre = empezar(en: inicio, tolerancia: 8 / escala) }
                guard let arrastre else { return }
                let pagina = CGRect(origin: .zero, size: visible)
                var r = arrastre.inicial
                let dx = ahora.x - inicio.x, dy = ahora.y - inicio.y
                switch arrastre.parte {
                case .nuevo:
                    r = CGRect(x: min(inicio.x, ahora.x), y: min(inicio.y, ahora.y),
                               width: abs(ahora.x - inicio.x), height: abs(ahora.y - inicio.y))
                case .mover:
                    r.origin.x = min(max(0, r.minX + dx), visible.width - r.width)
                    r.origin.y = min(max(0, r.minY + dy), visible.height - r.height)
                case let .borde(izquierda, derecha, arriba, abajo):
                    var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
                    if izquierda { minX = min(minX + dx, maxX - Recorte.minimo) }
                    if derecha { maxX = max(maxX + dx, minX + Recorte.minimo) }
                    if arriba { minY = min(minY + dy, maxY - Recorte.minimo) }
                    if abajo { maxY = max(maxY + dy, minY + Recorte.minimo) }
                    r = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                }
                r = r.intersection(pagina)
                // Un recuadro recién empezado puede ser pequeño; no se aplica hasta que mida algo.
                guard r.width >= Recorte.minimo, r.height >= Recorte.minimo else { return }
                margenes = Margenes(dejando: r, en: visible)
            }
            .onEnded { _ in arrastre = nil }
    }

    private func empezar(en punto: CGPoint, tolerancia t: CGFloat) -> Arrastre {
        guard !margenes.esCero else { return Arrastre(parte: .nuevo, inicial: .zero) }
        let r = margenes.zona(en: visible)
        let dentroY = punto.y > r.minY - t && punto.y < r.maxY + t
        let dentroX = punto.x > r.minX - t && punto.x < r.maxX + t
        let izquierda = abs(punto.x - r.minX) < t && dentroY
        let derecha = abs(punto.x - r.maxX) < t && dentroY
        let arriba = abs(punto.y - r.minY) < t && dentroX
        let abajo = abs(punto.y - r.maxY) < t && dentroX
        if izquierda || derecha || arriba || abajo {
            return Arrastre(parte: .borde(izquierda: izquierda, derecha: derecha, arriba: arriba, abajo: abajo), inicial: r)
        }
        if r.contains(punto) { return Arrastre(parte: .mover, inicial: r) }
        return Arrastre(parte: .nuevo, inicial: r)
    }
}
