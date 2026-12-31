import SwiftUI

/// Lo que se está editando en una herramienta: cómo está ahora, cómo se guardó
/// por última vez y los pasos para deshacer y rehacer.
///
/// Lo normal es cambiarlo con `cambiar`. En un arrastre se llama a `apuntar` al
/// empezar y luego se escribe en `actual` las veces que haga falta: todo junto
/// cuenta como un paso.
struct SesionEdicion<Valor: Equatable> {
    static var maximoDePasos: Int { 100 }

    private var valor: Valor
    private var guardado: Valor
    private var anteriores: [Valor] = []
    private var siguientes: [Valor] = []
    /// Lo que se está escribiendo o empujando: mientras no cambie, no hay pasos nuevos.
    private var tramo: AnyHashable?
    /// Qué cuenta como «lo mismo que lo guardado».
    private let iguales: (Valor, Valor) -> Bool

    init(_ valor: Valor, iguales: @escaping (Valor, Valor) -> Bool = { $0 == $1 }) {
        self.valor = valor
        self.guardado = valor
        self.iguales = iguales
    }

    /// Escribir aquí no apunta ningún paso, pero ya no se puede rehacer.
    var actual: Valor {
        get { valor }
        set {
            guard newValue != valor else { return }
            valor = newValue
            siguientes = []
        }
    }

    var sinGuardar: Bool { !iguales(valor, guardado) }
    /// Un paso igual que lo que hay (un arrastre que no movió nada) no cuenta. Nunca hay dos iguales seguidos.
    var puedeDeshacer: Bool { anteriores.count > (anteriores.last == valor ? 1 : 0) }
    var puedeRehacer: Bool { !siguientes.isEmpty }

    // MARK: Cambios

    /// Un cambio que se puede deshacer. Los seguidos con el mismo `tramo` cuentan como uno.
    mutating func cambiar(_ tramo: AnyHashable? = nil, _ cambio: (inout Valor) -> Void) {
        var nuevo = valor
        cambio(&nuevo)
        guard nuevo != valor else { return }
        apuntar(tramo)
        actual = nuevo
    }

    /// Recuerda cómo está ahora, para poder volver aquí.
    mutating func apuntar(_ tramo: AnyHashable? = nil) {
        defer { self.tramo = tramo }
        if let tramo, tramo == self.tramo { return }
        guard anteriores.last != valor else { return }
        anteriores.append(valor)
        if anteriores.count > Self.maximoDePasos { anteriores.removeFirst() }
    }

    /// Lo siguiente que se escriba será otro paso.
    mutating func cortar() { tramo = nil }

    mutating func deshacer() {
        guard puedeDeshacer else { return }
        if anteriores.last == valor { anteriores.removeLast() }
        siguientes.append(valor)
        valor = anteriores.removeLast()
        tramo = nil
    }

    mutating func rehacer() {
        guard let siguiente = siguientes.popLast() else { return }
        if anteriores.last != valor { anteriores.append(valor) }
        valor = siguiente
        tramo = nil
    }

    /// Se ha guardado `valor`, que puede no ser ya lo que hay: lo que se cambie
    /// mientras se guarda sigue sin guardar.
    mutating func seHaGuardado(_ valor: Valor) {
        guardado = valor
        tramo = nil
    }
}

// MARK: - Antes de perder cambios

/// Lo que se iba a hacer cuando se vio que había cambios sin guardar.
@MainActor
struct Salida {
    let seguir: () -> Void
    /// Se cancela, o no se ha podido guardar.
    var quedarse: () -> Void = {}

    enum Siguiente: Equatable { case seguir, quedarse, volverAPreguntar }

    /// Guarda y dice qué toca. Si mientras tanto se ha cambiado algo más, hay que volver a preguntar.
    static func guardarAntes(_ guardar: () async -> Bool, sinGuardar: () -> Bool) async -> Siguiente {
        guard await guardar() else { return .quedarse }
        return sinGuardar() ? .volverAPreguntar : .seguir
    }
}

extension View {
    /// Pregunta qué hacer con los cambios sin guardar mientras haya una salida pendiente,
    /// y también al volver atrás, al cerrar la ventana y al salir de la app.
    /// `guardar` devuelve si se ha guardado: con un fallo, o si se cancela, no se sale.
    func preguntaSinGuardar(_ pendiente: Binding<Salida?>, nota: String = "", guardable: Bool,
                            sinGuardar: @escaping () -> Bool, guardar: @escaping () async -> Bool) -> some View {
        modifier(PreguntaSinGuardar(pendiente: pendiente, nota: nota, guardable: guardable, sinGuardar: sinGuardar, guardar: guardar))
    }
}

private struct PreguntaSinGuardar: ViewModifier {
    @Binding var pendiente: Salida?
    let nota: String
    let guardable: Bool
    let sinGuardar: () -> Bool
    let guardar: () async -> Bool
    @Environment(ControlSalida.self) private var control
    @Environment(\.dismiss) private var volver

    func body(content: Content) -> some View {
        content
            .onAppear { control.entra(.init(sinGuardar: sinGuardar) { pendiente = $0 }) }
            .onDisappear { control.sale() }
            // El «Atrás» del sistema cierra la herramienta aunque no se le deje. Este pregunta antes.
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Atrás", systemImage: "chevron.backward") {
                        control.salir { volver() }
                    }
                    .help("Volver a las herramientas")
                }
            }
            .confirmationDialog(guardable ? "¿Quieres guardar los cambios?" : "¿Quieres descartar los cambios?",
                           isPresented: Binding { pendiente != nil } set: { if !$0 { pendiente = nil } },
                           presenting: pendiente) { salida in
            if guardable {
                Button("Guardar copia") {
                    Task {
                        switch await Salida.guardarAntes({ await control.guardar(guardar) }, sinGuardar: sinGuardar) {
                        case .seguir: salida.seguir()
                        case .volverAPreguntar: pendiente = salida
                        case .quedarse: salida.quedarse()
                        }
                    }
                }
            }
            Button("Descartar los cambios", role: .destructive) { salida.seguir() }
            Button("Cancelar", role: .cancel) { salida.quedarse() }
        } message: { _ in
            Text((guardable ? "Si no los guardas, se perderán." : "Ahora no hay nada que guardar en una copia.") + (nota.isEmpty ? "" : " " + nota))
        }
    }
}

/// Deshacer y rehacer, para la barra de herramientas.
struct BotonesHistorial<Valor: Equatable>: View {
    let sesion: SesionEdicion<Valor>
    var activos = true
    let deshacer: () -> Void
    let rehacer: () -> Void

    var body: some View {
        Button("Deshacer", systemImage: "arrow.uturn.backward", action: deshacer)
            .keyboardShortcut("z")
            .disabled(!activos || !sesion.puedeDeshacer)
        Button("Rehacer", systemImage: "arrow.uturn.forward", action: rehacer)
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!activos || !sesion.puedeRehacer)
    }
}
