import SwiftUI

@main
struct PDFMacApp: App {
    @NSApplicationDelegateAdaptor(DelegadoApp.self) private var delegado

    var body: some Scene {
        WindowGroup {
            VistaPrincipal(alAbrir: delegado.apuntar)
        }
        .defaultSize(width: 1080, height: 700)
    }
}
