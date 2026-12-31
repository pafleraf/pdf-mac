import AppKit
import SwiftUI

/// Decide si se puede salir de lo que hay abierto en una ventana. La herramienta
/// le cuenta si tiene algo sin guardar; quien quiera salir (volver atrás, cerrar
/// la ventana, salir de la app) pide `permiso`.
@MainActor @Observable
final class ControlSalida {
    /// Lo que una herramienta cuenta de sí misma.
    struct Herramienta {
        let sinGuardar: () -> Bool
        /// Enseña la pregunta, que acaba llamando a `seguir` o a `quedarse`.
        let preguntar: (Salida) -> Void
    }

    @ObservationIgnored weak var ventana: NSWindow?
    @ObservationIgnored private var herramienta: Herramienta?
    @ObservationIgnored private var guardando = false
    @ObservationIgnored private var esperanGuardado: [CheckedContinuation<Bool, Never>] = []
    @ObservationIgnored private var respuesta: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var pidiendo = false

    /// Hay algo que se perdería, o un guardado a medias.
    var hayPendiente: Bool { guardando || herramienta?.sinGuardar() == true }

    func entra(_ herramienta: Herramienta) { self.herramienta = herramienta }

    func sale() {
        herramienta = nil
        responder(false)
    }

    /// Los guardados pasan por aquí, para que salir los espere. Devuelve lo mismo que `guardar`.
    @discardableResult
    func guardar(_ guardar: () async -> Bool) async -> Bool {
        guardando = true
        let bien = await guardar()
        guardando = false
        let quienes = esperanGuardado
        esperanGuardado = []
        quienes.forEach { $0.resume(returning: bien) }
        return bien
    }

    /// Si se puede salir. Espera al guardado en marcha (si falla, no se sale y la
    /// herramienta ya enseña el fallo) y pregunta si queda algo sin guardar.
    /// Mientras se espera una respuesta, las demás peticiones no se atienden.
    func permiso() async -> Bool {
        guard !pidiendo else { return false }
        pidiendo = true
        defer { pidiendo = false }
        if guardando {
            guard await withCheckedContinuation({ esperanGuardado.append($0) }) else { return false }
        }
        guard let herramienta, herramienta.sinGuardar() else { return true }
        let si = await withCheckedContinuation { continuacion in
            respuesta = continuacion
            herramienta.preguntar(Salida(seguir: { self.responder(true) }, quedarse: { self.responder(false) }))
        }
        // Con la pregunta aún a la vista, AppKit no deja cerrar la ventana ni salir.
        for _ in 0..<100 where ventana?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(20)) }
        return si
    }

    /// Hace `seguir` si se puede salir. Sin nada pendiente, en el momento: con un
    /// retraso podría deshacer lo que se haya hecho entre medias.
    func salir(_ seguir: @escaping () -> Void) {
        guard hayPendiente else { return seguir() }
        Task { if await permiso() { seguir() } }
    }

    private func responder(_ si: Bool) {
        respuesta?.resume(returning: si)
        respuesta = nil
    }
}

// MARK: - Cerrar la ventana

/// Se pone delante del delegado de SwiftUI, que sigue recibiendo todo lo demás.
@MainActor
final class DelegadoVentana: NSObject, NSWindowDelegate {
    private let control: ControlSalida
    private nonisolated(unsafe) let deSwiftUI: (any NSWindowDelegate)?
    private var permitido = false

    init(_ control: ControlSalida, delante deSwiftUI: (any NSWindowDelegate)?) {
        self.control = control
        self.deSwiftUI = deSwiftUI
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || deSwiftUI?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { deSwiftUI }

    func windowShouldClose(_ ventana: NSWindow) -> Bool {
        guard control.hayPendiente, !permitido else { return deSwiftUI?.windowShouldClose?(ventana) ?? true }
        Task {
            guard await control.permiso() else { return }
            permitido = true
            ventana.performClose(nil)
            permitido = false
        }
        return false
    }
}

/// Le dice al control cuál es su ventana y vigila que no se cierre sin preguntar.
struct VigilarVentana: NSViewRepresentable {
    let control: ControlSalida

    final class Vista: NSView {
        var control: ControlSalida?
        private var delegado: DelegadoVentana?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let control, control.ventana !== window else { return }
            control.ventana = window
            let nuevo = DelegadoVentana(control, delante: window.delegate)
            delegado = nuevo
            window.delegate = nuevo
        }
    }

    func makeNSView(context: Context) -> Vista {
        let vista = Vista()
        vista.control = control
        return vista
    }

    func updateNSView(_ vista: Vista, context: Context) {}
}

// MARK: - Salir de la app

/// Al salir se pregunta ventana por ventana. Si en una se cancela o falla el guardado, no se cierra ninguna.
///
/// Con `.terminateLater` se paran las tareas y un guardado no acabaría nunca. Por eso
/// la salida se cancela, se pregunta y, con todo resuelto, se vuelve a pedir.
@MainActor
final class DelegadoApp: NSObject, NSApplicationDelegate {
    private var controles: [() -> ControlSalida?] = []
    private var preguntando = false
    private var permitido = false

    func apuntar(_ control: ControlSalida) {
        controles.removeAll { $0() == nil || $0() === control }
        controles.append { [weak control] in control }
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard !permitido, controles.contains(where: { $0()?.hayPendiente == true }) else { return .terminateNow }
        Task {
            guard await permisoDeTodas() else { return }
            permitido = true
            app.terminate(nil)
            permitido = false
        }
        return .terminateCancel
    }

    func permisoDeTodas() async -> Bool {
        guard !preguntando else { return false }
        preguntando = true
        defer { preguntando = false }
        var descartadas: Set<ObjectIdentifier> = []
        // Se vuelve a mirar cada vez: en una ya guardada se puede haber cambiado algo mientras se contestaba en otra.
        while let control = controles.lazy.compactMap({ $0() }).first(where: { $0.hayPendiente && !descartadas.contains(ObjectIdentifier($0)) }) {
            control.ventana?.makeKeyAndOrderFront(nil)
            guard await control.permiso() else { return false }
            if control.hayPendiente { descartadas.insert(ObjectIdentifier(control)) }
        }
        return true
    }
}
