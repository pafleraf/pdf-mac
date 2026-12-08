import Testing
@testable import PDF_Mac

/// Fija los argumentos de los perfiles predefinidos: las medidas del README
/// se hicieron con estos valores exactos. Si cambian, hay que volver a medir.
@Suite struct PruebasPerfilesFijos {
    private static let remuestreo150 = [
        "-dDownsampleColorImages=true", "-dDownsampleGrayImages=true", "-dDownsampleMonoImages=true",
        "-dColorImageDownsampleType=/Bicubic", "-dGrayImageDownsampleType=/Bicubic",
        "-dMonoImageDownsampleType=/Subsample",
        "-dColorImageResolution=150", "-dGrayImageResolution=150", "-dMonoImageResolution=300",
    ]
    private static let remuestreo300 = [
        "-dDownsampleColorImages=true", "-dDownsampleGrayImages=true", "-dDownsampleMonoImages=true",
        "-dColorImageDownsampleType=/Bicubic", "-dGrayImageDownsampleType=/Bicubic",
        "-dMonoImageDownsampleType=/Subsample",
        "-dColorImageResolution=300", "-dGrayImageResolution=300", "-dMonoImageResolution=600",
    ]
    private static func jpeg(_ q: String, _ m: String) -> String {
        let d = "<< /QFactor \(q) /Blend 1 /ColorTransform 1 /HSamples \(m) /VSamples \(m) >>"
        return "<< /NeverEmbed [ ] /ColorACSImageDict \(d) /GrayACSImageDict \(d) >> setdistillerparams"
    }

    @Test func pantalla() {
        // Sin imágenes CMYK, el color se deja como está; con ellas, a sRGB.
        #expect(PerfilCompresion.pantalla.argumentos == Self.remuestreo150 + ["-dColorConversionStrategy=/LeaveColorUnchanged"])
        #expect(PerfilCompresion.pantalla.parametrosDistiller == Self.jpeg("0.76", "[2 1 1 2]"))
    }

    @Test func impresion() {
        #expect(PerfilCompresion.impresion.argumentos == Self.remuestreo300 + ["-dColorConversionStrategy=/LeaveColorUnchanged"])
        #expect(PerfilCompresion.impresion.parametrosDistiller == Self.jpeg("0.15", "[1 1 1 1]"))
    }

    @Test func sinPerdida() {
        #expect(PerfilCompresion.sinPerdida.argumentos == [
            "-dDownsampleColorImages=false", "-dDownsampleGrayImages=false", "-dDownsampleMonoImages=false",
            "-dAutoFilterColorImages=false", "-dAutoFilterGrayImages=false",
            "-dColorImageFilter=/FlateEncode", "-dGrayImageFilter=/FlateEncode",
            "-dPassThroughJPEGImages=true",
            "-dColorConversionStrategy=/LeaveColorUnchanged",
        ])
        #expect(PerfilCompresion.sinPerdida.parametrosDistiller == "<< /NeverEmbed [ ] >> setdistillerparams")
    }

    @Test func valoresGuardadosSiguenSiendoLosMismos() {
        #expect(PerfilCompresion.allCases.map(\.rawValue) == ["pantalla", "impresion", "sinPerdida"])
    }
}
